import Foundation
import NaturalLanguage

/// One formatter per recognition session. Only finalized text can become context
/// for the next phrase, so interim guesses never accumulate into a transcript.
nonisolated struct SpeechCaptionFormatter {
    struct Line: Equatable {
        let id: UUID
        let text: String
    }

    struct Word {
        let text: String
        let start: TimeInterval
        let end: TimeInterval
    }

    let language: String
    private(set) var vocabulary: MediaVocabulary

    mutating func useVocabulary(_ value: MediaVocabulary) { vocabulary = value }
    private var previous: (line: Line, end: TimeInterval)?
    private var provisionalID: UUID?
    private var provisionalEnd: TimeInterval?
    private var startsNewLine = false

    init(language: String, context: [String]) {
        self.language = language
        self.vocabulary = MediaVocabulary(context)
    }

    private var isChinese: Bool { language.hasPrefix("zh") }

    mutating func update(_ text: String, start: TimeInterval, end: TimeInterval, isFinal: Bool,
                         alternatives: [String] = [], words: [Word] = []) -> Line? {
        var original = clean(text)
        if isChinese {
            original = original.replacingOccurrences(of: " +([，。！？；：])", with: "$1", options: .regularExpression)
        }
        guard !original.isEmpty else { return nil }
        if let previous, end.isFinite, end <= previous.end { return nil }

        var phrase = original
        if isFinal {
            let corrected = correctedText(original, alternatives: alternatives)
            phrase = punctuate(corrected, words: words)
        }

        let provisional = provisionalID ?? UUID()
        var id = provisional
        if let previous, !startsNewLine {
            let gap = start - previous.end
            let prior = previous.line.text
            let maxLength = isChinese || language.hasPrefix("ja") ? 34 : 80
            let continuesWord = isChinese && isFinal && gap < 0.1 && prior.count < 64
            if gap >= -0.05, gap < 0.85, (continuesWord || prior.count + phrase.count <= maxLength),
               let last = prior.last, !"。！？.!?…".contains(last) {
                phrase = join(prior, phrase, pause: gap)
                id = previous.line.id
            } else {
                // Once a growing phrase wraps, a shorter revision must not
                // bring the previous sentence back into the current line.
                startsNewLine = true
            }
        }

        let line = Line(id: id, text: phrase)
        if isFinal {
            previous = (line, end)
            provisionalID = nil
            startsNewLine = false
            // The transcriber can finalize several older phrases in a burst.
            // Keep their context, but do not replay them over newer speech.
            if let provisionalEnd, end.isFinite, end < provisionalEnd - 0.35 { return nil }
            provisionalEnd = nil
        } else {
            provisionalID = provisional
            if end.isFinite { provisionalEnd = max(provisionalEnd ?? end, end) }
        }
        return line
    }

    private func clean(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private func join(_ left: String, _ right: String, pause: TimeInterval) -> String {
        guard let last = left.last, let first = right.first else { return left + right }
        if first.isPunctuation { return left + right }
        let needsSpace = !isChinese && !language.hasPrefix("ja") || (last.isASCII && first.isASCII)
        if pause >= 0.35 && !last.isPunctuation && !(last.isNumber && first.isNumber) {
            if isChinese { return left + "，" + right }
            if language.hasPrefix("ja") { return left + "、" + right }
            return left + ", " + right
        }
        return left + (needsSpace ? " " : "") + right
    }

    private func punctuate(_ text: String, words: [Word]) -> String {
        guard words.count > 1 else { return text }
        let raw = words.map(\.text).joined()
        guard clean(raw).count == text.count else { return text }
        var result = ""
        var offset = 0
        var previousEnd: TimeInterval?
        var needsSpace = false
        for word in words {
            let content = clean(word.text)
            if content.isEmpty {
                needsSpace = true
                continue
            }
            let space = offset > 0 && (needsSpace || word.text.first?.isWhitespace == true)
            if space { offset += 1 }
            let part = String(text.dropFirst(offset).prefix(content.count))
            if let previousEnd, word.start - previousEnd >= 0.35 {
                result = join(result, part, pause: word.start - previousEnd)
            } else {
                if space { result += " " }
                result += part
            }
            offset += content.count
            needsSpace = word.text.last?.isWhitespace == true
            previousEnd = word.end
        }
        return offset == text.count ? result : text
    }

    private func correctedText(_ original: String, alternatives: [String]) -> String {
        guard !vocabulary.terms.isEmpty else { return original }
        for alternative in alternatives.prefix(4) {
            let candidate = clean(alternative)
            if vocabulary.supports(candidate, over: original, mandarin: isChinese) {
                return candidate
            }
        }
        return original
    }
}

/// Ephemeral hints for one media item. Never learn from recognizer guesses.
nonisolated struct MediaVocabulary {
    static let limit = 12
    private(set) var terms: [String] = []

    init(_ metadata: [String]) {
        let tagger = NLTagger(tagSchemes: [.nameType])
        for field in metadata.prefix(2) {
            let text = String(field.prefix(160))
            tagger.string = text
            let tags = tagger.tags(in: text.startIndex..<text.endIndex, unit: .word,
                                   scheme: .nameType, options: [.joinNames, .omitWhitespace, .omitPunctuation])
            for (tag, range) in tags {
                let word = String(text[range])
                guard (3...24).contains(word.count), !terms.contains(word) else { continue }
                let chinese = Self.isHan(word) && (tag == .personalName || tag == .placeName || tag == .organizationName)
                let brand = word.allSatisfy { $0.isASCII && $0.isLetter }
                    && word.dropFirst().contains(where: \.isUppercase)
                guard (chinese && word.count <= 8) || brand else { continue }
                terms.append(word)
                if terms.count == Self.limit { return }
            }
        }
    }

    mutating func includeNotes(_ notes: String) {
        let body = String(notes.prefix(3000))
        func add(_ term: String) {
            guard terms.count < Self.limit, !terms.contains(term) else { return }
            terms.append(term)
        }
        for line in body.split(whereSeparator: \.isNewline) {
            if let label = ["本期嘉宾：", "嘉宾：", "本期嘉宾:"].first(where: { line.hasPrefix($0) }) {
                for part in line.dropFirst(label.count).split(whereSeparator: { "、，, ".contains($0) }).prefix(4) {
                    let name = String(part)
                    if (2...4).contains(name.count), Self.isHan(name) { add(name) }
                }
            }
        }
        for line in body.split(whereSeparator: \.isNewline).prefix(32) {
            guard terms.count < Self.limit else { break }
            for term in MediaVocabulary([String(line)]).terms { add(term) }
        }
    }

    private static func isHan(_ word: String) -> Bool {
        word.unicodeScalars.allSatisfy { (0x3400...0x9fff).contains($0.value) }
    }

    private static func reading(_ word: String) -> String? {
        word.applyingTransform(.mandarinToLatin, reverse: false)?
            .folding(options: .diacriticInsensitive, locale: nil)
    }

    func supports(_ candidate: String, over original: String, mandarin: Bool) -> Bool {
        let old = Array(original), new = Array(candidate)
        guard old.count == new.count, old != new else { return false }
        let changes = old.indices.filter { old[$0] != new[$0] }
        guard let first = changes.first, let last = changes.last, last - first < 2 else { return false }
        for term in terms where term.count <= new.count {
            for start in max(0, last - term.count + 1)...min(first, new.count - term.count) {
                let end = start + term.count
                guard new[start..<end].elementsEqual(term) else { continue }
                let prior = String(old[start..<end])
                guard !terms.contains(prior) else { continue }
                if Self.isHan(term) {
                    guard mandarin, Self.isHan(prior), let sound = Self.reading(term),
                          sound == Self.reading(prior) else { continue }
                } else {
                    guard prior.lowercased() == term.lowercased(),
                          start == 0 || !Self.isToken(old[start - 1]),
                          end == old.count || !Self.isToken(old[end]) else { continue }
                }
                return true
            }
        }
        return false
    }

    private static func isToken(_ c: Character) -> Bool {
        c.isASCII && (c.isLetter || c.isNumber)
    }
}

/// Split only text that has already reached the display. A recognition
/// revision can change the length of the prefix before the current clause.
nonisolated struct ChineseCaptionReader {
    typealias Line = SpeechCaptionFormatter.Line
    private var sourceID: UUID?
    private var displayID = UUID()
    private var consumed = 0
    private var lastText = ""
    private var pauseAt: Int?

    mutating func notePause() {
        pauseAt = lastText.count
    }

    mutating func display(_ line: Line, capacity: Int) -> Line {
        let text = line.text
        if sourceID != line.id {
            let tail = String(lastText.dropFirst(consumed).suffix(8))
            if tail.count == 8, let match = text.range(of: tail, options: .backwards) {
                consumed = max(0, text.distance(from: text.startIndex, to: match.upperBound) - (lastText.count - consumed))
                lastText = String(text[..<match.upperBound])
            } else {
                self = Self()
            }
            sourceID = line.id
        }
        if consumed > 0, !text.hasPrefix(lastText) {
            let anchor = String(lastText.dropFirst(consumed).prefix(6))
            if anchor.count >= 3, let match = text.range(of: anchor) {
                consumed = text.distance(from: text.startIndex, to: match.lowerBound)
            } else {
                let prefix = lastText.prefix(consumed).filter { !$0.isPunctuation && !$0.isWhitespace }
                var remaining = prefix.count
                for (index, character) in text.enumerated() {
                    if !character.isPunctuation && !character.isWhitespace { remaining -= 1 }
                    if remaining == 0 {
                        consumed = index + 1
                        break
                    }
                }
            }
        }
        if consumed >= text.count {
            consumed = 0
            displayID = UUID()
        }
        let current = String(text.dropFirst(consumed))
        let seen = max(0, lastText.count - consumed)
        let pause = pauseAt.map { $0 - consumed }
        if let cut = boundary(in: current, seen: seen, capacity: capacity, pause: pause) {
            consumed += cut
            displayID = UUID()
            pauseAt = nil
        }
        lastText = text
        let visible = text.dropFirst(consumed).drop(while: { $0.isWhitespace || "，。！？；、".contains($0) })
        return Line(id: displayID, text: visible.isEmpty ? text : String(visible))
    }

    private func boundary(in text: String, seen: Int, capacity: Int, pause: Int?) -> Int? {
        let chars = Array(text)
        let limit = min(seen, chars.count - 3)
        guard limit >= 4 else { return nil }
        let softLimit = max(8, capacity - 3)
        let starts = ["但是", "所以", "然后", "接下来", "我觉得", "比如说", "如果", "其实", "刚才", "我们再", "第二个", "我们是", "那就是"]
        for i in stride(from: limit, through: 4, by: -1) {
            if "。！？；!?".contains(chars[i - 1]) { return i }
            if i >= 8 && "，、,".contains(chars[i - 1]) && !chars[i].isNumber { return i }
        }
        guard limit >= softLimit || pause != nil else { return nil }
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.setLanguage(.simplifiedChinese)
        tokenizer.string = text
        let tokens = tokenizer.tokens(for: text.startIndex..<text.endIndex)
        var fallback: Int?
        for token in tokens.reversed() {
            let i = text.distance(from: text.startIndex, to: token.lowerBound)
            guard i >= 5, i <= limit, !chars[i].isPunctuation else { continue }
            let before = String(chars[..<i].suffix(4))
            if ["如果", "因为", "虽然", "但是", "为了", "所以", "一个", "我们", "觉得"].contains(where: before.hasSuffix) { continue }
            if "的在和把与对从给很".contains(chars[i - 1]) || "的了着过吗呢比在".contains(chars[i]) { continue }
            if chars[i - 1].isNumber && (chars[i].isNumber || "年月日点秒万亿".contains(chars[i])) { continue }
            if chars[i - 1].isASCII && chars[i].isASCII && !chars[i - 1].isWhitespace { continue }
            let after = String(chars[i...].prefix(4))
            if (i >= softLimit || pause != nil) && starts.contains(where: after.hasPrefix) { return i }
            if let pause, abs(i - pause) <= 1 { return i }
            if fallback == nil && i >= softLimit && i <= capacity + 4 && !chars[i].isWhitespace { fallback = i }
        }
        return chars.count > capacity + 15 ? fallback : nil
    }
}

/// Coalesce provisional guesses. Give the recognizer a chance to settle a
/// correction, but keep the latest estimate when the phrase keeps growing.
nonisolated struct SpeechCaptionDraft {
    typealias Line = SpeechCaptionFormatter.Line
    static let updateInterval: Duration = .milliseconds(45)
    private var latest: Line?
    private var stablePrefix: String?
    var hasPendingText: Bool { latest != nil }

    mutating func append(_ line: Line) {
        if let latest, latest.id == line.id, !line.text.hasPrefix(latest.text) {
            stablePrefix = latest.text.commonPrefix(with: line.text)
        } else {
            stablePrefix = nil
        }
        latest = line
    }

    /// Keep only the latest hypothesis. Bound each burst to three reveal steps,
    /// with one extra tick for a correction to already visible text.
    mutating func reveal(after displayed: Line?, tick: Int) -> Line? {
        guard let target = take(after: displayed, allowCorrection: tick >= 4) else { return nil }
        let prefix = displayed?.id == target.id ? displayed?.text ?? "" : ""
        guard latest == nil, tick < 3, target.text.hasPrefix(prefix) else { return target }
        let tail = target.text.dropFirst(prefix.count)
        let steps = 3 - tick
        guard tail.count > 3 else { return target }
        var end = tail.index(tail.startIndex, offsetBy: max(2, (tail.count + steps - 1) / steps))
        // Keep Latin words and numeric tokens intact.
        func token(_ c: Character) -> Bool { c.isASCII && (c.isLetter || c.isNumber) }
        while end < tail.endIndex && token(tail[tail.index(before: end)]) && token(tail[end]) {
            tail.formIndex(after: &end)
        }
        guard end < tail.endIndex else { return target }
        latest = target
        return Line(id: target.id, text: (prefix + tail[..<end]).trimmingCharacters(in: .whitespaces))
    }

    mutating func take(after displayed: Line?, allowCorrection: Bool = false) -> Line? {
        guard let latest else { return nil }
        let visible = displayed?.id == latest.id ? displayed?.text : nil
        if latest.text == visible {
            self = Self()
            return nil
        }
        if !allowCorrection, let stablePrefix {
            let prefix = stablePrefix.trimmingCharacters(in: .whitespacesAndNewlines)
            if !prefix.isEmpty, prefix != visible, prefix.hasPrefix(visible ?? "") {
                return Line(id: latest.id, text: prefix)
            }
            return nil
        }
        if !allowCorrection, let visible, !latest.text.hasPrefix(visible) { return nil }
        self = Self()
        return latest
    }
}

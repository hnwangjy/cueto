import Foundation

@main
struct SpeechCaptionFormatterTests {
    static func main() {
        var captions = SpeechCaptionFormatter(language: "zh-CN", context: ["达芬奇剪辑入门"])
        let draft = captions.update("今天介绍大芬奇", start: 0, end: 1, isFinal: false)!
        let revised = captions.update("今天介绍大芬奇剪辑", start: 0, end: 1.5, isFinal: false)!
        assert(draft.id == revised.id)
        let final = captions.update("今天介绍大芬奇剪辑", start: 0, end: 1.5, isFinal: true,
                                    alternatives: ["今天介绍达芬奇剪辑"])!
        assert(final.id == draft.id && final.text == "今天介绍达芬奇剪辑")
        let joined = captions.update("先看时间线", start: 1.9, end: 2.8, isFinal: true)!
        assert(joined.text == "今天介绍达芬奇剪辑，先看时间线")
        assert(joined.id == final.id)
        assert(captions.update("先看时间线", start: 1.9, end: 2.8, isFinal: true) == nil)
        let next = captions.update("再看音轨", start: 4, end: 5, isFinal: true)!
        assert(next.id != joined.id && next.text == "再看音轨")

        let generic = MediaVocabulary(["今天聊聊科技"])
        assert(!generic.supports("今天的变化很大", over: "今年的变化很大", mandarin: true))
        let episode = MediaVocabulary(["达芬奇剪辑入门", "OpenAI ChatGPT"])
        assert(episode.supports("达芬奇", over: "大芬奇", mandarin: true))
        assert(!episode.supports("达芬奇", over: "小芬奇", mandarin: true))
        assert(!episode.supports("达芬奇", over: "大芬奇", mandarin: false))
        assert(episode.supports("OpenAI", over: "Openai", mandarin: false))
        assert(!episode.supports("OpenAIx", over: "Openaix", mandarin: false))
        assert(!MediaVocabulary(["今天聊聊科技"]).supports("达芬奇", over: "大芬奇", mandarin: true))
        let brands = (65...84).map { "Brand" + String(UnicodeScalar($0)!) }.joined(separator: " ")
        let limited = MediaVocabulary([brands, brands])
        assert(limited.terms.count == MediaVocabulary.limit)
        assert(Set(limited.terms).count == limited.terms.count)

        var other = SpeechCaptionFormatter(language: "zh-CN", context: [])
        let uncorrected = other.update("大芬奇", start: 0, end: 1, isFinal: true, alternatives: ["达芬奇"])!
        assert(uncorrected.text == "大芬奇")
        let timed = other.update("大家好欢迎收听", start: 2, end: 4, isFinal: true, words: [
            .init(text: "大家好", start: 2, end: 2.8),
            .init(text: "欢迎收听", start: 3.3, end: 4)
        ])!
        assert(timed.text == "大家好，欢迎收听")
        var english = SpeechCaptionFormatter(language: "en-US", context: ["Episode 12"])
        let number = english.update("Episode 13", start: 0, end: 1, isFinal: true, alternatives: ["Episode 12"])!
        assert(number.text == "Episode 13")
        let words = english.update("Hello there", start: 2, end: 4, isFinal: true, words: [
            .init(text: "Hello", start: 2, end: 2.4),
            .init(text: " there", start: 3, end: 4)
        ])!
        assert(words.text == "Hello, there")
        var pending = SpeechCaptionDraft()
        let id = UUID()
        pending.append(.init(id: id, text: "今天我们来谈"))
        pending.append(.init(id: id, text: "今天我们来聊"))
        let stable = pending.take(after: nil)!
        assert(stable.text == "今天我们来")
        pending.append(.init(id: id, text: "今天我们来聊剪辑"))
        let extended = pending.take(after: stable)!
        assert(extended.text == "今天我们来聊剪辑")
        pending.append(.init(id: id, text: "今天咱们来聊剪辑"))
        assert(pending.take(after: extended) == nil)
        assert(pending.hasPendingText)
        assert(pending.take(after: extended, allowCorrection: true)?.text == "今天咱们来聊剪辑")
        assert(!pending.hasPendingText)
        pending.append(.init(id: id, text: "今天我们来聊剪辑"))
        pending.append(.init(id: id, text: "今天我们来聊剪辑和配音"))
        assert(pending.take(after: extended)?.text == "今天我们来聊剪辑和配音")
        pending.append(.init(id: UUID(), text: "下一句"))
        assert(pending.take(after: extended)?.text == "下一句")

        var burst = SpeechCaptionDraft()
        burst.append(.init(id: id, text: "今天"))
        let first = burst.reveal(after: nil, tick: 0)!
        assert(first.text == "今天")
        burst.append(.init(id: id, text: "今天我们一起来看"))
        burst.append(.init(id: id, text: "今天我们一起聊聊字幕"))
        let middle = burst.reveal(after: first, tick: 1)!
        assert(middle.text == "今天我们一起")
        let complete = burst.reveal(after: middle, tick: 4)!
        assert(complete.text == "今天我们一起聊聊字幕" && !burst.hasPendingText)
        burst.append(.init(id: id, text: "今天我们一起聊聊字母"))
        assert(burst.reveal(after: complete, tick: 3) == nil)
        assert(burst.reveal(after: complete, tick: 4)?.text == "今天我们一起聊聊字母")
        burst.append(.init(id: UUID(), text: "When I started this project"))
        assert(burst.reveal(after: complete, tick: 0)?.text == "When I started")

        var growing = SpeechCaptionFormatter(language: "zh-CN", context: [])
        let prior = growing.update(String(repeating: "字", count: 30), start: 0, end: 3, isFinal: true)!
        let wrapped = growing.update("开始下一句话", start: 3.1, end: 4, isFinal: false)!
        assert(wrapped.id != prior.id)
        let shorter = growing.update("开始", start: 3.1, end: 4, isFinal: true)!
        assert(shorter.id == wrapped.id && shorter.text == "开始")
        var streaming = SpeechCaptionFormatter(language: "zh-CN", context: [])
        let current = streaming.update("前面的句子现在正在说", start: 0, end: 6, isFinal: false)!
        assert(streaming.update("前面的句子", start: 0, end: 2, isFinal: true) == nil)
        assert(streaming.update("现在", start: 2, end: 3, isFinal: true) == nil)
        let corrected = streaming.update("正在说", start: 3, end: 5.9, isFinal: true)!
        assert(corrected.text == current.text)
        var reader = ChineseCaptionReader()
        func read(_ text: String) -> String {
            reader.display(.init(id: id, text: text), capacity: 16).text
        }
        let intro = "我们今天先聊一聊，为什么声音这么重要。"
        assert(read(intro) == intro)
        assert(read(intro + "然后我们") == "然后我们")
        assert(read("我们今天先聊一聊为什么声音这么重要。然后我们讨论第二个问题") == "然后我们讨论第二个问题")
        var paused = ChineseCaptionReader()
        _ = paused.display(.init(id: id, text: "今天先听完这段音频"), capacity: 16)
        paused.notePause()
        assert(paused.display(.init(id: id, text: "今天先听完这段音频如果我们继续"), capacity: 16).text == "如果我们继续")
        print("Speech caption revisions, contextual alternatives, timing and punctuation passed")
    }
}

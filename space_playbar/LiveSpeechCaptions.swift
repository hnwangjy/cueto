#if os(macOS)
import AVFoundation
import Combine
import CoreAudio
import Darwin
import Speech
import Synchronization
import OSLog

@MainActor
final class LiveSpeechCaptions: ObservableObject {
    struct Source: Equatable {
        let processID: pid_t
        let identity: String
        let context: [String]
        let episode: PodcastNotes.Episode?
    }

    static let languages = ["zh-CN", "en-US", "ja-JP", "ko-KR"]

    struct LanguageModel: Identifiable, Equatable {
        let id: String
        let state: AssetInventory.Status
        let reservation: Locale?
        let fractionCompleted: Double?
        let isRemoving: Bool
    }

    @Published var isEnabled = UserDefaults.standard.bool(forKey: "liveSpeechCaptions") {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: "liveSpeechCaptions")
            restart()
        }
    }
    @Published var language = UserDefaults.standard.string(forKey: "liveSpeechLanguage") ?? "zh-CN" {
        didSet {
            UserDefaults.standard.set(language, forKey: "liveSpeechLanguage")
            restart()
        }
    }
    @Published private(set) var text: String?
    private(set) var lineID: UUID?
    @Published private(set) var status = ""
    @Published private(set) var canRetry = false
    @Published private(set) var languageModels: [LanguageModel] = []
    @Published private(set) var modelMessage: String?

    private var modelDownloads: [String: Task<Void, Error>] = [:]
    private var modelProgress: [String: Progress] = [:]
    private var modelRemovals: [String: Task<Bool, Never>] = [:]
    private var modelRefreshID = UUID()
    @Published var onlineNotes = UserDefaults.standard.bool(forKey: "onlinePodcastNotes") {
        didSet {
            UserDefaults.standard.set(onlineNotes, forKey: "onlinePodcastNotes")
            refreshNotes()
        }
    }
    @Published private(set) var currentEpisode: PodcastNotes.Episode?
    @Published private(set) var boundPage = ""
    private var notesTask: Task<Void, Never>?
    private var extraVocabulary: MediaVocabulary?
    private var lastNotes: (episode: PodcastNotes.Episode, page: String, vocabulary: MediaVocabulary, date: Date)?

    func bindPage(_ input: String) {
        guard let episode = currentEpisode else { return }
        var pages = UserDefaults.standard.dictionary(forKey: "podcastPages") as? [String: String] ?? [:]
        if input.isEmpty { pages.removeValue(forKey: episode.show) }
        else if let id = PodcastNotes.pageID(input) { pages[episode.show] = id }
        else { return }
        UserDefaults.standard.set(pages, forKey: "podcastPages")
        refreshNotes()
    }

    private func refreshNotes() {
        notesTask?.cancel()
        extraVocabulary = nil
        if !onlineNotes || !isEnabled { lastNotes = nil }
        let episode = isEnabled ? source?.episode : nil
        if currentEpisode != episode { currentEpisode = episode }
        let id = episode.flatMap { UserDefaults.standard.dictionary(forKey: "podcastPages")?[$0.show] as? String }
        let page = id.map { "https://www.xiaoyuzhoufm.com/podcast/" + $0 } ?? ""
        if boundPage != page { boundPage = page }
        guard onlineNotes, let episode, let context = source?.context,
              (1...100).contains(episode.show.count), !episode.title.isEmpty else { return }
        if let lastNotes, lastNotes.episode == episode, lastNotes.page == page,
           Date().timeIntervalSince(lastNotes.date) < 900 {
            extraVocabulary = lastNotes.vocabulary
            return
        }
        lastNotes = nil
        notesTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(800))
                guard let notes = try await PodcastNotes.fetch(episode, pageID: id) else { return }
                let vocabulary = await Task.detached(priority: .utility) {
                    var result = MediaVocabulary(context)
                    result.includeNotes(notes)
                    return result
                }.value
                guard !Task.isCancelled, self?.source?.episode == episode else { return }
                self?.lastNotes = (episode, page, vocabulary, Date())
                self?.extraVocabulary = vocabulary
            } catch { /* Offline or cancelled: keep the local vocabulary. */ }
        }
    }

    private var activeLanguage: String?
    private var lastDetection: (identity: String, language: String)?
    private var source: Source?
    private var session: Task<Void, Never>?
    private var clearLine: Task<Void, Never>?
    private var draft = SpeechCaptionDraft()
    private var reader = ChineseCaptionReader()
    private var displayedSource: SpeechCaptionFormatter.Line?
    private var draftUpdate: Task<Void, Never>?
    private var capture: PlaybackAudioTap?

    func text(for identity: String) -> String? {
        source?.identity == identity ? text : nil
    }

    func update(source: Source?) {
        guard self.source != source else { return }
        let previous = self.source
        self.source = source
        // A refined duration changes progressIdentity but not the vocabulary.
        if let source, let previous, source.processID == previous.processID,
           source.context == previous.context { return }
        restart()
    }

    func refreshLanguageModels() async {
        let refreshID = UUID()
        modelRefreshID = refreshID
        var reservations = await AssetInventory.reservedLocales
        let installed = Set(await SpeechTranscriber.installedLocales.map { $0.identifier(.bcp47).lowercased() })
        var rows: [LanguageModel] = []
        for identifier in Self.languages {
            guard !Task.isCancelled else { return }
            let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: identifier))
            let reservation = reservations.first { candidate in
                candidate.identifier(.bcp47).caseInsensitiveCompare(locale?.identifier(.bcp47) ?? identifier) == .orderedSame
            }
            if let reservation { reservations.removeAll { $0 == reservation } }
            let state: AssetInventory.Status
            if let locale, SpeechTranscriber.isAvailable {
                state = await modelStatus(for: locale, installed: installed)
            } else {
                state = .unsupported
            }
            rows.append(languageModel(id: identifier, state: state, reservation: reservation))
        }
        for reservation in reservations {
            let identifier = reservation.identifier(.bcp47)
            let state: AssetInventory.Status
            if let locale = await SpeechTranscriber.supportedLocale(equivalentTo: reservation), SpeechTranscriber.isAvailable {
                state = await modelStatus(for: locale, installed: installed)
            } else {
                state = .unsupported
            }
            rows.append(languageModel(id: identifier, state: state, reservation: reservation))
        }
        guard !Task.isCancelled, modelRefreshID == refreshID else { return }
        if languageModels != rows { languageModels = rows }
    }

    private func modelStatus(for locale: Locale, installed: Set<String>) async -> AssetInventory.Status {
        if installed.contains(locale.identifier(.bcp47).lowercased()) { return .installed }
        return await AssetInventory.status(forModules: [SpeechTranscriber(locale: locale, preset: .progressiveTranscription)])
    }

    private func languageModel(id: String, state: AssetInventory.Status, reservation: Locale?) -> LanguageModel {
        let progress = modelProgress[id]
        return LanguageModel(id: id, state: modelDownloads[id] == nil ? state : .downloading,
                             reservation: reservation,
                             fractionCompleted: progress?.isIndeterminate == false ? progress?.fractionCompleted : nil,
                             isRemoving: modelRemovals[id] != nil)
    }

    func downloadLanguage(_ identifier: String) async {
        modelMessage = nil
        do {
            guard SpeechTranscriber.isAvailable,
                  let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: identifier)) else {
                throw CaptureError.unsupported
            }
            try await installLanguage(identifier, with: SpeechTranscriber(locale: locale, preset: .progressiveTranscription))
        } catch {
            modelMessage = String(localized: "语言模型下载失败，请重试。")
        }
        await refreshLanguageModels()
    }

    func canRemoveLanguage(_ model: LanguageModel) -> Bool {
        model.reservation != nil && !model.isRemoving && model.state != .downloading &&
            !(isEnabled && (language == model.id || activeLanguage == model.id))
    }

    func removeLanguage(_ model: LanguageModel) async {
        guard canRemoveLanguage(model), let locale = model.reservation,
              modelDownloads[model.id] == nil, modelRemovals[model.id] == nil else { return }
        modelMessage = nil
        let removal = Task { await AssetInventory.release(reservedLocale: locale) }
        modelRemovals[model.id] = removal
        let removed = await removal.value
        modelMessage = removed
            ? String(localized: "已移除语言包的保留，macOS 将按需清理文件。")
            : String(localized: "语言模型未能移除。")
        modelRemovals[model.id] = nil
        await refreshLanguageModels()
    }

    private func installLanguage(_ identifier: String, with transcriber: SpeechTranscriber) async throws {
        if let removal = modelRemovals[identifier] { _ = await removal.value }
        if let existing = modelDownloads[identifier] {
            try await existing.value
            return
        }
        // A download serves both the settings screen and the live session.
        // Source changes cancel recognition without starting another download.
        let download = Task { [weak self] in
            defer {
                self?.modelDownloads[identifier] = nil
                self?.modelProgress[identifier] = nil
            }
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                self?.modelProgress[identifier] = request.progress
                if let self, self.isEnabled, self.language == identifier, self.source != nil {
                    self.status = String(localized: "正在下载语音模型…")
                }
                try await request.downloadAndInstall()
            }
        }
        modelDownloads[identifier] = download
        try await download.value
    }

    func restart() {
        refreshNotes()
        activeLanguage = nil
        session?.cancel()
        session = nil
        capture?.stop()
        capture = nil
        clearCaptions()
        if canRetry { canRetry = false }
        guard isEnabled else { return }
        guard let source else {
            status = String(localized: "等待可转写的音频")
            return
        }
        status = String(localized: "正在准备语音识别…")
        let preference = language
        session = Task { [weak self] in
            let automatic = preference == SpeechLanguageDetector.automatic
            var language = preference
            var prefix: [PlaybackAudioTap.Packet] = []
            var initialTap: PlaybackAudioTap?
            if automatic {
                let candidates = await SpeechLanguageDetector.installed(from: Self.languages)
                guard !Task.isCancelled else { return }
                guard let first = candidates.first else {
                    self?.status = String(localized: "请先下载至少一种识别语言")
                    self?.canRetry = true
                    return
                }
                if let cached = self?.lastDetection, cached.identity == source.identity,
                   !source.context.isEmpty, candidates.contains(cached.language) {
                    language = cached.language
                } else if candidates.count == 1 {
                    language = first
                } else {
                    do {
                        self?.status = String(localized: "正在检测语言…")
                        let tap = try PlaybackAudioTap(processID: source.processID, probing: true)
                        initialTap = tap
                        self?.capture = tap
                        let detection = try await PlaybackAudioTap.probe(tap.audio, candidates: candidates)
                        try Task.checkCancellation()
                        language = detection.0
                        prefix = detection.1
                        self?.lastDetection = (source.identity, language)
                    } catch {
                        initialTap?.stop()
                        if !Task.isCancelled { self?.failed(error) }
                        return
                    }
                }
            }
            let selected = language
            self?.activeLanguage = selected
            let locale = Locale(identifier: selected)
            let prepared = Task.detached(priority: .userInitiated) {
                SpeechCaptionFormatter(language: selected, context: source.context)
            }
            let analyzer: SpeechAnalyzer
            let transcriber: SpeechTranscriber
            let format: AVAudioFormat
            do {
                guard SpeechTranscriber.isAvailable,
                      let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else {
                    throw CaptureError.unsupported
                }
                var preset = SpeechTranscriber.Preset.timeIndexedProgressiveTranscription
                preset.reportingOptions.insert(.alternativeTranscriptions)
                transcriber = SpeechTranscriber(locale: supported, preset: preset)
                try Task.checkCancellation()
                if !automatic { try await self?.installLanguage(selected, with: transcriber) }
                try Task.checkCancellation()
                guard let available = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
                    throw CaptureError.unsupported
                }
                format = available
                analyzer = SpeechAnalyzer(modules: [transcriber])
                try await analyzer.prepareToAnalyze(in: format)
            } catch {
                initialTap?.stop()
                if !Task.isCancelled { self?.failed(error) }
                return
            }

            do {
                try Task.checkCancellation()
                let tap = try initialTap ?? PlaybackAudioTap(processID: source.processID)
                self?.capture = tap
                guard let converter = AVAudioConverter(from: tap.format, to: format) else {
                    tap.stop()
                    throw CaptureError.unsupported
                }
                let replayCapacity = prefix.isEmpty ? 24 : prefix.count + 240
                let (input, writer) = AsyncStream.makeStream(of: AnalyzerInput.self, bufferingPolicy: .bufferingNewest(replayCapacity))
                let rawAudio = tap.audio
                let losses = tap.losses
                let captureFormat = tap.format
                let pause: @MainActor @Sendable () -> Void = { [weak self, weak tap] in
                    guard let self, let tap, self.capture === tap else { return }
                    self.reader.notePause()
                }
                let detectPauses = selected.hasPrefix("zh")
                let replay = AsyncStream<PlaybackAudioTap.Packet> { continuation in
                    for packet in prefix { continuation.yield(packet) }
                    continuation.finish()
                }
                prefix.removeAll()
                let feed = Task.detached(priority: .userInitiated) {
                    var quietFrames = 0
                    var droppedInput = 0
                    var conversionErrors = 0
                    var packets = 0
                    func report() {
                        let raw = losses.count.load(ordering: .relaxed)
                        #if !DEBUG
                        guard raw + droppedInput + conversionErrors > 0 else { return }
                        #endif
                        Logger(subsystem: "Cueto", category: "SpeechAudio").notice("received=\(packets) captureLost=\(raw) analyzerLost=\(droppedInput) conversionErrors=\(conversionErrors)")
                    }
                    defer { report() }
                    let threshold = Int(format.sampleRate * 0.42)
                    defer { writer.finish() }
                    var queued = replay.makeAsyncIterator()
                    var replaying = true
                    var live = rawAudio.makeAsyncIterator()
                    while true {
                        let packet: PlaybackAudioTap.Packet
                        if replaying, let prior = await queued.next() {
                            packet = prior
                        } else {
                            replaying = false
                            guard let next = await live.next() else { break }
                            packet = next
                        }
                        guard !Task.isCancelled else { return }
                        packets += 1
                        if packets.isMultiple(of: 1000) { report() }
                        let source = packet.buffer
                        let capacity = AVAudioFrameCount(ceil(Double(source.frameLength) * format.sampleRate / captureFormat.sampleRate)) + 32
                        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { conversionErrors += 1; continue }
                        var supplied = false
                        let result = converter.convert(to: buffer, error: nil) { _, state in
                            state.pointee = supplied ? .noDataNow : .haveData
                            defer { supplied = true }
                            return supplied ? nil : source
                        }
                        if result == .error { conversionErrors += 1; continue }
                        if buffer.frameLength > 0 {
                            if detectPauses, let samples = buffer.int16ChannelData?[0] {
                                let count = Int(buffer.frameLength)
                                let quiet = UnsafeBufferPointer(start: samples, count: count)
                                    .allSatisfy { $0.magnitude < 180 }
                                let prior = quietFrames
                                quietFrames = quiet ? quietFrames + count : 0
                                if prior < threshold && quietFrames >= threshold {
                                    await pause()
                                }
                            }
                            if case .dropped = writer.yield(AnalyzerInput(buffer: buffer)) {
                                droppedInput += 1
                            }
                        }
                    }
                }
                defer {
                    tap.stop()
                    feed.cancel()
                    writer.finish()
                }
                try await analyzer.start(inputSequence: input)
                try Task.checkCancellation()
                #if DEBUG
                Logger(subsystem: "Cueto", category: "SpeechAudio").notice("automatic=\(automatic) selected=\(selected, privacy: .public)")
                #endif
                let name = Locale.current.localizedString(forIdentifier: selected) ?? selected
                self?.status = String(localized: "正在识别播放音频") + (automatic ? " · " + name : "")
                var formatter = await prepared.value
                let localVocabulary = formatter.vocabulary
                for try await result in transcriber.results {
                    guard !Task.isCancelled else { break }
                    let alternatives = result.isFinal ? result.alternatives.map { String($0.characters) } : []
                    let words: [SpeechCaptionFormatter.Word] = result.isFinal ? result.text.runs.compactMap { run in
                        guard let range = run.audioTimeRange else { return nil }
                        return .init(text: String(result.text[run.range].characters),
                                     start: range.start.seconds, end: range.end.seconds)
                    } : []
                    formatter.useVocabulary(self?.extraVocabulary ?? localVocabulary)
                    if let line = formatter.update(String(result.text.characters), start: result.range.start.seconds,
                                                   end: result.range.end.seconds, isFinal: result.isFinal,
                                                   alternatives: alternatives, words: words) {
                        self?.receive(line, isFinal: result.isFinal)
                    }
                }
                if !Task.isCancelled { self?.failed(CaptureError.captureUnavailable) }
            } catch {
                if !Task.isCancelled { self?.failed(error) }
            }
            await analyzer.cancelAndFinishNow()
        }
    }

    private func receive(_ line: SpeechCaptionFormatter.Line, isFinal: Bool) {
        if isFinal {
            draftUpdate?.cancel()
            draftUpdate = nil
            draft = SpeechCaptionDraft()
            show(line)
            return
        }
        if displayedSource?.id != line.id {
            draftUpdate?.cancel()
            draftUpdate = nil
            draft = SpeechCaptionDraft()
        }
        draft.append(line)
        guard draftUpdate == nil else { return }
        if let first = draft.reveal(after: displayedSource, tick: 0) { show(first) }
        // Keep a short gate even after a single word: results often arrive in batches.
        draftUpdate = Task { [weak self] in
            for tick in 1...4 {
                do { try await Task.sleep(for: SpeechCaptionDraft.updateInterval) } catch { return }
                guard let self, !Task.isCancelled else { return }
                if let next = self.draft.reveal(after: self.displayedSource, tick: tick) {
                    self.show(next)
                }
                if !self.draft.hasPendingText { break }
            }
            self?.draftUpdate = nil
        }
    }

    private func show(_ sourceLine: SpeechCaptionFormatter.Line) {
        displayedSource = sourceLine
        let line: SpeechCaptionFormatter.Line
        if activeLanguage?.hasPrefix("zh") == true {
            let width = UserDefaults.standard.string(forKey: "cosmosSubtitleWidth")
            let points = (SubtitleWidth(rawValue: width ?? "") ?? .long).points
            line = reader.display(sourceLine, capacity: Int((points - 8) / 13))
        } else {
            line = sourceLine
        }
        if text != line.text || lineID != line.id {
            lineID = line.id
            text = line.text
        }
        clearLine?.cancel()
        clearLine = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            self?.text = nil
            self?.displayedSource = nil
        }
    }

    private func clearCaptions() {
        reader = ChineseCaptionReader()
        displayedSource = nil
        draftUpdate?.cancel()
        draftUpdate = nil
        draft = SpeechCaptionDraft()
        clearLine?.cancel()
        lineID = nil
        if text != nil { text = nil }
    }

    private func failed(_ error: Error) {
        activeLanguage = nil
        capture?.stop()
        capture = nil
        clearCaptions()
        switch error as? CaptureError {
        case .unsupported:
            status = String(localized: "这台 Mac 或所选语言暂不支持端侧识别")
        case .captureUnavailable:
            status = String(localized: "无法采集播放音频，请检查系统音频录制权限")
        case nil:
            status = String(localized: "语音识别未能启动，请重试")
        }
        canRetry = true
    }
}

private enum CaptureError: Error {
    case unsupported, captureUnavailable
}

private nonisolated final class AudioLossCounter: Sendable {
    let count = Atomic<Int>(0)
    func record() { count.wrappingAdd(1, ordering: .relaxed) }
}

/// Owns one private, non-muting process tap and its aggregate device.
@MainActor
private final class PlaybackAudioTap {
    nonisolated struct Packet: @unchecked Sendable {
        // The callback copies the borrowed Core Audio memory before publishing.
        let buffer: AVAudioPCMBuffer
    }

    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var proc: AudioDeviceIOProcID?
    private var running = false
    let losses = AudioLossCounter()
    let audio: AsyncStream<Packet>
    let format: AVAudioFormat
    private let writer: AsyncStream<Packet>.Continuation

    // Consume a bounded prefix, then replay the original packets through the
    // normal converter so detection never discards the start of a sentence.
    nonisolated static func probe(_ audio: AsyncStream<Packet>, candidates: [String]) async throws -> (String, [Packet]) {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)
        else { throw CaptureError.unsupported }
        var converter: AVAudioConverter?
        var packets: [Packet] = []
        var samples: [Int16] = []
        for await packet in audio {
            try Task.checkCancellation()
            let source = packet.buffer
            if converter == nil { converter = AVAudioConverter(from: source.format, to: format) }
            let capacity = AVAudioFrameCount(Double(source.frameLength) * 16000 / source.format.sampleRate) + 32
            guard let converter, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity)
            else { throw CaptureError.unsupported }
            var supplied = false
            let result = converter.convert(to: buffer, error: nil) { _, state in
                state.pointee = supplied ? .noDataNow : .haveData
                defer { supplied = true }
                return supplied ? nil : source
            }
            guard result != .error, let channel = buffer.int16ChannelData?[0] else { throw CaptureError.unsupported }
            let segment = UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength))
            if samples.isEmpty && !segment.contains(where: { $0.magnitude > 180 }) {
                if packets.count >= 8 { packets.removeFirst() }
                packets.append(packet)
                continue
            }
            packets.append(packet)
            samples.append(contentsOf: segment)
            if samples.count >= SpeechLanguageDetector.sampleCount || packets.count >= 1024 { break }
        }
        try Task.checkCancellation()
        guard let selected = await SpeechLanguageDetector.detect(samples, candidates: candidates) else {
            throw CaptureError.unsupported
        }
        return (selected, packets)
    }

    init(processID: pid_t, probing: Bool = false) throws {
        let objects = try Self.processObjects(for: processID)
        let description = CATapDescription(monoMixdownOfProcesses: objects)
        description.isPrivate = true
        description.muteBehavior = .unmuted

        var tapID = AudioObjectID(kAudioObjectUnknown)
        try Self.check(AudioHardwareCreateProcessTap(description, &tapID))
        do {
            var address = Self.address(kAudioTapPropertyFormat)
            var streamFormat = AudioStreamBasicDescription()
            var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
            try Self.check(AudioObjectGetPropertyData(tapID, &address, 0, nil, &size, &streamFormat))
            guard let format = AVAudioFormat(streamDescription: &streamFormat), streamFormat.mBytesPerFrame > 0 else {
                throw CaptureError.captureUnavailable
            }
            self.format = format
        } catch {
            AudioHardwareDestroyProcessTap(tapID)
            throw error
        }
        self.tap = tapID
        (audio, writer) = AsyncStream.makeStream(of: Packet.self, bufferingPolicy: .bufferingNewest(probing ? 240 : 24))

        do {
            let aggregate: [String: Any] = [
                kAudioAggregateDeviceNameKey: "Cueto speech",
                kAudioAggregateDeviceUIDKey: UUID().uuidString,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceTapAutoStartKey: true,
                kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString]]
            ]
            try Self.check(AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &device))
            proc = try Self.installInput(on: device, format: format, writer: writer, losses: losses)
            try Self.check(AudioDeviceStart(device, proc))
            running = true
        } catch {
            stop()
            throw error
        }
    }

    func stop() {
        if running {
            AudioDeviceStop(device, proc)
            running = false
        }
        if let proc {
            AudioDeviceDestroyIOProcID(device, proc)
            self.proc = nil
        }
        writer.finish()
        if device != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(device)
            device = kAudioObjectUnknown
        }
        if tap != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tap)
            tap = kAudioObjectUnknown
        }
    }

    nonisolated private static func installInput(on device: AudioObjectID, format: AVAudioFormat,
                                                 writer: AsyncStream<Packet>.Continuation, losses: AudioLossCounter) throws -> AudioDeviceIOProcID {
        let stride = Int(format.streamDescription.pointee.mBytesPerFrame)
        var proc: AudioDeviceIOProcID?
        try check(AudioDeviceCreateIOProcIDWithBlock(&proc, device, nil) { _, input, _, _, _ in
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            guard let first = buffers.first, first.mDataByteSize > 0 else { return }
            let frames = AVAudioFrameCount(Int(first.mDataByteSize) / stride)
            guard frames > 0, let copy = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { losses.record(); return }
            copy.frameLength = frames
            let destination = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
            guard buffers.count == destination.count else { losses.record(); return }
            for index in buffers.indices {
                let source = buffers[index]
                let target = destination[index]
                guard let from = source.mData, let to = target.mData,
                      source.mDataByteSize <= target.mDataByteSize else { losses.record(); return }
                memcpy(to, from, Int(source.mDataByteSize))
            }
            if case .dropped = writer.yield(Packet(buffer: copy)) { losses.record() }
        })
        guard let proc else { throw CaptureError.captureUnavailable }
        return proc
    }

    nonisolated private static func processObjects(for processID: pid_t) throws -> [AudioObjectID] {
        guard processID > 0, processID != ProcessInfo.processInfo.processIdentifier else {
            throw CaptureError.captureUnavailable
        }
        let system = AudioObjectID(kAudioObjectSystemObject)
        var listAddress = address(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        try check(AudioObjectGetPropertyDataSize(system, &listAddress, 0, nil, &size))
        guard size > 0 else { throw CaptureError.captureUnavailable }
        var objects = [AudioObjectID](repeating: kAudioObjectUnknown, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        try check(objects.withUnsafeMutableBufferPointer {
            AudioObjectGetPropertyData(system, &listAddress, 0, nil, &size, $0.baseAddress!)
        })
        let related = objects.filter { object in
            var pid: pid_t = 0
            var pidSize = UInt32(MemoryLayout<pid_t>.size)
            var pidAddress = address(kAudioProcessPropertyPID)
            guard AudioObjectGetPropertyData(object, &pidAddress, 0, nil, &pidSize, &pid) == noErr else { return false }
            return belongs(pid, to: processID)
        }
        guard !related.isEmpty else { throw CaptureError.captureUnavailable }
        return related
    }

    nonisolated private static func belongs(_ pid: pid_t, to root: pid_t) -> Bool {
        var candidate = pid
        while candidate > 1 {
            if candidate == root { return true }
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(candidate, PROC_PIDTBSDINFO, 0, &info, size) == size else { return false }
            let parent = pid_t(info.pbi_ppid)
            guard parent != candidate else { return false }
            candidate = parent
        }
        return false
    }

    nonisolated private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    nonisolated private static func check(_ status: OSStatus) throws {
        if status != noErr { throw CaptureError.captureUnavailable }
    }
}
#endif

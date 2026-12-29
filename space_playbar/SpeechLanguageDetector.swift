import AVFoundation
import Foundation
import Speech

nonisolated enum SpeechLanguageDetector {
    static let automatic = "auto"
    static let sampleCount = 32_000

    static func installed(from supported: [String]) async -> [String] {
        let installed = Set(await SpeechTranscriber.installedLocales.map { $0.identifier(.bcp47) })
        return supported.filter { installed.contains($0) }
    }

    static func detect(_ samples: [Int16], candidates: [String]) async -> String? {
        guard candidates.count > 1, !samples.isEmpty else { return candidates.first }
        var best = 0.0
        var choice = candidates.first
        // Sequential probes bound peak model memory. No hypothesis is published.
        for id in candidates {
            guard !Task.isCancelled else { return nil }
            if let value = try? await score(samples, language: id), value > best {
                best = value
                choice = id
            }
        }
        return choice
    }

    private static func score(_ samples: [Int16], language: String) async throws -> Double {
        let module = SpeechTranscriber(locale: Locale(identifier: language), transcriptionOptions: [],
                                       reportingOptions: [], attributeOptions: [.transcriptionConfidence])
        let analyzer = SpeechAnalyzer(modules: [module])
        guard let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.int16ChannelData?[0] else { return 0 }
        buffer.frameLength = buffer.frameCapacity
        samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: $0.count) }
        let (input, writer) = AsyncStream.makeStream(of: AnalyzerInput.self)
        writer.yield(AnalyzerInput(buffer: buffer))
        writer.finish()
        try await analyzer.start(inputSequence: input)
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        var total = 0.0
        var length = 0
        var matches = 0
        for try await result in module.results {
            for run in result.text.runs {
                let letters = result.text[run.range].characters.filter(\.isLetter)
                let count = letters.count
                for letter in letters {
                    guard let scalar = letter.unicodeScalars.first?.value else { continue }
                    switch language {
                    case "en-US" where letter.isASCII,
                         "zh-CN" where (0x3400...0x9fff).contains(scalar),
                         "ja-JP" where (0x3040...0x30ff).contains(scalar),
                         "ko-KR" where (0xac00...0xd7af).contains(scalar):
                        matches += 1
                    default: break
                    }
                }
                total += Double(run.transcriptionConfidence ?? 0) * Double(count)
                length += count
            }
        }
        // A single confident syllable should not beat a complete phrase.
        return total / Double(max(5, length)) * (matches > 0 ? 1 : 0.55)
    }
}

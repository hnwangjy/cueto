import AVFoundation
import Foundation

/// Optional arguments are locale/file pairs for local mono 16 kHz speech fixtures.
@main
struct SpeechLanguageDetectorTests {
    static func main() async throws {
        let none = await SpeechLanguageDetector.detect([], candidates: [])
        let only = await SpeechLanguageDetector.detect([1], candidates: ["ja-JP"])
        assert(none == nil && only == "ja-JP")
        let ids = await SpeechLanguageDetector.installed(from: ["zh-CN", "en-US", "ja-JP", "ko-KR"])
        let args = CommandLine.arguments
        for i in stride(from: 1, to: args.count, by: 2) {
            let file = try AVAudioFile(forReading: URL(fileURLWithPath: args[i + 1]),
                                       commonFormat: .pcmFormatInt16, interleaved: true)
            precondition(file.processingFormat.sampleRate == 16000 && file.processingFormat.channelCount == 1)
            let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                          frameCapacity: AVAudioFrameCount(SpeechLanguageDetector.sampleCount))!
            try file.read(into: buffer)
            let samples = Array(UnsafeBufferPointer(start: buffer.int16ChannelData![0], count: Int(buffer.frameLength)))
            let detected = await SpeechLanguageDetector.detect(samples, candidates: ids)
            precondition(detected == args[i])
            print("Passed", args[i])
        }
    }
}

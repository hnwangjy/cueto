import Foundation

nonisolated enum CaptionSelection: Equatable {
    case cosmos(String)
    case speech(String)

    var text: String {
        switch self {
        case .cosmos(let value), .speech(let value): return value
        }
    }

    var isNative: Bool {
        if case .cosmos = self { return true }
        return false
    }

    static func choose(source: String?, native: String?, generated: String?) -> Self? {
        if source == "app.podcast.cosmos" || source == nil,
           let text = native?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            return .cosmos(text)
        }
        return generated.map(Self.speech)
    }
}

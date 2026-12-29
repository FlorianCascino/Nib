import Foundation

/// One message in the conversation with a model.
nonisolated struct ChatMessage: Equatable, Sendable {
    enum Role: String, Sendable { case system, user, assistant }
    var role: Role
    var text: String

    static func system(_ text: String) -> ChatMessage { ChatMessage(role: .system, text: text) }
    static func user(_ text: String) -> ChatMessage { ChatMessage(role: .user, text: text) }
    static func assistant(_ text: String) -> ChatMessage { ChatMessage(role: .assistant, text: text) }
}

/// What comes back while a model answers.
nonisolated enum PlanPiece: Equatable, Sendable {
    case text(String)
    /// How far it is and how fast it goes; the last one counts.
    case speed(ModelSpeed)
    /// It had to stop before it was finished: the last line is only half a line.
    case cutOff
}

/// How fast one answer went.
nonisolated struct ModelSpeed: Equatable, Codable, Sendable {
    /// Tokens it had to read, and the ones it still knew from before.
    var read = 0
    var reused = 0
    var readTime = 0.0
    var written = 0
    var writeTime = 0.0
}

nonisolated extension ModelSpeed {
    /// From what llama.cpp tells with an answer.
    init?(timings: Any?) {
        guard let timings = timings as? [String: Any] else { return nil }
        func number(_ key: String) -> Double { (timings[key] as? NSNumber)?.doubleValue ?? 0 }
        self.init(read: Int(number("prompt_n")), reused: Int(number("cache_n")), readTime: number("prompt_ms") / 1000, written: Int(number("predicted_n")), writeTime: number("predicted_ms") / 1000)
    }
}

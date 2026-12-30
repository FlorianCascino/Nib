import Foundation

/// Who writes down what you say. macOS always listens along: it is there at once and shows
/// the words while you talk. Another model reads the sentence back when you are done.
nonisolated enum SpeechEngine: Hashable, Sendable {
    case system
    /// Nemotron 3.5 Transcribe, which Murmur put on this Mac.
    case nemotron
    /// A model in the Llama app that takes sound.
    case llama(String)

    init(stored: String) {
        switch stored {
        case "", "system": self = .system
        case "nemotron": self = .nemotron
        default: self = .llama(stored)
        }
    }

    var stored: String {
        switch self {
        case .system: "system"
        case .nemotron: "nemotron"
        case .llama(let id): id
        }
    }

    /// Whether a model of the Llama app turns speech into text. Some servers say what goes
    /// in; otherwise the name tells. Nemotron 3.5 Transcribe doesn't run there.
    static func hears(_ id: String, hearsSound: Bool?) -> Bool {
        let name = id.lowercased()
        if name.contains("nemotron"), name.contains("transcribe") { return false }
        return hearsSound == true || ["-asr", "asr-", "whisper", "voxtral", "transcribe", "speech"].contains { name.contains($0) }
    }

    /// Models answer in their own way: "<asr_text>…", "language Dutch<asr_text>…", with
    /// their thinking in front, or with a time in brackets.
    static func plain(_ answer: String) -> String {
        var text = answer.replacing(/(?s)<think>.*?<\/think>/, with: "")
        if let mark = text.range(of: "<asr_text>") { text = String(text[mark.upperBound...]) }
        text = text.replacing(/<\/?[A-Za-z][\w:|-]{0,20}>/, with: "").replacing(/(?m)^\[\d{1,2}:\d{2}(?::\d{2})?\]\s*/, with: "")
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The weights of Nemotron among the files of a folder: the size Murmur uses, else the
    /// smallest. Only with its encoder beside it.
    static func weights(in files: [(name: String, bytes: Int64)], preferred: String) -> String? {
        func isOurs(_ name: String) -> Bool { name.hasPrefix("NVIDIA-Nemotron-3.5-Transcribe") && name.hasSuffix(".gguf") }
        guard files.contains(where: { isOurs($0.name) && $0.name.contains("Encoder") }) else { return nil }
        let decoders = files.filter { isOurs($0.name) && !$0.name.contains("Encoder") }
        if !preferred.isEmpty, let chosen = decoders.first(where: { $0.name.hasSuffix("-\(preferred).gguf") }) { return chosen.name }
        return decoders.min { $0.bytes < $1.bytes }?.name
    }

    /// Who does best in the test. macOS wins a near tie: it is there at once and takes no memory.
    static func best(_ wrong: [SpeechEngine: Int]) -> SpeechEngine? {
        guard let least = wrong.values.min() else { return nil }
        if let system = wrong[.system], system - least <= 2 { return .system }
        return wrong.filter { $0.value == least }.keys.min { $0.stored < $1.stored }
    }
}

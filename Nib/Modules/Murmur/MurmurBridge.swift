import Foundation

/// The messages between Nib and Murmur, as distributed notifications on this Mac.
/// Murmur keeps the same names in its `NibBridge.swift`; change both together.
nonisolated enum MurmurBridge {
    static let bundleID = "local.murmur.app"
    /// Murmur → Nib: its state, while recording often, otherwise on changes and on ping.
    static let stateName = Notification.Name("com.fcascino.murmur.state")
    /// Nib → Murmur: `action` = start, stop, library, open (with `id`), ping, hosted (with `value` "1"/"0").
    static let commandName = Notification.Name("com.fcascino.murmur.command")

    struct Recent: Identifiable, Equatable, Sendable {
        var id: String
        var title: String
        var duration: String
    }

    struct Busy: Identifiable, Equatable, Sendable {
        var title: String
        var progress: String
        var id: String { title + progress }
    }

    struct State: Equatable, Sendable {
        var isRecording = false
        var startedAt: Date?
        /// 0…1 input level.
        var level: Double = 0
        var liveLines: [String] = []
        var status = ""
        var busy: [Busy] = []
        var recent: [Recent] = []
    }

    /// Reads a state message. Pure, for tests.
    static func parse(_ info: [String: String]) -> State {
        var state = State()
        state.isRecording = info["recording"] == "1"
        if let start = info["start"].flatMap(Double.init) { state.startedAt = Date(timeIntervalSince1970: start) }
        state.level = info["level"].flatMap(Double.init) ?? 0
        state.liveLines = (info["live"] ?? "").split(separator: "\n").map(String.init)
        state.status = info["status"] ?? ""
        state.busy = (info["busy"] ?? "").split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard let title = parts.first else { return nil }
            return Busy(title: title, progress: parts.count > 1 ? parts[1] : "")
        }
        state.recent = (info["recent"] ?? "").split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard parts.count >= 2 else { return nil }
            return Recent(id: parts[0], title: parts[1], duration: parts.count > 2 ? parts[2] : "")
        }
        return state
    }
}

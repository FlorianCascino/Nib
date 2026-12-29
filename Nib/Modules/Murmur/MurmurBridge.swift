import Foundation

/// The messages between Nib and Murmur, as distributed notifications on this Mac.
/// Murmur keeps the same names in its `NibBridge.swift`; change both together.
nonisolated enum MurmurBridge {
    static let bundleID = "local.murmur.app"
    /// Murmur → Nib: its state, while recording often, otherwise on changes and on ping.
    static let stateName = Notification.Name("com.fcascino.murmur.state")
    /// Nib → Murmur: `action` = start, stop, library, open (with `id`), ping, hosted (with
    /// `value` "1"/"0"), set (with `key` mode/accurate/template/summaryModel/audioModel and
    /// `value`), models, upload, live, search, settings, quit.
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

    /// Murmur's "summaryModel" value when recordings are only transcribed.
    static let noSummary = "none"

    struct Option: Identifiable, Equatable, Sendable {
        var id: String
        var name: String
        var isLoaded = false
        var acceptsAudio = false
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
        /// "call" or "room".
        var mode = "call"
        var modeDetail = ""
        var accurate = false
        var template = ""
        var templates: [Option] = []
        var summaryModel = ""
        var audioModel = ""
        var models: [Option] = []
        /// False with an older Murmur that doesn't send its panel choices.
        var hasOptions = false
    }

    /// The recording that Murmur has just finished: it was being worked on, and now it is one
    /// of the finished ones.
    static func finished(before: State, now: State) -> Recent? {
        guard now.busy.count < before.busy.count, !before.recent.isEmpty || !before.busy.isEmpty else { return nil }
        let known = Set(before.recent.map(\.id))
        return now.recent.first { !known.contains($0.id) }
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
        state.hasOptions = info["mode"] != nil
        state.mode = info["mode"] ?? "call"
        state.modeDetail = info["modeDetail"] ?? ""
        state.accurate = info["accurate"] == "1"
        state.template = info["template"] ?? ""
        state.summaryModel = info["summaryModel"] ?? ""
        state.audioModel = info["audioModel"] ?? ""
        state.templates = rows(info["templates"]).compactMap { parts in
            parts.count >= 2 ? Option(id: parts[0], name: parts[1]) : nil
        }
        state.models = rows(info["models"]).compactMap { parts in
            guard parts.count >= 2 else { return nil }
            return Option(id: parts[0], name: parts[1], isLoaded: parts.count > 2 && parts[2] == "1",
                          acceptsAudio: parts.count > 3 && parts[3] == "1")
        }
        return state
    }

    private static func rows(_ text: String?) -> [[String]] {
        (text ?? "").split(separator: "\n").map {
            $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        }
    }
}

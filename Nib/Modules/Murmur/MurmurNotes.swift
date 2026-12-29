import Foundation

/// The summary of a recording, or its words when there is no summary, from the file Murmur
/// keeps. Only read, never changed.
nonisolated struct MurmurNotes: Equatable, Sendable {
    var title: String
    var text: String

    static var folder: URL {
        URL.applicationSupportDirectory.appending(path: "Murmur/Recordings", directoryHint: .isDirectory)
    }

    static func read(_ id: String, in folder: URL = folder) -> MurmurNotes? {
        // The name comes from a message, so it has to be a plain id.
        guard let id = UUID(uuidString: id), let data = try? Data(contentsOf: folder.appending(path: "\(id.uuidString)/recording.json")) else { return nil }
        return parse(data)
    }

    static func parse(_ data: Data) -> MurmurNotes? {
        guard let file = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let names = file["speakerNames"] as? [String: String] ?? [:]
        let speakers = file["summarySpeakers"] as? [String] ?? []
        let title = file["title"] as? String ?? "Recording"
        var summary = file["summary"] as? String ?? ""
        // {S1} stands for the first voice, so a new name also reaches the summary.
        for (index, speaker) in speakers.enumerated() { summary = summary.replacingOccurrences(of: "{S\(index + 1)}", with: names[speaker] ?? speaker) }
        if !summary.isEmpty { return MurmurNotes(title: title, text: summary) }
        let accurate = file["accurateSegments"] as? [[String: Any]] ?? []
        let isAccurate = file["preferredVersion"] as? String != "standard" && !accurate.isEmpty
        let lines = (isAccurate ? accurate : file["segments"] as? [[String: Any]] ?? []).compactMap { line -> String? in
            guard let words = line["text"] as? String else { return nil }
            let speaker = line["speaker"] as? String ?? ""
            return "\(names[speaker] ?? speaker): \(words)"
        }
        return lines.isEmpty ? nil : MurmurNotes(title: title, text: lines.joined(separator: "\n"))
    }

    /// The lines with an empty box: "- [ ] Anna: offerte sturen".
    var openPoints: [String] {
        text.split(separator: "\n").compactMap { $0.firstMatch(of: /^\s*[-*•]\s*\[\s?\]\s*(.+)$/).map { String($0.1).replacingOccurrences(of: "**", with: "") } }
    }
}

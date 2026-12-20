import Foundation

/// Connects Claude Code and Codex to Nib by adding a hook to their own config files.
/// Only runs when you press Connect; keeps a backup of the file it changes.
nonisolated enum HookInstaller {
    static let nibBinary = "/Applications/Nib.app/Contents/MacOS/Nib"
    /// Any hook whose command contains this is Nib's.
    static let marker = "Nib.app/Contents/MacOS/Nib"

    enum State: Equatable, Sendable {
        case notInstalled
        case connected
        /// The tool isn't set up on this Mac (no config folder).
        case toolMissing
        /// Codex already runs another notify program; Nib leaves it alone.
        case conflict(String)
    }

    enum InstallError: LocalizedError {
        case unreadable(String)
        case conflict(String)

        var errorDescription: String? {
            switch self {
            case .unreadable(let path): "Couldn't read \(path). Nib left it unchanged."
            case .conflict(let message): message
            }
        }
    }

    // MARK: Claude Code (~/.claude/settings.json)

    static var claudeSettings: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: ".claude/settings.json")
    }

    static func claudeCommand(event: String) -> String {
        "\"\(nibBinary)\" --notify --source claude --event \(event) --stdin"
    }

    /// Claude Code events Nib listens to: Stop (finished a reply) and Notification
    /// (waiting for a permission or for your input).
    static let claudeEvents = ["Stop": "done", "Notification": "attention"]

    static func claudeState() -> State {
        let file = claudeSettings
        guard FileManager.default.fileExists(atPath: file.deletingLastPathComponent().path) else { return .toolMissing }
        guard let data = try? Data(contentsOf: file),
              let text = String(data: data, encoding: .utf8) else { return .notInstalled }
        return text.contains(marker) ? .connected : .notInstalled
    }

    static func connectClaude() throws {
        var root = try readClaudeSettings()
        var hooks = root["hooks"] as? [String: Any] ?? [:]
        for (event, kind) in claudeEvents {
            var groups = hooks[event] as? [[String: Any]] ?? []
            groups.removeAll { group in
                (group["hooks"] as? [[String: Any]])?.contains { ($0["command"] as? String)?.contains(marker) == true } == true
            }
            groups.append(["hooks": [["type": "command", "command": claudeCommand(event: kind)]]])
            hooks[event] = groups
        }
        root["hooks"] = hooks
        try writeClaudeSettings(root)
    }

    static func disconnectClaude() throws {
        var root = try readClaudeSettings()
        guard var hooks = root["hooks"] as? [String: Any] else { return }
        for event in claudeEvents.keys {
            guard var groups = hooks[event] as? [[String: Any]] else { continue }
            groups = groups.compactMap { group in
                var group = group
                let kept = (group["hooks"] as? [[String: Any]] ?? []).filter {
                    ($0["command"] as? String)?.contains(marker) != true
                }
                if kept.isEmpty { return nil }
                group["hooks"] = kept
                return group
            }
            hooks[event] = groups.isEmpty ? nil : groups
        }
        root["hooks"] = hooks.isEmpty ? nil : hooks
        try writeClaudeSettings(root)
    }

    private static func readClaudeSettings() throws -> [String: Any] {
        let file = claudeSettings
        guard FileManager.default.fileExists(atPath: file.path) else { return [:] }
        let data = try Data(contentsOf: file)
        if data.isEmpty { return [:] }
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw InstallError.unreadable(file.path)
        }
        return root
    }

    private static func writeClaudeSettings(_ root: [String: Any]) throws {
        let file = claudeSettings
        try backup(file)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: root,
                                              options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try data.write(to: file, options: .atomic)
    }

    // MARK: Codex (~/.codex/config.toml)

    static var codexConfig: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: ".codex/config.toml")
    }

    static let codexLine = "notify = [\"\(nibBinary)\", \"--notify\", \"--source\", \"codex\"]"

    static func codexState() -> State {
        let file = codexConfig
        guard FileManager.default.fileExists(atPath: file.deletingLastPathComponent().path) else { return .toolMissing }
        let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        return codexState(of: text)
    }

    /// Pure, for tests: looks at the top-level `notify` key only.
    static func codexState(of text: String) -> State {
        guard let line = topLevelNotifyLine(in: text) else { return .notInstalled }
        return line.contains(marker) ? .connected
            : .conflict("Codex already runs another program when a turn ends (notify in ~/.codex/config.toml). Nib left it alone.")
    }

    static func connectCodex() throws {
        let file = codexConfig
        let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        switch codexState(of: text) {
        case .connected: return
        case .conflict(let message): throw InstallError.conflict(message)
        case .notInstalled, .toolMissing: break
        }
        try backup(file)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try addingCodexLine(to: text).write(to: file, atomically: true, encoding: .utf8)
    }

    static func disconnectCodex() throws {
        let file = codexConfig
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return }
        try backup(file)
        try removingCodexLine(from: text).write(to: file, atomically: true, encoding: .utf8)
    }

    /// Top-level keys must come before the first [table], so the line goes at the top.
    static func addingCodexLine(to text: String) -> String {
        "# Added by Nib: tells Nib when Codex finishes a turn.\n" + codexLine + "\n" + (text.isEmpty ? "" : "\n" + text)
    }

    static func removingCodexLine(from text: String) -> String {
        let lines = text.components(separatedBy: "\n").filter {
            !($0.contains(marker) && $0.trimmingCharacters(in: .whitespaces).hasPrefix("notify"))
                && $0 != "# Added by Nib: tells Nib when Codex finishes a turn."
        }
        var result = lines.joined(separator: "\n")
        while result.hasPrefix("\n") { result.removeFirst() }
        return result
    }

    private static func topLevelNotifyLine(in text: String) -> String? {
        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("[") { return nil }
            if trimmed.hasPrefix("notify"), trimmed.dropFirst("notify".count).trimmingCharacters(in: .whitespaces).hasPrefix("=") {
                return trimmed
            }
        }
        return nil
    }

    private static func backup(_ file: URL) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: file.path) else { return }
        let copy = file.appendingPathExtension("nib-backup")
        try? fm.removeItem(at: copy)
        try fm.copyItem(at: file, to: copy)
    }
}

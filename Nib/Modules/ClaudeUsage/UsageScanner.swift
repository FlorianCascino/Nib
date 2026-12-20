import Foundation

/// One assistant reply from a Claude Code transcript, with its token counts.
nonisolated struct UsageEntry: Equatable, Sendable {
    var date: Date
    var model: String
    var input: Int
    var output: Int
    var cacheCreation: Int
    var cacheRead: Int
    var project: String

    /// Tokens that count as new work: input, output and cache writes. Cache reads are
    /// cheap re-reads of context and are shown on their own.
    var tokens: Int { input + output + cacheCreation }
}

/// A 5-hour usage window, as Claude plans count them: it starts at the hour of the first
/// message and lasts five hours; the next message after that starts a new one.
nonisolated struct UsageBlock: Equatable, Sendable {
    var start: Date
    var end: Date { start.addingTimeInterval(5 * 3600) }
    var tokens: Int
    var messages: Int
}

nonisolated struct DayUsage: Equatable, Sendable, Identifiable {
    var day: Date
    var tokens: Int
    var id: Date { day }
}

nonisolated struct NamedCount: Equatable, Sendable, Identifiable {
    var name: String
    var tokens: Int
    var id: String { name }
}

nonisolated struct UsageSummary: Equatable, Sendable {
    var todayTokens = 0
    var todayCacheRead = 0
    var todayMessages = 0
    var todayByModel: [NamedCount] = []
    var todayByProject: [NamedCount] = []
    /// The 5-hour window you're in now, if any.
    var currentBlock: UsageBlock?
    /// Oldest first, today last.
    var lastSevenDays: [DayUsage] = []
    /// When any transcript last changed.
    var lastActivity: Date?
    var foundTranscripts = false
}

/// Reads Claude Code's local transcripts (`~/.claude/projects/**/*.jsonl`) incrementally:
/// each scan only reads lines added since the last one. Nothing leaves the Mac.
actor UsageScanner {
    static let keepDays = 8

    private let roots: [URL]
    private var offsets: [String: UInt64] = [:]
    private var seen: Set<String> = []
    private var entries: [UsageEntry] = []

    init(roots: [URL] = UsageScanner.defaultRoots()) {
        self.roots = roots
    }

    nonisolated static func defaultRoots() -> [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        var roots = [
            home.appending(path: ".claude/projects", directoryHint: .isDirectory),
            home.appending(path: ".config/claude/projects", directoryHint: .isDirectory),
        ]
        if let custom = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"] {
            for path in custom.split(separator: ",") {
                roots.insert(URL(fileURLWithPath: String(path).trimmingCharacters(in: .whitespaces))
                    .appending(path: "projects", directoryHint: .isDirectory), at: 0)
            }
        }
        return roots
    }

    func scan(now: Date = .now, calendar: Calendar = .current) -> UsageSummary {
        let cutoff = now.addingTimeInterval(-Double(Self.keepDays) * 86_400)
        var lastActivity: Date?
        var found = false
        let fm = FileManager.default
        for root in roots where fm.fileExists(atPath: root.path) {
            guard let walker = fm.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
                                             options: [.skipsHiddenFiles]) else { continue }
            for case let file as URL in walker where file.pathExtension == "jsonl" {
                found = true
                let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
                guard let modified = values?.contentModificationDate, modified >= cutoff else { continue }
                if modified > (lastActivity ?? .distantPast) { lastActivity = modified }
                read(file, size: UInt64(values?.fileSize ?? 0))
            }
        }
        entries.removeAll { $0.date < cutoff }
        var summary = Self.summarize(entries, now: now, calendar: calendar)
        summary.lastActivity = lastActivity
        summary.foundTranscripts = found
        return summary
    }

    /// Reads the complete lines added to `file` since the last scan.
    private func read(_ file: URL, size: UInt64) {
        let key = file.path
        var offset = offsets[key] ?? 0
        if size < offset { offset = 0 } // rewritten
        guard size > offset, let handle = try? FileHandle(forReadingFrom: file) else { return }
        defer { try? handle.close() }
        do {
            try handle.seek(toOffset: offset)
            guard let data = try handle.readToEnd(), !data.isEmpty else { return }
            guard let lastNewline = data.lastIndex(of: 0x0A) else { return }
            let complete = data[data.startIndex...lastNewline]
            for line in complete.split(separator: 0x0A) {
                if let entry = Self.parse(line: Data(line)) { add(entry.entry, key: entry.key) }
            }
            offsets[key] = offset + UInt64(complete.count)
        } catch {
            return
        }
    }

    private func add(_ entry: UsageEntry, key: String?) {
        if let key {
            guard seen.insert(key).inserted else { return }
        }
        entries.append(entry)
    }

    private static let usageMarker = Data("\"output_tokens\"".utf8)

    /// Parses one transcript line. Returns nil for lines without token usage.
    nonisolated static func parse(line: Data) -> (entry: UsageEntry, key: String?)? {
        guard line.range(of: usageMarker) != nil,
              let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let message = object["message"] as? [String: Any],
              let usage = message["usage"] as? [String: Any],
              let stamp = object["timestamp"] as? String,
              let date = parseDate(stamp) else { return nil }
        func int(_ key: String) -> Int { (usage[key] as? NSNumber)?.intValue ?? 0 }
        let model = message["model"] as? String ?? "unknown"
        guard model != "<synthetic>" else { return nil }
        let cwd = object["cwd"] as? String ?? ""
        let project = cwd.isEmpty ? "Unknown" : (cwd as NSString).lastPathComponent
        let entry = UsageEntry(date: date, model: model,
                               input: int("input_tokens"), output: int("output_tokens"),
                               cacheCreation: int("cache_creation_input_tokens"),
                               cacheRead: int("cache_read_input_tokens"),
                               project: project)
        var key: String?
        if let id = message["id"] as? String {
            key = id + ":" + (object["requestId"] as? String ?? "")
        }
        return (entry, key)
    }

    nonisolated static func parseDate(_ string: String) -> Date? {
        if let date = try? Date(string, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) {
            return date
        }
        return try? Date(string, strategy: Date.ISO8601FormatStyle())
    }

    nonisolated static func summarize(_ entries: [UsageEntry], now: Date, calendar: Calendar) -> UsageSummary {
        var summary = UsageSummary()
        let today = calendar.startOfDay(for: now)
        var byModel: [String: Int] = [:]
        var byProject: [String: Int] = [:]
        var byDay: [Date: Int] = [:]
        for entry in entries {
            let day = calendar.startOfDay(for: entry.date)
            byDay[day, default: 0] += entry.tokens
            guard day == today else { continue }
            summary.todayTokens += entry.tokens
            summary.todayCacheRead += entry.cacheRead
            summary.todayMessages += 1
            byModel[displayName(model: entry.model), default: 0] += entry.tokens
            byProject[entry.project, default: 0] += entry.tokens
        }
        summary.todayByModel = byModel.sorted { $0.value > $1.value }.map { NamedCount(name: $0.key, tokens: $0.value) }
        summary.todayByProject = byProject.sorted { $0.value > $1.value }.prefix(4)
            .map { NamedCount(name: $0.key, tokens: $0.value) }
        summary.lastSevenDays = (0..<7).reversed().compactMap { back in
            guard let day = calendar.date(byAdding: .day, value: -back, to: today) else { return nil }
            return DayUsage(day: day, tokens: byDay[day] ?? 0)
        }
        if let block = blocks(entries, calendar: calendar).last, block.end > now {
            summary.currentBlock = block
        }
        return summary
    }

    /// Groups entries into 5-hour windows.
    nonisolated static func blocks(_ entries: [UsageEntry], calendar: Calendar) -> [UsageBlock] {
        var blocks: [UsageBlock] = []
        for entry in entries.sorted(by: { $0.date < $1.date }) {
            if var last = blocks.last, entry.date < last.end {
                last.tokens += entry.tokens
                last.messages += 1
                blocks[blocks.count - 1] = last
            } else {
                let hour = calendar.dateInterval(of: .hour, for: entry.date)?.start ?? entry.date
                blocks.append(UsageBlock(start: hour, tokens: entry.tokens, messages: 1))
            }
        }
        return blocks
    }

    /// "claude-opus-5-5-20261101" → "Opus 5.5".
    nonisolated static func displayName(model: String) -> String {
        var parts = model.split(separator: "-").map(String.init)
        if parts.first == "claude" { parts.removeFirst() }
        if let last = parts.last, last.count == 8, last.allSatisfy(\.isNumber) { parts.removeLast() }
        guard let family = parts.first else { return model }
        let version = parts.dropFirst().joined(separator: ".")
        return version.isEmpty ? family.capitalized : "\(family.capitalized) \(version)"
    }
}

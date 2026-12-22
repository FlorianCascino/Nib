import Foundation

/// Where Project Office is installed, from
/// ~/Library/Application Support/Project Office/service.json. It says where it is, not
/// whether it runs.
nonisolated struct ProjectOfficeService: Equatable, Sendable {
    var version: String?
    var root: String?
    var node: String
    var cli: String
    var port: Int?
    var url: URL
    var log: String?

    static var defaultFile: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Application Support/Project Office/service.json")
    }

    enum ReadResult: Equatable, Sendable {
        case found(ProjectOfficeService)
        case missing
        case damaged
    }

    static func read(from file: URL = defaultFile) -> ReadResult {
        guard let data = try? Data(contentsOf: file) else { return .missing }
        guard let service = parse(data) else { return .damaged }
        return .found(service)
    }

    static func parse(_ data: Data) -> ProjectOfficeService? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        if let app = object["app"] as? String, app != "project-office" { return nil }
        guard let node = object["node"] as? String, !node.isEmpty,
              let cli = object["cli"] as? String, !cli.isEmpty else { return nil }
        let port = (object["port"] as? NSNumber)?.intValue
        let url = (object["url"] as? String).flatMap(URL.init(string:))
            ?? port.flatMap { URL(string: "http://127.0.0.1:\($0)") }
        guard let url else { return nil }
        return ProjectOfficeService(version: object["version"] as? String, root: object["root"] as? String,
                                    node: node, cli: cli, port: port, url: url, log: object["log"] as? String)
    }
}

/// The last line `project-office <command> --json` prints.
nonisolated struct ProjectOfficeCommandResult: Equatable, Sendable {
    var running: Bool
    var version: String?
    var pid: Int?
    var url: URL?
    var error: String?

    /// Exit 0 with {"running":…}; exit 1 with {"running":false,"error":"…"}.
    static func parse(output: String, exitCode: Int32) -> ProjectOfficeCommandResult {
        let lastLine = output.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .last { !$0.isEmpty }
        let object = lastLine.flatMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any] }
        guard let object else {
            let reason = lastLine.map { "Project Office answered: \($0)" } ?? "Project Office didn't answer (exit code \(exitCode))."
            return ProjectOfficeCommandResult(running: false, error: reason)
        }
        var result = ProjectOfficeCommandResult(
            running: object["running"] as? Bool ?? false,
            version: object["version"] as? String,
            pid: (object["pid"] as? NSNumber)?.intValue,
            url: (object["url"] as? String).flatMap(URL.init(string:)),
            error: object["error"] as? String)
        if exitCode != 0, result.error == nil {
            result.error = "Project Office stopped with exit code \(exitCode)."
        }
        return result
    }
}

/// An agent, skill or other item from the library.
nonisolated struct ProjectOfficeCapability: Identifiable, Equatable, Sendable {
    var id: String
    var type: String
    var name: String
    var description: String?
    var descriptionNl: String?
    var department: String?
    /// "#73ce95".
    var color: String?
    /// An SF Symbol name.
    var symbol: String?
    var textUrl: String?

    static func parse(_ object: [String: Any]) -> ProjectOfficeCapability? {
        guard let id = object["id"] as? String, !id.isEmpty else { return nil }
        return ProjectOfficeCapability(
            id: id,
            type: object["type"] as? String ?? (id.split(separator: "/").first.map(String.init) ?? ""),
            name: object["name"] as? String ?? id,
            description: object["description"] as? String,
            descriptionNl: object["descriptionNl"] as? String,
            department: object["department"] as? String,
            color: object["color"] as? String,
            symbol: object["symbol"] as? String,
            textUrl: object["textUrl"] as? String)
    }

    /// "#73ce95" → (0.45, 0.81, 0.58).
    var rgb: (red: Double, green: Double, blue: Double)? {
        guard var hex = color?.trimmingCharacters(in: .whitespaces) else { return nil }
        if hex.hasPrefix("#") { hex.removeFirst() }
        guard hex.count == 6, let value = Int(hex, radix: 16) else { return nil }
        return (Double((value >> 16) & 0xFF) / 255, Double((value >> 8) & 0xFF) / 255, Double(value & 0xFF) / 255)
    }
}

/// A workflow step waiting for Florian's decision.
nonisolated struct ProjectOfficeWaiting: Identifiable, Equatable, Sendable {
    var project: String
    var projectName: String
    var run: String
    var step: String
    var title: String
    var note: String?
    var since: Date?
    var sinceText: String
    var url: URL?

    var id: String { "\(project)|\(run)|\(step)|\(sinceText)" }

    static func parse(_ object: [String: Any]) -> ProjectOfficeWaiting? {
        guard let project = object["project"] as? String, let run = object["run"] as? String,
              let step = object["step"] as? String else { return nil }
        let since = object["since"] as? String ?? ""
        return ProjectOfficeWaiting(
            project: project, projectName: object["projectName"] as? String ?? project,
            run: run, step: step, title: object["title"] as? String ?? step,
            note: (object["note"] as? String).flatMap { $0.isEmpty ? nil : $0 },
            since: ProjectOfficeDates.parse(since), sinceText: since,
            url: (object["url"] as? String).flatMap(URL.init(string:)))
    }
}

nonisolated struct ProjectOfficeRun: Equatable, Sendable {
    var id: String
    var task: String?
    var updatedAt: Date?
    var done: Int
    var total: Int
    var current: [String]
    var failed: [String]

    static func parse(_ object: [String: Any]?) -> ProjectOfficeRun? {
        guard let object, let id = object["id"] as? String else { return nil }
        return ProjectOfficeRun(
            id: id, task: object["task"] as? String,
            updatedAt: (object["updatedAt"] as? String).flatMap(ProjectOfficeDates.parse),
            done: (object["done"] as? NSNumber)?.intValue ?? 0,
            total: (object["total"] as? NSNumber)?.intValue ?? 0,
            current: stringList(object["current"]), failed: stringList(object["failed"]))
    }

    /// Steps can come as names or as objects with an id or title.
    private static func stringList(_ value: Any?) -> [String] {
        guard let list = value as? [Any] else { return [] }
        return list.compactMap { item in
            if let text = item as? String { return text }
            if let object = item as? [String: Any] {
                return (object["title"] as? String) ?? (object["step"] as? String) ?? (object["id"] as? String) ?? "step"
            }
            return nil
        }
    }
}

nonisolated struct ProjectOfficeLastRun: Equatable, Sendable {
    var id: String
    /// "active", "finished" or "stopped".
    var status: String
    var task: String?

    static func parse(_ object: [String: Any]?) -> ProjectOfficeLastRun? {
        guard let object, let id = object["id"] as? String else { return nil }
        return ProjectOfficeLastRun(id: id, status: object["status"] as? String ?? "", task: object["task"] as? String)
    }
}

nonisolated struct ProjectOfficeProject: Identifiable, Equatable, Sendable {
    var id: String
    var name: String
    var url: URL?
    var mcpUrl: String?
    /// Nil until the project is installed in a folder.
    var runCommand: String?
    /// Nil when nothing is active.
    var run: ProjectOfficeRun?
    var lastRun: ProjectOfficeLastRun?

    var isActive: Bool { run != nil }

    static func parse(_ object: [String: Any]) -> ProjectOfficeProject? {
        guard let id = object["id"] as? String else { return nil }
        return ProjectOfficeProject(
            id: id, name: object["name"] as? String ?? id,
            url: (object["url"] as? String).flatMap(URL.init(string:)),
            mcpUrl: object["mcpUrl"] as? String,
            runCommand: (object["runCommand"] as? String).flatMap { $0.isEmpty ? nil : $0 },
            run: ProjectOfficeRun.parse(object["run"] as? [String: Any]),
            lastRun: ProjectOfficeLastRun.parse(object["lastRun"] as? [String: Any]))
    }
}

/// GET /api/v1/overview.
nonisolated struct ProjectOfficeOverview: Equatable, Sendable {
    var version: String?
    var url: URL?
    var mcpUrl: String?
    var waiting: [ProjectOfficeWaiting] = []
    var projects: [ProjectOfficeProject] = []
    var favorites: [ProjectOfficeCapability] = []

    static func parse(_ data: Data) -> ProjectOfficeOverview? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        return ProjectOfficeOverview(
            version: object["version"] as? String,
            url: (object["url"] as? String).flatMap(URL.init(string:)),
            mcpUrl: object["mcpUrl"] as? String,
            waiting: (object["waiting"] as? [[String: Any]] ?? []).compactMap(ProjectOfficeWaiting.parse),
            projects: (object["projects"] as? [[String: Any]] ?? []).compactMap(ProjectOfficeProject.parse),
            favorites: (object["favorites"] as? [[String: Any]] ?? []).compactMap(ProjectOfficeCapability.parse))
    }

    /// Active projects first, then by name.
    var sortedProjects: [ProjectOfficeProject] {
        projects.sorted { ($0.isActive ? 0 : 1, $0.name.lowercased()) < ($1.isActive ? 0 : 1, $1.name.lowercased()) }
    }
}

nonisolated enum ProjectOfficeDates {
    static func parse(_ text: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: text) { return date }
        return ISO8601DateFormatter().date(from: text)
    }
}

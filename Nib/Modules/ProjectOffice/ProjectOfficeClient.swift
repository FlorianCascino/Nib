import Foundation

nonisolated struct ProjectOfficeError: LocalizedError, Equatable {
    var message: String
    var errorDescription: String? { message }
}

/// Talks to Project Office: its command line (start, stop, status) and its local API.
nonisolated enum ProjectOfficeClient {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 5
        configuration.connectionProxyDictionary = [:]
        return URLSession(configuration: configuration)
    }()

    // MARK: Command line

    /// Runs `node <cli> <command> --json`. Arguments as an array (the paths have spaces),
    /// output to a file rather than a pipe: `start` leaves a server running that could
    /// keep a pipe open.
    @concurrent
    static func run(_ command: String, service: ProjectOfficeService) async -> ProjectOfficeCommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: service.node)
        process.arguments = [service.cli, command, "--json"]
        let log = FileManager.default.temporaryDirectory.appending(path: "nib-project-office-\(UUID().uuidString).log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        guard let handle = try? FileHandle(forWritingTo: log) else {
            return ProjectOfficeCommandResult(running: false, error: "Nib couldn't make a temporary file for Project Office's answer.")
        }
        defer {
            try? handle.close()
            try? FileManager.default.removeItem(at: log)
        }
        process.standardOutput = handle
        process.standardError = handle
        do {
            try process.run()
        } catch {
            return ProjectOfficeCommandResult(running: false, error: "Couldn't run Project Office with \(service.node): \(error.localizedDescription)")
        }
        process.waitUntilExit()
        let output = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
        return ProjectOfficeCommandResult.parse(output: output, exitCode: process.terminationStatus)
    }

    // MARK: API

    /// True only when the server says it is Project Office.
    static func isHealthy(_ base: URL) async -> Bool {
        guard let data = try? await get(base.appending(path: "api/v1/health")),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return false }
        return object["app"] as? String == "project-office"
    }

    static func overview(_ base: URL) async throws -> ProjectOfficeOverview {
        let data = try await get(base.appending(path: "api/v1/overview"))
        guard let overview = ProjectOfficeOverview.parse(data) else {
            throw ProjectOfficeError(message: "Project Office sent an overview Nib can't read.")
        }
        return overview
    }

    static func search(_ query: String, base: URL) async throws -> [ProjectOfficeCapability] {
        let url = base.appending(path: "api/v1/search").appending(queryItems: [
            URLQueryItem(name: "q", value: query), URLQueryItem(name: "limit", value: "20"),
        ])
        let data = try await get(url)
        let list = ((try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]])
            ?? (((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["results"] as? [[String: Any]])
            ?? []
        return list.compactMap(ProjectOfficeCapability.parse)
    }

    /// Returns the favourite ids after the change.
    static func setFavorite(_ id: String, on: Bool, base: URL) async throws -> [String] {
        let data = try await send("PUT", url(base, path: "api/v1/favorites/\(id)"), body: ["on": on])
        let object = try? JSONSerialization.jsonObject(with: data)
        if let ids = object as? [String] { return ids }
        if let ids = (object as? [String: Any])?["favorites"] as? [String] { return ids }
        return []
    }

    /// The text to paste into an AI chat. `textUrl` is a path on the server.
    static func text(_ textUrl: String, base: URL) async throws -> String {
        let target = textUrl.hasPrefix("http") ? URL(string: textUrl) : url(base, path: textUrl)
        guard let target else { throw ProjectOfficeError(message: "That item has no text address.") }
        let data = try await get(target)
        return String(decoding: data, as: UTF8.self)
    }

    static func decide(_ waiting: ProjectOfficeWaiting, approved: Bool, note: String, base: URL) async throws {
        let path = "api/v1/projects/\(waiting.project.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? waiting.project)/decision"
        _ = try await send("POST", url(base, path: path),
                           body: ["run": waiting.run, "step": waiting.step, "approved": approved, "note": note])
    }

    /// A path with its slashes kept ("favorites/agent/code-reviewer").
    static func url(_ base: URL, path: String) -> URL {
        let trimmed = path.hasPrefix("/") ? String(path.dropFirst()) : path
        let root = base.absoluteString.hasSuffix("/") ? base.absoluteString : base.absoluteString + "/"
        return URL(string: root + trimmed) ?? base.appending(path: trimmed)
    }

    private static func get(_ url: URL) async throws -> Data {
        try await send("GET", url, body: nil)
    }

    private static func send(_ method: String, _ url: URL, body: [String: Any]?) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = method
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status < 400 else {
            let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            throw ProjectOfficeError(message: object?["error"] as? String ?? "Project Office answered with error \(status).")
        }
        return data
    }
}

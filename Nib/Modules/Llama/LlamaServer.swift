import Foundation

/// One model the llama.cpp server knows about.
nonisolated struct LlamaModel: Identifiable, Equatable, Sendable {
    var id: String
    /// "loaded", "loading", "unloaded", or nil on a single-model server.
    var status: String?
    var failed = false
    /// From the server's model metadata, when it sends any.
    var contextLength: Int?
    var sizeBytes: Int64?
    var parameters: Int64?

    var isLoaded: Bool { status == "loaded" || status == nil }
    var isLoading: Bool { status == "loading" }

    /// "ggml-org/gemma-3-12b-it-GGUF:Q4_K_M" → "gemma-3-12b-it".
    var shortName: String {
        var name = id.split(separator: "/").last.map(String.init) ?? id
        if let colon = name.firstIndex(of: ":") { name = String(name[..<colon]) }
        for suffix in ["-GGUF", "-gguf", ".gguf"] where name.hasSuffix(suffix) {
            name = String(name.dropLast(suffix.count))
        }
        return name
    }
}

/// Talks to the llama.cpp server on this Mac (the Llama app or `llama service`), and
/// starts or stops the background service. Same API Murmur uses.
nonisolated enum LlamaServer {
    static let appBundleID = "app.llama.Llama"
    /// `llama service` and the Llama app listen on 9931; a plain llama-server on 8080.
    static let defaultURLs = ["http://127.0.0.1:9931", "http://127.0.0.1:8080"]

    static var binaryCandidates: [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [
            "\(home)/.llama-app/llama",
            "/opt/homebrew/bin/llama",
            "/usr/local/bin/llama",
            "/Applications/Llama.app/Contents/MacOS/llama",
            "/Applications/Llama.app/Contents/Resources/llama",
        ]
    }

    static func binary() -> String? {
        binaryCandidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// The address in ~/.config/llama.cpp/service.json, if the service wrote one.
    static func serviceURL() -> URL? {
        let file = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".config/llama.cpp/service.json")
        guard let data = try? Data(contentsOf: file),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let string = object["url"] as? String {
            return URL(string: string.replacingOccurrences(of: "0.0.0.0", with: "127.0.0.1"))
        }
        if let port = object["port"] as? Int { return URL(string: "http://127.0.0.1:\(port)") }
        return nil
    }

    static func candidateURLs() -> [URL] {
        var urls: [URL] = []
        if let service = serviceURL() { urls.append(service) }
        urls += defaultURLs.compactMap(URL.init(string:))
        return urls
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 3
        configuration.connectionProxyDictionary = [:]
        return URLSession(configuration: configuration)
    }()

    /// Finds a running server and its models. Nil when none answers.
    static func probe() async -> (url: URL, models: [LlamaModel])? {
        for url in candidateURLs() {
            if let models = try? await listModels(at: url) { return (url, models) }
        }
        return nil
    }

    /// A router (`llama service`, the Llama app) answers on /models with every model and
    /// whether it is loaded; a single-model server only on /v1/models.
    static func listModels(at base: URL) async throws -> [LlamaModel] {
        for path in ["models", "v1/models"] {
            let (data, response) = try await session.data(from: base.appending(path: path))
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { continue }
            return parseModels(data)
        }
        throw URLError(.badServerResponse)
    }

    static func parseModels(_ data: Data) -> [LlamaModel] {
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let list = (object?["data"] as? [[String: Any]]) ?? (object?["models"] as? [[String: Any]]) ?? []
        return list.compactMap { entry in
            guard let id = (entry["id"] as? String) ?? (entry["name"] as? String) ?? (entry["model"] as? String) else { return nil }
            var status: String?
            var failed = false
            if let detail = entry["status"] as? [String: Any] {
                status = detail["value"] as? String
                failed = detail["failed"] as? Bool ?? false
            } else {
                status = entry["status"] as? String
            }
            let meta = entry["meta"] as? [String: Any]
            func number(_ key: String) -> Int64? {
                (meta?[key] as? NSNumber)?.int64Value ?? (entry[key] as? NSNumber)?.int64Value
            }
            return LlamaModel(id: id, status: status, failed: failed,
                              contextLength: number("n_ctx_train").map { Int($0) },
                              sizeBytes: number("size"), parameters: number("n_params"))
        }
    }

    /// What another program needs to talk to a model: the OpenAI-compatible base address,
    /// the chat endpoint, and a request to try.
    static func apiBase(for server: URL) -> String {
        server.appending(path: "v1").absoluteString
    }

    static func chatEndpoint(for server: URL) -> String {
        server.appending(path: "v1/chat/completions").absoluteString
    }

    static func curlExample(model: String, server: URL) -> String {
        let body = #"{"model":"\#(model)","messages":[{"role":"user","content":"Hello"}]}"#
        return "curl \(chatEndpoint(for: server)) -H \"Content-Type: application/json\" -d '\(body)'"
    }

    static func load(_ model: String, at base: URL) async throws {
        try await post("models/load", ["model": model], at: base)
    }

    static func unload(_ model: String, at base: URL) async throws {
        try await post("models/unload", ["model": model], at: base)
    }

    private static func post(_ path: String, _ body: [String: String], at base: URL) async throws {
        var request = URLRequest(url: base.appending(path: path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.timeoutInterval = 30
        let (_, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status < 400 else { throw URLError(.badServerResponse) }
    }

    /// Runs `llama service start|stop` and returns its output.
    @concurrent
    static func service(_ command: String) async throws -> String {
        guard let binary = binary() else { throw URLError(.fileDoesNotExist) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = ["service", command]
        // Output to a file, not a pipe: a server started in the background may keep a
        // pipe open forever.
        let log = FileManager.default.temporaryDirectory.appending(path: "nib-llama-\(UUID().uuidString).log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let handle = try FileHandle(forWritingTo: log)
        defer {
            try? handle.close()
            try? FileManager.default.removeItem(at: log)
        }
        process.standardOutput = handle
        process.standardError = handle
        try process.run()
        process.waitUntilExit()
        return (try? String(contentsOf: log, encoding: .utf8)) ?? ""
    }
}

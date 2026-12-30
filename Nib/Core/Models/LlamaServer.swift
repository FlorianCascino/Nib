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
    /// The GGUF file, when the router says where it is.
    var path: String?
    /// The context size the model runs (or will run) with: `-c` in its arguments, or the
    /// router's `context_length`.
    var currentContext: Int?
    /// The router's memory measurement, to estimate memory per context size.
    var memory: LlamaMemoryProfile?
    /// What the loaded model takes now (weights, context, compute), when the router measured it.
    var effectiveMemory: Int64?

    /// Whether it takes pictures; nil when the server doesn't tell.
    var seesPictures: Bool?
    /// The same for sound.
    var hearsSound: Bool?

    var isSleeping: Bool { status == "sleeping" }
    /// Loaded, loading or sleeping: it has a process.
    var isRunning: Bool { isLoaded || isLoading || isSleeping }

    /// Memory now, or the estimate for its context size.
    var memoryInUse: Int64? {
        effectiveMemory ?? currentContext.flatMap { context in memory?.estimate(context: context) }
    }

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

    /// "ggml-org/gemma-3-12b-it-GGUF:Q4_K_M" → its page on Hugging Face. Nil for local files.
    var huggingFaceURL: URL? {
        let repo = id.split(separator: ":").first.map(String.init) ?? id
        let parts = repo.split(separator: "/")
        guard parts.count == 2, !repo.hasPrefix("/"), !repo.hasSuffix(".gguf") else { return nil }
        return URL(string: "https://huggingface.co/\(repo)")
    }

    /// Context sizes worth offering: 4k up to what the model was trained for.
    var contextChoices: [Int] {
        let all = [4096, 8192, 16_384, 32_768, 65_536, 131_072, 262_144]
        guard let trained = contextLength, trained > 0 else { return all }
        let fitting = all.filter { $0 <= trained }
        return fitting.isEmpty ? [trained] : fitting
    }

    /// Bytes on disk: the file itself when it can be read, else the size the server reports.
    var diskBytes: Int64? {
        if let path, let attributes = try? FileManager.default.attributesOfItem(atPath: path),
           let size = (attributes[.size] as? NSNumber)?.int64Value, size > 0 {
            return size
        }
        return sizeBytes
    }
}

/// What the router measured a model needs (weights, context and compute buffers summed
/// over every device) at its smallest and largest context. Memory grows linearly with the
/// context in between, so any size can be estimated.
nonisolated struct LlamaMemoryProfile: Equatable, Sendable {
    var minContext: Int
    var minBytes: Int64
    var maxContext: Int
    var maxBytes: Int64

    func estimate(context: Int) -> Int64 {
        guard maxContext > minContext else { return max(minBytes, maxBytes) }
        let perToken = Double(maxBytes - minBytes) / Double(maxContext - minContext)
        return minBytes + Int64(perToken * Double(context - minContext))
    }

    static func parse(_ object: [String: Any]?) -> LlamaMemoryProfile? {
        guard let object,
              let low = point(object["min"] as? [String: Any]),
              let high = point(object["max"] as? [String: Any]) else { return nil }
        return LlamaMemoryProfile(minContext: low.context, minBytes: low.bytes, maxContext: high.context, maxBytes: high.bytes)
    }

    /// The `effective` measurement of a loaded model, summed over devices.
    static func effectiveBytes(_ object: [String: Any]?) -> Int64? {
        point(object?["effective"] as? [String: Any])?.bytes
    }

    private static func point(_ object: [String: Any]?) -> (context: Int, bytes: Int64)? {
        guard let object, let context = (object["n_ctx"] as? NSNumber)?.intValue,
              let devices = object["devices"] as? [[String: Any]] else { return nil }
        let bytes = devices.reduce(Int64(0)) { sum, device in
            sum + ["model", "context", "compute"].reduce(Int64(0)) { $0 + ((device[$1] as? NSNumber)?.int64Value ?? 0) }
        }
        return bytes > 0 ? (context, bytes) : nil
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
            var arguments: [String] = []
            if let detail = entry["status"] as? [String: Any] {
                status = detail["value"] as? String
                failed = detail["failed"] as? Bool ?? false
                arguments = detail["args"] as? [String] ?? []
            } else {
                status = entry["status"] as? String
            }
            let meta = entry["meta"] as? [String: Any]
            func number(_ key: String) -> Int64? {
                (meta?[key] as? NSNumber)?.int64Value ?? (entry[key] as? NSNumber)?.int64Value
            }
            return LlamaModel(id: id, status: status, failed: failed,
                              contextLength: number("n_ctx_train").map { Int($0) },
                              sizeBytes: number("size"), parameters: number("n_params"),
                              path: entry["path"] as? String,
                              currentContext: contextArgument(arguments) ?? (entry["context_length"] as? NSNumber)?.intValue,
                              memory: LlamaMemoryProfile.parse(entry["memory"] as? [String: Any]),
                              effectiveMemory: LlamaMemoryProfile.effectiveBytes(entry["memory"] as? [String: Any]),
                              seesPictures: ((entry["architecture"] as? [String: Any])?["input_modalities"] as? [String])?.contains("image"),
                              hearsSound: ((entry["architecture"] as? [String: Any])?["input_modalities"] as? [String])?.contains("audio"))
        }
    }

    /// The value of `-c`, `-ctx` or `--ctx-size` in a model's arguments.
    static func contextArgument(_ arguments: [String]) -> Int? {
        for (index, argument) in arguments.enumerated() {
            if ["-c", "-ctx", "--ctx-size"].contains(argument), index + 1 < arguments.count {
                return Int(arguments[index + 1])
            }
            if argument.hasPrefix("--ctx-size=") { return Int(argument.dropFirst("--ctx-size=".count)) }
        }
        return nil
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

    /// Unloads and waits until the model's process has ended, so a reload right after fits.
    static func unloadAndWait(_ model: String, at base: URL) async throws {
        try await post("models/unload", ["model": model], at: base, query: [URLQueryItem(name: "wait", value: "1")])
    }

    /// Deletes a downloaded model from the llama.cpp cache (not models from a preset file).
    static func delete(_ model: String, at base: URL) async throws {
        var request = URLRequest(url: base.appending(path: "models").appending(queryItems: [URLQueryItem(name: "model", value: model)]))
        request.httpMethod = "DELETE"
        request.timeoutInterval = 60
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status < 400 else { throw LlamaServerError(message: errorMessage(data) ?? "HTTP \(status)") }
    }

    static func errorMessage(_ data: Data) -> String? {
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        return ((object?["error"] as? [String: Any])?["message"] as? String) ?? (object?["error"] as? String)
    }

    private static func post(_ path: String, _ body: [String: String], at base: URL, query: [URLQueryItem] = []) async throws {
        let url = base.appending(path: path)
        var request = URLRequest(url: query.isEmpty ? url : url.appending(queryItems: query))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.timeoutInterval = 60
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status < 400 else { throw LlamaServerError(message: errorMessage(data) ?? "HTTP \(status)") }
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

nonisolated struct LlamaServerError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

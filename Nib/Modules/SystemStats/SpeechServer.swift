import Darwin
import Foundation

/// A speech model running on this Mac outside llama.cpp: NeMo-Speech.cpp's `nemo-speech
/// serve`, which Murmur starts for its accurate pass (Nemotron 3.5 Transcribe) and stops
/// when it's done.
nonisolated struct SpeechModelRun: Equatable, Sendable {
    var pid: Int32
    /// "Nemotron 3.5 Transcribe 30B A4B Q4_K_M".
    var name: String
    var port: Int?
    /// False while the model is still loading.
    var isReady: Bool
    /// Memory the process uses (Activity Monitor's "Memory").
    var footprint: UInt64?
}

nonisolated enum SpeechServer {
    static let processNames: Set<String> = ["nemo-speech"]

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = [:]
        return URLSession(configuration: configuration)
    }()

    @concurrent
    static func running() async -> SpeechModelRun? {
        guard let pid = LlamaPresets.processIDs(named: processNames).first else { return nil }
        let arguments = LlamaPresets.commandLine(of: pid)?.arguments ?? []
        let port = value(after: "--port", in: arguments).flatMap(Int.init)
        let model = value(after: "--asr-model", in: arguments) ?? value(after: "--model", in: arguments)
        let ready = await isReady(port: port)
        return SpeechModelRun(pid: pid, name: model.map(displayName) ?? "Speech model",
                              port: port, isReady: ready, footprint: footprint(pid))
    }

    static func value(after flag: String, in arguments: [String]) -> String? {
        for (index, argument) in arguments.enumerated() {
            if argument == flag, index + 1 < arguments.count { return arguments[index + 1] }
            if argument.hasPrefix(flag + "=") { return String(argument.dropFirst(flag.count + 1)) }
        }
        return nil
    }

    /// ".../NVIDIA-Nemotron-3.5-Transcribe-30B-A4B-Q4_K_M.gguf" → "Nemotron 3.5 Transcribe 30B A4B Q4_K_M".
    static func displayName(_ path: String) -> String {
        var name = (path as NSString).lastPathComponent
        for suffix in [".gguf", ".GGUF"] where name.hasSuffix(suffix) { name = String(name.dropLast(suffix.count)) }
        if name.hasPrefix("NVIDIA-") { name = String(name.dropFirst("NVIDIA-".count)) }
        return name.replacingOccurrences(of: "-", with: " ")
    }

    /// `GET /ready` answers once the model is loaded. Without a known port, a running
    /// process counts as ready.
    private static func isReady(port: Int?) async -> Bool {
        guard let port, let url = URL(string: "http://127.0.0.1:\(port)/ready") else { return true }
        var request = URLRequest(url: url)
        request.timeoutInterval = 2
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return false }
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        return object?["ready"] as? Bool ?? true
    }

    private static func footprint(_ pid: Int32) -> UInt64? {
        var usage = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &usage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
            }
        }
        return status == 0 ? usage.ri_phys_footprint : nil
    }
}

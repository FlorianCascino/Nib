import Darwin
import Foundation

/// The context size per model lives in llama.cpp's preset file (`--models-preset`, an INI
/// file with one section per model). The router API has no way to pass it with a load, so
/// Nib writes `c = <size>` in the model's section and reloads the model.
nonisolated enum LlamaPresets {
    /// The preset file the running router was started with, read from its command line or
    /// environment. Nil when it runs without one.
    static func runningPresetFile() -> URL? {
        for pid in llamaProcessIDs() {
            guard let (arguments, environment) = commandLine(of: pid) else { continue }
            if let path = presetPath(arguments: arguments, environment: environment) {
                return URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
            }
        }
        return nil
    }

    static func presetPath(arguments: [String], environment: [String]) -> String? {
        for (index, argument) in arguments.enumerated() {
            if argument == "--models-preset", index + 1 < arguments.count { return absolute(arguments[index + 1]) }
            if argument.hasPrefix("--models-preset=") { return absolute(String(argument.dropFirst("--models-preset=".count))) }
        }
        for entry in environment where entry.hasPrefix("LLAMA_ARG_MODELS_PRESET=") {
            return absolute(String(entry.dropFirst("LLAMA_ARG_MODELS_PRESET=".count)))
        }
        return nil
    }

    /// Relative paths depend on the router's working folder, which Nib can't see.
    private static func absolute(_ path: String) -> String? {
        path.hasPrefix("/") || path.hasPrefix("~") ? path : nil
    }

    /// The INI text with `c = <context>` in the model's own section, adding the section
    /// when it's missing. Other keys, sections and comments stay as they were.
    static func settingContext(_ ini: String, model: String, context: Int) -> String {
        var lines = ini.components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        let header = "[\(model)]"
        let contextKeys: Set<String> = ["c", "ctx-size", "ctx", "LLAMA_ARG_CTX_SIZE"]
        guard let start = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == header }) else {
            if lines.isEmpty { lines = ["version = 1"] }
            if lines.last?.isEmpty == false { lines.append("") }
            lines += [header, "c = \(context)"]
            return lines.joined(separator: "\n") + "\n"
        }
        var end = lines.count
        for index in (start + 1)..<lines.count where lines[index].trimmingCharacters(in: .whitespaces).hasPrefix("[") {
            end = index
            break
        }
        var replaced = false
        var result = Array(lines[..<(start + 1)])
        for line in lines[(start + 1)..<end] {
            let key = line.split(separator: "=", maxSplits: 1).first?.trimmingCharacters(in: .whitespaces) ?? ""
            if contextKeys.contains(key), !line.trimmingCharacters(in: .whitespaces).hasPrefix(";") {
                if !replaced { result.append("c = \(context)") }
                replaced = true
            } else {
                result.append(line)
            }
        }
        if !replaced {
            // Right under the header, before any blank lines that end the section.
            result.insert("c = \(context)", at: start + 1)
        }
        result += lines[end...]
        return result.joined(separator: "\n") + "\n"
    }

    static func setContext(_ context: Int, for model: String, in file: URL) throws {
        let current = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        let updated = settingContext(current, model: model, context: context)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try updated.write(to: file, atomically: true, encoding: .utf8)
    }

    // MARK: Processes

    private static func llamaProcessIDs() -> [pid_t] {
        processIDs(named: ["llama", "llama-server"])
    }

    /// Processes of this Mac whose name is one of `names` (lowercase).
    static func processIDs(named names: Set<String>) -> [pid_t] {
        let capacity = Int(proc_listallpids(nil, 0)) + 64
        guard capacity > 64 else { return [] }
        var pids = [pid_t](repeating: 0, count: capacity)
        let filled = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        guard filled > 0 else { return [] }
        var name = [CChar](repeating: 0, count: 256)
        return pids.prefix(Int(filled)).filter { pid in
            guard pid > 0 else { return false }
            let length = proc_name(pid, &name, UInt32(name.count))
            guard length > 0 else { return false }
            let text = String(decoding: name.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self).lowercased()
            return names.contains(text)
        }
    }

    /// Arguments and environment of a process of this user, from KERN_PROCARGS2.
    static func commandLine(of pid: pid_t) -> (arguments: [String], environment: [String])? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return nil }
        return parseProcArgs(Array(buffer.prefix(size)))
    }

    /// Layout: argc (Int32), the executable path, padding NULs, argc arguments, then the
    /// environment, each NUL-terminated.
    static func parseProcArgs(_ bytes: [UInt8]) -> (arguments: [String], environment: [String])? {
        guard bytes.count > 4 else { return nil }
        let argc = Int(bytes[0]) | Int(bytes[1]) << 8 | Int(bytes[2]) << 16 | Int(bytes[3]) << 24
        var index = 4
        while index < bytes.count, bytes[index] != 0 { index += 1 }   // executable path
        while index < bytes.count, bytes[index] == 0 { index += 1 }   // padding
        var strings: [String] = []
        var start = index
        while index < bytes.count {
            if bytes[index] == 0 {
                if index > start { strings.append(String(decoding: bytes[start..<index], as: UTF8.self)) } else if strings.count >= argc { break }
                start = index + 1
            }
            index += 1
        }
        let arguments = Array(strings.prefix(argc))
        let environment = Array(strings.dropFirst(argc))
        return (arguments, environment)
    }
}

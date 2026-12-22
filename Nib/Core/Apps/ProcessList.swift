import Darwin
import Foundation

/// The current user's running processes, by name.
nonisolated enum ProcessList {
    struct Entry: Identifiable, Equatable, Sendable {
        var pid: Int32
        var name: String
        var id: Int32 { pid }
    }

    static func userProcesses() -> [Entry] {
        let capacity = Int(proc_listallpids(nil, 0)) + 64
        guard capacity > 64 else { return [] }
        var pids = [Int32](repeating: 0, count: capacity)
        let filled = pids.withUnsafeMutableBytes { buffer in
            proc_listallpids(buffer.baseAddress, Int32(buffer.count))
        }
        guard filled > 0 else { return [] }
        let uid = getuid()
        let me = ProcessInfo.processInfo.processIdentifier
        var nameBuffer = [CChar](repeating: 0, count: 256)
        var entries: [Entry] = []
        for pid in pids.prefix(Int(filled)) where pid > 1 && pid != me {
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_uid == uid else { continue }
            let length = proc_name(pid, &nameBuffer, UInt32(nameBuffer.count))
            guard length > 0 else { continue }
            let name = String(decoding: nameBuffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
            entries.append(Entry(pid: pid, name: name))
        }
        return entries
    }

    /// The app a process belongs to: the outermost app above it. For a command in a
    /// terminal that's the terminal, for a helper the app it's part of.
    static func hostApp(of pid: Int32) -> URL? {
        var current = pid
        var found: String?
        for _ in 0..<32 where current > 1 {
            if let app = path(of: current).flatMap(outermostApp(in:)) { found = app }
            guard let parent = parent(of: current), parent != current else { break }
            current = parent
        }
        return found.map { URL(fileURLWithPath: $0) }
    }

    /// "/Applications/Figma.app/Contents/…/Helper.app/…" → "/Applications/Figma.app".
    static func outermostApp(in path: String) -> String? {
        guard let range = path.range(of: ".app/") else { return nil }
        return String(path[..<path.index(before: range.upperBound)])
    }

    private static func path(of pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// The short form also works for processes of other users, such as Terminal's `login`.
    private static func parent(of pid: Int32) -> Int32? {
        var info = proc_bsdshortinfo()
        let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size else { return nil }
        return Int32(info.pbsi_ppid)
    }
}

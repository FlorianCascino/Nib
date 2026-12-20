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
}

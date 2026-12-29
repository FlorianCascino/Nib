import AppKit
import CoreServices
import PDFKit

/// Files on this Mac, found through the index that Spotlight keeps.
nonisolated enum FileFinder {
    struct Found: Identifiable, Equatable, Sendable {
        var url: URL
        var date: Date?
        var score: Double
        var id: URL { url }
        var name: String { url.lastPathComponent }
    }

    @concurrent
    static func find(_ request: FileRequest, limit: Int = 8) async -> [Found] {
        guard let query = MDQueryCreate(kCFAllocatorDefault, text(for: request) as CFString, nil, nil) else { return [] }
        MDQuerySetSearchScope(query, [kMDQueryScopeHome] as CFArray, 0)
        MDQuerySetMaxCount(query, 1500)
        guard MDQueryExecute(query, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { return [] }
        var found: [Found] = []
        for index in 0..<MDQueryGetResultCount(query) {
            guard let pointer = MDQueryGetResultAtIndex(query, index) else { continue }
            let item = Unmanaged<MDItem>.fromOpaque(pointer).takeUnretainedValue()
            guard let path = MDItemCopyAttribute(item, kMDItemPath) as? String, isYours(path) else { continue }
            let url = URL(fileURLWithPath: path)
            guard request.kind != .any || documents.contains(url.pathExtension.lowercased()) else { continue }
            let date = [kMDItemLastUsedDate, kMDItemFSContentChangeDate].compactMap { MDItemCopyAttribute(item, $0) as? Date }.max()
            found.append(Found(url: url, date: date, score: score(url, date, request)))
        }
        return Array(found.sorted { $0.score > $1.score }.prefix(limit))
    }

    /// The question in Spotlight's own language. The words are letters and digits only.
    static func text(for request: FileRequest) -> String {
        var parts = request.words.map { word in "(kMDItemFSName == \"*\(word)*\"cd || kMDItemTextContent == \"\(word)*\"cdw)" }
        let types: [String] = switch request.kind {
        case .any: []
        case .pdf: ["com.adobe.pdf"]
        case .word: ["org.openxmlformats.wordprocessingml.document", "com.microsoft.word.doc", "com.apple.iwork.pages.sffpages", "public.rtf"]
        case .sheet: ["org.openxmlformats.spreadsheetml.sheet", "com.microsoft.excel.xls", "com.apple.iwork.numbers.sffnumbers", "public.comma-separated-values-text"]
        case .slides: ["org.openxmlformats.presentationml.presentation", "com.microsoft.powerpoint.ppt", "com.apple.iwork.keynote.sffkey"]
        case .image: ["public.image"]
        case .folder: ["public.folder"]
        }
        if !types.isEmpty { parts.append("(" + types.map { "kMDItemContentTypeTree == \"\($0)\"" }.joined(separator: " || ") + ")") }
        if let from = request.from {
            let style = Date.ISO8601FormatStyle()
            func between(_ name: String) -> String { "(\(name) >= $time.iso(\(from.formatted(style)))" + (request.until.map { " && \(name) < $time.iso(\($0.formatted(style)))" } ?? "") + ")" }
            parts.append("(\(between("kMDItemFSContentChangeDate")) || \(between("kMDItemDateAdded")))")
        } else if request.words.isEmpty {
            parts.append("kMDItemFSContentChangeDate >= $time.today(-120)")
        }
        return parts.joined(separator: " && ")
    }

    private static let documents: Set<String> = ["pdf", "doc", "docx", "pages", "rtf", "txt", "md", "odt", "xls", "xlsx", "xlsm", "csv", "numbers", "ppt", "pptx", "key", "html", "eml", "msg", "png", "jpg", "jpeg", "heic", "zip", "fig", "sketch"]

    /// Not what apps keep for themselves. OneDrive and iCloud Drive are in the Library too.
    private static func isYours(_ path: String) -> Bool {
        if path.contains("/Library/") { return path.contains("/Library/CloudStorage/") || path.contains("/Library/Mobile Documents/") }
        return !path.contains("/node_modules/") && !path.contains("/.") && !path.contains(".app/") && !path.contains("/.Trash/")
    }

    private static func score(_ url: URL, _ date: Date?, _ request: FileRequest) -> Double {
        let name = SpokenText.normalize(url.lastPathComponent)
        let inName = Double(request.words.count { name.contains($0) })
        let days = date.map { max(0, Date.now.timeIntervalSince($0) / 86_400) } ?? 1000
        return (request.isNewest ? 0 : inName * 4) - min(days, 1000) / (request.isNewest ? 1 : 120)
    }
}

/// What a file says, without opening the app it belongs to.
nonisolated enum FileText {
    static let limit = 200_000

    @concurrent
    static func read(_ url: URL) async -> String? {
        let text: String?
        switch url.pathExtension.lowercased() {
        case "pdf": text = PDFDocument(url: url)?.string
        case "docx", "doc", "rtf", "rtfd", "odt": text = (try? NSAttributedString(url: url, options: [:], documentAttributes: nil))?.string
        case "pptx": text = unzipped(url, "ppt/slides/slide*.xml").map(OfficeText.slides)
        case "xlsx", "xlsm": text = unzipped(url, "xl/worksheets/sheet1.xml").map { OfficeText.sheet($0, shared: unzipped(url, "xl/sharedStrings.xml") ?? "") }
        case "html", "htm": text = (try? String(contentsOf: url, encoding: .utf8)).map(OfficeText.plain)
        default:
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 5_000_000 else { return nil }
            text = try? String(contentsOf: url, encoding: .utf8)
        }
        guard let clean = text?.trimmingCharacters(in: .whitespacesAndNewlines), !clean.isEmpty else { return nil }
        return String(clean.prefix(limit))
    }

    private static func unzipped(_ url: URL, _ part: String) -> String? {
        CommandLineTool.run("/usr/bin/unzip", ["-p", url.path, part]).map { String($0.prefix(8_000_000)) }
    }
}

/// The file you are looking at: the document of the window in front, or what is selected in
/// the Finder.
enum CurrentFile {
    static func find(in app: NSRunningApplication?) async -> URL? {
        guard let app else { return nil }
        if app.bundleIdentifier == "com.apple.finder" { return selectedInFinder() }
        guard let path = await ScreenReader.documentPath(of: app.processIdentifier) else { return nil }
        let url = path.hasPrefix("file:") ? URL(string: path) : path.hasPrefix("/") ? URL(fileURLWithPath: path) : nil
        return url.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
    }

    private static func selectedInFinder() -> URL? {
        let source = "tell application \"Finder\"\nset chosen to selection as alias list\nif (count of chosen) is 0 then return \"\"\nreturn POSIX path of item 1 of chosen\nend tell"
        guard let path = NSAppleScript(source: source)?.executeAndReturnError(nil).stringValue, !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path)
    }
}

/// A command-line tool of macOS, for the few things only those can do.
nonisolated enum CommandLineTool {
    /// What it wrote, or nil when it failed.
    static func run(_ tool: String, _ arguments: [String], seconds: Double = 20) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        // To a file and not a pipe, which fills up and then waits.
        let file = FileManager.default.temporaryDirectory.appending(path: "nib-\(UUID().uuidString).txt")
        guard FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]), let output = try? FileHandle(forWritingTo: file) else { return nil }
        defer {
            try? output.close()
            try? FileManager.default.removeItem(at: file)
        }
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let end = Date.now.addingTimeInterval(seconds)
        while process.isRunning, Date.now < end { Thread.sleep(forTimeInterval: 0.02) }
        guard !process.isRunning else { process.terminate(); return nil }
        guard process.terminationStatus == 0 else { return nil }
        return try? String(contentsOf: file, encoding: .utf8)
    }
}

/// Commands from the Shortcuts app.
nonisolated enum ShortcutRunner {
    @concurrent
    static func names() async -> [String] {
        (CommandLineTool.run("/usr/bin/shortcuts", ["list"]) ?? "").split(separator: "\n").map(String.init)
    }

    /// Nil when it failed; else what it gave back, if anything.
    @concurrent
    static func run(_ name: String) async -> String? {
        CommandLineTool.run("/usr/bin/shortcuts", ["run", name], seconds: 180)
    }
}

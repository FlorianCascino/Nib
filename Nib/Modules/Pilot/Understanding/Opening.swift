import Foundation

/// What "open …" means: an app, a website, or a folder or document. Never something that
/// runs by being opened.
nonisolated enum Opening: Equatable {
    case app(String)
    case site(URL)
    case file(URL)
    case refused(String)

    init(_ text: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        let lower = text.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            // A space in an address is a search the model forgot to encode.
            let tidy = text.replacingOccurrences(of: " ", with: "%20")
            self = URL(string: tidy).map { .site($0) } ?? .refused("that isn't a web address")
            return
        }
        if text.hasPrefix("/") || text.hasPrefix("~") {
            let path = text.hasPrefix("~") ? home.path + text.dropFirst() : text
            let url = URL(fileURLWithPath: String(path)).standardizedFileURL
            guard FileManager.default.fileExists(atPath: url.path) else { self = .refused("“\(text)” doesn't exist"); return }
            if url.pathExtension.lowercased() == "app" { self = .app(url.deletingPathExtension().lastPathComponent); return }
            var isFolder: ObjCBool = false
            _ = FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder)
            guard isFolder.boolValue || !Self.runs(url) else { self = .refused("opening “\(url.lastPathComponent)” would run it"); return }
            self = .file(url)
            return
        }
        if lower.contains("://") || lower.hasPrefix("javascript:") || lower.hasPrefix("file:") { self = .refused("Nib opens only websites, apps and documents"); return }
        // "nos.nl", "github.com/nib/pull/41"
        if !text.contains(" "), text.firstMatch(of: /^[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}(?:[\/?#:].*)?$/) != nil, !Self.isFileName(lower), let url = URL(string: "https://" + text) {
            self = .site(url)
            return
        }
        self = text.isEmpty ? .refused("there was no name to open") : .app(text)
    }

    private static let runnable: Set<String> = ["command", "sh", "zsh", "bash", "tool", "scpt", "applescript", "workflow", "pkg", "mpkg", "dmg", "jar", "py", "rb", "pl", "terminal", "fileloc", "webloc", "inetloc", "mobileconfig", "action", "prefpane"]

    private static func runs(_ url: URL) -> Bool {
        let ending = url.pathExtension.lowercased()
        return runnable.contains(ending) || (ending.isEmpty && FileManager.default.isExecutableFile(atPath: url.path))
    }

    private static func isFileName(_ text: String) -> Bool {
        ["pdf", "docx", "xlsx", "pptx", "txt", "md", "jpg", "png", "app", "key", "numbers", "pages", "zip", "csv"].contains(text.split(separator: ".").last.map(String.init) ?? "")
    }
}

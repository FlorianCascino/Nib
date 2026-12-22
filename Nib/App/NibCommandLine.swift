import Foundation

/// The message format between `Nib --notify` (run by Claude Code, Codex or a script) and
/// the running app. Sent as a distributed notification, so it never leaves the Mac.
nonisolated enum NibMessage {
    static let notificationName = Notification.Name("com.fcascino.nib.alert")

    enum Key {
        static let source = "source"
        static let event = "event"
        static let title = "title"
        static let detail = "detail"
        /// Bundle identifier of the app the message came from.
        static let app = "app"
    }
}

/// `Nib --notify …`: hands a message to the running Nib and exits.
///
///     Nib --notify "Export finished"                     # from any script
///     Nib --notify --source claude --event done --stdin  # Claude Code hook (JSON on stdin)
///     Nib --notify --source codex --codex-json '{…}'     # Codex notify (JSON as last argument)
nonisolated enum NibCommandLine {
    static func runIfRequested(_ arguments: [String]) -> Int32? {
        guard arguments.contains("--notify") else { return nil }
        if arguments.contains("--help") {
            print("usage: Nib --notify [\"text\"] [--source name] [--event done|attention] [--title t] [--message m] [--app bundle.id] [--stdin] [--codex-json JSON]")
            return 0
        }
        var stdinJSON: [String: Any]?
        if arguments.contains("--stdin") {
            let data = FileHandle.standardInput.readDataToEndOfFile()
            stdinJSON = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        }
        var info = message(from: arguments, stdinJSON: stdinJSON)
        // Whoever ran this command sits inside an app: Terminal, an editor, Codex.
        if info[NibMessage.Key.app] == nil, let host = ProcessList.hostApp(of: getppid()) {
            info[NibMessage.Key.app] = Bundle(url: host)?.bundleIdentifier
        }
        DistributedNotificationCenter.default().postNotificationName(
            NibMessage.notificationName, object: nil, userInfo: info, deliverImmediately: true)
        // Give distnoted a moment before the process goes away.
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        return 0
    }

    /// Builds the message from the arguments and any hook payload. Pure, for tests.
    static func message(from arguments: [String], stdinJSON: [String: Any]?) -> [String: String] {
        var options: [String: String] = [:]
        var positional: [String] = []
        var index = 1
        let valued: Set<String> = ["--source", "--event", "--title", "--message", "--codex-json", "--app"]
        while index < arguments.count {
            let argument = arguments[index]
            if valued.contains(argument), index + 1 < arguments.count {
                options[argument] = arguments[index + 1]
                index += 2
            } else {
                if !argument.hasPrefix("--") { positional.append(argument) }
                index += 1
            }
        }
        // Codex appends its JSON payload as the last argument.
        var codexJSON: [String: Any]?
        if let raw = options["--codex-json"] ?? (options["--source"] == "codex" ? positional.last : nil),
           let data = raw.data(using: .utf8) {
            codexJSON = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            if codexJSON != nil, positional.last == raw { positional.removeLast() }
        }

        let source = options["--source"] ?? "script"
        var event = options["--event"] ?? "done"
        var title = options["--title"]
        var detail = options["--message"] ?? (positional.isEmpty ? nil : positional.joined(separator: " "))

        switch source {
        case "claude":
            let project = project(fromCwd: stdinJSON?["cwd"] as? String)
            if let hookEvent = stdinJSON?["hook_event_name"] as? String, hookEvent == "Notification" {
                event = "attention"
            }
            if event == "attention" {
                title = title ?? "Claude Code needs you"
                let message = stdinJSON?["message"] as? String
                detail = detail ?? [message, project].compactMap { $0 }.joined(separator: " · ")
            } else {
                title = title ?? "Claude Code is done"
                detail = detail ?? project
            }
        case "codex":
            let type = codexJSON?["type"] as? String ?? ""
            if type.contains("approval") || type.contains("input") { event = "attention" }
            let project = project(fromCwd: codexJSON?["cwd"] as? String)
            title = title ?? (event == "attention" ? "Codex needs you" : "Codex is done")
            if detail == nil {
                let last = (codexJSON?["last-assistant-message"] as? String).map { String($0.prefix(80)) }
                detail = [project, last].compactMap { $0 }.joined(separator: " · ")
            }
        default:
            if title == nil {
                title = detail ?? (event == "attention" ? "Something needs you" : "Done")
                if options["--message"] == nil { detail = nil }
            }
        }

        var info = [NibMessage.Key.source: source, NibMessage.Key.event: event,
                    NibMessage.Key.title: title ?? "Done"]
        if let detail, !detail.isEmpty { info[NibMessage.Key.detail] = detail }
        if let app = options["--app"] { info[NibMessage.Key.app] = app }
        return info
    }

    static func project(fromCwd cwd: String?) -> String? {
        guard let cwd, !cwd.isEmpty else { return nil }
        return (cwd as NSString).lastPathComponent
    }
}

import AppKit
import Network

/// The line between Nib and its plugin in Figma: a socket on this Mac only. Nib listens on
/// 127.0.0.1 from the first time you ask something for Figma until Figma is closed, and
/// speaks only with a plugin that knows the token Nib wrote into it.
@MainActor
final class FigmaBridge {
    struct Problem: LocalizedError {
        var text: String
        var errorDescription: String? { text }
    }

    /// Everything of the plugin, for the person to import once.
    static let folder = URL.applicationSupportDirectory.appending(path: "Nib/Figma plugin", directoryHint: .isDirectory)
    private let folder: URL
    private let port: UInt16

    private var listener: NWListener?
    private var plugin: NWConnection?
    private var guests: [NWConnection] = []
    private var waiting: [Int: CheckedContinuation<Data, Error>] = [:]
    private var count = 0
    private var token = ""

    var isConnected: Bool { plugin != nil }

    init(folder: URL = FigmaBridge.folder, port: UInt16 = FigmaPlugin.port) {
        self.folder = folder
        self.port = port
    }

    // MARK: The files

    /// Writes the plugin, or brings it up to date. The token stays the same, so Figma needs
    /// the import only once.
    @discardableResult
    func install() throws -> URL {
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let secret = folder.appending(path: ".token")
        if let known = try? String(contentsOf: secret, encoding: .utf8), known.count >= 32 {
            token = known
        } else {
            token = (0..<4).map { _ in String(UInt64.random(in: .min ... .max), radix: 36) }.joined()
            while token.count < 32 { token += "0" }
            try token.write(to: secret, atomically: true, encoding: .utf8)
        }
        for (name, text) in [("manifest.json", FigmaPlugin.manifest), ("code.js", FigmaPlugin.code), ("ui.html", FigmaPlugin.ui(token: token))] {
            let file = folder.appending(path: name)
            if (try? String(contentsOf: file, encoding: .utf8)) != text { try text.write(to: file, atomically: true, encoding: .utf8) }
        }
        for name in [".token", "ui.html"] { try? manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: folder.appending(path: name).path) }
        return folder.appending(path: "manifest.json")
    }

    // MARK: Listening

    func listen() throws {
        guard listener == nil else { return }
        try install()
        let socket = NWProtocolWebSocket.Options()
        socket.autoReplyPing = true
        socket.maximumMessageSize = 8_000_000
        // A web page has an address of its own as origin; a plugin's window has none.
        socket.setClientRequestHandler(.main) { _, headers in
            let origin = headers.first { $0.name.lowercased() == "origin" }?.value.lowercased() ?? "null"
            let isFigma = origin == "null" || origin.hasSuffix("figma.com")
            return NWProtocolWebSocket.Response(status: isFigma ? .accept : .reject, subprotocol: nil)
        }
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.defaultProtocolStack.applicationProtocols.insert(socket, at: 0)
        guard let port = NWEndpoint.Port(rawValue: port) else { return }
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: port)
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in
            MainActor.assumeIsolated { self?.welcome(connection) }
        }
        listener.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                if case .failed = state { self?.close() }
            }
        }
        listener.start(queue: .main)
        self.listener = listener
    }

    func close() {
        listener?.cancel()
        listener = nil
        plugin?.cancel()
        plugin = nil
        guests.forEach { $0.cancel() }
        guests = []
        fail("Figma was closed")
    }

    private func fail(_ reason: String) {
        let left = waiting
        waiting = [:]
        for one in left.values { one.resume(throwing: Problem(text: reason)) }
    }

    /// Not trusted before it has said the token.
    private func welcome(_ connection: NWConnection) {
        guests.append(connection)
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            MainActor.assumeIsolated {
                guard let self, let connection else { return }
                switch state {
                case .failed, .cancelled: self.left(connection)
                default: break
                }
            }
        }
        connection.start(queue: .main)
        receive(connection)
        Task { [weak self, weak connection] in
            try? await Task.sleep(for: .seconds(5))
            guard let self, let connection, self.plugin !== connection else { return }
            connection.cancel()
        }
    }

    private func left(_ connection: NWConnection) {
        guests.removeAll { $0 === connection }
        guard plugin === connection else { return }
        plugin = nil
        fail("The Nib plugin in Figma was closed")
    }

    private func receive(_ connection: NWConnection) {
        connection.receiveMessage { [weak self, weak connection] data, _, _, error in
            MainActor.assumeIsolated {
                guard let self, let connection else { return }
                if let data, !data.isEmpty { self.got(data, from: connection) }
                if error == nil, connection.state == .ready { self.receive(connection) } else { connection.cancel(); self.left(connection) }
            }
        }
    }

    private func got(_ data: Data, from connection: NWConnection) {
        guard let message = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        if plugin !== connection {
            guard let hello = message["hello"] as? String, !token.isEmpty, hello == token else { return connection.cancel() }
            // One file at a time: the newest one counts.
            let old = plugin
            plugin = connection
            old?.cancel()
            return
        }
        guard let id = message["id"] as? Int, let one = waiting.removeValue(forKey: id) else { return }
        if let error = message["error"] as? String { one.resume(throwing: Problem(text: error)) } else { one.resume(returning: data) }
    }

    // MARK: Asking

    private func ask(_ kind: String, _ more: [String: Any] = [:], seconds: Double = 25) async throws -> [String: Any] {
        guard let plugin else { throw Problem(text: "The Nib plugin isn’t open in Figma") }
        count += 1
        let id = count
        var message = more
        message["id"] = id
        message["kind"] = kind
        let data = try JSONSerialization.data(withJSONObject: message)
        let context = NWConnection.ContentContext(identifier: "nib", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)])
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            self?.waiting.removeValue(forKey: id)?.resume(throwing: Problem(text: "Figma didn’t answer in time"))
        }
        let answer = try await withCheckedThrowingContinuation { answer in
            waiting[id] = answer
            plugin.send(content: data, contentContext: context, isComplete: true, completion: .contentProcessed { [weak self] error in
                guard let error else { return }
                MainActor.assumeIsolated { self?.waiting.removeValue(forKey: id)?.resume(throwing: error) }
            })
        }
        return (try JSONSerialization.jsonObject(with: answer)) as? [String: Any] ?? [:]
    }

    /// A new piece of work: it gets a place of its own on the board.
    func begin() async throws { _ = try await ask("begin") }

    /// Everything since the last time becomes one step for ⌘Z.
    func end() async { _ = try? await ask("end", seconds: 5) }

    func read() async throws -> WorkPage {
        let answer = try await ask("read")
        guard let page = answer["page"] as? [String: Any] else { throw Problem(text: "Figma gave no answer Nib understands") }
        let selected = page["selected"] as? Int ?? 0
        let isBoard = page["editor"] as? String == "figjam"
        let items = (page["items"] as? [[String: Any]] ?? []).map { item in
            WorkPage.Item(id: String(item["number"] as? Int ?? 0), kind: [item["kind"], item["colour"]].compactMap { $0 as? String }.filter { !$0.isEmpty }.joined(separator: " "), text: item["text"] as? String ?? "", group: item["group"] as? String ?? "")
        }
        return WorkPage(app: .figma, name: page["file"] as? String ?? "", facts: [isBoard ? "A FigJam board." : "A Figma design file, not a FigJam board: no arrows or tables here.", selected > 0 ? "Only what the person has selected is shown." : "Nothing is selected; this is the whole page."], items: items)
    }

    func perform(_ orders: [WorkOrder]) async -> [WorkReply] {
        do {
            let answer = try await ask("orders", ["orders": orders.map { ["verb": $0.verb.rawValue, "place": $0.place, "texts": $0.texts] as [String: Any] }], seconds: 45)
            return (answer["results"] as? [[String: Any]] ?? []).map { WorkReply(isGood: $0["ok"] as? Bool ?? false, text: $0["text"] as? String ?? "") }
        } catch { return [.bad(error.localizedDescription)] }
    }

    // MARK: Starting the plugin

    /// Makes sure the plugin runs in the file in front: it may be open already, else Nib
    /// chooses it from Figma's own menu.
    func connect(_ app: NSRunningApplication) async throws {
        try listen()
        if isConnected { return }
        // One that was open looks for Nib again every few seconds.
        for _ in 0..<8 where !isConnected { try? await Task.sleep(for: .milliseconds(100)) }
        if isConnected { return }
        guard await press(app) else {
            throw Problem(text: "Figma doesn’t know Nib’s plugin yet, or no file is open. Settings → Pilot → Figma shows how to add it; that is needed once.")
        }
        for _ in 0..<100 where !isConnected { try? await Task.sleep(for: .milliseconds(100)) }
        guard isConnected else { throw Problem(text: "Nib’s plugin didn’t start. Open it in Figma with Plugins → Development → Nib, and try again.") }
    }

    /// Plugins → Development → Nib in the menu bar, wherever Figma keeps it.
    private func press(_ app: NSRunningApplication) async -> Bool {
        let pid = app.processIdentifier
        func isOurs(_ path: [String]) -> Bool { path.count > 1 && path.last == "Nib" }
        var path = await MenuPathExecutor.readPaths(pid: pid, menu: "Plugins").first(where: isOurs)
        if path == nil { path = await MenuPathExecutor.readPaths(pid: pid).first(where: isOurs) }
        guard let path else { return false }
        return (try? await MenuPathExecutor.pressLater(path: path, pid: pid)) != nil
    }
}

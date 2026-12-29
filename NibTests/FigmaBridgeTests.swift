import Foundation
import Testing
@testable import Nib

/// The line to Figma, with a pretend plugin on the other end.
@MainActor
@Suite("Figma bridge", .serialized)
struct FigmaBridgeTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "nib-figma-\(UUID().uuidString)", directoryHint: .isDirectory)

    private func plugin(_ port: UInt16, origin: String? = nil) -> URLSessionWebSocketTask {
        var request = URLRequest(url: URL(string: "ws://127.0.0.1:\(port)")!)
        if let origin { request.setValue(origin, forHTTPHeaderField: "Origin") }
        let task = URLSession.shared.webSocketTask(with: request)
        task.resume()
        return task
    }

    private func waitUntil(_ isTrue: () -> Bool) async {
        for _ in 0..<60 where !isTrue() { try? await Task.sleep(for: .milliseconds(50)) }
    }

    @Test func asksAndHears() async throws {
        let bridge = FigmaBridge(folder: folder, port: 47831)
        defer { bridge.close(); try? FileManager.default.removeItem(at: folder) }
        try bridge.listen()
        let token = try String(contentsOf: folder.appending(path: ".token"), encoding: .utf8)
        #expect(try String(contentsOf: folder.appending(path: "ui.html"), encoding: .utf8).contains(token))
        let line = plugin(47831)
        try await line.send(.string("{\"hello\":\"\(token)\"}"))
        await waitUntil { bridge.isConnected }
        #expect(bridge.isConnected)

        let answering = Task {
            while case .string(let text) = try await line.receive() {
                let message = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] ?? [:]
                let id = message["id"] as? Int ?? 0
                switch message["kind"] as? String {
                case "read": try await line.send(.string("{\"id\":\(id),\"page\":{\"editor\":\"figjam\",\"file\":\"Test\",\"selected\":0,\"items\":[{\"number\":1,\"kind\":\"sticky\",\"text\":\"Prijs\",\"colour\":\"yellow\",\"group\":\"\"}]}}"))
                case "orders": try await line.send(.string("{\"id\":\(id),\"results\":[{\"ok\":true,\"text\":\"1 sticky\"}]}"))
                default: try await line.send(.string("{\"id\":\(id)}"))
                }
            }
        }
        defer { answering.cancel() }
        try await bridge.begin()
        let page = try await bridge.read()
        #expect(page.items == [.init(id: "1", kind: "sticky yellow", text: "Prijs")])
        #expect(await bridge.perform([WorkOrder(.sticky, "yellow", ["Tijd"])]) == [.good("1 sticky")])
        line.cancel(with: .goingAway, reason: nil)
        await waitUntil { !bridge.isConnected }
        #expect(!bridge.isConnected)
    }

    @Test func keepsStrangersOut() async throws {
        let bridge = FigmaBridge(folder: folder, port: 47832)
        defer { bridge.close(); try? FileManager.default.removeItem(at: folder) }
        try bridge.listen()
        let guess = plugin(47832)
        try? await guess.send(.string("{\"hello\":\"wrong\"}"))
        let page = plugin(47832, origin: "https://example.org")
        try? await page.send(.string("{\"hello\":\"wrong\"}"))
        try? await Task.sleep(for: .milliseconds(600))
        #expect(!bridge.isConnected)
        // Nib hangs up on both.
        await #expect(throws: (any Error).self) { _ = try await guess.receive() }
        await #expect(throws: (any Error).self) { _ = try await page.receive() }
    }
}

import AppKit
import CryptoKit

/// Runs the scripts for Word, PowerPoint and Excel, outside Nib's own process so an app
/// that hangs never makes Nib hang.
nonisolated enum OfficeScript {
    struct Problem: LocalizedError, Equatable {
        var text: String
        var errorDescription: String? { text }
    }

    /// Asks macOS whether Nib may speak with this app. The first time macOS asks the person.
    @concurrent
    static func isAllowed(_ app: WorkApp) async -> Bool {
        let target = NSAppleEventDescriptor(bundleIdentifier: app.bundleID)
        guard let address = target.aeDesc else { return true }
        // -600: it isn't running yet, so the script itself will ask.
        return withExtendedLifetime(target) { AEDeterminePermissionToAutomateTarget(address, typeWildCard, typeWildCard, true) != OSStatus(errAEEventNotPermitted) }
    }

    /// Reads the script in, once for each version of Nib and of the app. Takes a second.
    @concurrent
    static func prepare(_ app: WorkApp) async throws -> URL {
        guard let source = OfficeScripts.source(app) else { throw Problem(text: "Nib has no script for \(app.name)") }
        guard let place = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) else { throw Problem(text: "\(app.name) isn’t on this Mac") }
        let version = Bundle(url: place)?.infoDictionary?["CFBundleVersion"] as? String ?? ""
        let mark = SHA256.hash(data: Data((source + version).utf8)).prefix(8).map { String($0, radix: 16) }.joined()
        let folder = URL.cachesDirectory.appending(path: "com.fcascino.nib/scripts", directoryHint: .isDirectory)
        let compiled = folder.appending(path: "\(app.rawValue)-\(mark).scpt")
        if FileManager.default.fileExists(atPath: compiled.path) { return compiled }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let text = folder.appending(path: "\(app.rawValue)-\(mark).applescript")
        try source.write(to: text, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: text) }
        let result = launch("/usr/bin/osacompile", ["-o", compiled.path, text.path], seconds: 40)
        guard result.isGood else {
            try? FileManager.default.removeItem(at: compiled)
            throw Problem(text: "Nib’s script for \(app.name) doesn’t work with this version: \(result.text.prefix(200))")
        }
        // The ones of earlier versions.
        for old in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where old.lastPathComponent.hasPrefix(app.rawValue + "-") && old != compiled && old != text {
            try? FileManager.default.removeItem(at: old)
        }
        return compiled
    }

    @concurrent
    static func run(_ app: WorkApp, _ arguments: [String], seconds: Double = 40) async throws -> String {
        let script = try await prepare(app)
        let result = launch("/usr/bin/osascript", [script.path] + arguments, seconds: seconds)
        guard result.isGood else { throw Problem(text: explained(result.text, app)) }
        return result.text.hasSuffix("\n") ? String(result.text.dropLast()) : result.text
    }

    /// The cells of the sheet in front, for `restore`. Nil when it is too large.
    static func snapshot() async -> String? {
        guard let text = try? await run(.excel, ["snapshot"]), !text.isEmpty else { return nil }
        return text
    }

    /// Too long for an argument, so through a file that only you can read and that is gone right after.
    static func restore(_ snapshot: String) async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "nib-\(UUID().uuidString).txt")
        guard FileManager.default.createFile(atPath: file.path, contents: Data(snapshot.utf8), attributes: [.posixPermissions: 0o600]) else { return }
        defer { try? FileManager.default.removeItem(at: file) }
        _ = try await run(.excel, ["restore", file.path], seconds: 60)
    }

    /// "…: execution error: There is no slide 9; there are 4 (-2700)" → the part a person wants.
    static func explained(_ error: String, _ app: WorkApp) -> String {
        if error.isEmpty { return "\(app.name) didn’t answer. Is a question open there, or a cell still being edited?" }
        let number = error.matches(of: /\((-?\d+)\)/).last.flatMap { Int($0.1) }
        switch number {
        case -1743: return "Nib may not work in \(app.name) yet. Turn it on in System Settings → Privacy & Security → Automation → Nib."
        case -1712: return "\(app.name) didn’t answer in time. Is a question open there?"
        case -600, -609: return "\(app.name) isn’t open"
        default: break
        }
        var text = error.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = text.range(of: "execution error: ") { text = String(text[range.upperBound...]) }
        text = text.replacing(/\s*\(-?\d+\)$/, with: "").replacing(/^Microsoft \w+ got an error:\s*/, with: "")
        return text
    }

    private static func launch(_ tool: String, _ arguments: [String], seconds: Double) -> (isGood: Bool, text: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        // To files and not to a pipe, which fills up and then waits.
        let folder = FileManager.default.temporaryDirectory
        let files = [folder.appending(path: "nib-\(UUID().uuidString).txt"), folder.appending(path: "nib-\(UUID().uuidString).txt")]
        defer { files.forEach { try? FileManager.default.removeItem(at: $0) } }
        for file in files { FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) }
        guard let output = try? FileHandle(forWritingTo: files[0]), let errors = try? FileHandle(forWritingTo: files[1]) else { return (false, "No room for a temporary file") }
        defer {
            try? output.close()
            try? errors.close()
        }
        process.standardOutput = output
        process.standardError = errors
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return (false, error.localizedDescription) }
        let end = Date.now.addingTimeInterval(seconds)
        while process.isRunning, Date.now < end { Thread.sleep(forTimeInterval: 0.01) }
        guard !process.isRunning else {
            process.terminate()
            return (false, "")
        }
        let isGood = process.terminationStatus == 0
        return (isGood, (try? String(contentsOf: files[isGood ? 0 : 1], encoding: .utf8)) ?? "")
    }
}

/// The document in front in Word, PowerPoint or Excel.
@MainActor
final class OfficeHands: WorkHands {
    let app: WorkApp
    private let ask: (String) async -> Bool
    /// For taking it back.
    private var steps = 0
    private var sheets: [String] = []
    private var isSheetKnown = false

    init(_ app: WorkApp, ask: @escaping (String) async -> Bool) {
        self.app = app
        self.ask = ask
    }

    /// Whether Nib may work there, with the reason when it may not.
    func begin(isNew: Bool) async throws {
        guard await OfficeScript.isAllowed(app) else { throw OfficeScript.Problem(text: OfficeScript.explained("(-1743)", app)) }
        if isNew { _ = try await OfficeScript.run(app, ["new"]) }
    }

    func read() async throws -> WorkPage { WorkPage(app: app, record: try await OfficeScript.run(app, ["read"], seconds: 60)) }

    func perform(_ order: WorkOrder) async -> WorkReply {
        if app == .excel, order.changes, !isSheetKnown {
            isSheetKnown = true
            if let sheet = await OfficeScript.snapshot() { sheets.append(sheet) }
        }
        do {
            let text = try await OfficeScript.run(app, Self.arguments(order, in: app), seconds: 60)
            if order.changes { steps += Self.steps(order, in: app) }
            // Another sheet is in front now.
            if order.verb == .sheet { isSheetKnown = false }
            return .good(app == .excel ? ExcelNumber.plain(text) : text)
        } catch { return .bad(error.localizedDescription) }
    }

    func confirm(_ question: String) async -> Bool { await ask(question) }

    var trace: WorkPlaces.Trace? { steps > 0 ? WorkPlaces.Trace(app: app, steps: steps, sheets: sheets) : nil }

    /// How many steps ⌘Z needs for one order: a slide with a title and points is three.
    static func steps(_ order: WorkOrder, in app: WorkApp) -> Int { 1 }

    static func arguments(_ order: WorkOrder, in app: WorkApp) -> [String] {
        var texts = order.texts
        if app == .excel {
            switch order.verb {
            case .cell, .fill, .calc: texts = texts.map(ExcelFormula.value)
            case .rows: texts = texts.map { row in row.split(separator: "|", omittingEmptySubsequences: false).map { ExcelFormula.value($0.trimmingCharacters(in: .whitespaces)) }.joined(separator: " | ") }
            default: break
            }
            if order.verb == .calc, let first = texts.first, !first.hasPrefix("=") { texts[0] = "=" + first }
        }
        return [order.verb.rawValue, order.place] + texts
    }
}

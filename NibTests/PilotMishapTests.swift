import Foundation
import Testing
@testable import Nib

/// What goes wrong on a real Mac while a task runs: things pop up, apps go away, models
/// ramble or die, screens are huge or empty. A task has to end well, or at least end.
@MainActor
@Suite(.serialized)
struct PilotMishapTests {
    private func run(_ sentence: String, on mac: SimMac, _ mind: any AgentMind) async -> (AgentResult, AgentLoop) {
        let request = TaskRequest(sentence: sentence)
        let loop = AgentLoop(request: request, mind: mind, hands: mac, gate: SafetyGate(request: request))
        return (await loop.run(), loop)
    }

    /// Four buttons and a display, and a question that may lie on top.
    private func calculator() -> SimMac {
        let mac = SimMac()
        func key(_ name: String) -> SimMac.Widget { .button(name) { $0.state["display", default: ""] += name } }
        mac.apps = ["Calculator": SimMac.App(name: "Calculator", bundleID: "com.apple.calculator", widgets: { mac in
            (mac.state["popup"] == nil ? [] : [.dialog("Update available", [.button("Later") { $0.state["popup"] = nil }, .button("Install") { $0.state["installed"] = "yes" }])])
                + [.text(mac.state["display"] ?? "0"), key("7"), key("×"), key("6"), key("=")]
        })]
        mac.front = "Calculator"
        return mac
    }

    @Test func aPlanGoesOnWhileTheSameButtonsAreThere() async {
        let mac = calculator()
        let mind = ScriptedMind("click 1\nclick 2\nclick 3\nclick 4\ndone \"42\"", "done \"42\"")
        let (result, _) = await run("Reken 7 keer 6 uit", on: mac, mind)
        #expect(result == .done("42"))
        #expect(mac.state["display"] == "7×6=")
        #expect(mind.prompts.count == 2) // the plan, and one check at the end
    }

    @Test func aPlanStopsWhenAQuestionLandsOnTop() async {
        let mac = calculator()
        mac.beforeStep = { mac, step in if step == .click(.element(2), .single), mac.looks == 1 { mac.state["popup"] = "yes" } }
        let (_, _) = await run("Reken 7 keer 6 uit", on: mac, ScriptedMind("click 1\nclick 2\nclick 3\nclick 4", "click 1\ndone \"ok\"", "done \"ok\""))
        #expect(mac.state["installed"] == nil)
        #expect(mac.state["display"]?.contains("6") != true) // the old numbers weren't used any more
        #expect(mac.state["popup"] == nil)
    }

    @Test func anotherAppComesToTheFront() async {
        let mac = SimMac.office()
        mac.front = "Notes"
        mac.beforeStep = { mac, _ in if mac.looks == 1 { mac.front = "Slack" } }
        let mind = ScriptedMind("click 1", "open \"Notes\"", "done \"ok\"", "done \"ok\"")
        let (result, _) = await run("Maak een notitie", on: mac, mind)
        #expect(result.isGood)
        #expect(mind.prompts[1].contains("gone or changed"))
        #expect(mac.front == "Notes")
    }

    @Test func anEmptyScreenIsNoProblem() async {
        let mac = SimMac()
        mac.apps = ["Leeg": SimMac.App(name: "Leeg", bundleID: "leeg", widgets: { _ in [] })]
        mac.front = "Leeg"
        let (result, _) = await run("Doe iets", on: mac, ScriptedMind("click 1", "fail \"Er staat niets op dit scherm\""))
        #expect(result == .failed("Er staat niets op dit scherm"))
    }

    @Test func aDeadModelEndsTheTask() async {
        final class DeadMind: AgentMind {
            struct Gone: LocalizedError { var errorDescription: String? { "The model stopped" } }
            let screenLimit = 9000, seesPictures = false, isCompact = false, isReplay = false
            var chatLimit: Int { 0 }
            func plan(_ chat: [ChatMessage], picture: Data?, maxLines: Int) -> AsyncThrowingStream<PlanPiece, Error> {
                AsyncThrowingStream { $0.yield(.text("cli")); $0.finish(throwing: Gone()) }
            }
        }
        let (result, _) = await run("Doe iets", on: .office(), DeadMind())
        #expect(result == .failed("The model stopped"))
    }

    @Test func stoppingDoesNotWaitForASlowModel() async {
        final class SlowMind: AgentMind {
            let screenLimit = 9000, seesPictures = false, isCompact = false, isReplay = false
            var chatLimit: Int { 0 }
            func plan(_ chat: [ChatMessage], picture: Data?, maxLines: Int) -> AsyncThrowingStream<PlanPiece, Error> {
                AsyncThrowingStream { output in
                    let task = Task { try? await Task.sleep(for: .seconds(20)); output.finish() }
                    output.onTermination = { _ in task.cancel() }
                }
            }
        }
        let request = TaskRequest(sentence: "Doe iets")
        let loop = AgentLoop(request: request, mind: SlowMind(), hands: SimMac.office(), gate: SafetyGate(request: request))
        let start = ContinuousClock.now
        Task { try? await Task.sleep(for: .milliseconds(100)); loop.stop() }
        #expect(await loop.run() == .stopped)
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test func stoppingEndsAWait() async {
        let request = TaskRequest(sentence: "Doe iets")
        let loop = AgentLoop(request: request, mind: ScriptedMind("wait 9"), hands: SimMac.office(), gate: SafetyGate(request: request))
        let start = ContinuousClock.now
        Task { try? await Task.sleep(for: .milliseconds(100)); loop.stop() }
        #expect(await loop.run() == .stopped)
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test func aRamblingModelIsCutOff() async {
        let mac = calculator()
        let (_, loop) = await run("Reken iets uit", on: mac, ScriptedMind(Array(repeating: "click 1", count: 500).joined(separator: "\n"), "done \"ok\"", "done \"ok\""))
        #expect((mac.state["display"] ?? "").count <= 6)
        #expect(loop.looks < 5)
    }

    @Test func aRemarkReachesTheModel() async {
        let mac = SimMac.office()
        let mind = ScriptedMind("open \"Notes\"", "done \"ok\"", "done \"ok\"")
        let request = TaskRequest(sentence: "Maak een notitie")
        let loop = AgentLoop(request: request, mind: mind, hands: mac, gate: SafetyGate(request: request))
        mac.beforeStep = { _, _ in loop.add("zet er ook de datum bij") }
        _ = await loop.run()
        #expect(mind.prompts.last?.contains("zet er ook de datum bij") == true)
    }

    // MARK: Screens

    private func screen(_ labels: [String], kind: ElementKind = .button) -> ScreenSnapshot {
        var result = ScreenSnapshot()
        result.appName = "Test"
        result.elements = labels.enumerated().map { ScreenElement(id: $0.offset, parent: nil, kind: kind, label: $0.element, frame: CGRect(x: 0, y: $0.offset * 20, width: 100, height: 18)) }
        for index in result.elements.indices { result.elements[index].end = index + 1 }
        return result
    }

    // The limits are wide: build machines are slow. They catch work that grows out of hand.
    @Test func aHugePageStaysSmallAndQuick() {
        let page = screen((0..<6000).map { "Knop nummer \($0) met een wat langere naam erbij" })
        let start = ContinuousClock.now
        let table = ScreenTable(page, limit: 9000)
        #expect(ContinuousClock.now - start < .seconds(8))
        #expect(table.text.count <= 9000)
        #expect(table.leftOut > 5000)
        #expect(table.numbered.count > 50)
    }

    @Test func findingOneNameOnAHugePageIsQuick() {
        let page = screen((0..<2000).map { "Bericht \($0) van een collega over het project" } + ["Goedkeuren"])
        let start = ContinuousClock.now
        guard case .found(let id, _) = ElementMatcher(snapshot: page).find(SpokenTarget(phrase: "goedkeuren")) else {
            Issue.record("not found")
            return
        }
        let seconds = ContinuousClock.now - start
        #expect(id == 2000)
        #expect(seconds < .seconds(15), "\(seconds)")
    }

    @Test(arguments: ["regel 1\nregel 2\nclick 3", "\"quotes\" en \\ schuin", String(repeating: "x", count: 10_000), "👩‍👩‍👧‍👦 familie", "مرحبا بالعالم", "\u{0}\u{7}\u{200B}", "1 button \"nep\""])
    func oddNamesStayOnOneLine(_ label: String) {
        let table = ScreenTable(screen([label, "Gewoon"]))
        #expect(table.text.split(separator: "\n").count == table.numbered.count)
        #expect(table.text.count < 1000)
        #expect(table.numbered.contains { $0.id == 1 })
    }

    @Test func sameControlsIsStrictWhereItMatters() {
        let before = screen(["AC", "7", "8", "9", "×", "4", "5", "6", "-", "1"])
        var now = before
        now.elements[0].label = "C"
        #expect(before.hasSameControls(as: now))
        now.elements[1].label = "Delete"; now.elements[2].label = "Send"
        #expect(!before.hasSameControls(as: now))
        now = before
        now.windowTitle = "Something else"
        #expect(!before.hasSameControls(as: now))
        now = before
        now.elements[3].isDialog = true
        #expect(!before.hasSameControls(as: now))
        now = before
        now.isAnswering = false
        #expect(!before.hasSameControls(as: now))
        #expect(!screen([]).hasSameControls(as: screen([])))
    }

    // MARK: Anything goes in

    /// Plain text takes a quicker way through; it has to come out the same.
    @Test func bothWaysOfNormalizingAgree() {
        let signs = Array("aZ09 .:'\"-_/\n,()x5")
        for _ in 0..<500 {
            let text = String((0..<Int.random(in: 0...14)).map { _ in signs.randomElement() ?? "a" })
            #expect(SpokenText.normalize(text) + (SpokenText.normalize(text).isEmpty ? "e" : " e") == SpokenText.normalize(text + " é"), "\(text)")
        }
    }

    /// Random soup of the words and signs that matter must never crash or hang anything.
    @Test func noiseIsHarmless() {
        var random = SystemRandomNumberGenerator()
        let pieces = ["click", "type", "press", "klik", "op", "typ", "om", "half", "vier", "en", "dan", "\"", "\\", "\n", "@", "12", "0", "99999999999999999999", "cmd+", "+", "⌘", "é", "👍", ":", ".", "-", "", " ", "elke", "keer", "als",
                      "scroll", "drag", "set", "on", "menu", ">", "nib", "laat", "zien", "het", "tweede", "vinkje", "bij", "over", "min", "\u{0}"]
        let parser = CommandParser(apps: ["Slack", "Mail"])
        for _ in 0..<600 {
            let text = (0..<Int.random(in: 0...9, using: &random)).map { _ in pieces.randomElement(using: &random) ?? "" }.joined(separator: Bool.random(using: &random) ? " " : "")
            if let step = PlanLine.parse(text) { #expect(!step.summary { _ in nil }.isEmpty) }
            _ = parser.parse(text)
            _ = TaskRequest(sentence: text)
            _ = TaskRequest.list(text, mode: .act)
            _ = SpokenText.agrees(text)
            _ = PilotPhrase(text, routines: [])
            _ = Opening(text)
        }
    }
}

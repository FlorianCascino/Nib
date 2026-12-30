import Foundation
import Testing
@testable import Nib

@Suite struct HoldKeyTests {
    private let rightCommand: UInt = 0x10_0010, rightOption: UInt = 0x8_0040, leftShift: UInt = 0x2_0002

    private func machine() -> HoldKeyMachine { HoldKeyMachine(keys: [.rightCommand, .rightOption]) }

    @Test func holdingTalks() {
        var keys = machine()
        #expect(keys.modifiersChanged(keyCode: 54, flags: rightCommand, at: 1) == .wait(.rightCommand))
        #expect(keys.heldLongEnough(.rightCommand) == .began(.rightCommand))
        #expect(keys.modifiersChanged(keyCode: 54, flags: 0, at: 3) == .ended(.rightCommand))
    }

    @Test func aShortcutIsNotTalking() {
        var keys = machine()
        _ = keys.modifiersChanged(keyCode: 54, flags: rightCommand, at: 1)
        #expect(keys.interrupted() == nil) // ⌘C
        #expect(keys.heldLongEnough(.rightCommand) == nil)
        #expect(keys.modifiersChanged(keyCode: 54, flags: 0, at: 2) == nil)
        #expect(keys.modifiersChanged(keyCode: 54, flags: rightCommand, at: 3) == .wait(.rightCommand))
    }

    @Test func aKeyWhileTalkingCancels() {
        var keys = machine()
        _ = keys.modifiersChanged(keyCode: 61, flags: rightOption, at: 1)
        _ = keys.heldLongEnough(.rightOption)
        #expect(keys.interrupted() == .cancelled(.rightOption))
        #expect(keys.modifiersChanged(keyCode: 61, flags: 0, at: 2) == nil)
    }

    @Test func combinationsAreLeftAlone() {
        var keys = machine()
        #expect(keys.modifiersChanged(keyCode: 56, flags: leftShift, at: 1) == nil)
        #expect(keys.modifiersChanged(keyCode: 54, flags: leftShift | rightCommand, at: 1.1) == nil)
        #expect(keys.modifiersChanged(keyCode: 54, flags: 0, at: 1.2) == nil)
        // The left ⌘ isn't a talk key.
        #expect(keys.modifiersChanged(keyCode: 55, flags: 0x10_0008, at: 2) == nil)
    }

    @Test func tapAndDoubleTap() {
        var keys = machine()
        _ = keys.modifiersChanged(keyCode: 61, flags: rightOption, at: 1)
        #expect(keys.modifiersChanged(keyCode: 61, flags: 0, at: 1.1) == .tapped(.rightOption))
        _ = keys.modifiersChanged(keyCode: 61, flags: rightOption, at: 1.3)
        #expect(keys.modifiersChanged(keyCode: 61, flags: 0, at: 1.4) == .doubleTapped(.rightOption))
        _ = keys.modifiersChanged(keyCode: 61, flags: rightOption, at: 5)
        #expect(keys.modifiersChanged(keyCode: 61, flags: 0, at: 5.1) == .tapped(.rightOption))
    }
}

@Suite struct LocalReasonerTests {
    @Test func onlyThisMac() throws {
        for address in ["http://127.0.0.1:9931", "http://localhost:8080", "http://[::1]:8080"] {
            #expect(LocalReasoner.isLocal(try #require(URL(string: address))), "\(address)")
        }
        for address in ["http://192.168.1.4:9931", "https://api.example.com", "http://127.0.0.1.example.com"] {
            #expect(!LocalReasoner.isLocal(try #require(URL(string: address))), "\(address)")
        }
    }

    @Test func readsPoints() {
        #expect(LocalReasoner.point(in: #"{"x": 500, "y": 250}"#) == CGPoint(x: 0.5, y: 0.25))
        #expect(LocalReasoner.point(in: "```json\n{\"x\": 10, \"y\": 1000}\n```") == CGPoint(x: 0.01, y: 1))
        #expect(LocalReasoner.point(in: #"{"not_found": true}"#) == nil)
        #expect(LocalReasoner.point(in: #"{"x": 4000, "y": 10}"#) == nil)
        #expect(LocalReasoner.point(in: "I can't see it") == nil)
    }

    @Test func cleansAnswers() {
        #expect(LocalReasoner.cleaned("<think>hmm</think>\n\"Hello there\"") == "Hello there")
        #expect(LocalReasoner.cleaned("```\nOne\nTwo\n```") == "One\nTwo")
        #expect(LocalReasoner.cleaned("She said \"yes\"") == "She said \"yes\"")
    }

    @Test func remembersTheChoice() {
        for choice in [LocalReasoner.Choice.automatic, .off, .llama("a/b:Q4")] {
            #expect(LocalReasoner.Choice(stored: choice.stored) == choice)
        }
    }
}

@Suite struct PilotSettingsTests {
    @Test func takesTheOldSettingsAlongOnce() throws {
        let defaults = try #require(UserDefaults(suiteName: "pilot-move-\(UUID().uuidString)"))
        defaults.set("en-GB", forKey: "voice.language")
        defaults.set(false, forKey: "voice.askBeforeRisky")
        defaults.set(false, forKey: "module.voice.enabled")
        let settings = PilotSettings(defaults: defaults)
        #expect(settings.language == "en-GB")
        #expect(!settings.askFirst)
        #expect(defaults.object(forKey: "module.pilot.enabled") as? Bool == false)
        #expect(defaults.object(forKey: "voice.language") == nil)
        // Changed since: an old value that turns up again doesn't win.
        settings.language = "nl-NL"
        defaults.set("en-US", forKey: "voice.language")
        #expect(PilotSettings(defaults: defaults).language == "nl-NL")
    }

    @Test func looksNothingLikeMurmur() {
        #expect(PilotModule().systemImage != MurmurModule().systemImage)
        #expect(NotchActivity.piloting != NotchActivity.recording)
    }

    @Test func picksDutchWhenTheMacKnowsIt() {
        #expect(PilotSettings.defaultLanguage(["en-NL", "nl-NL"]) == "nl-NL")
        #expect(PilotSettings.defaultLanguage(["nl-BE"]) == "nl-BE")
        #expect(PilotSettings.defaultLanguage(["en-GB"]) == "en-GB")
        #expect(PilotSettings.defaultLanguage(["fr-FR"]) == "en-US")
    }
}

@Suite struct PilotHelpersTests {
    @Test func textGoesInPiecesWithoutBreakingCharacters() {
        let text = "Één zin met een vlag 🇳🇱 en een gezin 👨‍👩‍👧‍👦 erin."
        let pieces = InputDriver.chunks(text)
        #expect(pieces.joined() == text)
        #expect(pieces.allSatisfy { $0.utf16.count <= 20 || $0.count == 1 })
    }

    @Test func everyKeyTheParserKnowsExists() {
        for name in ["enter", "escape", "tab", "spatie", "backspace", "omhoog", "omlaag", "links", "rechts", "home", "end", "f5", "komma", "punt", "slash", "min", "plus"] {
            guard case .press(let key, _)? = CommandParser().parse("druk op \(name)")?.first else { Issue.record("\(name)"); continue }
            #expect(InputDriver.keyCode(key.key) != nil, "\(name)")
        }
    }

    @Test func plusIsAKeyOnlyAtTheEnd() {
        #expect(CommandParser().parse("toets command plus s") == [.press(KeyPress(key: "s", modifiers: [.command]), times: 1)])
        #expect(CommandParser().parse("toets command plus") == [.press(KeyPress(key: "=", modifiers: [.command]), times: 1)])
    }

    @Test func gridCountsLikeAPhone() {
        let grid = CGRect(x: 0, y: 0, width: 900, height: 600)
        #expect(PilotOverlay.cell(1, of: grid) == CGRect(x: 0, y: 0, width: 300, height: 200))
        #expect(PilotOverlay.cell(6, of: grid) == CGRect(x: 600, y: 200, width: 300, height: 200))
        #expect(PilotOverlay.cell(10, of: grid) == nil)
    }

    @Test func joinsPieces() {
        #expect(LanguageTrack.joined([HeardWord(text: "Klik op", start: 0, end: 1), HeardWord(text: " opslaan ", start: 1, end: 2)]) == "Klik op opslaan")
        #expect(LanguageTrack.joined([HeardWord(text: "ja", start: 0, end: 1)]) == "ja")
    }
}

@Suite struct PilotWaitingTests {
    private func store() throws -> UserDefaults {
        let name = "pilot-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private func order(_ topic: String, uses: Int = 1, until: Date = .now.addingTimeInterval(100)) -> ActiveOrder {
        ActiveOrder(order: StandingOrder(topic: topic), spoken: topic, bundleID: "a", appName: "A", until: until, usesLeft: uses)
    }

    @Test func survivesARestart() throws {
        let defaults = try store()
        let waiting = PilotWaiting(defaults: defaults)
        waiting.add(ScheduledCommand(date: .now.addingTimeInterval(600), spoken: "b", commands: [.showGrid], appName: "A"))
        waiting.add(ScheduledCommand(date: .now.addingTimeInterval(60), spoken: "a", commands: [.press(KeyPress(key: "return"), times: 1)], appName: "A"))
        waiting.add(order("merge"))
        let again = PilotWaiting(defaults: defaults)
        #expect(again.scheduled.map(\.spoken) == ["a", "b"])
        #expect(again.orders.count == 1)
    }

    @Test func anOrderEnds() throws {
        let defaults = try store()
        let waiting = PilotWaiting(defaults: defaults)
        waiting.add(order("merge", uses: 2))
        let id = try #require(waiting.orders.first?.id)
        waiting.use(id)
        #expect(waiting.orders.first?.usesLeft == 1)
        waiting.use(id)
        #expect(waiting.orders.isEmpty)
        waiting.add(order("push", until: .now.addingTimeInterval(-1)))
        #expect(PilotWaiting(defaults: defaults).orders.isEmpty)
    }

    @Test func theSameOrderReplacesTheOldOne() throws {
        let waiting = PilotWaiting(defaults: try store())
        waiting.add(order("merge"))
        waiting.add(order("merge", uses: 20))
        #expect(waiting.orders.count == 1 && waiting.orders[0].usesLeft == 20)
    }
}

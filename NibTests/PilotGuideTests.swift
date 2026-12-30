import Foundation
import Testing
@testable import Nib

/// What the section says you can say, has to work.
struct PilotGuideTests {
    private func phrases(_ title: String, dutch: Bool) -> [String] { PilotGuide.groups(dutch: dutch).first { $0.title == title }?.phrases ?? [] }

    @Test(arguments: [true, false])
    func everySentenceMeansSomething(dutch: Bool) {
        for phrase in phrases("While you dictate", dutch: dutch) { #expect(WritingPhrase.parse(phrase) != nil, "\(phrase)") }
        let handsFree = phrases("Hands-free", dutch: dutch)
        #expect(handsFree.count == 3)
        #expect(DictationStart(handsFree[0]) != nil)
        #expect(DictationTurn(handsFree[1], parser: CommandParser()).next == .stop)
        #expect(DictationTurn(handsFree[2], parser: CommandParser()).next == .send)
        for phrase in phrases("On the screen", dutch: dutch) + phrases("With numbers", dutch: dutch) { #expect(CommandParser(apps: ["Outlook"]).parse(phrase) != nil, "\(phrase)") }
        for phrase in phrases("Later, or every time", dutch: dutch) { #expect(WhenPhrase(phrase) != nil || CommandParser(apps: ["Outlook", "Teams"]).parse(phrase) != nil, "\(phrase)") }
        let routine = Routine(name: dutch ? "weekrapport" : "weekly report", request: TaskRequest(text: "maak het weekrapport"), steps: [])
        for phrase in phrases("What you do more often", dutch: dutch) { #expect(PilotPhrase(phrase, routines: [routine]) != nil, "\(phrase)") }
        for phrase in PilotGuide.tasks(dutch: dutch) { #expect(PilotRoute(phrase, parser: CommandParser()) != .nothing, "\(phrase)") }
    }

    @Test func bothLanguagesHaveTheSameGroups() {
        #expect(PilotGuide.groups(dutch: true).map(\.title) == PilotGuide.groups(dutch: false).map(\.title))
        #expect(PilotGuide.groups(dutch: true).map(\.phrases.count) == PilotGuide.groups(dutch: false).map(\.phrases.count))
    }
}

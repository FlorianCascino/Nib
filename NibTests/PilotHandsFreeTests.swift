import Foundation
import Testing
@testable import Nib

@Suite("Hands-free: dictating and numbers that stay")
struct PilotHandsFreeTests {
    private let parser = CommandParser(apps: ["Claude", "Slack", "Google Chrome", "Microsoft Word", "Numbers", "Notes"])

    private func parse(_ text: String) -> [PilotCommand]? { parser.parse(text) }

    // MARK: Starting to dictate

    @Test("Starts writing down what is said", arguments: [
        "Dicteer", "dicteer.", "Dicteren", "Dikteer", "Dicteer hier", "Dicteer hier maar", "Dicteer in dit veld", "Dicteer de prompt", "Dicteer een prompt", "Dicteer mijn bericht",
        "Begin met dicteren", "Start dicteren", "Ga dicteren", "Ik wil dicteren", "Ik wil nu dicteren", "Ik ga dicteren", "Laat me dicteren", "Oké, dicteer", "Nib, dicteer", "Kun je dicteren",
        "Typ wat ik zeg", "Typ mee", "Schrijf mee", "Schrijf op wat ik zeg", "Typ", "Neem dictaat op", "Dictate", "Start dictating", "Start dictation", "Type what I say", "Take dictation",
    ])
    func startsDictating(text: String) { #expect(parse(text) == [.dictate("")]) }

    @Test func dictatesTheTextThatFollowsAtOnce() {
        #expect(parse("Dicteer hallo Tom, hoe gaat het?") == [.dictate("hallo Tom, hoe gaat het?")])
        #expect(parse("Dicteer: maak een samenvatting van drie zinnen.") == [.dictate("maak een samenvatting van drie zinnen.")])
        #expect(parse("Dictate please have a look at this.") == [.dictate("please have a look at this.")])
        // Not a place, not an app: text.
        #expect(parse("Dicteer in de bijlage vind je het plan.") == [.dictate("in de bijlage vind je het plan.")])
    }

    @Test func dictatesAfterSomethingElse() {
        #expect(parse("Nummer vijf en dicteer") == [.pick(5), .dictate("")])
        #expect(parse("12, dicteer") == [.pick(12), .dictate("")])
        #expect(parse("Klik op nummer 8 en ga dicteren") == [.pick(8), .dictate("")])
        #expect(parse("Klik op het berichtveld en dan dicteren") == nil || parse("Klik op het berichtveld en dan dicteren")?.last == .dictate(""))
        #expect(parse("Open Claude en dicteer") == [.open("claude"), .dictate("")])
        #expect(parse("Dicteer in Slack") == [.open("Slack"), .dictate("")])
        guard case .click(let target, .single)? = parse("Klik op Bericht en dicteer")?.first else { Issue.record("no click"); return }
        #expect(target.phrase == "bericht")
    }

    @Test func otherSentencesAreNoDictation() {
        #expect(parse("Typ hallo") == [.type("hallo")])
        #expect(parse("Schrijf een mail over dicteren")?.contains(.dictate("")) != true)
        #expect(!CommandParser.canWait(.dictate("")))
        #expect(!CommandParser.canWait(.keepNumbers))
        #expect(parse("Om vier uur dicteer hallo")?.contains(.dictate("hallo")) != true)
    }

    // MARK: While dictating

    private func turn(_ text: String) -> DictationTurn { DictationTurn(text, parser: parser) }

    @Test("Ends the dictation", arguments: [
        "Klaar", "Klaar.", "Stop", "Stop maar", "Klaar met dicteren", "Stop met dicteren", "Stop dicteren.", "Oké, klaar met dicteren", "Ik ben klaar met dicteren", "Einde dictaat", "Ik ben klaar", "Terug naar opdrachten",
        "Done", "Stop dictating", "Done dictating", "Stop dictation", "End dictation", "I'm done", "Nib, stop",
    ])
    func endsDictation(text: String) {
        #expect(turn(text).next == .stop)
        #expect(turn(text).text.isEmpty)
    }

    @Test func theLastSentenceStillCounts() {
        let done = turn("Maak er drie alinea's van. Klaar met dicteren.")
        #expect(done.text == "Maak er drie alinea's van.")
        #expect(done.next == .stop)
        #expect(turn("en stuur het naar Tom, stop met dicteren").text == "en stuur het naar Tom")
        #expect(turn("Dat was alles en nu stop dicteren").text == "Dat was alles")
    }

    @Test("Stays text", arguments: [
        "We zijn klaar voor de start.", "Stop daar maar mee.", "Klik op de knop en kijk wat er gebeurt.", "Open Claude en schrijf een prompt.", "Verstuur het rapport vóór vrijdag naar de klant.",
        "Nummer vijf is de beste.", "Ja.", "Nee, dat klopt niet.", "Kopieer de tabel naar Excel.", "Is dit klaar?", "Laat de nummers zien van dit kwartaal.",
    ])
    func staysText(text: String) {
        #expect(turn(text).next == .goOn)
        #expect(turn(text).text == text)
    }

    @Test func sendsAndDoesThingsInBetween() {
        #expect(turn("Verstuur het").next == .send)
        #expect(turn("Send it").next == .send)
        #expect(turn("Nib, verstuur het").next == .send)
        #expect(turn("Nib, open Slack").next == .commands([.open("slack")]))
        #expect(turn("Nib is een handige app.").next == .goOn)
        #expect(turn("Stop met luisteren").next == .commands([.stopListening]))
    }

    // MARK: Numbers

    @Test("Shows numbers", arguments: [
        "Nummers", "Toon nummers", "Toon de nummers", "Laat nummers zien", "Laat de nummers zien", "Laatste nummers zien", "Laatste nummer zien", "Laat me de nummers zien", "Nummers tonen", "Laat even de nummers zien", "Kun je de nummers laten zien",
        "Ik wil de nummers zien", "Nummers in beeld", "Geef nummers", "Toon de nummers opnieuw", "Nieuwe nummers", "Show numbers", "Show me the numbers", "Numbers", "Show the numbers on the screen",
    ])
    func showsNumbers(text: String) { #expect(parse(text) == [.showNumbers]) }

    @Test("Keeps numbers", arguments: [
        "Laat de nummers staan", "Laat nummers staan", "Laat de nummers maar staan", "Laat de nummers op het scherm staan", "Houd de nummers in beeld", "Hou de nummers aan", "Houd de nummers zichtbaar", "Nummers aan", "Zet de nummers aan", "Zet nummers aan",
        "Altijd nummers", "Toon altijd nummers", "Laat de nummers altijd zien", "Laat de nummers steeds zien", "Nummers blijven staan", "De nummers moeten blijven staan", "Haal de nummers niet weg", "Laat de nummers niet verdwijnen", "Nummers vast", "Vaste nummers",
        "Laat de nummers zien en laat ze staan", "Laatste nummers staan", "Keep the numbers", "Keep the numbers on", "Keep numbers on screen", "Numbers on", "Turn on numbers", "Always show numbers", "Leave the numbers on",
    ])
    func keepsNumbers(text: String) { #expect(parse(text) == [.keepNumbers]) }

    @Test("Hides numbers", arguments: [
        "Nummers weg", "Nummers uit", "Verberg nummers", "Verberg de nummers", "Zet de nummers uit", "Haal de nummers weg", "Geen nummers", "Geen nummers meer", "Laat de nummers niet zien", "Laat de nummers niet meer staan", "Hide the numbers", "Hide numbers", "Numbers off", "Turn off the numbers", "No numbers",
    ])
    func hidesNumbers(text: String) { #expect(parse(text) == [.hide]) }

    @Test func otherSentencesAboutNumbers() {
        #expect(parse("Open Numbers") == [.open("numbers")])
        #expect(parse("Nummer vijf") == [.pick(5)])
        #expect(parse("Zet wifi aan")?.contains(.keepNumbers) != true)
        #expect(parse("Laat de nummers van het laatste kwartaal zien")?.contains(.showNumbers) != true)
    }

    // MARK: Which number a thing gets

    private func thing(_ id: Int, _ label: String, _ x: Double, _ y: Double, kind: ElementKind = .button) -> ScreenElement {
        ScreenElement(id: id, kind: kind, label: label, frame: CGRect(x: x, y: y, width: 40, height: 20))
    }

    @Test func whatIsStillThereKeepsItsNumber() {
        let before = [thing(0, "Back", 0, 0), thing(1, "Send", 100, 0), thing(2, "Attach", 200, 0)]
        let standing = StandingNumbers(before, numbers: StandingNumbers().numbers(for: before))
        #expect(standing.things.keys.sorted() == [1, 2, 3])
        // "Send" went, "Edit" and "Copy" came; the rest moved up a bit.
        let after = [thing(0, "Edit", 0, 40), thing(1, "Attach", 200, 10), thing(2, "Back", 0, 10), thing(3, "Copy", 60, 40)]
        #expect(standing.numbers(for: after) == [2, 3, 1, 4])
    }

    @Test func anotherScreenCountsFromOne() {
        let before = (0..<9).map { thing($0, "Row \(["a", "b", "c", "d", "e", "f", "g", "h", "i"][$0])", 0, Double($0) * 30) }
        let standing = StandingNumbers(before, numbers: Array(1...9))
        let after = [thing(0, "Row i", 0, 0)] + (1..<6).map { thing($0, "Cell \(["q", "r", "s", "t", "u", "v"][$0])", 0, Double($0) * 30) }
        #expect(standing.numbers(for: after) == [1, 2, 3, 4, 5, 6])
    }

    @Test func thingsWithTheSameNameGoByTheirPlace() {
        let before = [thing(0, "Reply", 0, 100), thing(1, "Reply", 0, 200), thing(2, "Reply", 0, 300), thing(3, "Inbox (3)", 0, 0), thing(4, "Tom", 100, 100)]
        let standing = StandingNumbers(before, numbers: [1, 2, 3, 4, 5])
        // Scrolled 100 up: the first is gone, a new one came at the bottom. The counter changed.
        let after = [thing(0, "Reply", 0, 100), thing(1, "Reply", 0, 200), thing(2, "Reply", 0, 300), thing(3, "Inbox (4)", 0, 0), thing(4, "Tom", 100, 0)]
        let numbers = standing.numbers(for: after)
        #expect(numbers[3] == 4)
        #expect(numbers[4] == 5)
        #expect(Set(numbers).count == 5)
    }

    @Test func whatIsBehindAnotherWindowGetsNoNumber() {
        func window(_ id: Int, _ frame: CGRect, end: Int) -> ScreenElement {
            var window = ScreenElement(id: id, kind: .group, label: "", frame: frame)
            window.end = end
            return window
        }
        let front = CGRect(x: 100, y: 100, width: 300, height: 300), back = CGRect(x: 0, y: 0, width: 300, height: 300)
        var snapshot = ScreenSnapshot()
        snapshot.elements = [window(0, front, end: 2), thing(1, "New", 150, 150), window(2, back, end: 5), thing(3, "Seen", 10, 10), thing(4, "Hidden", 200, 200)]
        var one = snapshot
        one.markCovered(windows: [0, 2], order: [front, back])
        #expect(one.elements.filter(\.isCovered).map(\.label) == ["Hidden"])
        // A loose palette above the window you are in.
        var two = snapshot
        two.markCovered(windows: [0, 2], order: [back, front])
        #expect(two.elements.filter(\.isCovered).map(\.label) == ["New"])
        // Two windows in the same place: the one you are in is in front.
        var three = snapshot
        three.elements[2].frame = front
        three.markCovered(windows: [0, 2], order: [front, front])
        #expect(three.elements.filter(\.isCovered).map(\.label) == ["Hidden"])
        // A window that macOS doesn't list covers nothing.
        var four = snapshot
        four.markCovered(windows: [0, 2], order: [back])
        #expect(four.elements.allSatisfy { !$0.isCovered })
    }

    @Test func agreesOnlyAboutTheSameThing() {
        let one = StandingNumbers([thing(0, "Send", 0, 0), thing(1, "Back", 50, 0)], numbers: [1, 2])
        let two = StandingNumbers([thing(0, "Send", 0, 40), thing(1, "Delete", 50, 0)], numbers: [1, 2])
        #expect(one.agrees(with: two, on: 1))
        #expect(!one.agrees(with: two, on: 2))
        #expect(!one.agrees(with: two, on: 3))
    }
}

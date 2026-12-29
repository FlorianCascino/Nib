import Foundation
import Testing
@testable import Nib

private let apps = ["Google Chrome", "Claude", "Microsoft Teams", "Microsoft Word", "Finder", "Slack", "Visual Studio Code"]

private func parse(_ text: String) -> [PilotCommand]? { CommandParser(apps: apps).parse(text) }
private func one(_ text: String) -> PilotCommand? {
    let commands = parse(text)
    return commands?.count == 1 ? commands?.first : nil
}

@Suite struct SpokenTextTests {
    @Test func normalizes() {
        #expect(SpokenText.normalize("Klik op ‘Opslaan als…’!") == "klik op opslaan als")
        #expect(SpokenText.normalize("om 15.30 uur") == "om 15:30 uur")
        #expect(SpokenText.normalize("Don't  allow") == "dont allow")
        #expect(SpokenText.normalize("Kopiëren") == "kopieren")
    }

    @Test(arguments: [("veertien", 14), ("vijfentwintig", 25), ("tweeëndertig", 32), ("honderdvijftig", 150), ("tweehonderd", 200),
                      ("twenty five", 25), ("two hundred fifty", 250), ("seven", 7), ("42", 42)])
    func numbers(text: String, value: Int) {
        #expect(SpokenText.number(SpokenText.words(text)) == value)
    }

    @Test func hearsPastSmallMistakes() {
        #expect(SpokenText.similarity("aproof", "approve") > 0.8)
        #expect(SpokenText.similarity("a proof", "approve") > 0.8)
        #expect(SpokenText.similarity("merch", "merge") > 0.75)
        #expect(SpokenText.similarity("opslaan", "annuleren") < 0.5)
        #expect(SpokenText.similarity("verwerken", "verwijderen") < 0.75)
    }
}

@Suite struct SpokenTimeTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Amsterdam") ?? .gmt
        return calendar
    }
    /// 28 December 2026, 13:40 in Amsterdam.
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 13, minute: 40)) ?? .now }

    private func when(_ text: String) -> String? {
        guard let found = SpokenTime.find(in: SpokenText.words(text)), let date = found.time.date(after: now, calendar: calendar) else { return nil }
        let parts = calendar.dateComponents([.day, .hour, .minute], from: date)
        return String(format: "%d %02d:%02d", parts.day ?? 0, parts.hour ?? 0, parts.minute ?? 0)
    }

    @Test(arguments: [
        ("om 15:30", "28 15:30"), ("om 15.30 uur", "28 15:30"), ("om drie uur", "28 15:00"), ("om half vier", "28 15:30"), ("om kwart voor vier", "28 15:45"),
        ("om kwart over drie", "28 15:15"), ("om tien over drie", "28 15:10"), ("om vijf voor half vier", "28 15:25"), ("om 15 uur 30", "28 15:30"),
        ("om 9 uur", "28 21:00"), ("om 09:00", "29 09:00"), ("morgen om 9 uur", "29 09:00"), ("vanavond om acht uur", "28 20:00"), ("om een uur", "29 01:00"),
        ("at 3:30 pm", "28 15:30"), ("at 9 am", "29 09:00"), ("at half past three", "28 15:30"), ("at quarter to four", "28 15:45"), ("tomorrow at 9", "29 09:00"),
        ("over tien minuten", "28 13:50"), ("over een half uur", "28 14:10"), ("over een uur", "28 14:40"), ("over een kwartier", "28 13:55"),
        ("in 10 minutes", "28 13:50"), ("in half an hour", "28 14:10"), ("in two hours", "28 15:40"),
    ])
    func moments(text: String, expected: String) {
        #expect(when(text) == expected, "\(text)")
    }

    @Test func leavesOtherWordsAlone() {
        #expect(SpokenTime.find(in: SpokenText.words("geef toestemming om te mergen")) == nil)
        #expect(SpokenTime.find(in: SpokenText.words("klik op opslaan in chrome")) == nil)
        #expect(SpokenTime.find(in: SpokenText.words("klik op het vinkje om half vier"))?.range == 4..<7)
    }
}

@Suite struct CommandParserTests {
    @Test func floriansOwnExamples() {
        #expect(one("Druk op approve.") == .click(SpokenTarget(phrase: "approve"), .single))
        #expect(one("Geef toestemming om te mergen als dit gevraagd wordt") == .standingOrder(StandingOrder(topic: "mergen")))
        #expect(one("Klik op het vinkje om 15:30")
                == .schedule(SpokenMoment(.clock(hour: 15, minute: 30, isExact: true, dayOffset: 0)), [.click(SpokenTarget(kind: .checkbox), .single)]))
        #expect(one("muis een beetje naar links") == .pointer(.by(.left, 25)))
        #expect(one("typ Hallo Florian, alles goed?") == .type("Hallo Florian, alles goed"))
    }

    @Test func targets() {
        #expect(one("klik op de knop opslaan") == .click(SpokenTarget(phrase: "opslaan", kind: .button), .single))
        #expect(one("klik op de opslaan knop") == .click(SpokenTarget(phrase: "opslaan", kind: .button), .single))
        #expect(one("klik op het tweede vinkje") == .click(SpokenTarget(kind: .checkbox, ordinal: 2), .single))
        #expect(one("klik op het vinkje bij rapport Q3") == .click(SpokenTarget(kind: .checkbox, near: "rapport q3"), .single))
        #expect(one("click approve in Chrome") == .click(SpokenTarget(phrase: "approve", app: "Google Chrome"), .single))
        #expect(one("dubbelklik op verslag") == .click(SpokenTarget(phrase: "verslag"), .double))
        #expect(one("rechts klikken op verslag") == .click(SpokenTarget(phrase: "verslag"), .right))
        #expect(one("Kun je op opslaan klikken") == nil) // word order Nib doesn't know: for the model
        #expect(one("wil je klik op opslaan alsjeblieft") == .click(SpokenTarget(phrase: "opslaan"), .single))
        #expect(one("klik") == .clickHere(.single))
        #expect(one("dubbelklik") == .clickHere(.double))
        #expect(one("klik op 14") == .pick(14))
        #expect(one("veertien") == .pick(14))
    }

    @Test func switches() {
        #expect(one("vink akkoord aan") == .click(SpokenTarget(phrase: "akkoord", kind: .checkbox, desired: true), .single))
        #expect(one("zet bluetooth uit") == .click(SpokenTarget(phrase: "bluetooth", kind: .checkbox, desired: false), .single))
        #expect(one("zet een vinkje bij rapport") == .click(SpokenTarget(kind: .checkbox, near: "rapport", desired: true), .single))
    }

    @Test func keys() {
        #expect(one("druk op enter") == .press(KeyPress(key: "return"), times: 1))
        #expect(one("druk op command shift s") == .press(KeyPress(key: "s", modifiers: [.command, .shift]), times: 1))
        #expect(one("toets drie keer tab") == .press(KeyPress(key: "tab"), times: 3))
        #expect(one("toets één") == .press(KeyPress(key: "1"), times: 1))
        #expect(one("druk op pijl omlaag") == .press(KeyPress(key: "down"), times: 1))
        #expect(one("press page down") == .press(KeyPress(key: "pageDown"), times: 1))
        #expect(one("kopieer") == .press(KeyPress(key: "c", modifiers: [.command]), times: 1))
        #expect(one("maak ongedaan") == .press(KeyPress(key: "z", modifiers: [.command]), times: 1))
        #expect(one("sluit het tabblad") == .press(KeyPress(key: "w", modifiers: [.command]), times: 1))
    }

    @Test func pointerAndScrolling() {
        #expect(one("beweeg de muis 200 naar rechts") == .pointer(.by(.right, 200)))
        #expect(one("muis omhoog") == .pointer(.by(.up, 120)))
        #expect(one("muis naar het midden") == .pointer(.center))
        #expect(one("muis naar opslaan") == .pointer(.to(SpokenTarget(phrase: "opslaan"))))
        #expect(one("scroll een beetje naar beneden") == .scroll(.down, .little))
        #expect(one("scroll helemaal naar boven") == .scroll(.up, .end))
        #expect(one("scroll") == .scroll(.down, .page))
    }

    @Test func approving() {
        #expect(one("keur goed") == .approve(topic: nil, app: nil))
        #expect(one("geef toestemming") == .approve(topic: nil, app: nil))
        #expect(one("geef toestemming om te mergen") == .approve(topic: "mergen", app: nil))
        #expect(one("sta dit toe in Claude") == .approve(topic: nil, app: "Claude"))
        #expect(one("weiger") == .deny(app: nil))
        #expect(one("sta niet toe") == .deny(app: nil))
    }

    @Test func standingOrders() {
        #expect(one("druk op approve als er gevraagd wordt om te mergen") == .standingOrder(StandingOrder(topic: "mergen")))
        #expect(one("Als er om toestemming wordt gevraagd om te mergen, keur dat goed") == .standingOrder(StandingOrder(topic: "mergen")))
        #expect(one("keur elke keer goed als Claude vraagt om te pushen in Claude")?.isStandingOrder(topic: "claude pushen", app: "Claude", every: true) == true)
        #expect(one("approve it when it asks to merge") == .standingOrder(StandingOrder(topic: "merge")))
        // Without a subject it would approve anything; the module refuses an empty topic.
        #expect(one("geef toestemming als dit gevraagd wordt") == .standingOrder(StandingOrder(topic: "")))
    }

    @Test func later() {
        #expect(one("over tien minuten druk op enter") == .schedule(SpokenMoment(.after(seconds: 600)), [.press(KeyPress(key: "return"), times: 1)]))
        #expect(one("Om half vier typ Ik ben er zo") == .schedule(SpokenMoment(.clock(hour: 3, minute: 30, isExact: false, dayOffset: 0)), [.type("Ik ben er zo")]))
        // A time inside text to type is just text.
        #expect(one("typ ik kom om 15:30") == .type("ik kom om 15:30"))
        #expect(parse("om half vier toon nummers") == nil)
    }

    @Test func sequences() {
        #expect(parse("Open Chrome en dan druk op command L") == [.open("chrome"), .press(KeyPress(key: "l", modifiers: [.command]), times: 1)])
        #expect(parse("klik op zoeken, daarna typ Rapport en dan enter") == [
            .click(SpokenTarget(phrase: "zoeken"), .single), .type("Rapport"), .press(KeyPress(key: "return"), times: 1),
        ])
        // One part it can't place: nothing happens at all.
        #expect(parse("open Chrome en dan doe iets leuks") == nil)
    }

    @Test func otherCommands() {
        #expect(one("open Teams") == .open("teams"))
        #expect(one("ga naar Slack") == .open("slack"))
        #expect(one("menu opslaan als") == .menu("opslaan als"))
        #expect(one("vertaal dit naar het Engels") == .write("vertaal dit naar het Engels"))
        #expect(one("ja") == .yes)
        #expect(one("Stop!") == .no)
        #expect(one("toon nummers") == .showNumbers)
        #expect(one("raster") == .showGrid)
        #expect(one("stop met luisteren") == .stopListening)
    }

    @Test(arguments: ["het is vandaag mooi weer", "ik denk dat we morgen verder gaan", "", "…", "nou ja goed"])
    func ordinarySpeechIsNotACommand(text: String) {
        #expect(parse(text) == nil)
    }

    @Test func survivesSaving() throws {
        let command = try #require(one("over tien minuten klik op het vinkje bij rapport in Chrome"))
        let data = try JSONEncoder().encode(command)
        #expect(try JSONDecoder().decode(PilotCommand.self, from: data) == command)
    }

    @Test func appNames() {
        #expect(AppName.match("chrome", in: apps) == "Google Chrome")
        #expect(AppName.match("vs code", in: apps) == "Visual Studio Code")
        #expect(AppName.match("tiems", in: apps) == nil || AppName.match("tiems", in: apps) == "Microsoft Teams")
        #expect(AppName.match("rapport", in: apps) == nil)
    }
}

private extension PilotCommand {
    func isStandingOrder(topic: String, app: String?, every: Bool) -> Bool {
        self == .standingOrder(StandingOrder(topic: topic, app: app, everyTime: every))
    }
}

/// Builds a small screen: `box` opens a group, `end` closes it.
private struct ScreenBuilder {
    var snapshot = ScreenSnapshot(appName: "Test")
    private var open: [Int] = []

    @discardableResult
    mutating func add(_ kind: ElementKind, _ label: String = "", _ x: Double = 0, _ y: Double = 0, _ w: Double = 80, _ h: Double = 24, on: Bool? = nil) -> Int {
        let id = snapshot.elements.count
        snapshot.elements.append(ScreenElement(id: id, parent: open.last, kind: kind, label: label, frame: CGRect(x: x, y: y, width: w, height: h),
                                               isOn: on, canPress: kind.isActionable, end: id + 1))
        for index in open { snapshot.elements[index].end = id + 1 }
        return id
    }
    mutating func box(_ content: (inout ScreenBuilder) -> Void) {
        open.append(add(.group, "", 0, 0, 800, 600))
        content(&self)
        open.removeLast()
    }
}

@Suite struct ElementMatcherTests {
    private func find(_ text: String, in builder: ScreenBuilder) -> ElementMatcher.Result {
        guard case .click(let target, _) = one(text) else { return .none }
        return ElementMatcher(snapshot: builder.snapshot).find(target)
    }

    @Test func exactNameWins() {
        var screen = ScreenBuilder()
        screen.add(.button, "Save as…", 0, 0)
        let save = screen.add(.button, "Save", 100, 0)
        screen.add(.button, "Cancel", 200, 0)
        #expect(find("klik op save", in: screen) == .found(save, score: 1))
    }

    @Test func dutchForAnEnglishButton() {
        var screen = ScreenBuilder()
        let save = screen.add(.button, "Save")
        screen.add(.button, "Close", 100, 0)
        guard case .found(save, let score) = find("klik op opslaan", in: screen) else { Issue.record("not found"); return }
        #expect(score >= 0.9)
    }

    @Test func misheardName() {
        var screen = ScreenBuilder()
        let approve = screen.add(.button, "Approve")
        screen.add(.button, "Request changes", 100, 0)
        guard case .found(approve, let score) = find("klik op aproof", in: screen) else { Issue.record("not found"); return }
        #expect(score < 0.95)
    }

    @Test func asksWhichWhenTwoFit() {
        var screen = ScreenBuilder()
        let first = screen.add(.button, "Approve", 0, 0)
        let second = screen.add(.button, "Approve", 0, 100)
        #expect(find("klik op approve", in: screen) == .several([first, second]))
        #expect(find("klik op de tweede approve", in: screen) == .found(second, score: 1))
        #expect(find("klik op de laatste approve", in: screen) == .found(second, score: 1))
    }

    @Test func linkAroundAButtonIsOneThing() {
        var screen = ScreenBuilder()
        screen.add(.link, "Merge", 0, 0, 90, 30)
        let button = screen.add(.button, "Merge", 2, 2, 86, 26)
        guard case .found(let id, _) = find("klik op merge", in: screen) else { Issue.record("not found"); return }
        #expect([button, button - 1].contains(id))
    }

    @Test func checkboxBesideARow() {
        var screen = ScreenBuilder()
        screen.add(.text, "Verslag", 40, 0)
        screen.add(.checkbox, "", 600, 0, 20, 20, on: false)
        screen.add(.text, "Rapport Q3", 40, 40)
        let wanted = screen.add(.checkbox, "", 600, 40, 20, 20, on: false)
        screen.add(.text, "Planning", 40, 80)
        screen.add(.checkbox, "", 600, 80, 20, 20, on: true)
        guard case .found(wanted, _) = find("klik op het vinkje bij rapport", in: screen) else { Issue.record("near"); return }
        guard case .found(wanted, _) = find("vink rapport aan", in: screen) else { Issue.record("name beside"); return }
        guard case .several(let all) = find("klik op het vinkje", in: screen) else { Issue.record("several"); return }
        #expect(all.count == 3)
    }

    @Test func aRowTimeCanBeTheNeighbour() {
        var screen = ScreenBuilder()
        screen.add(.text, "14:00 Standup", 40, 0)
        screen.add(.checkbox, "", 0, 0, 20, 20)
        screen.add(.text, "15:30 Review", 40, 40)
        let wanted = screen.add(.checkbox, "", 0, 40, 20, 20)
        guard case .found(wanted, _) = find("klik op het vinkje bij 15:30", in: screen) else { Issue.record("not found"); return }
    }

    @Test func aCheckmarkButtonCountsAsVinkje() {
        var screen = ScreenBuilder()
        let mark = screen.add(.button, "Mark as done")
        screen.add(.button, "Close", 100, 0)
        #expect(find("klik op het vinkje", in: screen) == .found(mark, score: 1))
    }

    @Test func nothingSimilar() {
        var screen = ScreenBuilder()
        screen.add(.button, "Close")
        #expect(find("klik op verzenden", in: screen) == .none)
        #expect(find("klik op verwijderen", in: screen) == .none)
    }

    @Test func disabledIsNotAChoice() {
        var screen = ScreenBuilder()
        let id = screen.add(.button, "Approve")
        screen.snapshot.elements[id].isEnabled = false
        #expect(find("klik op approve", in: screen) == .none)
    }

    @Test func vocabularyHoldsTheNamesOnScreen() {
        var screen = ScreenBuilder()
        screen.add(.button, "Approve")
        screen.add(.button, "approve")
        screen.add(.text, "Long story")
        screen.add(.button, "×")
        #expect(screen.snapshot.vocabulary() == ["Approve"])
    }
}

@Suite struct ApprovalTests {
    private func question(_ text: String, _ buttons: [String]) -> ScreenBuilder {
        var screen = ScreenBuilder()
        screen.box { page in
            page.add(.text, "An unrelated conversation about merging things and other work. " + String(repeating: "More text. ", count: 200))
            page.box { dialog in
                dialog.add(.text, text)
                for (index, name) in buttons.enumerated() { dialog.add(.button, name, Double(index) * 100, 200) }
            }
        }
        return screen
    }

    private let mergeOrder = StandingOrder(topic: "mergen")

    @Test func pressesWhenAskedAboutTheSubject() {
        let screen = question("Claude wants to merge pull request 24 into main", ["Always allow", "Allow once", "Deny"])
        guard case .press(let id, let text) = Approvals.check(mergeOrder, in: screen.snapshot) else { Issue.record("should press"); return }
        #expect(screen.snapshot.elements[id].label == "Allow once")
        #expect(text.contains("pull request 24"))
    }

    @Test func leavesOtherQuestionsAlone() {
        let screen = question("Claude wants to run npm install", ["Allow once", "Deny"])
        #expect(Approvals.check(mergeOrder, in: screen.snapshot) == .nothing)
    }

    @Test func neverPressesAlwaysAllow() {
        let screen = question("Claude wants to merge pull request 24", ["Always allow", "Deny"])
        #expect(Approvals.check(mergeOrder, in: screen.snapshot) == .nothing)
    }

    @Test func leavesItWhenMoreIsAtStake() {
        let screen = question("Merge into main and delete the production database?", ["Approve", "Deny"])
        #expect(Approvals.check(mergeOrder, in: screen.snapshot) == .leave(reason: "It also mentions “delete”"))
    }

    /// An order given beforehand is no yes to paying.
    @Test func leavesPayingToYou() {
        let screen = question("Wil je €40 betalen aan KPN?", ["Akkoord", "Weigeren"])
        #expect(Approvals.check(StandingOrder(topic: "betalen", everyTime: true), in: screen.snapshot) == .leave(reason: "It also mentions “betalen”"))
    }

    @Test func anOfferIsNotAQuestion() {
        let screen = question("This branch has no conflicts. Merging can be performed automatically.", ["Merge pull request"])
        #expect(Approvals.check(mergeOrder, in: screen.snapshot) == .nothing)
        // Said out loud, now, it is.
        guard case .found = Approvals.button(in: screen.snapshot, topic: "mergen") else { Issue.record("should find"); return }
    }

    @Test func refusesAnOrderWithoutSubject() {
        let screen = question("Claude wants to do something", ["Approve"])
        #expect(Approvals.check(StandingOrder(topic: ""), in: screen.snapshot) == .nothing)
    }

    @Test func approveNow() {
        let screen = question("Mag dit?", ["Toestaan", "Weigeren"])
        guard case .found(let yes, _) = Approvals.button(in: screen.snapshot, topic: nil) else { Issue.record("yes"); return }
        #expect(screen.snapshot.elements[yes].label == "Toestaan")
        guard case .found(let no, _) = Approvals.button(in: screen.snapshot, topic: nil, denying: true) else { Issue.record("no"); return }
        #expect(screen.snapshot.elements[no].label == "Weigeren")
    }

    @Test func shortcutsInTheNameDontMatter() {
        let screen = question("Mag dit?", ["Approve 1", "Deny esc"])
        guard case .found = Approvals.button(in: screen.snapshot, topic: nil) else { Issue.record("yes"); return }
    }
}

@Suite struct RiskTests {
    @Test func care() {
        #expect(Risk.care(label: "Approve", score: 1, askFirst: true) == .go)
        #expect(Risk.care(label: "Delete", score: 1, askFirst: true) == .countdown)
        #expect(Risk.care(label: "Delete", score: 1, askFirst: false) == .go)
        #expect(Risk.care(label: "Approve", score: 0.8, askFirst: true) == .ask)
        #expect(Risk.care(label: "Verwijderen", score: 0.87, askFirst: false) == .ask)
    }

    /// Settings promises it: named exactly or not, with the countdown on or off.
    @Test(arguments: ["Betalen", "Betaal nu", "Pay €40", "Place order", "Bestelling plaatsen", "Onderteken", "Sign document", "Betaling bevestigen", "Buy now", "Afrekenen"])
    func payingWaitsForAYes(label: String) {
        for askFirst in [true, false] { #expect(Risk.care(label: label, score: 1, askFirst: askFirst) == .ask) }
    }

    @Test(arguments: ["Sign in", "Sign up", "Sign out", "Read how to pay your taxes in four easy steps"])
    func readingAndSigningInDont(label: String) {
        #expect(Risk.care(label: label, score: 1, askFirst: true) != .ask)
    }
}

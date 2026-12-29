import Foundation
import Testing
@testable import Nib

/// Appointments, reminders, files, repeats and "when that is done", from a sentence.
struct PilotPlanningTests {
    /// Tuesday 29 December 2026, 14:00.
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Amsterdam") ?? .current
        return calendar
    }
    private func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)) ?? .distantPast
    }
    private var now: Date { at(2026, 12, 29, 14) }

    private func agenda(_ sentence: String) -> AgendaRequest? { AgendaPhrase.parse(sentence, now: now, calendar: calendar) }

    @Test func days() {
        func day(_ text: String) -> SpokenDay? {
            var words = SentenceWords(text)
            return SpokenDay.take(from: &words, now: now, calendar: calendar)
        }
        #expect(day("vandaag")?.start == at(2026, 12, 29))
        #expect(day("morgen")?.start == at(2026, 12, 30))
        #expect(day("overmorgen")?.start == at(2026, 12, 31))
        #expect(day("op vrijdag")?.start == at(2027, 1, 1))
        #expect(day("dinsdag")?.start == at(2027, 1, 5))
        #expect(day("volgende week maandag")?.start == at(2027, 1, 4))
        #expect(day("vrijdag volgende week")?.start == at(2027, 1, 8))
        #expect(day("3 maart")?.start == at(2027, 3, 3))
        #expect(day("on march 3rd")?.start == at(2027, 3, 3))
        #expect(day("de 15e")?.start == at(2027, 1, 15))
        #expect(day("over twee weken")?.start == at(2027, 1, 12))
        #expect(day("volgende week").map { [$0.start, $0.end(calendar)] } == [at(2027, 1, 4), at(2027, 1, 11)])
        #expect(day("dit weekend").map { [$0.start, $0.end(calendar)] } == [at(2027, 1, 2), at(2027, 1, 4)])
        #expect(day("vrijdagmiddag")?.part == .afternoon)
        #expect(day("morgen in de ochtend")?.part == .morning)
        #expect(day("de laatste mail") == nil)
    }

    @Test func appointments() {
        #expect(agenda("Zet morgen om 10 uur overleg met Anna in mijn agenda") == .add(title: "Overleg met Anna", start: at(2026, 12, 30, 10), minutes: 60, isAllDay: false))
        #expect(agenda("Zet vrijdag om drie uur een half uur bellen met Jeroen in mijn agenda") == .add(title: "Bellen met Jeroen", start: at(2027, 1, 1, 15), minutes: 30, isAllDay: false))
        #expect(agenda("Plan een overleg met Deloitte op 12 januari van 9 tot 11 uur") == .add(title: "Overleg met Deloitte", start: at(2027, 1, 12, 9), minutes: 120, isAllDay: false))
        #expect(agenda("Maak een afspraak met de tandarts morgenmiddag om half drie") == .add(title: "Afspraak met de tandarts", start: at(2026, 12, 30, 14, 30), minutes: 60, isAllDay: false))
        #expect(agenda("Zet vrijdag vrije dag in mijn agenda") == .add(title: "Vrije dag", start: at(2027, 1, 1), minutes: 1440, isAllDay: true))
        #expect(agenda("Put lunch with Tom in my calendar tomorrow at noon thirty") == .add(title: "Lunch with Tom at noon thirty", start: at(2026, 12, 30), minutes: 1440, isAllDay: true))
        #expect(agenda("Schedule a call with Tom tomorrow at 3 pm for 30 minutes") == .add(title: "Call with Tom", start: at(2026, 12, 30, 15), minutes: 30, isAllDay: false))
        #expect(agenda("Blokkeer donderdag van half twaalf tot een uur voor focus") == .add(title: "Focus", start: at(2026, 12, 31, 11, 30), minutes: 90, isAllDay: false) || agenda("Blokkeer donderdag van half twaalf tot een uur voor focus") == .add(title: "Voor focus", start: at(2026, 12, 31, 11, 30), minutes: 90, isAllDay: false))
        // These need someone who reads the screen.
        for sentence in ["Zet de afspraak uit deze mail in mijn agenda", "Zet dit in mijn agenda", "Plan mijn week", "maak een notitie met melk", "boek een vergaderruimte voor morgen tien uur"] { #expect(agenda(sentence) == nil, "\(sentence)") }
    }

    @Test func whatIsPlanned() {
        #expect(agenda("Wat staat er morgen in mijn agenda?") == .show(from: at(2026, 12, 30), days: 1))
        #expect(agenda("Wat heb ik vandaag") == .show(from: at(2026, 12, 29), days: 1))
        #expect(agenda("Welke afspraken heb ik volgende week") == .show(from: at(2027, 1, 4), days: 7))
        #expect(agenda("What's on my calendar on Friday") == .show(from: at(2027, 1, 1), days: 1))
        #expect(agenda("Hoe ziet mijn dag eruit") == .show(from: at(2026, 12, 29), days: 1))
        #expect(agenda("Wanneer is mijn volgende afspraak") == .next)
        #expect(agenda("Wat staat er in deze mail") == nil)
        #expect(agenda("Wat staat er op mijn boodschappenlijst") == .reminders(list: "boodschappen"))
    }

    @Test func reminders() {
        #expect(agenda("Herinner me morgen aan de offerte") == .remind(text: "Offerte", due: at(2026, 12, 30), hasTime: false, list: nil))
        #expect(agenda("Herinner me er vrijdag om negen uur aan dat ik Jeroen moet bellen") == .remind(text: "Jeroen moet bellen", due: at(2027, 1, 1, 9), hasTime: true, list: nil))
        #expect(agenda("Herinner me over 20 minuten aan de was") == .remind(text: "Was", due: now.addingTimeInterval(1200), hasTime: true, list: nil))
        #expect(agenda("Remind me to call Tom tomorrow at 9") == .remind(text: "Call Tom", due: at(2026, 12, 30, 9), hasTime: true, list: nil))
        #expect(agenda("Zet melk op mijn boodschappenlijst") == .remind(text: "Melk", due: nil, hasTime: false, list: "boodschappen"))
        #expect(agenda("Add milk to my shopping list") == .remind(text: "Milk", due: nil, hasTime: false, list: "shopping"))
        #expect(agenda("Zet wifi uit") == nil)
    }

    @Test func files() {
        func file(_ sentence: String) -> FileRequest? { FilePhrase.parse(sentence, now: now, calendar: calendar) }
        #expect(file("Zoek de offerte van vorige week en vat hem samen") == FileRequest(words: ["offerte"], from: at(2026, 12, 21), until: at(2026, 12, 28), then: .ask("vat hem samen")))
        #expect(file("Open de laatste pdf") == FileRequest(words: [], kind: .pdf, isNewest: true, then: .open))
        #expect(file("Waar staat het contract van Philips") == FileRequest(words: ["contract", "philips"]))
        #expect(file("find the spreadsheet with the budget from last month")?.kind == .sheet)
        #expect(file("Zoek de presentatie over Solaria van gisteren") == FileRequest(words: ["solaria"], kind: .slides, from: at(2026, 12, 28), until: at(2026, 12, 29)))
        for sentence in ["zoek de laatste mail van Anna", "zoek op Wikipedia hoeveel inwoners Rotterdam heeft", "open Word", "open Teams", "zoek op deze pagina naar het contract", "zoek vluchten naar Rome", "open het bestand", "zoek de factuur in Outlook"] { #expect(file(sentence) == nil, "\(sentence)") }
    }

    @Test func againAndAgain() {
        let parser = CommandParser(apps: ["Microsoft Outlook"])
        #expect(parser.parse("Elke werkdag om half negen open Outlook en Teams") == [.repeating(.workdays, hour: 8, minute: 30, [.open("outlook"), .open("teams")])])
        #expect(parser.parse("Iedere maandag en donderdag om vijf uur, vat mijn mail samen") == [.repeating(SpokenRepeat(weekdays: [2, 5]), hour: 17, minute: 0, [.task("Vat mijn mail samen")])])
        #expect(parser.parse("every day at 9 open Slack") == [.repeating(.everyDay, hour: 9, minute: 0, [.open("slack")])])
        #expect(parser.parse("Elke ochtend doe ochtendroutine") == [.repeating(.everyDay, hour: 9, minute: 0, [.task("Doe ochtendroutine")])])
        #expect(parser.parse("Zet alle dagen in deze tabel op groen") == nil)
        #expect(SpokenRepeat.workdays.next(hour: 8, minute: 30, after: at(2027, 1, 1, 10), calendar: calendar) == at(2027, 1, 4, 8, 30))
        #expect(SpokenRepeat.workdays.next(hour: 15, minute: 0, after: now, calendar: calendar) == at(2026, 12, 29, 15))
        #expect(SpokenRepeat(weekdays: [2, 5]).title == "Every Monday and Thursday")
    }

    @Test func whenSomethingHappens() {
        #expect(WhenPhrase("Als Murmur klaar is, zet de actiepunten in Herinneringen").map { [$0.task, "\($0.happening)", "\($0.everyTime)"] } == ["Zet de actiepunten in Herinneringen", "recordingDone", "false"])
        #expect(WhenPhrase("Zet de actiepunten in Herinneringen als Murmur klaar is")?.happening == .recordingDone)
        #expect(WhenPhrase("Elke keer als mijn focustimer afloopt, open Slack").map { $0.happening == .focusDone && $0.everyTime } == true)
        #expect(WhenPhrase("When Claude Code is done, open Terminal")?.happening == .finished("Claude Code"))
        #expect(WhenPhrase("Zodra Claude Code iets vraagt, lees het voor")?.happening == .asks("Claude Code"))
        #expect(WhenPhrase("Als de checks groen zijn, merge dan") == nil)
        #expect(WhenPhrase("Merge deze pull request als alle checks groen zijn") == nil)
        let parser = CommandParser()
        #expect(parser.parse("Geef toestemming om te mergen als dit gevraagd wordt") == [.standingOrder(StandingOrder(topic: "mergen", app: nil, everyTime: false))])
        #expect(parser.parse("Als de timer afloopt, open Slack") == [.whenever(.focusDone, everyTime: false, [.open("slack")])])
    }

    @Test func sectionsOfNib() {
        let parser = CommandParser(apps: ["Mail"])
        #expect(parser.parse("Wat heb ik gemist?") == [.nib(.alerts)])
        #expect(parser.parse("Lees mijn meldingen voor") == [.nib(.alerts)])
        #expect(parser.parse("Open de melding van Claude") == [.nib(.openAlert(["claude"]))])
        #expect(parser.parse("Open wat Claude Code vraagt en lees het voor") == [.nib(.openAlert(["claude"])), .task("Wat wordt hier gevraagd?")])
        #expect(parser.parse("Welke besluiten wachten er in Project Office") == [.nib(.decisions)])
        #expect(parser.parse("Keur het besluit over Solaria goed") == [.nib(.decide(approve: true, about: ["solaria"]))])
        #expect(parser.parse("Draai mijn opdracht Factuur") == [.shortcut("Factuur")])
        #expect(parser.parse("Plak het in het Engels") == [.pasteChanged("Plak het in het Engels")])
        #expect(parser.parse("plak dit") == [.paste(PasteOrder())])
        #expect(PilotPhrase("Draai de laatste taak terug") == .undoTask)
        #expect(PilotPhrase("undo the last task") == .undoTask)
        #expect(PilotPhrase("maak dat ongedaan") == nil)
        #expect(parser.parse("Wat zijn de actiepunten van de laatste opname?") == [.nib(.actionPoints)])
        #expect(parser.parse("Zet de actiepunten in Herinneringen") == nil)
        #expect(parser.parse("Elke werkdag om negen uur lees mijn agenda voor") == [.repeating(.workdays, hour: 9, minute: 0, [.task("Lees mijn agenda voor")])])
    }
}

struct PilotStandingWorkTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Amsterdam") ?? .gmt
        return calendar
    }
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute)) ?? .now }

    @Test func aRepeatMovesOnToTheNextWorkday() throws {
        // Tuesday 29 December 2026.
        var command = try #require(RepeatingCommand(spoken: "", repeats: .workdays, hour: 9, minute: 0, commands: [], now: at(29, 12), calendar: calendar))
        #expect(command.next == at(30, 9))
        command.moveOn(after: at(31, 9), calendar: calendar)
        #expect(calendar.component(.day, from: command.next) == 1)
        command.moveOn(after: command.next, calendar: calendar)
        #expect(calendar.component(.weekday, from: command.next) == 2)
    }

    @Test func anOrderKnowsWhatItWaitsFor() {
        let claude = WhenOrder(spoken: "", happening: .finished("Claude Code"), everyTime: false, commands: [])
        #expect(claude.waits(for: .finished("Claude Code")))
        #expect(!claude.waits(for: .asks("Claude Code")))
        #expect(!claude.waits(for: .finished("Codex")))
        #expect(!claude.waits(for: .recordingDone))
        #expect(WhenOrder(spoken: "", happening: .recordingDone, everyTime: true, commands: []).waits(for: .recordingDone))
        #expect(!WhenOrder(spoken: "", happening: .recordingDone, everyTime: true, commands: [], isOn: false).waits(for: .recordingDone))
    }

    @Test func actionPointsComeOutOfTheNotes() {
        let notes = """
        ## Decisions
        - We gaan door met plan B.
        ## Action items
        - [ ] Anna: offerte sturen, vrijdag
        - [ ] **Jeroen de Wit**: cijfers controleren
        - [ ] Zaal boeken voor 12:30
        - [x] Tom: klaar
        """
        let points = ActionPoint.list(in: notes, from: "Overleg")
        #expect(points.map(\.text) == ["offerte sturen, vrijdag", "cijfers controleren", "Zaal boeken voor 12:30"])
        #expect(points.map(\.owner) == ["Anna", "Jeroen de Wit", nil])
    }

    @Test func momentsOfAModel() throws {
        let moment = try #require(WrittenMoment("2026-12-30 10:05", calendar: calendar))
        #expect(moment == WrittenMoment("2026-12-30T10:05:00", calendar: calendar))
        #expect(moment.date == at(30, 10, 5) && moment.hasTime)
        #expect(WrittenMoment("2026-12-30", calendar: calendar)?.hasTime == false)
        #expect(WrittenMoment("2026-02-31", calendar: calendar) == nil)
        #expect(WrittenMoment("morgen", calendar: calendar) == nil)
    }

    @Test func aTaskGoesBackByItsOwnSteps() throws {
        func step(_ step: AgentStep, _ kind: ElementKind, _ label: String, isOn: Bool? = nil) throws -> RecordedStep {
            var snapshot = ScreenSnapshot()
            snapshot.appName = "System Settings"
            var element = ScreenElement(id: 0, parent: nil, kind: kind, label: label, frame: CGRect(x: 0, y: 0, width: 10, height: 10))
            element.isOn = isOn
            snapshot.elements = [element]
            return try #require(RecordedStep(step, in: AgentView(snapshot: snapshot, table: ScreenTable(snapshot))))
        }
        let request = TaskRequest(sentence: "Zet bluetooth uit")
        let off = try step(.set(1, false), .checkbox, "Bluetooth", isOn: true)
        guard case .steps(let back) = TaskUndo(request, [off]) else { Issue.record("no steps back"); return }
        #expect(back.map(\.action) == [.set(true)])
        #expect(TaskUndo(request, []) == .nothing)
        #expect(TaskUndo(request, [off, try step(.click(.element(1), .single), .button, "Verstuur")]) == .sent)
        guard case .task(let text) = TaskUndo(request, [try step(.click(.element(1), .single), .button, "Archiveer")]) else { Issue.record("no task"); return }
        #expect(text.contains("Archiveer") && text.contains("Zet bluetooth uit"))
    }

    @Test func officeFilesBecomeText() {
        #expect(OfficeText.slides("<?xml version=\"1.0\"?><p:sld><a:p><a:r><a:t>Plan 2027</a:t></a:r></a:p><a:p><a:r><a:t>Groei &amp; </a:t></a:r><a:r><a:t>kosten</a:t></a:r></a:p></p:sld>").contains("Groei & kosten"))
        let sheet = OfficeText.sheet("<sheetData><row r=\"1\"><c r=\"A1\" t=\"s\"><v>0</v></c><c r=\"B1\"><v>12.5</v></c></row><row r=\"2\"><c r=\"A2\" t=\"inlineStr\"><is><t>Totaal</t></is></c></row></sheetData>", shared: "<sst><si><t>Omzet</t></si></sst>")
        #expect(sheet.contains("Omzet") && sheet.contains("12.5") && sheet.contains("Totaal"))
        #expect(sheet.split(separator: "\n").count == 2)
    }
}

@MainActor
struct PilotPlanningStepTests {
    private func loop(_ sentence: String, _ mac: SimMac, _ answer: String) -> AgentLoop {
        let request = TaskRequest(sentence: sentence)
        return AgentLoop(request: request, mind: ScriptedMind(answer), hands: mac, gate: SafetyGate(request: request))
    }

    @Test func aDocumentIsReadAndNotTheScreen() async {
        let request = TaskRequest(sentence: "Wat is het totaalbedrag in dit document?")
        let mind = ScriptedMind(#"answer "€ 1.250""#)
        let loop = AgentLoop(request: request, mind: mind, hands: SimMac.office(), gate: SafetyGate(request: request))
        loop.context.document = AgentDocument(name: "offerte.pdf", text: "Totaal: 1250 euro")
        #expect(await loop.run() == .answer("€ 1.250"))
        #expect(mind.prompts.first?.contains("offerte.pdf") == true && mind.prompts.first?.contains("Totaal: 1250") == true)
    }

    @Test func stepsForTheCalendarAreRead() {
        #expect(PlanLine.parse(#"event "Overleg budget" "2027-01-14 10:30" 45"#) == .event("Overleg budget", start: "2027-01-14 10:30", minutes: 45))
        #expect(PlanLine.parse(#"event "Overleg" "2027-01-14 10:30""#) == .event("Overleg", start: "2027-01-14 10:30", minutes: 60))
        #expect(PlanLine.parse(#"event "Overleg""#) == nil)
        #expect(PlanLine.parse(#"remind "Bel \"Tom\"" "2026-12-30 09:00""#) == .remind(#"Bel "Tom""#, due: "2026-12-30 09:00"))
        #expect(PlanLine.parse(#"remind "Melk""#) == .remind("Melk", due: nil))
        #expect(PlanLine.parse(#"agenda "2026-12-30" 7"#) == .agenda(from: "2026-12-30", days: 7))
        for step in [AgentStep.event("A b", start: "2027-01-14 10:30", minutes: 45), .remind("x", due: nil), .agenda(from: "2026-12-30", days: 2)] {
            #expect(PlanLine.line(for: step).flatMap(PlanLine.parse) == step)
        }
    }

    @Test func anAppointmentWaitsForAYesAndAReminderDoesNot() async {
        let mac = SimMac.office()
        let result = await loop("Zet het overleg in mijn agenda en herinner me eraan", mac, #"event "Overleg" "2027-01-14 10:30" 60"# + "\n" + #"remind "Overleg voorbereiden" "2027-01-13 09:00""# + "\n" + #"done "Staat erin""#).run()
        #expect(result.isGood)
        #expect(mac.confirmed.count == 1)
        #expect(mac.state["eventSaved"] == "Overleg 14-01-2027 10:30")
        #expect(mac.state["reminders"] == "Overleg voorbereiden")
    }

    @Test func withoutAYesNothingIsAdded() async {
        let mac = SimMac.office()
        mac.saysYes = false
        let result = await loop("Zet het overleg in mijn agenda", mac, #"event "Overleg" "2027-01-14 10:30" 60"#).run()
        #expect(!result.isGood)
        #expect(mac.state["eventSaved"] == nil)
    }

    @Test func aQuestionAddsNothing() {
        let gate = SafetyGate(request: TaskRequest(sentence: "Wat staat er morgen in mijn agenda?"))
        guard case .refuse = gate.check(.remind("x", due: nil), in: AgentView()) else { Issue.record("not refused"); return }
    }
}

/// A model server refuses a grammar with one wrong quote, and then no task works at all.
struct PlanGrammarTests {
    /// The names a rule uses, or nil when a quote or bracket doesn't close.
    private static func names(in rule: String) -> Set<String>? {
        var found: Set<String> = [], name = "", depth = 0
        var rest = Substring(rule)
        func isName(_ character: Character) -> Bool { character.isLetter || character == "-" || (!name.isEmpty && character.isNumber) }
        while let character = rest.popFirst() {
            if isName(character) { name.append(character); continue }
            if !name.isEmpty { found.insert(name); name = "" }
            switch character {
            case "\"", "[":
                let end: Character = character == "[" ? "]" : "\""
                var isEmpty = true
                while true {
                    guard let next = rest.popFirst() else { return nil }
                    if next == end { break }
                    if next == "\\", rest.popFirst() == nil { return nil }
                    isEmpty = false
                }
                // Nothing between two quotes is a quote that went missing.
                if isEmpty { return nil }
            case "{":
                guard let end = rest.firstIndex(of: "}"), rest[..<end].allSatisfy({ $0.isNumber || $0 == "," }) else { return nil }
                rest = rest[rest.index(after: end)...]
            case "(": depth += 1
            case ")":
                depth -= 1
                if depth < 0 { return nil }
            case " ", "|", "?", "*", "+": break
            default: return nil
            }
        }
        if !name.isEmpty { found.insert(name) }
        return depth == 0 ? found : nil
    }

    @Test(arguments: [(1, false), (3, true), (6, false), (12, true)]) func everyRuleHoldsTogether(lines: Int, spots: Bool) throws {
        let rules = PlanLine.grammar(maxLines: lines, allowsSpots: spots).split(separator: "\n").map { $0.components(separatedBy: " ::= ") }
        #expect(rules.allSatisfy { $0.count == 2 })
        let known = Set(rules.map { $0[0].trimmingCharacters(in: .whitespaces) })
        for rule in rules {
            let used = try #require(Self.names(in: rule[1]), "\(rule[0]) doesn't close: \(rule[1])")
            #expect(used.isSubset(of: known), "\(rule[0]) uses \(used.subtracting(known))")
        }
    }

    @Test func aLostQuoteIsNoticed() {
        #expect(Self.names(in: #""" date """#) == nil)
        #expect(Self.names(in: #""\"" date "\"""#) == ["date"])
        #expect(Self.names(in: #""open " text"#) == ["text"])
        #expect(Self.names(in: #"("up" | "down""#) == nil)
    }
}

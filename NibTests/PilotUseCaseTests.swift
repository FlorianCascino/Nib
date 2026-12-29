import Foundation
import Testing
@testable import Nib

/// A wide range of things people say, and where each must end up. The ones at the top of
/// each list are Florian's own.
struct PilotUseCaseTests {
    private static let apps = ["Mail", "Safari", "Google Chrome", "Microsoft Teams", "Microsoft Word", "Microsoft PowerPoint", "Slack", "Finder", "Notes", "Calendar", "System Settings", "Figma", "Terminal", "Spotify"]
    private static let weekly = Routine(name: "weekrapport", request: TaskRequest(text: "maak het weekrapport"), steps: [])

    private func route(_ sentence: String) -> PilotRoute { PilotRoute(sentence, parser: CommandParser(apps: Self.apps), routines: [Self.weekly]) }

    @Test(arguments: [
        "druk op approve", "geef toestemming om te mergen als dit gevraagd wordt", "klik op het vinkje om half vier", "muis naar links", "scroll omlaag", "scroll naar beneden", "klik op opslaan",
        "open Teams", "open Google Chrome", "ga naar Slack", "druk op enter", "toets command s", "druk op escape", "typ hallo allemaal", "toon nummers", "toon raster", "klik", "dubbelklik", "rechtermuisknop",
        "vertaal dit naar het Engels", "maak dit formeler", "maak deze tekst korter", "schrijf een vriendelijke afwijzing", "zet wifi uit", "turn on dark mode", "accepteer de uitnodiging", "open Chrome en dan druk op command L", "kopieer", "plak", "ongedaan maken", "nummer 5", "ja", "nee", "stop", "menu exporteren",
        "klik op het tweede vinkje", "klik op annuleren in Teams", "druk drie keer op tab", "klik over tien minuten op verstuur",
        "press approve", "click save", "scroll down", "open Slack", "press command shift 4", "type hello world", "undo", "show numbers", "double click on report", "translate this to Dutch", "yes", "mouse left",
        "click save at half past three", "approve it when it asks to merge", "click the second checkbox",
    ])
    func rulesHandle(sentence: String) {
        guard case .commands = route(sentence) else { Issue.record("“\(sentence)” went to \(route(sentence))"); return }
    }

    @Test(arguments: [
        "zoek de laatste mail van Anna en zet de afspraak in mijn agenda", "zet de afspraak uit deze mail in mijn agenda", "maak een notitie met melk, brood en eieren", "stuur Tom een bericht dat ik later ben",
        "zeg tegen Tom in Teams dat de cijfers vanmiddag komen", "zoek op Wikipedia hoeveel inwoners Rotterdam heeft", "verplaats alle pdf's uit Downloads naar Documenten", "hernoem dit bestand naar rapport 2027",
        "vul dit formulier in met mijn gegevens", "zet de tekst in deze presentatie op 24 punten", "maak de titel vet", "archiveer alle nieuwsbrieven", "sluit alle tabbladen behalve deze",
        "maak een map Project X op mijn bureaublad", "boek een vergaderruimte voor morgen tien uur", "exporteer deze dia's als pdf en mail ze naar Anna",
        "stuur Anna een antwoord dat donderdag 10:30 goed is", "open http://example.com/info.html en zoek uit hoe laat de trein naar Utrecht vertrekt", "open de mail van Anna en vat hem samen",
        "find the KPN bill and tell me the amount", "reply to Anna that Thursday works", "create a folder called Invoices", "rename this file to final report", "make a table with three columns",
        "add milk to my shopping list", "search for flights to Rome next weekend", "put this in a new note", "beantwoord deze mail kort en vriendelijk", "schrijf in Notes dat ik morgen bel", "maak hier een grafiek van",
    ])
    func modelsHandle(sentence: String) {
        guard case .task(let request) = route(sentence) else { Issue.record("“\(sentence)” went to \(route(sentence))"); return }
        #expect(request.mode == .act)
        #expect(!request.isQuestion, "“\(sentence)” isn't a question")
    }

    @Test(arguments: [
        "wat staat er in deze mail", "vat deze pagina samen", "hoeveel is mijn factuur van KPN", "welke afspraken heb ik morgen", "wie heeft dit document het laatst bewerkt", "wanneer vertrekt mijn trein", "leg deze foutmelding uit",
        "staat er nog iets open in deze lijst?", "what does this error mean", "summarise this page", "how much was the bill", "which meetings do I have tomorrow", "who sent this", "explain this chart",
    ])
    func questionsAreQuestions(sentence: String) {
        guard case .task(let request) = route(sentence) else { Issue.record("“\(sentence)” went to \(route(sentence))"); return }
        #expect(request.isQuestion)
    }

    @Test(arguments: [
        "laat zien waar ik de donkere modus aanzet", "waar vind ik de instelling voor meldingen", "hoe zet ik een voettekst in Word", "wijs aan waar ik moet klikken om te exporteren", "hoe moet ik dit filteren", "waar zit de knop om te delen",
        "show me where to turn on dark mode", "how do I add a footer", "where can I find the export button", "teach me how to make a pivot table",
    ])
    func lessonsPointAndNeverPress(sentence: String) {
        guard case .task(let request) = route(sentence) else { Issue.record("“\(sentence)” went to \(route(sentence))"); return }
        #expect(request.mode == .show)
    }

    @Test(arguments: ["om vier uur vat mijn mail samen", "over tien minuten, stuur Tom een bericht dat ik er ben", "at four o'clock summarise my mail", "in ten minutes, tell Tom I am here"])
    func tasksForLater(sentence: String) {
        guard case .commands(let commands) = route(sentence), case .schedule(_, let later)? = commands.first, case .task? = later.first else { Issue.record("“\(sentence)” went to \(route(sentence))"); return }
    }

    @Test(arguments: ["bewaar dit als maandagochtend", "doe weekrapport", "onthoud dat Anna mijn collega is", "doe dat nog een keer", "remember that Anna is my colleague", "keep this as morning round"])
    func aboutPilotItself(sentence: String) {
        guard case .phrase = route(sentence) else { Issue.record("“\(sentence)” went to \(route(sentence))"); return }
    }

    @Test func aCoughDoesNothing() {
        for sentence in ["", "uh", "hm", "eh."] { #expect(route(sentence) == .nothing, "\(sentence)") }
    }

    @Test func callingNibByNameChangesNothing() {
        for sentence in ["klik op opslaan", "vat deze pagina samen", "open Slack"] {
            let plain = route(sentence), named = route("Hey Nib, " + sentence)
            switch (plain, named) {
            case (.commands(let a), .commands(let b)): #expect(a == b)
            case (.task(let a), .task(let b)): #expect(a.text == b.text && a.mode == b.mode && a.isQuestion == b.isQuestion)
            default: Issue.record("\(sentence)")
            }
        }
    }
}


struct AgreeingTests {
    @Test(arguments: ["Ja", "ja graag", "Oké, prima", "doe maar", "ja, doe maar", "Yes please", "sure"])
    func yes(_ text: String) { #expect(SpokenText.agrees(text)) }

    @Test(arguments: ["doe maar niet", "Ja maar wacht even", "ok wait", "nee doe maar niet", "doe het niet", "yes but not now", "misschien", "", "don't do it", "nee, doe maar"])
    func notYes(_ text: String) { #expect(!SpokenText.agrees(text)) }
}

struct LanguageTests {
    @Test(arguments: ["Hoeveel inwoners heeft Rotterdam?", "zet de muziek aan", "Archiveer nieuwsbrieven", "Wanneer vertrekt de trein", "maak een map"])
    func dutch(_ text: String) { #expect(SpokenLanguage.isDutch(text)) }

    @Test(arguments: ["Archive every newsletter", "How many people live in Rotterdam?", "turn on dark mode", "Make a folder", "play something"])
    func english(_ text: String) { #expect(!SpokenLanguage.isDutch(text)) }
}

/// Nib's own sections and the Mac's knobs, at once and without a model.
struct DirectPhraseTests {
    private let parser = CommandParser(apps: ["Google Chrome", "Mail", "Microsoft PowerPoint", "Murmur", "Spotify", "Microsoft Excel"])

    @Test(arguments: [
        ("Focus 25 minuten", NibRequest.focus(minutes: 25)), ("Start een focustimer van 25 minuten", .focus(minutes: 25)), ("focus", .focus(minutes: nil)), ("Zet de timer op een half uur", .focus(minutes: 30)),
        ("start a focus session for 50 minutes", .focus(minutes: 50)), ("Focus anderhalf uur", .focus(minutes: 90)), ("Stop de timer", .stopTimer), ("pauzeer de focustimer", .pauseTimer), ("hervat de timer", .resumeTimer),
        ("neem een pauze van 10 minuten", .rest(minutes: 10)), ("Houd mijn Mac wakker", .stayAwake(minutes: nil)), ("hou de mac twee uur wakker", .stayAwake(minutes: 120)), ("keep my mac awake for an hour", .stayAwake(minutes: 60)),
        ("houd mijn Mac niet meer wakker", .letSleep), ("start een opname", .record), ("Start een opname in Murmur", .record), ("stop de opname", .stopRecording), ("neem deze vergadering op", .record),
        ("plak het vorige item", .paste(1)), ("plak het derde item", .paste(2)), ("Plak wat ik uit Excel kopieerde", .pasteAbout(["excel"])), ("plak wat ik net gekopieerd had", .paste(1)),
    ])
    func sections(_ sentence: String, _ request: NibRequest) { #expect(parser.parse(sentence) == [.nib(request)], "\(sentence)") }

    @Test(arguments: [
        ("Zet het volume op 50", MacAction.volume(50)), ("volume dertig procent", .volume(30)), ("zet het geluid harder", .louder(true)), ("zachter", .louder(false)), ("Zet het geluid uit", .mute(true)), ("geluid aan", .mute(false)), ("mute", .mute(true)),
        ("pauzeer de muziek", .media(.playPause)), ("volgend nummer", .media(.next)), ("previous song", .media(.previous)), ("speel de muziek verder", .media(.playPause)),
        ("Zet de donkere modus aan", .darkMode(true)), ("dark mode off", .darkMode(false)), ("zet wifi uit", .wifi(false)),
        ("zet dit venster links", .window(.left)), ("venster naar rechts", .window(.right)), ("maximaliseer dit venster", .window(.full)), ("zet het venster op het andere scherm", .window(.otherScreen)),
        ("maak een schermfoto", .screenshot(isPart: false)), ("screenshot van een deel van het scherm", .screenshot(isPart: true)), ("vergrendel mijn Mac", .lock),
    ])
    func knobs(_ sentence: String, _ action: MacAction) { #expect(parser.parse(sentence) == [.mac(action)], "\(sentence)") }

    @Test func untilATime() {
        let now = Calendar.current.date(bySettingHour: 14, minute: 0, second: 0, of: .now) ?? .now
        #expect(DirectPhrase.parse(SpokenText.words("houd mijn mac wakker tot vijf uur"), now: now) == .nib(.stayAwake(minutes: 180)))
        #expect(DirectPhrase.parse(SpokenText.words("focus tot half vier"), now: now) == .nib(.focus(minutes: 90)))
    }

    @Test func laterToo() {
        #expect(parser.parse("Om drie uur focus 25 minuten").map { commands in if case .schedule(_, [.nib(.focus(minutes: 25))]) = commands[0] { true } else { false } } == true)
        #expect(parser.parse("Zet het geluid uit en dan open Mail") == [.mac(.mute(true)), .open("mail")])
    }

    @Test func foldersSlidesAndUndo() {
        #expect(parser.parse("open mijn downloads") == [.open("~/Downloads")])
        #expect(parser.parse("ga naar de map documenten") == [.open("~/Documents")])
        #expect(parser.parse("ga naar de vorige dia") == [.press(KeyPress(key: "pageUp"), times: 1)])
        #expect(parser.parse("volgende slide") == [.press(KeyPress(key: "pageDown"), times: 1)])
        for sentence in ["maak dit ongedaan", "Maak dat ongedaan", "undo this"] { #expect(parser.parse(sentence) == [.press(KeyPress(key: "z", modifiers: [.command]), times: 1)], "\(sentence)") }
        #expect(parser.parse("Maak dit korter") == [.write("Maak dit korter")])
    }

    /// Nearly the same words, about something else.
    @Test(arguments: ["Zet het geluid uit in die video", "Stuur Anna de opname van gisteren", "Zoek een venster voor de keuken op Marktplaats", "Maak een schermfoto en mail die naar Anna", "Wat is het volume van een bol", "Zet de timer in mijn presentatie op pagina 3",
                      "Zoek het vorige nummer van dat tijdschrift", "Focus on the second paragraph and rewrite it", "Plak de tabel uit het rapport in mijn mail", "Welke app gebruikt de meeste stroom", "Zet de lunchpauze in mijn agenda"])
    func otherThings(_ sentence: String) {
        for command in parser.parse(sentence) ?? [] {
            switch command {
            case .nib, .mac: Issue.record("\(sentence) → \(command)")
            default: break
            }
        }
    }
}

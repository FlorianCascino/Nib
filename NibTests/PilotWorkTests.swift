import Foundation
import Testing
@testable import Nib

@Suite("Pilot in Word, PowerPoint, Excel and Figma")
struct PilotWorkTests {
    private func rules(_ sentence: String, _ app: WorkApp) -> [WorkOrder]? { WorkPhrase.parse(sentence, in: app) }

    @Test(arguments: [
        ("Nieuwe slide", WorkOrder(.slide, "this", [""])),
        ("Voeg een slide toe", WorkOrder(.slide, "this", [""])),
        ("Maak een nieuwe slide met de titel Planning", WorkOrder(.slide, "this", ["Planning"])),
        ("Voeg aan het einde een slide toe met als titel volgende stappen", WorkOrder(.slide, "end", ["Volgende stappen"])),
        ("Nieuwe dia met de titel planning en de punten start in maart, bouw en oplevering", WorkOrder(.slide, "this", ["Planning", "Start in maart", "Bouw", "Oplevering"])),
        ("Add a new slide called next steps", WorkOrder(.slide, "this", ["Next steps"])),
        ("Ga naar slide vijf", WorkOrder(.go, "5")),
        ("Ga naar de laatste slide", WorkOrder(.go, "last")),
        ("Volgende slide", WorkOrder(.go, "next")),
        ("Vorige dia", WorkOrder(.go, "previous")),
        ("Verwijder deze slide", WorkOrder(.delete, "this")),
        ("Gooi slide 3 weg", WorkOrder(.delete, "3")),
        ("Haal de derde slide weg", WorkOrder(.delete, "3")),
        ("Dupliceer deze slide", WorkOrder(.copy, "this")),
        ("Maak een kopie van slide 4", WorkOrder(.copy, "4")),
        ("Verplaats deze slide naar het begin", WorkOrder(.move, "this first")),
        ("Zet slide 5 op plek 2", WorkOrder(.move, "5 2")),
        ("Zet deze slide achteraan", WorkOrder(.move, "this end")),
        ("Zet deze slide na slide 4", WorkOrder(.move, "this after 4")),
        ("Verander de titel in Planning 2027", WorkOrder(.title, "this", ["Planning 2027"])),
        ("Zet als titel resultaten van het onderzoek", WorkOrder(.title, "this", ["Resultaten van het onderzoek"])),
        ("Noem deze slide risico's en kansen", WorkOrder(.title, "this", ["Risico's en kansen"])),
        ("Change the title to Budget overview", WorkOrder(.title, "this", ["Budget overview"])),
        ("De titel moet Vooruitblik zijn", WorkOrder(.title, "this", ["Vooruitblik"])),
        ("Zet in de notities dat ik hier even pauzeer", WorkOrder(.notes, "this", ["Ik hier even pauzeer"])),
        ("Notities: niet vergeten de cijfers te noemen", WorkOrder(.notes, "this", ["Niet vergeten de cijfers te noemen"])),
        ("Voeg een punt toe: levertijd", WorkOrder(.add, "this", ["Levertijd"])),
        ("Voeg de punten prijs, levertijd en service toe", WorkOrder(.add, "this", ["Prijs", "Levertijd", "Service"])),
        ("Start de presentatie", WorkOrder(.present, "1")),
        ("Start de presentatie vanaf deze slide", WorkOrder(.present, "this")),
        ("Stop de presentatie", WorkOrder(.present, "stop")),
        ("Hoeveel slides heeft deze presentatie?", WorkOrder(.count, "slides")),
        ("Verberg deze slide", WorkOrder(.hide, "this")),
        ("Lijn dit links uit", WorkOrder(.align, "left")),
        ("Centreer de tekst", WorkOrder(.align, "center")),
        ("Verdeel ze gelijk", WorkOrder(.align, "spread horizontal")),
        ("Lettergrootte 24", WorkOrder(.size, "24")),
        ("Maak de tekst groter", WorkOrder(.size, "up")),
        ("Maak dit rood", WorkOrder(.colour, "selection red")),
        ("Zet het lettertype op Arial", WorkOrder(.font, "", ["Arial"])),
        ("Vervang 2026 door 2027 in de hele presentatie", WorkOrder(.replace, "", ["2026", "2027"])),
    ])
    func powerpoint(_ sentence: String, _ order: WorkOrder) { #expect(rules(sentence, .powerpoint) == [order]) }

    @Test(arguments: ["Maak vijf slides over duurzaam inkopen", "Maak een slide met drie punten over de planning", "Maak de titel korter", "Vat deze presentatie samen", "Geef elke slide een betere titel", "Maak een slide over de risico's",
                      "Vertaal deze slide naar het Engels", "Schrijf bij alle slides sprekersnotities", "Maak een agenda slide van de titels", "Verander de titel in iets pakkenders", "Waar gaat slide 3 over?"])
    func powerpointNeedsThought(_ sentence: String) { #expect(rules(sentence, .powerpoint) == nil) }

    @Test(arguments: [
        ("Maak dit een kop", WorkOrder(.style, "selection heading1")),
        ("Maak hier kop 2 van", WorkOrder(.style, "selection heading2")),
        ("Maak hier een tussenkop van", WorkOrder(.style, "selection heading2")),
        ("Zet dit als titel", WorkOrder(.style, "selection title")),
        ("Maak hier gewone tekst van", WorkOrder(.style, "selection normal")),
        ("Zet dit in bullets", WorkOrder(.style, "selection bullets")),
        ("Voeg een kop toe: aanpak", WorkOrder(.heading, "here 1", ["Aanpak"])),
        ("Nieuw hoofdstuk aanpak en planning", WorkOrder(.heading, "here 1", ["Aanpak en planning"])),
        ("Voeg een tussenkop toe: budget", WorkOrder(.heading, "here 2", ["Budget"])),
        ("Zet een opmerking bij deze zin: klopt dit nog?", WorkOrder(.comment, "selection", ["Klopt dit nog"])),
        ("Voeg een opmerking toe dat de cijfers nog moeten kloppen", WorkOrder(.comment, "selection", ["De cijfers nog moeten kloppen"])),
        ("Add a comment saying please check this", WorkOrder(.comment, "selection", ["Please check this"])),
        ("Hoeveel woorden heeft dit document?", WorkOrder(.count, "words")),
        ("Hoeveel pagina's zijn het", WorkOrder(.count, "pages")),
        ("Zet wijzigingen bijhouden aan", WorkOrder(.track, "on")),
        ("Zet wijzigingen bijhouden uit", WorkOrder(.track, "off")),
        ("Turn off track changes", WorkOrder(.track, "off")),
        ("Accepteer alle wijzigingen", WorkOrder(.track, "accept")),
        ("Voeg een inhoudsopgave toe", WorkOrder(.contents, "0")),
        ("Werk de inhoudsopgave bij", WorkOrder(.contents, "update")),
        ("Nieuwe pagina", WorkOrder(.break, "here")),
        ("Voeg een pagina-einde in", WorkOrder(.break, "here")),
        ("Ga naar het einde van het document", WorkOrder(.go, "end")),
        ("Ga naar pagina 4", WorkOrder(.go, "page 4")),
        ("Ga naar het hoofdstuk planning", WorkOrder(.go, "heading", ["planning"])),
        ("Voeg een tabel toe van drie bij twee", WorkOrder(.table, "here", [" | | ", " | | "])),
        ("Maak een tabel met 2 kolommen en 3 rijen", WorkOrder(.table, "here", [" | ", " | ", " | "])),
        ("Vervang opdrachtgever door klant", WorkOrder(.replace, "", ["opdrachtgever", "klant"])),
        ("Vervang overal 2026 door 2027", WorkOrder(.replace, "", ["2026", "2027"])),
        ("Lettergrootte 11", WorkOrder(.size, "11")),
    ])
    func word(_ sentence: String, _ order: WorkOrder) { #expect(rules(sentence, .word) == [order]) }

    @Test(arguments: ["Schrijf een inleiding onder de kop aanpak", "Zet opmerkingen bij alles wat onduidelijk is", "Vat dit document samen", "Maak hier een opsomming van", "Maak een tabel van de afspraken", "Vervang deze zin door iets korters", "Maak dit korter"])
    func wordNeedsThought(_ sentence: String) { #expect(rules(sentence, .word) == nil) }

    @Test(arguments: [
        ("Zet 500 in B4", WorkOrder(.cell, "B4", ["500"])),
        ("Zet vijfhonderd in cel b 4", WorkOrder(.cell, "B4", ["500"])),
        ("Vul in B4 omzet in", WorkOrder(.cell, "B4", ["omzet"])),
        ("B4 is 12", WorkOrder(.cell, "B4", ["12"])),
        ("Put total in A10", WorkOrder(.cell, "A10", ["total"])),
        ("Zet de som van B2 tot B9 in B10", WorkOrder(.total, "B2:B9 SUM B10")),
        ("Zet het totaal in B10", WorkOrder(.total, "above SUM B10")),
        ("Tel kolom B op", WorkOrder(.total, "B:B SUM")),
        ("Zet het gemiddelde onder kolom C", WorkOrder(.total, "C:C AVERAGE")),
        ("Zet hieronder het totaal", WorkOrder(.total, "selection SUM")),
        ("Tel dit op", WorkOrder(.total, "selection SUM")),
        ("Wat is het totaal van kolom B?", WorkOrder(.count, "B:B SUM")),
        ("Wat is het gemiddelde van omzet?", WorkOrder(.count, "? AVERAGE", ["omzet"])),
        ("Sorteer op kolom B", WorkOrder(.sort, "B up")),
        ("Sorteer kolom B aflopend", WorkOrder(.sort, "B down")),
        ("Sorteer op omzet van hoog naar laag", WorkOrder(.sort, "? down", ["omzet"])),
        ("Sort by date descending", WorkOrder(.sort, "? down", ["date"])),
        ("Filter kolom C op open", WorkOrder(.filter, "C", ["open"])),
        ("Filter status op afgerond", WorkOrder(.filter, "?", ["afgerond", "status"])),
        ("Laat alleen open zien in kolom status", WorkOrder(.filter, "?", ["open", "status"])),
        ("Filter omzet op meer dan 100", WorkOrder(.filter, "?", [">100", "omzet"])),
        ("Haal het filter weg", WorkOrder(.filter, "off")),
        ("Voeg een rij toe", WorkOrder(.insert, "row selection")),
        ("Voeg een rij toe boven rij 5", WorkOrder(.insert, "row 5")),
        ("Voeg hieronder een rij toe", WorkOrder(.insert, "row below")),
        ("Verwijder rij 7", WorkOrder(.delete, "row 7")),
        ("Verwijder kolom D", WorkOrder(.delete, "column D")),
        ("Verwijder deze rij", WorkOrder(.delete, "row selection")),
        ("Zet de bovenste rij vast", WorkOrder(.freeze, "row")),
        ("Maak de kolommen passend", WorkOrder(.width)),
        ("Ga naar cel B12", WorkOrder(.go, "B12")),
        ("Nieuw werkblad", WorkOrder(.sheet, "new", [""])),
        ("Voeg een werkblad toe genaamd overzicht", WorkOrder(.sheet, "new", ["overzicht"])),
        ("Ga naar het werkblad planning", WorkOrder(.sheet, "", ["planning"])),
        ("Noem dit werkblad begroting", WorkOrder(.sheet, "name", ["begroting"])),
        ("Maak hier een staafgrafiek van", WorkOrder(.chart, "column selection")),
        ("Maak een lijngrafiek van A1 tot B6", WorkOrder(.chart, "line A1:B6")),
        ("Maak een cirkeldiagram van deze cijfers", WorkOrder(.chart, "pie selection")),
        ("Maak hier euro's van", WorkOrder(.format, "selection euro")),
        ("Zet kolom B als percentage", WorkOrder(.format, "B:B percent")),
        ("Trek de formule door", WorkOrder(.fill, "down")),
        ("Kopieer dit naar beneden", WorkOrder(.fill, "down")),
        ("Kleur alles boven 100 in kolom B groen", WorkOrder(.mark, "B:B green", [">100"])),
        ("Maak hier een tabel van", WorkOrder(.table, "selection")),
        ("Vervang nee door ja", WorkOrder(.replace, "", ["nee", "ja"])),
    ])
    func excel(_ sentence: String, _ order: WorkOrder) { #expect(rules(sentence, .excel) == [order]) }

    @Test(arguments: ["Welke maand had de hoogste omzet?", "Maak een kolom met de groei ten opzichte van vorig jaar", "Voeg een kolom toe met het verschil tussen B en C", "Maak een grafiek van de omzet per maand", "Zet de omzet keer 1,21 in kolom D", "Wat valt op aan deze cijfers?", "Tel op per klant"])
    func excelNeedsThought(_ sentence: String) { #expect(rules(sentence, .excel) == nil) }

    @Test(arguments: [
        ("Plaats een sticky met betere zoekfunctie", WorkOrder(.sticky, "", ["Betere zoekfunctie"])),
        ("Maak een gele sticky met daarop prijs en levertijd", WorkOrder(.sticky, "yellow", ["Prijs en levertijd"])),
        ("Sticky: klant wil sneller antwoord", WorkOrder(.sticky, "", ["Klant wil sneller antwoord"])),
        ("Drie stickies: prijs, levertijd en service", WorkOrder(.sticky, "", ["Prijs", "Levertijd", "Service"])),
        ("Maak stickies met prijs, levertijd en service", WorkOrder(.sticky, "", ["Prijs", "Levertijd", "Service"])),
        ("Zet prijs, levertijd en service op losse stickies", WorkOrder(.sticky, "", ["Prijs", "Levertijd", "Service"])),
        ("Plak een geeltje met niet vergeten", WorkOrder(.sticky, "", ["Niet vergeten"])),
        ("Add a sticky saying check with legal", WorkOrder(.sticky, "", ["Check with legal"])),
        ("Zet wat ik gekopieerd heb op stickies", WorkOrder(.sticky, "copied")),
        ("Maak van elke gekopieerde regel een sticky", WorkOrder(.sticky, "copied")),
        ("Nieuwe sticky", WorkOrder(.sticky, "", [""])),
        ("Maak deze stickies groen", WorkOrder(.colour, "selection green")),
        ("Zet deze in een sectie genaamd kansen", WorkOrder(.group, "selection", ["Kansen"])),
        ("Maak een sectie risico's", WorkOrder(.section, "", ["Risico's"])),
        ("Zet de stickies netjes in een raster", WorkOrder(.tidy, "selection")),
        ("Teken een flow: aanmelden, bevestigen, klaar", WorkOrder(.flow, "", ["Aanmelden", "Bevestigen", "Klaar"])),
        ("Maak een flow van start naar kassa naar bedankt", WorkOrder(.flow, "", ["Start", "Kassa", "Bedankt"])),
        ("Verwijder deze stickies", WorkOrder(.delete, "selection")),
    ])
    func figma(_ sentence: String, _ order: WorkOrder) { #expect(rules(sentence, .figma) == [order]) }

    @Test(arguments: ["Bedenk tien ideeën voor een betere onboarding", "Maak tien stickies met ideeën voor een betere onboarding", "Groepeer deze stickies op thema", "Vat deze stickies samen", "Maak stickies over de voordelen van thuiswerken",
                      "Brainstorm over namen voor de app", "Maak een flow van het inlogproces", "Schets een inlogscherm", "Vertaal deze stickies naar het Engels"])
    func figmaNeedsThought(_ sentence: String) { #expect(rules(sentence, .figma) == nil) }

    @Test func namesTheApp() {
        #expect(WorkApp.named(in: "Maak in PowerPoint vijf slides over inkopen")?.app == .powerpoint)
        #expect(WorkApp.named(in: "Maak in PowerPoint vijf slides over inkopen")?.rest == "Maak vijf slides over inkopen")
        #expect(WorkApp.named(in: "Zet in FigJam drie stickies: a, b en c")?.app == .figma)
        #expect(WorkApp.named(in: "Schrijf een prompt voor een inlogscherm in Figma Make") == nil)
        #expect(WorkApp.opened(in: "Open Excel en zet 500 in B4")?.rest == "zet 500 in B4")
        #expect(WorkApp.named(in: "Vat dit in een paar woorden samen") == nil)
    }

    @Test func readsLines() {
        #expect(WorkLanguage.parse("slide end \"Planning\" \"Start in maart\" \"Klaar\"", in: .powerpoint) == WorkOrder(.slide, "end", ["Planning", "Start in maart", "Klaar"]))
        #expect(WorkLanguage.parse("- cell B4 \"=SUM(B1:B3)\"", in: .excel) == WorkOrder(.cell, "B4", ["=SUM(B1:B3)"]))
        #expect(WorkLanguage.parse("calc \"=SUMIF(A2:A9,\\\"Jan\\\",B2:B9)\"", in: .excel)?.texts == ["=SUMIF(A2:A9,\"Jan\",B2:B9)"])
        #expect(WorkLanguage.parse("heading 12 2 \"Aanpak\"", in: .word) == WorkOrder(.heading, "12 2", ["Aanpak"]))
        #expect(WorkLanguage.parse("sticky yellow \"a\" \"b\"", in: .figma) == WorkOrder(.sticky, "yellow", ["a", "b"]))
        #expect(WorkLanguage.parse("done Klaar", in: .word) == WorkOrder(.done, "", ["Klaar"]))
        #expect(WorkLanguage.parse("hands", in: .word) == WorkOrder(.hands))
        // A word of another app, a place that isn't one, and a text that is missing.
        #expect(WorkLanguage.parse("cell B4 \"5\"", in: .word) == nil)
        #expect(WorkLanguage.parse("cell somewhere \"5\"", in: .excel) == nil)
        #expect(WorkLanguage.parse("title 3", in: .powerpoint) == nil)
    }

    @Test(arguments: WorkApp.allCases) func everyExampleIsValid(_ app: WorkApp) {
        for word in WorkLanguage.words(app) { #expect(WorkLanguage.parse(word.example, in: app) != nil, "\(app): \(word.example)") }
    }

    @Test func plainNumbers() {
        #expect(ExcelNumber.plain("1,2E+4") == "12000")
        #expect(ExcelNumber.plain("B9: 1.5125E+5") == "B9: 151250")
        #expect(ExcelNumber.plain("2.5E-3") == "0.0025")
        #expect(ExcelNumber.plain("ABE+4 en 12") == "ABE+4 en 12")
    }

    @Test func copiedLines() {
        #expect(WorkPhrase.lines(of: "- Prijs\n\n• Levering\n3. Service\n[ ] Bellen") == ["Prijs", "Levering", "Service", "Bellen"])
        #expect(WorkPhrase.lines(of: "prijs; levering ;service") == ["prijs", "levering", "service"])
        #expect(WorkPhrase.lines(of: "Eén zin, met een komma.") == ["Eén zin, met een komma."])
    }

    @Test func readsAWindow() {
        var snapshot = ScreenSnapshot()
        let box = CGRect(x: 0, y: 0, width: 10, height: 10)
        snapshot.elements = [
            ScreenElement(id: 0, kind: .button, label: "Een lange knop die niets met de tekst te maken heeft", frame: box), ScreenElement(id: 1, kind: .text, label: "Menu", frame: box),
            ScreenElement(id: 2, kind: .text, label: "De omzet steeg met 12%.", frame: box), ScreenElement(id: 3, kind: .text, label: "De omzet steeg met 12%.", frame: box),
        ]
        #expect(WorkRoute.readable(snapshot) == "De omzet steeg met 12%.")
    }

}

/// A document that only exists here.
@MainActor
final class SimWork: WorkHands {
    var page: WorkPage
    var orders: [WorkOrder] = []
    var questions: [String] = []
    var says = true
    var replies: [WorkOrder.Verb: WorkReply] = [:]

    init(_ page: WorkPage) { self.page = page }
    func read() async throws -> WorkPage { page }
    func perform(_ order: WorkOrder) async -> WorkReply {
        orders.append(order)
        return replies[order.verb] ?? .good()
    }
    func confirm(_ question: String) async -> Bool {
        questions.append(question)
        return says
    }
}

@MainActor
@Suite("Pilot's desk")
struct PilotDeskTests {
    private func run(_ sentence: String, _ hands: SimWork, _ answers: String...) async -> (WorkDesk.Result, [[ChatMessage]]) {
        var left = answers, chats: [[ChatMessage]] = []
        let desk = WorkDesk(app: hands.page.app, request: TaskRequest(sentence: sentence), hands: hands, limit: 8000) { chat, _, _ in
            chats.append(chat)
            let answer = left.isEmpty ? "" : left.removeFirst()
            return AsyncThrowingStream { output in
                // In small pieces, as a model writes.
                for piece in answer.split(by: 7) { output.yield(.text(piece)) }
                output.finish()
            }
        }
        return (await desk.run(), chats)
    }

    private var document: SimWork {
        SimWork(WorkPage(app: .word, name: "Voorstel.docx", items: [.init(id: "1", kind: "title", text: "Voorstel"), .init(id: "2", kind: "heading1", text: "Aanpak"), .init(id: "3", text: "We beginnen in maart."), .init(id: "4", kind: "heading1", text: "Planning")]))
    }

    @Test func numbersStayRightWhileTheDocumentGrows() async {
        let hands = document
        let (result, _) = await run("schrijf een inleiding", hands, "add 1 \"Een\" \"Twee\"\nadd 1 \"Drie\"\ntext 3 \"We beginnen in april.\"\nheading 4 2 \"Fase 1\"\ndone \"Klaar\"")
        #expect(result == .done("Klaar"))
        #expect(hands.orders.map(\.place) == ["1", "3", "6", "7 2"])
    }

    @Test func takingAwayShiftsTheRest() async {
        let hands = document
        let (_, _) = await run("verwijder de aanpak", hands, "delete 2-3\ntext 4 \"Tijdpad\"\ndone \"Weg\"")
        #expect(hands.orders.map(\.place) == ["2-3", "2"])
        #expect(hands.questions.isEmpty)
    }

    @Test func asksBeforeTakingAwayWhatWasNotNamed() async {
        let hands = document
        hands.says = false
        let (result, chats) = await run("maak de tekst korter", hands, "delete 3\ntext 2 \"Aanpak\"\ndone \"Korter\"", "done \"Korter\"")
        #expect(hands.questions == ["Mag 3 (“We beginnen in maart.”) weg?"])
        #expect(hands.orders.map(\.verb) == [.text])
        #expect(result == .done("Korter"))
        #expect(chats.last?.last?.text.contains("doesn't want that") == true)
    }

    @Test func replacingAllOfAPlaceChangesThatPlace() async {
        let hands = SimWork(WorkPage(app: .powerpoint, items: [.init(id: "1", kind: "slide", text: ""), .init(id: "1.1", kind: "title", text: "Omzet"), .init(id: "1.2", text: "Meer klanten / Minder kosten")]))
        _ = await run("vertaal deze slide naar het Engels", hands, "replace \"Meer klanten / Minder kosten\" \"More customers / Lower costs\"\nreplace \"Omzet\" \"Revenue\"\ndone \"Klaar\"")
        #expect(hands.orders == [WorkOrder(.text, "1.2", ["More customers\nLower costs"]), WorkOrder(.text, "1.1", ["Revenue"])])
    }

    @Test func remindsOfStickiesLeftOut() async {
        let hands = SimWork(WorkPage(app: .figma, items: (1...6).map { .init(id: String($0), kind: "sticky yellow", text: "Idee \($0)") }))
        let (_, chats) = await run("groepeer deze op thema", hands, "group 1,3 \"Prijs\"\ngroup 2,4,6 \"Tijd\"\ndone \"Klaar\"", "group 5 \"Overig\"\ndone \"Klaar\"")
        #expect(chats.count == 2)
        #expect(chats.last?.last?.text.contains("Not in a group yet: 5") == true)
        #expect(hands.orders.map(\.verb) == [.group, .group, .group])
    }

    @Test func aFlowSaysThingsOnce() {
        #expect(WorkLanguage.parse("flow \"Kies\" \"Betaal\" \"Kies\" \"Betaal\"", in: .figma)?.texts == ["Kies", "Betaal"])
    }

    @Test func doesNotWriteStickiesAgain() async {
        let hands = SimWork(WorkPage(app: .figma, items: [.init(id: "1", kind: "sticky", text: "Te duur"), .init(id: "2", kind: "sticky", text: "Prijs is onduidelijk")]))
        let (_, chats) = await run("groepeer deze op thema", hands, "sticky yellow \"Te duur\" \"Prijs is onduidelijk\"", "group 1,2 \"Prijs\"\ndone \"Klaar\"")
        #expect(hands.orders == [WorkOrder(.group, "1,2", ["Prijs"])])
        #expect(chats.last?.last?.text.contains("as number 1,2") == true)
    }

    @Test func worksOutFiguresInExcel() async {
        let hands = SimWork(WorkPage(app: .excel, items: [.init(id: "1", text: "Maand | Omzet"), .init(id: "2", text: "Jan | 100")]))
        hands.replies[.calc] = .good("4820")
        let (result, chats) = await run("hoeveel omzet was er in totaal?", hands, "calc \"=SUM(B2:B9)\"", "answer \"De omzet was 4820\"")
        #expect(result == .answer("De omzet was 4820"))
        #expect(chats.last?.last?.text.contains("=SUM(B2:B9) → 4820") == true)
    }

    @Test func triesAgainWhatDidNotWork() async {
        let hands = SimWork(WorkPage(app: .excel, items: [.init(id: "1", text: "Maand | Omzet")]))
        hands.replies[.sort] = .bad("Excel says: no table there")
        let (result, chats) = await run("sorteer de tabel en maak hem mooi", hands, "sort B down\ndone \"Gesorteerd\"", "fail \"Er is geen tabel\"")
        #expect(result == .failed("Er is geen tabel"))
        #expect(chats.count == 2)
        #expect(chats.last?.last?.text.contains("no table there") == true)
    }

    @Test func handsOverWhatItCannot() async {
        let (result, _) = await run("exporteer dit als pdf", document, "hands")
        #expect(result == .hands)
    }

    @Test func aSlideThatIsNotThere() async {
        let hands = SimWork(WorkPage(app: .powerpoint, items: [.init(id: "1", kind: "slide", text: ""), .init(id: "1.1", kind: "title", text: "Start")]))
        let (result, _) = await run("verander de titels", hands, "title 1 \"Begin\"\ntitle 4 \"Einde\"\nslide 9 \"Extra\"\ndone \"Klaar\"", "done \"Klaar\"")
        #expect(result == .done("Klaar"))
        #expect(hands.orders == [WorkOrder(.title, "1", ["Begin"]), WorkOrder(.slide, "end", ["Extra"])])
    }

    @Test func readsWhatAScriptTells() {
        let page = WorkPage(app: .word, record: "name\tVoorstel.docx\nfact\tSelected: “maart”\nitem\t1\theading1\tAanpak\nitem\t2\t\tWe beginnen in maart.\nhere\t2\n")
        #expect(page.name == "Voorstel.docx")
        #expect(page.items.count == 2)
        #expect(page.text(limit: 900).hasSuffix("2 We beginnen in maart.   <- selected"))
        let long = WorkPage(app: .word, items: (1...400).map { .init(id: String($0), text: String(repeating: "woord ", count: 60), isSelected: $0 == 200) })
        let text = long.text(limit: 5000)
        #expect(text.count < 5400)
        #expect(text.contains("\n200 woord"))
        #expect(text.contains("only part of it"))
    }

    @Test(arguments: [("=SOM(B2;B9)", "=SUM(B2,B9)"), ("=ALS(B2>0;C2/B2;0,5)", "=IF(B2>0,C2/B2,0.5)"), ("=VERT.ZOEKEN(A2;Blad2!A:C;3;ONWAAR)", "=VLOOKUP(A2,Blad2!A:C,3,FALSE)"), ("=SUM(B2:B9)", "=SUM(B2:B9)"),
                      ("=ALS(A1=\"a;b\";\"SOM(\";1)", "=IF(A1=\"a;b\",\"SOM(\",1)"), ("=ROUND(B2*1.21,2)", "=ROUND(B2*1.21,2)")])
    func formulas(_ said: String, _ written: String) { #expect(ExcelFormula.english(said) == written) }

    @Test(arguments: [("1.250,50", "1250.50"), ("12,5", "12.5"), ("31-12-2026", "2026-12-31"), ("omzet", "omzet"), ("1.250", "1250"), ("12.5", "12.5")])
    func values(_ said: String, _ written: String) { #expect(ExcelFormula.value(said) == written) }
}

private extension String {
    func split(by size: Int) -> [String] {
        stride(from: 0, to: count, by: size).map { String(dropFirst($0).prefix(size)) }
    }
}

@Suite("Where a sentence about a document goes")
struct PilotWorkRouteTests {
    private func route(_ sentence: String, _ front: WorkApp?, isTyping: Bool = false) -> WorkRoute? {
        let parser = CommandParser(apps: ["Microsoft Word", "Microsoft PowerPoint", "Microsoft Excel", "Microsoft Outlook", "Microsoft Teams", "Safari", "Notes", "Claude", "Figma"], front: front, isTyping: isTyping)
        return WorkRoute.find(sentence, front: front, isTyping: isTyping, general: parser.parse(sentence))
    }

    @Test(arguments: [
        ("Maak vijf slides over duurzaam inkopen", WorkApp.powerpoint, WorkApp.powerpoint, false), ("Maak de titel van deze slide korter", .powerpoint, .powerpoint, false), ("Vat deze presentatie samen", .powerpoint, .powerpoint, false),
        ("Schrijf bij elke slide sprekersnotities", .powerpoint, .powerpoint, false), ("Voeg een slide toe over de risico's", .powerpoint, .powerpoint, false), ("Maak hier een presentatie van", .word, .powerpoint, true),
        ("Zet opmerkingen bij alles wat onduidelijk is", .word, .word, false), ("Schrijf een inleiding onder de kop aanpak", .word, .word, false), ("Vat dit document samen", .word, .word, false), ("Zet deze actiepunten op stickies", .word, .figma, false),
        ("Voeg een kolom toe met de winst", .excel, .excel, false), ("Welke maand had de hoogste omzet?", .excel, .excel, false), ("Schrijf een formule die de groei berekent", .excel, .excel, false), ("Maak een grafiek van de omzet per maand", .excel, .excel, false),
        ("Bedenk tien ideeën voor een betere onboarding", .figma, .figma, false), ("Groepeer deze stickies op thema", .figma, .figma, false), ("Schets een inlogscherm", .figma, .figma, false),
    ])
    func aModelWorksInTheDocument(_ sentence: String, _ front: WorkApp, _ app: WorkApp, _ isNew: Bool) { #expect(route(sentence, front) == .task(app, isNew: isNew)) }

    @Test func fromAnotherApp() {
        #expect(route("Maak een presentatie over duurzaam inkopen", nil) == .task(.powerpoint, isNew: true))
        #expect(route("Maak in PowerPoint vijf slides over inkopen", nil) == .task(.powerpoint, isNew: true))
        #expect(route("Schrijf in Word een brief aan de gemeente", nil) == .task(.word, isNew: true))
        #expect(route("Brainstorm in FigJam over namen voor de app", nil) == .task(.figma, isNew: false))
        #expect(route("Zet in FigJam drie stickies: prijs, tijd en geld", nil) == .orders(.figma, [WorkOrder(.sticky, "", ["Prijs", "Tijd", "Geld"])]))
        #expect(route("Open Excel en zet 500 in B4", nil) == .orders(.excel, [WorkOrder(.cell, "B4", ["500"])]))
    }

    @Test(arguments: [("Open Word en plak de link", nil), ("Open PowerPoint", nil), ("Exporteer dit als pdf", WorkApp.word), ("Mail dit document naar Anna", .word), ("Plak de link", .word), ("Sla dit op", .excel), ("Schrijf een alinea over de planning", .word), ("Maak dit korter", .word),
                      ("Zet de donkere modus aan", .excel), ("Wat staat er vandaag in mijn agenda?", .word), ("Klik op akkoord", .powerpoint), ("Ga naar Safari", .excel), ("Herinner me om drie uur aan de taart", .word), ("Stuur dit naar Tom in Teams", .excel), ("Maak een notitie met melk en brood", nil), ("Maak dit vet", .word)] as [(String, WorkApp?)])
    func staysAsItWas(_ sentence: String, _ front: WorkApp?) { #expect(route(sentence, front) == nil) }

    @Test(arguments: ["Schrijf een prompt voor een inlogscherm", "Plak de link die ik gekopieerd heb", "Maak mijn prompt duidelijker", "Verstuur het", "Typ hallo"])
    func inFigmaMakeYouJustWrite(_ sentence: String) { #expect(route(sentence, .figma, isTyping: true) == nil) }

    @Test(arguments: [("Maak van deze stickies een prompt voor Figma Make", WorkApp.figma, true), ("Schrijf een prompt voor Figma Make op basis van dit document", .word, true), ("Turn these stickies into a prompt for Figma Make", .figma, true), ("Zet deze stickies om in een prompt", .figma, true), ("Schrijf een prompt voor een inlogscherm", .figma, false)])
    func promptsFromWhatIsThere(_ sentence: String, _ front: WorkApp, _ isAboutIt: Bool) {
        #expect(WorkRoute.isPromptFrom(sentence, front: front) == isAboutIt)
        var parser = CommandParser()
        parser.front = front
        #expect(PilotRoute(sentence, parser: parser) == .commands([.write(sentence)]))
    }

    /// What the panel suggests has to work: by the rules, in the document, or as a prompt.
    @Test(arguments: WorkApp.allCases, [true, false])
    func suggestionsWork(_ app: WorkApp, _ isDutch: Bool) {
        var parser = CommandParser()
        parser.front = app
        for phrase in WorkRoute.phrases(for: app, dutch: isDutch) ?? [] {
            switch PilotRoute(phrase, parser: parser) {
            case .commands(let commands): #expect(commands.contains { if case .work = $0 { true } else if case .write = $0 { PromptRequest.asks(phrase) } else { false } }, "\(phrase) → \(commands)")
            case .task(let request): #expect(request.work != nil, "\(phrase)")
            default: Issue.record("\(phrase)")
            }
        }
    }

    @Test func promptsForFigmaMake() {
        #expect(PromptRequest.guidance(for: "Schrijf een prompt voor Figma Make voor een inlogscherm")?.contains("Doel, Context") == true)
        #expect(PromptRequest.guidance(for: "write a prompt for a clickable booking app")?.contains("Goal, Context") == true)
        #expect(PromptRequest.guidance(for: "Schrijf een prompt om deze link te vertalen")?.contains("Figma") == false)
        #expect(PromptRequest.guidance(for: "Schrijf een prompt om de knop groter te maken", isForMake: true)?.contains("everything else has to stay") == true)
    }
}

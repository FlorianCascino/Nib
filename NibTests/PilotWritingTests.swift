import Foundation
import Testing
@testable import Nib

/// What you say while you are writing: at once, and never by way of a model.
struct PilotWritingTests {
    private let parser = CommandParser(apps: ["Mail", "Slack", "Claude", "Safari", "Google Chrome", "Microsoft Word", "Terminal"])
    private static let link = PilotCommand.paste(PasteOrder(kind: .link))
    private static let anything = PilotCommand.paste(PasteOrder())

    /// Florian's own case first, in all the ways it can be said.
    @Test(arguments: [
        "plak de link die ik gekopieerd heb", "plak de link", "Plak de link.", "plak hier de link", "plak die link", "plak die link hier", "plak de link die ik net heb gekopieerd", "plak het linkje dat ik net kopieerde", "plak de gekopieerde link", "plak de gekopieerde link hier",
        "plak hier de link die ik gekopieerd heb", "zet de link hier neer", "zet hier de link die ik gekopieerd heb", "zet de gekopieerde link erin", "zet de link erin", "zet de link erbij", "voeg de link in", "voeg de link toe", "voeg hier de gekopieerde link toe", "doe de link erbij",
        "kun je de link plakken", "kan je hier de link die ik gekopieerd heb plakken", "kun je hier even de link plakken alsjeblieft", "link plakken", "plak de url", "plak de URL die ik gekopieerd heb", "plak even mijn link", "plak nu de link in de prompt", "plak de link in mijn prompt", "plak de link in het tekstveld", "plak de link in de chat",
        "plak de laatste link", "typ de link", "typ de link die ik gekopieerd heb", "Nib, plak de link", "plak m'n link", "ik wil hier de link plakken die ik gekopieerd heb", "plak het webadres", "plak de link op deze plek", "plak de link bij de cursor",
        "paste the link", "paste the link I copied", "paste the link I just copied", "insert the link here", "put the copied link here", "put the link in", "add the link here", "can you paste the link here", "paste my link", "paste the url",
        // What the recogniser makes of it now and then.
        "plek de link", "vlak de link", "pak de link die ik gekopieerd heb", "plak de links", "plakt de link", "past the link",
    ])
    func pastesTheLink(_ sentence: String) { #expect(parser.parse(sentence) == [Self.link], "\(sentence)") }

    @Test(arguments: [
        "plak", "plak dit", "plak dat", "plak het", "plak het hier", "plak 'm hier", "plak hem hier", "plak wat ik gekopieerd heb", "plak hier wat ik net gekopieerd heb", "plak wat ik net gekopieerd had", "plak de tekst", "plak de gekopieerde tekst", "plak mijn klembord", "plak het klembord", "plak de inhoud van mijn klembord", "plakken",
        "zet hier wat ik gekopieerd heb", "voeg toe wat ik gekopieerd heb", "paste", "paste it", "paste that", "paste it here", "paste my clipboard", "paste what I copied", "insert the clipboard here",
    ])
    func pastesWhatIsThere(_ sentence: String) { #expect(parser.parse(sentence) == [Self.anything], "\(sentence)") }

    /// It may be about something that wasn't copied: then a model still gets to look.
    @Test(arguments: ["zet het hier neer", "zet het erin", "zet dit hier neer", "put it here"])
    func pastesUnlessItMeansSomethingElse(_ sentence: String) { #expect(parser.parse(sentence) == [.paste(PasteOrder(isLoose: true))], "\(sentence)") }

    @Test func otherKindsAndPlaces() {
        #expect(parser.parse("plak het plaatje") == [.paste(PasteOrder(kind: .image))])
        #expect(parser.parse("plak de screenshot die ik net gekopieerd heb") == [.paste(PasteOrder(kind: .image))])
        #expect(parser.parse("plak het mailadres dat ik gekopieerd heb") == [.paste(PasteOrder(kind: .mail))])
        #expect(parser.parse("plak het zonder opmaak") == [.paste(PasteOrder(isPlain: true))])
        #expect(parser.parse("plak als platte tekst") == [.paste(PasteOrder(isPlain: true))])
        #expect(parser.parse("paste without formatting") == [.paste(PasteOrder(isPlain: true))])
        #expect(parser.parse("plak de link op een nieuwe regel") == [.edit(.newLine), Self.link])
        #expect(parser.parse("plak de link eronder") == [.edit(.newLine), Self.link])
        #expect(parser.parse("plak de link onderaan") == [.edit(.go(.all, toEnd: true)), .edit(.newLine), Self.link])
        #expect(parser.parse("plak wat ik eerder gekopieerd heb") == [.nib(.paste(1))])
        #expect(parser.parse("plak de link die ik uit Slack gekopieerd heb") == [.nib(.pasteAbout(["slack"], .link))])
        #expect(parser.parse("plak wat ik vanochtend uit Excel kopieerde") == [.nib(.pasteAbout(["excel"], nil, .morning))])
        #expect(parser.parse("plak de link die ik gisteren kopieerde") == [.nib(.pasteAbout([], .link, .yesterday))])
        #expect(parser.parse("paste what I copied yesterday") == [.nib(.pasteAbout([], nil, .yesterday))])
        #expect(parser.parse("plak het in het Engels") == [.pasteChanged("plak het in het Engels")])
        #expect(parser.parse("kopieer de link van deze pagina") == [.pageLink(.copy, app: nil)])
        #expect(parser.parse("plak de link van deze pagina") == [.pageLink(.paste, app: nil)])
        #expect(parser.parse("plak de link van de pagina die in Safari open staat") == [.pageLink(.paste, app: "Safari")])
        #expect(parser.parse("copy the link of this page") == [.pageLink(.copy, app: nil)])
        #expect(parser.parse("open de link die ik gekopieerd heb") == [.openCopied])
        #expect(parser.parse("open the link I copied") == [.openCopied])
    }

    @Test func severalInOneBreath() {
        let enter = PilotCommand.press(KeyPress(key: "return"), times: 1)
        #expect(parser.parse("Plak de link en druk op enter") == [Self.link, enter])
        #expect(parser.parse("plak de link en verstuur het") == [Self.link, .send])
        #expect(parser.parse("Plak dit en verstuur het.") == [Self.anything, .send])
        #expect(parser.parse("Nieuwe regel, plak de link, nieuwe regel.") == [.edit(.newLine), Self.link, .edit(.newLine)])
        #expect(parser.parse("Plak de link. Verstuur.") == [Self.link, .send])
        #expect(parser.parse("ga naar het einde en plak de link") == [.edit(.go(.all, toEnd: true)), Self.link])
        #expect(parser.parse("selecteer alles en kopieer") == [.press(KeyPress(key: "a", modifiers: [.command]), times: 1), .press(KeyPress(key: "c", modifiers: [.command]), times: 1)])
        #expect(parser.parse("open Slack en dan plak de link") == [.open("slack"), Self.link])
        #expect(parser.parse("open Claude en plak de link") == [.open("claude"), Self.link])
        #expect(parser.parse("Schrijf een vriendelijke afwijzing en verstuur het") == [.write("Schrijf een vriendelijke afwijzing"), .send])
        // The text to write takes the link in itself.
        #expect(parser.parse("Schrijf een prompt voor een samenvatting en plak de link erin") == [.write("Schrijf een prompt voor een samenvatting en plak de link erin")])
        #expect(parser.parse("typ kijk hier eens naar en plak de link") == [.type("kijk hier eens naar"), Self.link])
    }

    @Test(arguments: [
        ("nieuwe regel", TextEdit.newLine), ("Nieuwe regel.", .newLine), ("begin een nieuwe regel", .newLine), ("ga naar de volgende regel", .newLine), ("new line", .newLine), ("nieuwe alinea", .newParagraph), ("begin een nieuwe alinea", .newParagraph), ("witregel", .newParagraph), ("new paragraph", .newParagraph),
        ("verwijder het laatste woord", .part(.delete, .word, 1)), ("wis de laatste drie woorden", .part(.delete, .word, 3)), ("wis de laatste zin", .part(.delete, .sentence, 1)), ("verwijder de laatste zin", .part(.delete, .sentence, 1)), ("haal de laatste zin weg", .part(.delete, .sentence, 1)), ("verwijder de laatste twee zinnen", .part(.delete, .sentence, 2)),
        ("verwijder deze regel", .part(.delete, .line, 1)), ("wis deze alinea", .part(.delete, .paragraph, 1)), ("wis alles", .part(.delete, .all, 1)), ("verwijder alles", .part(.delete, .all, 1)), ("verwijder de hele tekst", .part(.delete, .all, 1)), ("maak het veld leeg", .part(.delete, .all, 1)),
        ("delete the last word", .part(.delete, .word, 1)), ("delete the last sentence", .part(.delete, .sentence, 1)), ("delete everything", .part(.delete, .all, 1)), ("delete the last two words", .part(.delete, .word, 2)),
        ("selecteer de laatste zin", .part(.select, .sentence, 1)), ("selecteer deze alinea", .part(.select, .paragraph, 1)), ("select the last word", .part(.select, .word, 1)), ("kopieer alles", .part(.copy, .all, 1)), ("kopieer de laatste zin", .part(.copy, .sentence, 1)), ("copy everything", .part(.copy, .all, 1)), ("knip de laatste zin", .part(.cut, .sentence, 1)),
        ("kun je de laatste zin verwijderen", .part(.delete, .sentence, 1)), ("wis dat", .deleteLast), ("schrap dat", .deleteLast), ("scratch that", .deleteLast), ("wis wat ik net zei", .deleteLast), ("haal dat weg", .deleteLast),
        ("ga naar het einde", .go(.all, toEnd: true)), ("ga naar het begin", .go(.all, toEnd: false)), ("ga naar het einde van de regel", .go(.line, toEnd: true)), ("naar het begin van de regel", .go(.line, toEnd: false)), ("zet de cursor aan het einde", .go(.all, toEnd: true)), ("go to the end", .go(.all, toEnd: true)), ("go to the beginning of the line", .go(.line, toEnd: false)),
        ("ga twee woorden terug", .move(.word, -2)), ("ga een regel omlaag", .move(.line, 1)), ("ga drie regels omhoog", .move(.line, -3)), ("go back two words", .move(.word, -2)),
        ("zet dit tussen aanhalingstekens", .wrap("“", "”")), ("zet dit tussen haakjes", .wrap("(", ")")), ("put this in quotes", .wrap("“", "”")),
    ])
    func editsAtOnce(_ sentence: String, _ edit: TextEdit) { #expect(parser.parse(sentence) == [.edit(edit)], "\(sentence)") }

    @Test(arguments: ["verstuur", "verstuur het", "verstuur dit bericht", "verstuur de prompt", "stuur maar", "Stuur het maar.", "send it", "send the message", "kun je het versturen"])
    func sends(_ sentence: String) { #expect(parser.parse(sentence) == [.send], "\(sentence)") }

    @Test func signsStylesAndSaving() {
        #expect(parser.parse("punt") == [.type(".")])
        #expect(parser.parse("zet er een vraagteken achter") == [.type("?")])
        #expect(parser.parse("maak dit vet") == [.press(KeyPress(key: "b", modifiers: [.command]), times: 1)])
        #expect(parser.parse("sla dit op") == [.press(KeyPress(key: "s", modifiers: [.command]), times: 1)])
        #expect(parser.parse("knip dit") == [.press(KeyPress(key: "x", modifiers: [.command]), times: 1)])
    }

    /// About something else, even with the same words in it.
    @Test(arguments: [
        "voeg een link toe naar onze website", "voeg een regel toe aan de tabel", "maak een lijst met links", "verwijder de derde alinea en stuur het naar Anna", "stuur de link naar Anna", "stuur Anna de link die ik gekopieerd heb", "verstuur het rapport naar Tom", "zet de link in de mail aan Anna",
        "verwijder alle mails van gisteren", "wis de prullenmand", "kopieer alle bestanden naar Documenten", "plak de tabel in Excel en maak er een grafiek van", "zet dit in een nieuwe notitie", "zoek de link die Tom stuurde", "put this in a new note", "delete the last email", "kopieer de tekst uit deze pdf", "verwijder een regel",
    ])
    func leavesTheRest(_ sentence: String) {
        guard case .task = PilotRoute(sentence, parser: parser) else { Issue.record("“\(sentence)” went to \(PilotRoute(sentence, parser: parser))"); return }
    }

    @Test(arguments: [("ga terug", KeyPress(key: "[", modifiers: [.command])), ("druk op enter", KeyPress(key: "return")), ("kopieer", KeyPress(key: "c", modifiers: [.command])), ("ongedaan maken", KeyPress(key: "z", modifiers: [.command]))])
    func whatWorkedStillDoes(_ sentence: String, _ key: KeyPress) { #expect(parser.parse(sentence) == [.press(key, times: 1)]) }

    // MARK: What was copied

    @Test(arguments: [
        ("https://example.com/a?b=c", "https://example.com/a?b=c"), ("  https://example.com\n", "https://example.com"), ("example.nl", "example.nl"), ("www.example.nl/over-ons", "www.example.nl/over-ons"), ("figma://file/123", "figma://file/123"),
        ("Kijk eens: https://example.com/x.", "https://example.com/x"), ("(zie https://example.com/x)", "https://example.com/x"), ("https://nl.wikipedia.org/wiki/Nib_(pen)", "https://nl.wikipedia.org/wiki/Nib_(pen)"),
    ])
    func findsLinks(_ text: String, _ link: String) { #expect(CopiedText.link(in: text) == link) }

    @Test(arguments: ["", "hallo", "rapport.pdf", "3.14", "Dit is een zin.", "e.g.", "naam@example.com", "versie 0.13.2"])
    func seesNoLink(_ text: String) { #expect(CopiedText.link(in: text) == nil, "\(text)") }

    @Test func mailAddressesAndHTML() {
        #expect(CopiedText.mail(in: "Mail naar anna@example.com, graag") == "anna@example.com")
        #expect(CopiedText.link(inHTML: "<a href=\"https://example.com/a?b=1&amp;c=2\">Verslag</a>") == "https://example.com/a?b=1&c=2")
        #expect(CopiedText.link(inHTML: "<a href='https://a.nl'>a</a> en <a href='https://b.nl'>b</a>") == nil)
    }
}

/// Ninety more everyday sentences were tried on the rules; these are the ones that went to a
/// model, or did something else.
struct PilotMoreWritingTests {
    private let parser = CommandParser(apps: ["Mail", "Slack", "Claude", "Safari", "Google Chrome", "Microsoft Word", "Microsoft Excel", "Microsoft Outlook", "Microsoft Teams", "Terminal", "Notes"])
    private static let link = PilotCommand.paste(PasteOrder(kind: .link))

    @Test(arguments: ["gebruik de link die ik gekopieerd heb", "de link die ik gekopieerd heb", "hier de link", "en dan plak de link", "oké plak de link", "de gekopieerde link", "the link I copied", "use the link I copied", "here the link"])
    func theLinkInOtherWords(_ sentence: String) { #expect(parser.parse(sentence) == [Self.link], "\(sentence)") }

    @Test func aroundTheLink() {
        #expect(parser.parse("de link") == [.paste(PasteOrder(kind: .link, isLoose: true))])
        #expect(parser.parse("plak die link even hier onder") == [.edit(.newLine), Self.link])
        #expect(parser.parse("plak de link tussen haakjes") == [.type("("), Self.link, .type(")")])
        #expect(parser.parse("plak de link van Figma") == [.nib(.pasteAbout(["figma"], .link))])
        #expect(parser.parse("plak de link naar het rapport van Jan") == [.nib(.pasteAbout(["rapport", "jan"], .link))])
        #expect(parser.parse("plak de vorige link") == [.nib(.pasteSeveral(.link, skip: 1, count: 1))])
        #expect(parser.parse("plak de laatste twee links") == [.nib(.pasteSeveral(.link, skip: 0, count: 2))])
        #expect(parser.parse("plak alle links") == [.nib(.pasteSeveral(.link, skip: 0, count: 0))])
        #expect(parser.parse("plak de laatste drie dingen die ik gekopieerd heb") == [.nib(.pasteSeveral(nil, skip: 0, count: 3))])
        #expect(parser.parse("paste the last two links") == [.nib(.pasteSeveral(.link, skip: 0, count: 2))])
    }

    /// First the app, then the rest of the sentence.
    @Test func inAnotherApp() {
        let enter = PilotCommand.press(KeyPress(key: "return"), times: 1), copy = PilotCommand.press(KeyPress(key: "c", modifiers: [.command]), times: 1)
        #expect(parser.parse("open Claude en plak de link en verstuur het") == [.open("claude"), Self.link, .send])
        #expect(parser.parse("Open Claude, plak de link en verstuur het.") == [.open("claude"), Self.link, .send])
        #expect(parser.parse("ga naar Claude en plak de link en druk op enter") == [.open("claude"), Self.link, enter])
        #expect(parser.parse("open Claude en typ hallo daar") == [.open("claude"), .type("hallo daar")])
        #expect(parser.parse("open Claude en schrijf een prompt die deze link samenvat") == [.open("claude"), .write("schrijf een prompt die deze link samenvat")])
        #expect(parser.parse("plak de link in Claude") == [.open("Claude"), Self.link])
        #expect(parser.parse("plak het in Claude en verstuur het") == [.open("Claude"), .paste(PasteOrder()), .send])
        #expect(parser.parse("kopieer dit en plak het in Slack") == [copy, .open("Slack"), .paste(PasteOrder())])
        #expect(parser.parse("open Outlook en Teams") == [.open("outlook"), .open("teams")])
        #expect(parser.parse("open Word en plak de link") == [.open("word"), Self.link])
    }

    /// A new mail or note comes first there, or the sentence is about something else.
    @Test(arguments: [
        "open Mail en schrijf een mail aan Jan", "plak de link in Notities", "open Slack en zoek Jan", "open Slack en stuur Jan een bericht", "open die pagina en zoek uit wat de prijs is", "maak het venster groter", "verander de titel in Kwartaalcijfers", "verander de taal naar Engels", "voeg een rij toe",
        "vervang het bestand door de nieuwe versie", "vat deze pagina samen en plak het in Claude", "maak een lijstje van de mails", "verander de afspraak van maandag in dinsdag", "add a reminder for tomorrow",
    ])
    func staysATask(_ sentence: String) {
        if case .commands(let commands) = PilotRoute(sentence, parser: parser) { Issue.record("“\(sentence)” became \(commands)") }
    }

    @Test(arguments: [
        ("vervang vijf door zes", "vijf", "zes"), ("Vervang maandag door dinsdag.", "maandag", "dinsdag"), ("verander maandag in dinsdag", "maandag", "dinsdag"), ("maak van maandag dinsdag", "maandag", "dinsdag"), ("maandag moet dinsdag zijn", "maandag", "dinsdag"),
        ("kun je Jan door Piet vervangen", "Jan", "Piet"), ("vervang Jan en Marie door Piet", "Jan en Marie", "Piet"), ("vervang het woord snel door vlug", "snel", "vlug"), ("vervang drie uur door half vier", "drie uur", "half vier"), ("replace Monday with Tuesday", "Monday", "Tuesday"), ("change Monday to Tuesday", "Monday", "Tuesday"),
    ])
    func replaces(_ sentence: String, _ old: String, _ new: String) { #expect(parser.parse(sentence) == [.edit(.replace(old, with: new, isAll: false))], "\(sentence)") }

    @Test func replacesMore() {
        #expect(parser.parse("vervang overal Jan door Piet") == [.edit(.replace("Jan", with: "Piet", isAll: true))])
        #expect(parser.parse("vervang elke maandag door dinsdag") == [.edit(.replace("maandag", with: "dinsdag", isAll: true))])
        #expect(parser.parse("vervang snel door vlug en verstuur het") == [.edit(.replace("snel", with: "vlug", isAll: false)), .send])
        #expect(parser.parse("vervang het laatste woord door klaar") == [.edit(.replacePart(.word, with: "klaar"))])
        #expect(parser.parse("vervang de laatste zin door tot morgen") == [.edit(.replacePart(.sentence, with: "tot morgen"))])
        #expect(parser.parse("vervang dit door tot morgen") == [.edit(.replacePart(nil, with: "tot morgen"))])
    }

    @Test func smallChanges() {
        for sentence in ["sla een regel over", "witregel ertussen", "een witregel", "skip a line"] { #expect(parser.parse(sentence) == [.edit(.newParagraph)], "\(sentence)") }
        for sentence in ["die laatste zin mag weg", "laatste zin weg", "de laatste zin kan weg"] { #expect(parser.parse(sentence) == [.edit(.part(.delete, .sentence, 1))], "\(sentence)") }
        #expect(parser.parse("de laatste twee zinnen mogen weg") == [.edit(.part(.delete, .sentence, 2))])
        #expect(parser.parse("laatste woord weg") == [.edit(.part(.delete, .word, 1))])
        #expect(parser.parse("kopieer mijn prompt") == [.edit(.part(.copy, .all, 1))])
        #expect(parser.parse("wis mijn prompt") == [.edit(.part(.delete, .all, 1))])
        #expect(parser.parse("alles in hoofdletters") == [.edit(.letters(.upper, .all))])
        #expect(parser.parse("zet het laatste woord in hoofdletters") == [.edit(.letters(.upper, .word))])
        #expect(parser.parse("zet dit in kleine letters") == [.edit(.letters(.lower, nil))])
        #expect(parser.parse("maak de laatste zin vet") == [.edit(.part(.select, .sentence, 1)), .press(KeyPress(key: "b", modifiers: [.command]), times: 1)])
        for sentence in ["klaar, versturen", "oké, verstuur maar", "zo, verstuur het"] { #expect(parser.parse(sentence) == [.send], "\(sentence)") }
    }

    /// Which text the model gets to see, and what its answer takes the place of.
    @Test(arguments: [
        ("maak mijn prompt duidelijker", WritingTarget.selection), ("maak de prompt korter", .selection), ("haal de spelfouten eruit", .selection), ("verbeter de spelling", .selection), ("maak er een lijstje van", .selection), ("maak alles korter", .selection), ("maak dit korter", .selection),
        ("vertaal mijn bericht naar het Engels", .selection), ("corrigeer mijn tekst", .selection), ("make my prompt shorter", .selection), ("fix the typos", .selection), ("schrijf dit netter", .selection), ("schrijf dat korter op", .selection),
        ("maak de laatste zin korter", .part(.sentence, 1)), ("herschrijf de laatste twee zinnen", .part(.sentence, 2)), ("herschrijf deze alinea", .part(.paragraph, 1)), ("rewrite the last sentence", .part(.sentence, 1)), ("zet de laatste zin in het Engels", .part(.sentence, 1)),
        ("schrijf een prompt die deze link samenvat", .new), ("schrijf een mail aan Jan dat ik later ben", .new), ("schrijf dat ik later kom", .new), ("maak een prompt voor een presentatie", .new),
        ("voeg toe dat het vrijdag klaar moet zijn", .adding), ("zeg er nog bij dat ik morgen om drie uur vrij ben", .adding), ("zet erbij dat het elke maandag kan", .adding), ("schrijf er nog bij dat het haast heeft", .adding), ("voeg een groet toe", .adding), ("vermeld ook dat Jan komt", .adding), ("add that it is urgent", .adding),
    ])
    func whichText(_ sentence: String, _ target: WritingTarget) {
        #expect(parser.parse(sentence) == [.write(sentence)], "\(sentence)")
        #expect(WritingTarget(sentence) == target, "\(sentence)")
    }

    @Test func addsAndNothingElse() {
        #expect(WritingTarget.onlyNew("Hoi Jan. Tot morgen. Ik ben er om drie uur.", after: "Hoi Jan. Tot morgen. ") == "Ik ben er om drie uur.")
        #expect(WritingTarget.onlyNew("Ik ben er om drie uur.", after: "Hoi Jan.") == "Ik ben er om drie uur.")
        #expect(WritingTarget.isNewVersion("Vat hem samen in vijf punten in het Nederlands.", of: "Vat hem samen in vijf punten."))
        #expect(!WritingTarget.isNewVersion("Zet de punten in het Nederlands.", of: "Vat hem samen in vijf punten."))
        #expect(WritingTarget.addingOrder("voeg toe dat het haast heeft", after: "Hoi.") == "voeg toe dat het haast heeft\nAlready written: Hoi.")
        #expect(WritingTarget.adding.guidance(for: "add that it is urgent")?.contains("Monday") == true)
    }

    @Test func findsWordsInATextAndKeepsTheirLook() {
        let text = "Maandag kan niet, maandag 5 mei wel. Maandagen zijn vol."
        func found(_ said: String, near cursor: Int = 200) -> [String] { TextParts.find(said, near: cursor, in: text).map { [String($0.lowerBound), TextParts.text($0, of: text)] } ?? [] }
        #expect(found("maandag") == ["18", "maandag"])
        #expect(found("maandag", near: 10) == ["0", "Maandag"])
        #expect(found("vijf") == ["26", "5"])
        #expect(found("dinsdag").isEmpty)
        #expect(TextParts.findAll("Maandag", in: text).count == 2)
        #expect(TextParts.findAll("een", in: "Eén voor één, geen").count == 2)
        #expect(TextParts.replacement(of: "Maandag", said: "maandag", with: "dinsdag") == "Dinsdag")
        #expect(TextParts.replacement(of: "maandag", said: "Maandag", with: "Dinsdag") == "dinsdag")
        #expect(TextParts.replacement(of: "5", said: "vijf", with: "zes") == "6")
        #expect(TextParts.replacement(of: "jan", said: "jan", with: "Piet") == "Piet")
        #expect(TextParts.lettered("hallo wereld", .upper) == "HALLO WERELD")
        #expect(TextParts.lettered("“hallo wereld", .capital) == "“Hallo wereld")
    }

    /// A second round of eighty.
    @Test(arguments: ["plaats de link hier", "link erbij", "link erin", "de link erin", "neem de link over", "plak de link nog een keer", "mag je de link plakken", "zou je de link die ik gekopieerd heb kunnen plakken", "voeg de link die ik gekopieerd heb toe aan mijn prompt"])
    func theLinkOnceMore(_ sentence: String) { #expect(parser.parse(sentence) == [Self.link], "\(sentence)") }

    @Test func aroundTheText() {
        #expect(parser.parse("zet de link onder de tekst") == [.edit(.go(.all, toEnd: true)), .edit(.newLine), Self.link])
        #expect(parser.parse("zet de link achter de laatste zin") == [.edit(.go(.all, toEnd: true)), Self.link])
        for sentence in ["plak wat er op mijn klembord staat", "gebruik wat ik gekopieerd heb", "plak nog een keer", "paste what's on my clipboard"] { #expect(parser.parse(sentence) == [.paste(PasteOrder())], "\(sentence)") }
        for sentence in ["haal de link weg", "verwijder de link", "wis die link", "remove the link"] { #expect(parser.parse(sentence) == [.edit(.removeLink)], "\(sentence)") }
        for sentence in ["stop maar", "toch niet", "doe dat maar niet"] { #expect(parser.parse(sentence) == [.no], "\(sentence)") }
        #expect(parser.parse("typ dubbele punt") == [.type(":")])
        #expect(PilotRoute("laat zien wat ik gekopieerd heb", parser: parser) == .commands([.nib(.copied)]))
        #expect(PilotRoute("wat staat er op mijn klembord", parser: parser) == .commands([.nib(.copied)]))
    }

    /// What was said to add goes after what was pasted, in one breath.
    @Test func pasteAndSay() {
        #expect(parser.parse("plak de link en zeg dat hij hem moet samenvatten") == [Self.link, .write("zeg dat hij hem moet samenvatten")])
        #expect(parser.parse("plak de link en vraag om een samenvatting") == [Self.link, .write("vraag om een samenvatting")])
        #expect(parser.parse("plak de link en voeg toe dat het haast heeft en verstuur het") == [Self.link, .write("voeg toe dat het haast heeft"), .send])
        #expect(parser.parse("open Claude, plak de link en vraag om een samenvatting en verstuur het") == [.open("claude"), Self.link, .write("vraag om een samenvatting"), .send])
        #expect(parser.parse("schrijf dat ik later kom en vraag of het vrijdag kan") == [.write("schrijf dat ik later kom en vraag of het vrijdag kan")])
        for sentence in ["zeg dat hij hem moet samenvatten", "vraag of ze vrijdag kan"] { #expect(WritingTarget(sentence) == .adding, "\(sentence)") }
        for sentence in ["schrijf verder", "vul aan", "maak deze zin af", "maak mijn prompt af", "ga verder met schrijven", "finish this sentence"] {
            #expect(parser.parse(sentence) == [.write(sentence)], "\(sentence)")
            #expect(WritingTarget(sentence) == .goingOn, "\(sentence)")
        }
        for sentence in ["herschrijf het formeler", "maak een prompt van dit", "maak een samenvatting van deze tekst", "vertaal het naar het Engels"] { #expect(WritingTarget(sentence) == .selection, "\(sentence)") }
        #expect(WritingTarget.onlyNew("Dat betekent dat we de kasten verplaatsen.", after: "We verhuizen. Dat betekent") == "dat we de kasten verplaatsen.")
    }

    @Test func findsALink() {
        let text = "Kijk op https://example.com/a en https://example.com/b, graag."
        #expect(TextParts.link(near: 200, in: text).map { TextParts.text($0, of: text) } == "https://example.com/b")
        #expect(TextParts.link(near: 20, in: text).map { TextParts.text($0, of: text) } == "https://example.com/a")
        #expect(TextParts.link(near: 5, in: "geen link") == nil)
    }

    /// Dictated text holds words like these too: there they stay text.
    @Test(arguments: ["Ik vervang maandag door dinsdag", "Vervang maandag door dinsdag", "De link staat hieronder", "Voeg toe dat het haast heeft", "Alles in hoofdletters"])
    func staysTextWhileDictating(_ sentence: String) { #expect(DictationScript.pieces(sentence) == [.text(sentence)]) }
}

/// Where a piece of text starts and ends, orders in dictated text, and text that is written
/// with what was copied in it.
struct PilotTextTests {
    @Test func findsThePieceBeforeTheCursor() {
        let text = "Hallo Anna. Kijk op example.com, versie 3.14. Dit kan weg."
        func piece(_ part: TextPart, _ count: Int = 1, at cursor: Int? = nil, in text: String) -> String? {
            TextParts.range(part, count: count, at: cursor ?? text.utf16.count, in: text).map { TextParts.text($0, of: text) }
        }
        #expect(piece(.sentence, in: text) == "Dit kan weg.")
        #expect(piece(.sentence, 2, in: text) == "Kijk op example.com, versie 3.14. Dit kan weg.")
        #expect(piece(.word, 2, in: text) == "kan weg.")
        #expect(piece(.word, in: "een twee ") == "twee ")
        #expect(piece(.sentence, in: "Eén zin zonder punt") == "Eén zin zonder punt")
        #expect(piece(.sentence, in: "Kop\nDe regel eronder") == "De regel eronder")
        #expect(piece(.line, at: 6, in: "een\ntwee\ndrie") == "twee")
        #expect(piece(.line, in: "een\ntwee\n") == "twee")
        #expect(piece(.paragraph, 2, in: "een\ntwee\ndrie") == "twee\ndrie")
        #expect(piece(.all, in: "alles 👍") == "alles 👍")
        #expect(piece(.sentence, in: "Goed 👍. Klaar 👍") == "Klaar 👍")
        #expect(piece(.word, in: "") == nil)
    }

    @Test func aSpaceWhereOneBelongs() {
        #expect(TextParts.needsSpace(after: "Kijk naar", for: "https://example.com"))
        #expect(!TextParts.needsSpace(after: "Kijk naar ", for: "https://example.com"))
        #expect(!TextParts.needsSpace(after: "", for: "Hallo"))
        #expect(!TextParts.needsSpace(after: "(", for: "zie hier"))
        #expect(!TextParts.needsSpace(after: "Hallo", for: ", Anna"))
        #expect(!TextParts.needsSpace(after: nil, for: "Hallo"))
    }

    private static let link = DictationScript.Piece.commands([.paste(PasteOrder(kind: .link))])

    @Test func ordersInDictation() {
        #expect(DictationScript.pieces("Kijk eens naar deze pagina. Plak de link. Wat vind je ervan?") == [.text("Kijk eens naar deze pagina."), Self.link, .text("Wat vind je ervan?")])
        #expect(DictationScript.pieces("Kijk naar deze pagina: plak hier de link die ik gekopieerd heb") == [.text("Kijk naar deze pagina:"), Self.link])
        #expect(DictationScript.pieces("Vat deze pagina samen plak de link") == [.text("Vat deze pagina samen"), Self.link])
        #expect(DictationScript.pieces("Hallo Tom, nieuwe regel, hoe gaat het?") == [.text("Hallo Tom,"), .commands([.edit(.newLine)]), .text("hoe gaat het?")])
        #expect(DictationScript.pieces("hallo Tom nieuwe alinea hoe gaat het") == [.text("hallo Tom"), .commands([.edit(.newParagraph)]), .text("hoe gaat het")])
        #expect(DictationScript.pieces("Dat klopt niet. Wis dat. Dat klopt wel.") == [.text("Dat klopt niet."), .commands([.edit(.deleteLast)]), .text("Dat klopt wel.")])
        #expect(DictationScript.pieces("Look at this page. Paste the link.") == [.text("Look at this page."), Self.link])
    }

    @Test(arguments: [
        "Maak een knop waarmee je de link plakt.", "Open de pagina en plak de link", "Voeg een nieuwe regel toe aan de tabel.", "Elke nieuwe alinea begint met een hoofdletter.", "Je moet eerst plak de link zeggen.", "Het kost 3,5 euro, zie example.com voor meer.", "Verstuur het. Dat is alles.", "Plak dit niet zomaar.",
    ])
    func leavesTextAlone(_ text: String) { #expect(DictationScript.pieces(text) == [.text(text)]) }

    @Test func whatWasCopiedInAWrittenText() {
        #expect(ClipboardMention("Schrijf een prompt die de link die ik gekopieerd heb laat samenvatten") == .clear)
        #expect(ClipboardMention("Schrijf een prompt voor een samenvatting en plak de link erin") == .clear)
        #expect(ClipboardMention("Schrijf een prompt om de link te laten samenvatten") == .link)
        #expect(ClipboardMention("Schrijf een prompt over https://example.com, met de link erin") == .none)
        #expect(ClipboardMention("Schrijf een vriendelijke afwijzing") == .none)
        let link = "https://example.com/a?b=c"
        #expect(ClipboardMention.text("Vat \(link) samen.", with: link) == "Vat \(link) samen.")
        #expect(ClipboardMention.text("Vat deze pagina samen: [link]", with: link) == "Vat deze pagina samen: \(link)")
        #expect(ClipboardMention.text("Vat deze pagina samen.", with: link) == "Vat deze pagina samen.\n\n\(link)")
    }

    @Test(arguments: [
        "schrijf een prompt die de link die ik gekopieerd heb samenvat", "maak een prompt voor Claude om deze app te bouwen", "bedenk een goede prompt waarmee ik mijn presentatie laat nakijken", "stel een antwoord op waarin ik donderdag voorstel", "geef me een betere titel hiervoor, een korte titel", "maak hier een lijst van", "zet dit in een lijst", "make a prompt that explains this", "schrijf een prompt dat een samenvatting maakt",
    ])
    func writesHere(_ sentence: String) { #expect(CommandParser(apps: ["Mail", "Slack"]).parse(sentence) == [.write(sentence)], "\(sentence)") }

    // MARK: Both keys

    @Test func theOtherKeyWhileDictating() {
        var keys = HoldKeyMachine(keys: [.rightCommand, .rightOption])
        #expect(keys.modifiersChanged(keyCode: 54, flags: 0x10, at: 0) == .wait(.rightCommand))
        #expect(keys.heldLongEnough(.rightCommand) == .began(.rightCommand))
        #expect(keys.modifiersChanged(keyCode: 61, flags: 0x50, at: 1) == .joined(.rightOption))
        #expect(keys.modifiersChanged(keyCode: 61, flags: 0x10, at: 2) == .left(.rightOption))
        #expect(keys.modifiersChanged(keyCode: 61, flags: 0x50, at: 3) == .joined(.rightOption))
        #expect(keys.modifiersChanged(keyCode: 54, flags: 0x40, at: 4) == .ended(.rightCommand))
        #expect(keys.modifiersChanged(keyCode: 61, flags: 0, at: 5) == nil)
        #expect(keys.modifiersChanged(keyCode: 61, flags: 0x40, at: 6) == .wait(.rightOption))
    }

    @Test func aShortcutWithBothStillCancels() {
        var keys = HoldKeyMachine(keys: [.rightCommand, .rightOption])
        _ = keys.modifiersChanged(keyCode: 54, flags: 0x10, at: 0)
        _ = keys.heldLongEnough(.rightCommand)
        _ = keys.modifiersChanged(keyCode: 61, flags: 0x50, at: 1)
        #expect(keys.interrupted() == .cancelled(.rightCommand))
    }
}

struct PilotWritingKeyTests {
    @Test func aNewLineNeverSends() {
        #expect(WritingKeys.newLine(in: "com.anthropic.claudefordesktop", isParagraph: false).key == KeyPress(key: "return", modifiers: [.shift]))
        #expect(WritingKeys.newLine(in: "com.google.Chrome", isParagraph: true).times == 2)
        #expect(WritingKeys.newLine(in: "com.apple.Terminal", isParagraph: false).text == "\\")
        #expect(WritingKeys.newLine(in: "com.microsoft.Word", isParagraph: true).times == 1)
        #expect(WritingKeys.newLine(in: nil, isParagraph: false).key.modifiers == [.shift])
    }

    @Test func sendingPerApp() {
        #expect(WritingKeys.send(in: "com.anthropic.claudefordesktop") == .key(KeyPress(key: "return")))
        #expect(WritingKeys.send(in: "com.apple.mail") == .mail(KeyPress(key: "d", modifiers: [.command, .shift])))
        #expect(WritingKeys.send(in: "com.google.Chrome") == .button)
        #expect(WritingKeys.isSendButton("Verstuur bericht") && WritingKeys.isSendButton("Send message") && !WritingKeys.isSendButton("Send feedback") && !WritingKeys.isSendButton("Betaal en verstuur"))
        #expect(WritingKeys.isAssistant("https://claude.ai/new") && !WritingKeys.isAssistant("https://mail.google.com/") && !WritingKeys.isAssistant(nil))
    }

    @Test func theLeftOptionOnlyWhenAsked() {
        var keys = HoldKeyMachine(keys: [.rightCommand, .rightOption, .leftOption])
        #expect(keys.modifiersChanged(keyCode: 58, flags: 0x20, at: 0) == .wait(.leftOption))
        #expect(keys.heldLongEnough(.leftOption) == .began(.leftOption))
        #expect(HoldKeyMachine.Output.began(.leftOption).asRightOption == .began(.rightOption))
        #expect(HoldKeyMachine.Output.doubleTapped(.leftOption).asRightOption == .doubleTapped(.leftOption))
        #expect(HoldKeyMachine.delay(for: .leftOption) > HoldKeyMachine.delay(for: .rightOption))
    }
}

struct PilotPromptTests {
    @Test func whatTheModelIsAsked() {
        let link = "https://example.com/a"
        #expect(PromptRequest.order("Schrijf een prompt voor een presentatie en plak de link erin", link: link) == "Schrijf een prompt voor een presentatie\nThe link: \(link)\nWrite that link out in the text, exactly like that.")
        #expect(PromptRequest.order("Schrijf een prompt", link: nil) == "Schrijf een prompt")
        #expect(PromptRequest.guidance(for: "Schrijf een prompt voor Claude")?.contains("voorbeeld.nl") == true)
        #expect(PromptRequest.guidance(for: "Write a prompt for a review")?.contains("example.org") == true)
        #expect(PromptRequest.guidance(for: "Schrijf een vriendelijke afwijzing") == nil)
    }

    @Test func noTalkAroundIt() {
        #expect(PromptRequest.withoutPreamble("Hier is een prompt voor een presentatie:\n\nMaak een presentatie.") == "Maak een presentatie.")
        #expect(PromptRequest.withoutPreamble("Hier is de link: https://example.com") == "Hier is de link: https://example.com")
        #expect(PromptRequest.withoutPreamble("Maak een presentatie.") == "Maak een presentatie.")
    }
}

/// The third round: every way that came up to ask for the copied link.
struct PilotLinkWordingTests {
    private func commands(_ text: String) -> [PilotCommand]? { CommandParser(apps: ["Claude", "Slack"]).parse(text) }
    private static let link = PilotCommand.paste(PasteOrder(kind: .link))

    @Test(arguments: [
        "Plak hier even het linkje dat ik net gekopieerd heb.", "Kun je de link die ik gekopieerd heb hier plakken?", "Doe hier even de link die ik net gekopieerd had", "Ik wil dat je de link plakt die ik gekopieerd heb",
        "Voeg de gekopieerde link toe aan mijn prompt", "Gebruik de link die ik gekopieerd heb", "Hier moet de link komen die ik gekopieerd heb", "Hier komt de link", "Plak de url van de website die ik gekopieerd heb",
        "Ja plak de link die ik heb gekopieerd", "Hé Nib plak de link", "Plak de Ling die ik gekopieerd heb", "Plak de link in het tekstvak", "Plak de link hierachter", "Gooi die link er even in", "Knal de link erin", "Put the url here",
        "Pak de link die ik gekopieerd heb en zet hem hier neer", "Pak de gekopieerde link en plak hem in deze prompt",
    ])
    func oneLink(_ text: String) { #expect(commands(text) == [Self.link]) }

    @Test func besideSomething() {
        #expect(commands("Zet de link achter het woord pagina") == [.edit(.goBeside("pagina", isAfter: true)), Self.link])
        #expect(commands("Plak de link na de eerste zin") == [.edit(.goBesidePart(.sentence, 1, isAfter: true)), Self.link])
        #expect(commands("Zet de link voor de laatste alinea") == [.edit(.goBesidePart(.paragraph, 0, isAfter: false)), Self.link])
        #expect(commands("Zet de cursor achter het woord pagina") == [.edit(.goBeside("pagina", isAfter: true))])
        #expect(commands("Pak de link die ik gekopieerd heb en zet hem onderaan") == [.edit(.go(.all, toEnd: true)), .edit(.newLine), Self.link])
    }

    @Test func whichOneAndWhatElse() {
        #expect(commands("Plak de Figma link") == [.nib(.pasteAbout(["figma"], .link))])
        #expect(commands("Plak de link en plak de afbeelding") == [Self.link, .paste(PasteOrder(kind: .image))])
        #expect(commands("Typ bekijk dit en plak dan de link die ik gekopieerd heb") == [.type("bekijk dit"), Self.link])
        #expect(commands("Schrijf een prompt die deze pagina samenvat en plak de link eronder") == [.write("Schrijf een prompt die deze pagina samenvat"), .edit(.newLine), Self.link])
    }

    @Test(arguments: ["Mag ik de link", "Moet ik de link nog plakken", "Hier is de link", "Plak de link voor Jeroen", "Zet de afspraak voor de tweede zin", "Voeg een zin toe na de eerste zin"])
    func somethingElse(_ text: String) { #expect(commands(text) == nil) }

    @Test func whereItStands() {
        let text = "Kijk hier naar. Vat het samen! Klaar?\n\nTweede alinea."
        #expect(TextParts.nth(1, .sentence, in: text).map { TextParts.text($0, of: text) } == "Kijk hier naar.")
        #expect(TextParts.nth(2, .sentence, in: text).map { TextParts.text($0, of: text) } == "Vat het samen!")
        #expect(TextParts.nth(0, .paragraph, in: text).map { TextParts.text($0, of: text) } == "Tweede alinea.")
        #expect(TextParts.nth(9, .sentence, in: text) == nil)
        #expect(TextParts.needsSpace(behind: "https://example.com/a", for: "T") && !TextParts.needsSpace(behind: "https://example.com/a", for: ".") && !TextParts.needsSpace(behind: "woord", for: "T"))
    }
}

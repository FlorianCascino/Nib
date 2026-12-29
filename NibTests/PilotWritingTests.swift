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
        "voeg een link toe naar onze website", "voeg een regel toe aan de tabel", "maak een lijst met links", "verwijder de link", "verwijder de derde alinea en stuur het naar Anna", "stuur de link naar Anna", "stuur Anna de link die ik gekopieerd heb", "verstuur het rapport naar Tom", "zet de link in de mail aan Anna",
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

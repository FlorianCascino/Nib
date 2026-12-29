import Foundation

/// Whether a sentence is about the document in Word, PowerPoint, Excel or Figma, and then
/// whether the rules can do it or a model has to.
nonisolated enum WorkRoute: Equatable, Sendable {
    case orders(WorkApp, [WorkOrder])
    /// - isNew: in a new document, because the person was somewhere else.
    case task(WorkApp, isNew: Bool)

    /// - Parameters:
    ///   - front: the app in front, when it is one of these.
    ///   - isTyping: the keyboard is in a text field, like the chat box of Figma Make.
    ///   - general: what the ordinary rules make of it.
    static func find(_ sentence: String, front: WorkApp?, isTyping: Bool = false, general: [PilotCommand]?) -> WorkRoute? {
        let text = WorkPhrase.trimmed(sentence)
        if let (app, rest) = WorkApp.opened(in: text) ?? WorkApp.named(in: text) {
            if let orders = WorkPhrase.parse(rest, in: app) { return .orders(app, orders) }
            // "Open Word en plak de link" is known already.
            if let general, !general.contains(where: { if case .write = $0 { true } else { false } }) { return nil }
            guard belongs(rest, to: app), makes(rest) || app == front else { return nil }
            return .task(app, isNew: app != front && app.isOffice)
        }
        let words = CommandParser.withoutPoliteness(SpokenText.words(text))
        if let other = elsewhere(words, front: front) { return .task(other, isNew: other.isOffice) }
        guard let front else { return nil }

        // In a chat box or on a sticky the writing itself comes first.
        if front == .figma, isTyping, let general, general.contains(where: \.writes) { return nil }
        if let orders = WorkPhrase.parse(text, in: front) { return .orders(front, orders) }
        guard let general else {
            guard !isTyping || front != .figma || !Set(words).isDisjoint(with: FigmaPhrase.stickies) else { return nil }
            return belongs(text, to: front) ? .task(front, isNew: false) : nil
        }
        guard case .write? = general.first, general.count == 1, belongs(text, to: front) else { return nil }
        switch front {
        case .word:
            // "Schrijf een alinea over …" goes at the cursor, "… onder de kop Aanpak" has a place.
            return names(words, ["kop", "hoofdstuk", "kopje", "heading", "chapter", "document", "opmerking", "opmerkingen", "comment", "comments", "bovenaan", "onderaan", "top", "bottom", "inhoudsopgave", "tabel", "table", "paragraaf", "sectie", "section", "overal", "everywhere", "elke", "alle", "every", "all"]) ? .task(front, isNew: false) : nil
        case .powerpoint:
            return !isTyping || names(words, ["slide", "slides", "dia", "dias", "titel", "title", "presentatie", "presentation", "deck", "notities", "notes", "punten", "bullets", "agenda"]) ? .task(front, isNew: false) : nil
        case .excel: return .task(front, isNew: false)
        case .figma: return isTyping ? nil : .task(front, isNew: false)
        }
    }

    private static func names(_ words: [String], _ some: Set<String>) -> Bool { !Set(words).isDisjoint(with: some) }

    /// Makes or fills something, and doesn't look something up.
    private static func makes(_ text: String) -> Bool {
        let words = CommandParser.withoutPoliteness(SpokenText.words(text))
        guard let first = words.first else { return false }
        return ["maak", "zet", "schrijf", "voeg", "bedenk", "brainstorm", "vul", "plaats", "teken", "schets", "ontwerp", "werk", "verwerk", "vat", "groepeer", "orden", "genereer", "stel", "make", "create", "write", "add", "put", "draw", "sketch", "design", "generate", "fill", "summarize", "summarise", "group", "draft", "turn", "vertaal", "translate"].contains(first)
    }

    /// Things that need a menu, a file or another app.
    private static let others: Set<String> = [
        "exporteer", "export", "exporteren", "pdf", "print", "printen", "afdrukken", "opslaan", "bewaar", "sla", "save", "mail", "mailen", "email", "stuur", "send", "verstuur", "deel", "delen", "share", "open", "sluit", "close", "download", "upload", "zoom", "sjabloon", "template",
        "animatie", "animaties", "animation", "overgang", "overgangen", "transition", "afbeelding", "afbeeldingen", "foto", "plaatje", "logo", "icoon", "image", "picture", "icon", "video", "marge", "marges", "margins", "liggend", "staand", "landscape", "portrait", "macro", "draaitabel", "pivot", "invoegtoepassing",
        "component", "componenten", "variant", "varianten", "plugin", "autolayout", "bibliotheek", "library", "outlook", "teams", "slack", "safari", "chrome", "website", "internet", "google", "finder", "wikipedia", "watermerk", "watermark", "koptekst", "voettekst", "header", "footer", "paginanummers", "mode", "modus", "volume", "helderheid", "wifi", "bluetooth",
    ]

    static func belongs(_ text: String, to app: WorkApp) -> Bool {
        let words = Set(SpokenText.words(text))
        guard words.isDisjoint(with: others) else { return false }
        // "Zoek op internet …", "ga naar …"
        guard let first = SpokenText.words(text).first else { return false }
        return !["ga", "go", "klik", "click", "druk", "press", "zoek", "search", "start", "stop", "wacht", "herinner", "remind", "bel", "speel", "play"].contains(first) || (first == "zoek" && !words.isDisjoint(with: ["fouten", "spelfouten", "dubbele"]))
    }

    /// "Maak hier een presentatie van", "zet deze punten op stickies", said in another app.
    private static func elsewhere(_ words: [String], front: WorkApp?) -> WorkApp? {
        guard let first = words.first, ["maak", "zet", "make", "create", "turn", "put", "bouw", "genereer", "schets", "werk"].contains(first), words.count <= 40 else { return nil }
        let set = Set(words)
        guard set.isDisjoint(with: ["notitie", "notities", "note", "notes", "keynote", "google", "canva", "agenda", "map", "folder", "afspraak", "herinnering", "prompt", "mail", "open", "pdf"]) else { return nil }
        let isNew = !set.isDisjoint(with: ["een", "a", "nieuwe", "new", "slides", "in", "naar", "into"])
        if front != .powerpoint, isNew, !set.isDisjoint(with: ["presentatie", "presentation", "powerpoint", "deck", "slides", "slidedeck", "dias"]) { return .powerpoint }
        if front != .figma, !set.isDisjoint(with: ["stickies", "sticky", "geeltjes", "figjam"]) { return .figma }
        if front != .excel, first != "werk", !set.isDisjoint(with: ["spreadsheet", "werkblad", "rekenblad", "worksheet"]), isNew { return .excel }
        return nil
    }

    /// The text of a window or web page, without its buttons, for a task about it.
    static func readable(_ snapshot: ScreenSnapshot) -> String {
        var lines: [String] = []
        for element in snapshot.elements where [.text, .link, .row].contains(element.kind) && !element.isSecure {
            let text = (element.value ?? element.label).trimmingCharacters(in: .whitespacesAndNewlines)
            // Single words are menus and buttons, a repeated line is the same thing twice.
            guard text.count > 24 || (element.kind == .text && text.contains(" ")), lines.last != text else { continue }
            lines.append(text)
        }
        return lines.joined(separator: "\n")
    }

    /// The task is about what the person was looking at: "maak hier een presentatie van".
    static func pointsBack(_ text: String) -> Bool {
        !Set(SpokenText.words(text)).isDisjoint(with: ["hier", "hiervan", "dit", "deze", "die", "daarvan", "daar", "this", "these", "it", "that", "here", "het", "document", "pagina", "page", "artikel", "article"])
    }
}

import Foundation

/// A file you are looking for, in words.
nonisolated struct FileRequest: Equatable, Codable, Sendable {
    enum Kind: String, Codable, Sendable { case any, pdf, word, sheet, slides, image, folder }
    /// What to do with it once it is found.
    enum Then: Equatable, Codable, Sendable {
        case show, open
        /// A question about what is in it: "vat hem samen".
        case ask(String)
    }

    /// Words of its name or of the text in it.
    var words: [String]
    var kind = Kind.any
    var from: Date?
    var until: Date?
    /// "De laatste pdf": the newest one is meant.
    var isNewest = false
    var then = Then.show

    var spokenDescription: String {
        let name = words.isEmpty ? (kind == .any ? "file" : kind == .sheet ? "spreadsheet" : kind == .slides ? "presentation" : kind.rawValue) : "“\(words.joined(separator: " "))”"
        return name
    }
}

/// "Zoek de offerte van vorige week en vat hem samen", "open de laatste pdf". Looking on a
/// page or on the web is something else, so a sentence has to sound like a file.
nonisolated enum FilePhrase {
    private static let kinds: [String: FileRequest.Kind] = [
        "bestand": .any, "bestanden": .any, "bestandje": .any, "document": .any, "documenten": .any, "file": .any, "files": .any, "documents": .any, "doc": .any,
        "pdf": .pdf, "pdfs": .pdf, "pdfje": .pdf, "word": .word, "worddocument": .word, "docx": .word, "excel": .sheet, "excelbestand": .sheet, "spreadsheet": .sheet, "sheet": .sheet, "xlsx": .sheet,
        "presentatie": .slides, "presentation": .slides, "powerpoint": .slides, "deck": .slides, "slides": .slides, "foto": .image, "photo": .image, "afbeelding": .image, "image": .image, "schermafbeelding": .image, "screenshot": .image,
        "map": .folder, "mapje": .folder, "folder": .folder,
    ]
    /// Papers people name by what they are.
    private static let papers: Set<String> = [
        "offerte", "factuur", "facturen", "contract", "voorstel", "rapport", "verslag", "notulen", "overeenkomst", "cv", "brief", "begroting", "planning", "memo", "handleiding", "scriptie", "jaarverslag",
        "quote", "invoice", "proposal", "report", "minutes", "agreement", "resume", "letter", "budget", "manual",
    ]
    private static let elsewhere: Set<String> = [
        "mail", "mails", "mailbox", "inbox", "email", "outlook", "internet", "web", "google", "wikipedia", "online", "pagina", "page", "site", "website", "slack", "teams", "agenda", "calendar", "chat", "whatsapp", "notities", "notes", "youtube",
    ]

    static func parse(_ text: String, now: Date = .now, calendar: Calendar = .current) -> FileRequest? {
        var sentence = CommandParser.trimmed(text)
        var then: FileRequest.Then?
        // "… en vat hem samen", "… en open hem"
        if let match = sentence.firstMatch(of: /(?i)[,]?\s+(?:en|and|dan|then)\s+((?:vat|lees|leg|vertel|wat|welke|hoeveel|wanneer|wie|summari[sz]e|read|explain|tell|what|when|who|how)\b.+)$/) {
            then = .ask(String(match.1))
            sentence = String(sentence[..<match.range.lowerBound])
        } else if let match = sentence.firstMatch(of: /(?i)[,]?\s+(?:en|and)\s+open\s+(?:hem|het|die|dat|it|that)$/) {
            then = .open
            sentence = String(sentence[..<match.range.lowerBound])
        }
        var words = SentenceWords(sentence)
        words.dropFirst(while: ["please", "even", "kun", "kan", "wil", "je", "can", "you", "nib", "me"])
        words.dropLast(while: ["please", "alsjeblieft", "graag", "op", "even", "eens"])
        guard words.count >= 2, words.count <= 16, let verb = words.plain.first else { return nil }
        let isOpening = verb == "open"
        if isOpening || ["zoek", "vind", "find", "zoeken"].contains(verb) || (verb == "search" && words.plain[1] == "for") { words.remove(0..<1) }
        else if ["waar", "where"].contains(verb), ["staat", "is", "zit", "staan"].contains(words.plain[1]) { words.remove(0..<2) }
        else { return nil }

        guard Set(words.plain).isDisjoint(with: elsewhere) else { return nil }
        let isPaper = !Set(words.plain).isDisjoint(with: papers)
        guard let kindWord = words.plain.first(where: { kinds[$0] != nil }) ?? (isPaper ? "" : nil) else { return nil }
        // "Open de map downloads" and "open Excel" are for other rules.
        if isOpening, words.count == 1, !isPaper { return nil }

        var request = FileRequest(words: [], kind: kinds[kindWord] ?? .any)
        if let span = takePast(&words, now: now, calendar: calendar) {
            request.from = span.from
            request.until = span.until
        }
        let small: Set<String> = ["de", "het", "een", "the", "a", "an", "mijn", "my", "met", "with", "van", "from", "over", "about", "voor", "for", "in", "op", "on", "of", "die", "dat", "that", "waar", "where", "naar", "heet", "called", "named", "genaamd", "naam", "mac", "computer", "ik", "i", "er", "uit", "ook", "alweer", "zoek", "opgeslagen", "saved", "gemaakt", "made", "kreeg", "got", "was", "is", "ergens"]
        let newest: Set<String> = ["laatste", "nieuwste", "recentste", "meest", "recente", "latest", "newest", "last", "recent"]
        request.isNewest = !Set(words.plain).isDisjoint(with: newest)
        let isExact = kindWord != "word" && kindWord != "deck"
        request.words = words.plain.enumerated().filter { _, word in !small.contains(word) && !newest.contains(word) && (kinds[word] == nil || (!isExact && word != kindWord)) }.map(\.element)
        if request.words.isEmpty, request.kind == .any, request.from == nil, !request.isNewest { return nil }
        // "Open Word": the app.
        if isOpening, request.words.isEmpty, !request.isNewest, request.from == nil { return nil }
        request.then = then ?? (isOpening ? .open : .show)
        return request
    }

    /// "Van vorige week", "uit maart", "van gisteren".
    private static func takePast(_ words: inout SentenceWords, now: Date, calendar: Calendar) -> (from: Date, until: Date)? {
        let today = calendar.startOfDay(for: now)
        func days(_ from: Int, _ until: Int) -> (from: Date, until: Date)? {
            guard let start = calendar.date(byAdding: .day, value: from, to: today), let end = calendar.date(byAdding: .day, value: until, to: today) else { return nil }
            return (start, end)
        }
        let sinceMonday = (calendar.component(.weekday, from: now) + 5) % 7
        for index in words.plain.indices {
            let word = words.plain[index]
            let next = index + 1 < words.count ? words.plain[index + 1] : ""
            func done(_ count: Int, _ span: (from: Date, until: Date)?) -> (from: Date, until: Date)? {
                words.remove(index..<(index + count))
                return span
            }
            switch word {
            case "gisteren", "yesterday": return done(1, days(-1, 0))
            case "eergisteren": return done(1, days(-2, -1))
            case "vandaag", "today", "vanochtend", "vanmiddag": return done(1, days(0, 1))
            case "vorige", "afgelopen", "last", "past":
                switch next {
                case "week": return done(2, days(-7 - sinceMonday, word == "vorige" || word == "last" ? -sinceMonday : 1))
                case "maand", "month":
                    guard let month = calendar.dateInterval(of: .month, for: now), let before = calendar.date(byAdding: .month, value: -1, to: month.start) else { return nil }
                    return done(2, (before, word == "afgelopen" || word == "past" ? now : month.start))
                case "jaar", "year":
                    guard let year = calendar.dateInterval(of: .year, for: now), let before = calendar.date(byAdding: .year, value: -1, to: year.start) else { return nil }
                    return done(2, (before, year.start))
                default:
                    guard let found = SpokenDay.weekday(next) else { continue }
                    let ago = (calendar.component(.weekday, from: now) - found.day + 7) % 7
                    return done(2, days(-(ago == 0 ? 7 : ago), -(ago == 0 ? 7 : ago) + 1))
                }
            case "deze", "this":
                if next == "week" { return done(2, days(-sinceMonday, 1)) }
                if next == "maand" || next == "month", let month = calendar.dateInterval(of: .month, for: now) { return done(2, (month.start, month.end)) }
            default:
                guard let found = SpokenDay.weekday(word) else { continue }
                let ago = (calendar.component(.weekday, from: now) - found.day + 7) % 7
                return done(1, days(-ago, -ago + 1))
            }
        }
        return nil
    }
}

import Foundation

/// Turns a spoken sentence, in Dutch or English, into commands. Plain rules, no model: it
/// takes no memory and well under a millisecond. Returns nil when it doesn't recognise the
/// sentence; only then is a language model worth waking up.
nonisolated struct CommandParser: Sendable {
    /// Names of running and installed apps, so "in Chrome" and "open Teams" are understood.
    var apps: [String] = []
    /// The app in front, when Pilot can work in its document.
    var front: WorkApp?
    /// The keyboard is in a text field.
    var isTyping = false

    func parse(_ spoken: String) -> [PilotCommand]? {
        let text = Self.trimmed(spoken)
        guard !text.isEmpty else { return nil }
        // "Zeg er nog bij dat ik elke maandag kan": the day is part of the text.
        let spokenWords = Self.withoutPoliteness(SpokenText.words(text))
        if let numbers = NumbersPhrase.parse(spokenWords) { return [numbers] }
        if let start = DictationStart(spoken) { return dictation(start) }
        if WritingTarget.adds(spokenWords) || WritingTarget.goesOn(spokenWords) { return [.write(text)] }
        if ["vervang", "replace"].contains(spokenWords.first), let change = WritingPhrase.parse(text) { return change }
        // An order with a condition is one sentence, whatever words link its halves.
        if let order = standingOrder(SpokenText.words(text)) { return [.standingOrder(order)] }
        if let when = WhenPhrase(text) { return [.whenever(when.happening, everyTime: when.everyTime, later(when.task))] }
        if let again = repeating(text) { return [again] }

        // "Om half vier …" or "… over tien minuten" holds for everything in the sentence.
        // Text to type or write may contain a time itself, so there only a leading one counts.
        let words = SpokenText.words(text)
        // "Houd mijn Mac wakker tot vijf uur": the time belongs to what is asked.
        let plain = Self.withoutPoliteness(words)
        if let writing = WritingPhrase.parse(text) { return writing }
        if let direct = DirectPhrase.parse(plain) { return [direct] }
        if let section = SectionPhrase.parse(plain) { return section }
        if let agenda = AgendaPhrase.parse(text) { return [.agenda(agenda)] }
        if let name = ShortcutPhrase.parse(text) { return [.shortcut(name)] }
        // "Open Word en plak de link" isn't about a Word file.
        if Set(words).isDisjoint(with: ["plak", "paste"]), let file = FilePhrase.parse(text) { return [.file(file)] }
        if let change = pasteChanged(text, plain) { return [change] }
        // "Plak de link en vraag om een samenvatting": "om een" isn't one o'clock.
        if let tail = text.firstMatch(of: Self.sayingTail), plain.first != "om", WritingTarget.adds(SpokenText.words(String(text[tail.range.upperBound...]))), let commands = sequence(text) { return commands }
        if let found = SpokenTime.find(in: words) {
            let first = found.range.lowerBound == 0 ? "" : words[0]
            let isText = Self.typeVerbs.contains(first) || Self.writeVerbs.contains(first)
            if !isText {
                var rest = Array(words[..<found.range.lowerBound]) + Array(words[found.range.upperBound...])
                // Keep capitals and punctuation of text to type when the time came first.
                if found.range.lowerBound == 0, let literal = Self.dropping(found.range.count, wordsFrom: text) {
                    rest = [literal]
                }
                guard let commands = sequence(rest.joined(separator: " ")) else {
                    // "Om vier uur, vat mijn mail samen": a task for later. A time further on
                    // in the sentence may belong to the task itself.
                    guard found.range.lowerBound == 0, let task = rest.first, SpokenText.words(task).count > 1 else { return nil }
                    return [.schedule(SpokenMoment(found.time), [.task(task)])]
                }
                guard commands.allSatisfy(Self.canWait) else { return nil }
                return [.schedule(SpokenMoment(found.time), commands)]
            }
        }
        return sequence(text)
    }

    /// "Dicteer", "nummer vijf en dicteer", "dicteer in Slack"
    private func dictation(_ start: DictationStart) -> [PilotCommand]? {
        if let place = start.place, let app = AppName.match(place.replacing(/^(?:de|het|mijn|the|my)\s+/, with: ""), in: apps) { return [.open(app), .dictate("")] }
        guard let before = start.before else { return [.dictate(start.text)] }
        guard let commands = parse(before), commands.allSatisfy(Self.canWait) || commands.allSatisfy({ if case .pick = $0 { true } else { false } }) else { return nil }
        return commands + [.dictate("")]
    }

    /// What to do at another moment: commands the rules know, or a task for then.
    private func later(_ text: String) -> [PilotCommand] {
        if let commands = sequence(text), commands.allSatisfy(Self.canWait) { return commands }
        return [.task(text)]
    }

    /// "Elke werkdag om half negen open Outlook en Teams"
    private func repeating(_ text: String) -> PilotCommand? {
        var words = SentenceWords(text)
        guard let days = SpokenRepeat.take(from: &words) else { return nil }
        // "Elke ochtend" without an hour is nine o'clock.
        let said = Set(SpokenText.words(text))
        var hour = said.isDisjoint(with: ["avond", "evening"]) ? (said.isDisjoint(with: ["middag", "afternoon"]) ? 9 : 13) : 19, minute = 0
        if let found = SpokenTime.find(in: words.plain), case .clock(let said, let minutes, let isExact, _) = found.time {
            // "Om vijf uur" is in the afternoon, "om zeven uur" in the morning.
            hour = !isExact && said < 6 || (hour == 19 && said < 12) ? said + 12 : said
            minute = minutes
            words.remove(found.range)
        } else if said.isDisjoint(with: ["ochtend", "morning", "avond", "evening", "middag", "afternoon", "elke", "iedere", "every", "dagelijks", "daily", "doordeweeks"]) {
            return nil
        }
        words.dropFirst(while: ["dan", "then"])
        guard words.count >= 1 else { return nil }
        return .repeating(days, hour: hour, minute: minute, later(words.text))
    }

    /// "Plak het in het Engels", "plak dit korter"
    private func pasteChanged(_ text: String, _ words: [String]) -> PilotCommand? {
        guard words.count >= 2, words.count <= 12, ["plak", "paste"].contains(words[0]), Set(words).isDisjoint(with: ["zeg", "vraag", "voeg", "say", "ask"]) else { return nil }
        let changes: Set<String> = ["engels", "english", "nederlands", "dutch", "duits", "german", "frans", "french", "spaans", "spanish", "vertaald", "translated", "korter", "shorter", "samengevat", "summarized", "summarised", "samenvatting", "summary", "netjes", "neatly",
                                    "opsomming", "bullets", "lijst", "list", "tabel", "table", "formeler", "formal", "vriendelijker", "friendlier", "ingekort", "verbeterd", "corrected", "hoofdletters", "uppercase"]
        // "Plak de tabel in Excel": which one, not how.
        let how = words.indices.dropFirst().contains { changes.contains(words[$0]) && !(["tabel", "table", "lijst", "list", "samenvatting", "summary", "opsomming"].contains(words[$0]) && ["de", "die", "deze", "the", "that", "this"].contains(words[$0 - 1])) }
        return how ? .pasteChanged(text) : nil
    }

    /// "Open Outlook en Teams": both. "Open die pagina en zoek uit …" is a task.
    private func openSeveral(_ words: [String]) -> [PilotCommand]? {
        guard words.first == "open", words.count <= 9, words.contains(where: { ["en", "and"].contains($0) }) else { return nil }
        let names = words.dropFirst().split(whereSeparator: { ["en", "and"].contains($0) }).map(Array.init)
        let verbs: Set<String> = ["zoek", "lees", "vat", "ga", "kijk", "stuur", "maak", "zet", "schrijf", "typ", "druk", "klik", "search", "read", "go", "look", "send", "make", "put", "write", "type", "press", "click", "vertel", "tell", "plak", "paste", "verstuur", "verzend", "wis", "voeg", "add", "vervang", "replace", "dicteer", "selecteer", "select", "kopieer", "copy", "wacht", "wait", "beantwoord", "scroll", "sluit", "close"]
        guard names.count >= 2, names.allSatisfy({ (1...3).contains($0.count) && !verbs.contains($0[0]) && !["die", "deze", "dat", "this", "that"].contains($0[0]) }) else { return nil }
        return names.map { .open($0.filter { !["de", "het", "the", "app"].contains($0) }.joined(separator: " ")) }
    }

    /// "Open Chrome en dan druk op command L" → both parts, or nothing if one isn't understood.
    private func sequence(_ text: String) -> [PilotCommand]? {
        let separators = ["en daarna", "en dan", "en vervolgens", "daarna", "vervolgens", "and then", "after that", "then"]
        var parts = [text]
        for separator in separators {
            parts = parts.flatMap { part in
                part.replacingOccurrences(of: "[,;.]?\\s+\(separator)\\s+", with: "\u{1}", options: [.regularExpression, .caseInsensitive])
                    .split(separator: "\u{1}").map(String.init)
            }
        }
        var commands: [PilotCommand] = []
        for part in parts {
            guard let found = chain(Self.trimmed(part), depth: 0) else { return nil }
            commands += found
        }
        return commands.isEmpty ? nil : commands
    }

    /// One part of a sentence, which may still hold a few things with "en" between them.
    private func chain(_ text: String, depth: Int) -> [PilotCommand]? {
        guard depth < 5, !text.isEmpty else { return nil }
        if let (head, tail) = lastBit(of: text), let first = chain(head, depth: depth + 1) {
            // A text that is still to be written takes the copied link in itself.
            var isWriting = false
            if case .write? = first.last { isWriting = true }
            // "… en plak de link eronder" says where, so that is done after it.
            let isPlaced = tail.first.map { if case .edit = $0 { true } else { false } } ?? false || text.contains(/(?i)\b(?:erachter|hierachter|daarachter)\b/)
            if !isWriting || isPlaced || !tail.contains(where: { if case .paste = $0 { true } else { false } }) { return first + tail }
        }
        // "Plak de link en zeg dat hij hem moet samenvatten"
        if depth < 4, let link = text.firstMatch(of: Self.sayingTail), let first = chain(String(text[..<link.range.lowerBound]), depth: depth + 1),
           first.allSatisfy({ if case .write = $0 { false } else { Self.followsOpening($0) } }) {
            let rest = String(text[link.range.upperBound...])
            if WritingTarget.adds(SpokenText.words(rest)) { return first + [.write(rest)] }
        }
        if let several = openSeveral(Self.withoutPoliteness(SpokenText.words(text))) { return several }
        if let writing = WritingPhrase.parse(text) ?? pastingInto(text) { return writing }
        // "Open Claude en typ hallo", "open Claude en schrijf een prompt die …"
        if let link = text.firstMatch(of: /(?i)[,.;]?\s+(?:en|and)\s+|[,.;]\s+/), case .open(let name)? = single(String(text[..<link.range.lowerBound])), !name.isEmpty,
           let rest = chain(String(text[link.range.upperBound...]), depth: depth + 1), rest.allSatisfy(Self.followsOpening) {
            // In Mail or Notes a text starts with something new: that needs a look.
            let isPlain = rest.allSatisfy { if case .press = $0 { true } else if case .open = $0 { true } else { false } }
            if !isPlain, let app = AppName.match(name, in: apps), Self.needsSomethingNew.contains(SpokenText.normalize(app)) { return nil }
            return [.open(name)] + rest
        }
        return single(text).map { [$0] }
    }

    /// "… en zeg dat …", "… en vraag om …"
    private static var sayingTail: Regex<Substring> { /(?i)[,.;]?\s+(?:en|and)\s+(?=(?:zeg|vraag|say|ask|voeg|schrijf)\s)/ }

    /// What can be done right after an app came to the front, without looking at it.
    private static func followsOpening(_ command: PilotCommand) -> Bool {
        switch command {
        case .press, .open: true
        default: command.writes
        }
    }

    /// "Plak de link in Claude": that app in front first. In a document it isn't said where,
    /// so there it stays a task.
    private func pastingInto(_ text: String) -> [PilotCommand]? {
        guard let match = text.wholeMatch(of: /(?i)((?:(?:kun|kan|wil) je |can you |even )?(?:plak|paste)\s.{2,60}?)\s+(?:in|into|naar)\s+(?:mijn |de |my |the )?(.{2,30})/),
              let app = AppName.match(String(match.2), in: apps), !Self.documents.contains(SpokenText.normalize(app)),
              let paste = WritingPhrase.parse(String(match.1)), paste.allSatisfy({ Self.followsOpening($0) && $0 != .send }) else { return nil }
        return [.open(app)] + paste
    }

    private static let needsSomethingNew: Set<String> = [
        "notes", "notities", "mail", "microsoft outlook", "microsoft onenote", "calendar", "agenda", "reminders", "herinneringen", "finder", "preview", "voorvertoning", "safari", "google chrome", "microsoft edge", "arc", "firefox", "brave browser", "system settings",
    ]
    private static let documents = needsSomethingNew.union(["microsoft word", "microsoft excel", "microsoft powerpoint", "pages", "numbers", "keynote", "textedit", "teksteditor", "terminal"])

    /// "Typ kijk hier eens naar en plak de link": what stands before the last "en", and the
    /// small thing after it.
    private func lastBit(of text: String) -> (head: String, tail: [PilotCommand])? {
        guard let link = text.matches(of: /(?i)[,.;]?\s+(?:en|and)\s+/).last else { return nil }
        let head = String(text[..<link.range.lowerBound]), end = String(text[link.range.upperBound...])
        guard !head.isEmpty, let tail = WritingPhrase.parse(end) ?? pastingInto(end) else { return nil }
        // "Zoek de laatste mail en kopieer alles" is fine too, but a lone "en punt" is part of the text.
        if case .type? = tail.first { return nil }
        return (head, tail)
    }

    /// Fine at another moment, but only worked out then: "vandaag" is another day by then.
    static func canRunLater(_ command: PilotCommand) -> Bool {
        switch command {
        case .agenda, .file, .pasteChanged: true
        default: canWait(command)
        }
    }

    /// Commands that make sense later. "Yes" or "show numbers" don't.
    static func canWait(_ command: PilotCommand) -> Bool {
        switch command {
        case .click, .clickHere, .approve, .deny, .press, .type, .scroll, .open, .menu, .nib, .mac, .shortcut, .paste, .edit, .send, .pageLink, .openCopied: true
        default: false
        }
    }

    /// Work on the selected text, or a text to write at the cursor. "Maak een map" and "vat
    /// deze pagina samen" are something else: a task.
    private func writes(_ words: [String]) -> Bool {
        guard let first = words.first, words.count > 1 else { return false }
        let pointing: Set<String> = ["dit", "dat", "deze", "die", "het", "this", "that", "it", "these"]
        // "Maak een prompt die …", "stel een antwoord op": a text for here.
        if ["maak", "make", "bedenk", "formuleer", "genereer", "verzin", "stel", "geef", "create", "draft", "generate", "compose", "give"].contains(first),
           let what = words.firstIndex(where: { ["prompt", "prom", "tekst", "reactie", "antwoord", "bericht", "berichtje", "zin", "alinea", "inleiding", "titel", "text", "reply", "response", "message", "paragraph", "title", "intro"].contains($0) }), what <= 5,
           words[1..<what].contains(where: { ["een", "a", "an", "drie", "twee"].contains($0) }), !words.contains(where: { ["map", "folder", "bestand", "file", "notitie", "notities", "note", "notes", "stuur", "send", "tabel", "table"].contains($0) }),
           !apps.contains(where: { words.joined(separator: " ").contains(" in " + SpokenText.normalize($0)) }) { return true }
        if WritingTarget.changesWhatIsThere(words) || WritingTarget.adds(words) || WritingTarget.goesOn(words) { return true }
        switch first {
        case "maak", "make":
            // "Maak dit korter", "make this text friendlier"
            // "Maak hier een lijst van"
            let points = pointing.contains(words[1]) || (["hier", "hiervan", "daar"].contains(words[1]) && (words.last == "van" || words[1] == "hiervan"))
            return points && words.count <= 9 && Set(words).isDisjoint(with: WritingTarget.others) && !words.contains { ["map", "folder", "tabel", "table", "grafiek", "chart", "bestand", "file"].contains($0) }
        case "vat", "beantwoord", "antwoord", "reply", "answer", "summarize", "summarise":
            return false
        case "schrijf", "write":
            // "Schrijf in Notities dat …" happens somewhere else.
            let plain = words.joined(separator: " ")
            return !["notitie", "notities", "note", "notes", "agenda", "calendar", "bestand", "file"].contains { plain.contains(" " + $0) }
                && !apps.contains { plain.contains(" in " + SpokenText.normalize($0)) }
        case "zet", "put":
            // "Zet dit in een lijst", "put this into bullets"
            return pointing.contains(words[1]) && words.count <= 9 && ["lijst", "lijstje", "opsomming", "bullets", "punten", "list"].contains(words.last ?? "")
        default:
            return Self.writeVerbs.contains(first)
        }
    }

    // MARK: One command

    private func single(_ spoken: String) -> PilotCommand? {
        let text = Self.trimmed(spoken)
        let words = Self.withoutPoliteness(SpokenText.words(text))
        guard let first = words.first else { return nil }
        let joined = words.joined(separator: " ")

        if let answer = Self.answers[joined] ?? NumbersPhrase.parse(words) { return answer }
        if Self.typeVerbs.contains(first), let literal = Self.dropping(1, wordsFrom: text, after: first), words.count > 1,
           !(first == "tik" && words[1] == "op") {
            return .type(WritingPhrase.sign(literal) ?? literal)
        }
        if let keys = Self.editing[joined] { return .press(keys, times: 1) }
        if let direct = DirectPhrase.parse(words) { return direct }
        if writes(words) { return .write(text) }
        if let number = SpokenText.number(words) { return .pick(number) }
        if ["nummer", "number"].contains(first), let number = SpokenText.number(Array(words.dropFirst())) { return .pick(number) }
        if let command = scroll(words) ?? pointer(words) ?? approval(words) { return command }
        if let command = switchOnOff(words) ?? click(words) { return command }
        if ["open", "start", "ga", "switch", "launch", "activeer", "wissel"].contains(first) {
            var rest = Array(words.dropFirst())
            while let word = rest.first, ["naar", "to", "de", "het", "the", "app"].contains(word) { rest.removeFirst() }
            // "Open die pagina en zoek uit …" is more than opening.
            // "Ga verder" isn't an app.
            if first == "ga", ["verder", "door", "terug", "weg", "zitten"].contains(rest.first ?? "") { return nil }
            if rest.count > 5 || !Set(rest.dropFirst()).isDisjoint(with: ["en", "and", "dan", "then"]) { return nil }
            if !rest.isEmpty { return .open(rest.joined(separator: " ")) }
        }
        if first == "menu", words.count > 1 { return .menu(words.dropFirst().joined(separator: " ")) }
        return nil
    }

    // MARK: Keys

    private static let pressVerbs: Set<String> = ["druk", "press", "toets", "hit", "toetsen", "druck"]

    private static let modifierNames: [String: KeyModifier] = [
        "command": .command, "commando": .command, "cmd": .command, "option": .option, "optie": .option, "alt": .option,
        "control": .control, "ctrl": .control, "controle": .control, "shift": .shift,
    ]

    private static let keyNames: [String: String] = [
        "enter": "return", "return": "return", "escape": "escape", "esc": "escape", "tab": "tab", "spatie": "space",
        "spatiebalk": "space", "space": "space", "spacebar": "space", "backspace": "delete", "delete": "delete",
        "home": "home", "end": "end", "omhoog": "up", "omlaag": "down", "links": "left", "rechts": "right",
        "up": "up", "down": "down", "left": "left", "right": "right", "komma": ",", "comma": ",", "punt": ".", "period": ".",
        "slash": "/", "min": "-", "minus": "-", "plus": "=",
    ]

    /// "druk op command shift s", "toets drie keer tab". Nil when a word isn't a key, so
    /// "druk op approve" stays a click.
    private static func keys(_ words: [String]) -> PilotCommand? {
        guard let first = words.first, pressVerbs.contains(first) else { return nil }
        var rest = words.dropFirst().filter { !["op", "de", "on", "the", "en", "and", "toets", "key", "pijl", "pijltje", "arrow"].contains($0) }
        var times = 1
        if let index = rest.firstIndex(where: { ["keer", "times", "maal"].contains($0) }), index > 0,
           let count = SpokenText.number(at: index - 1, in: rest) {
            times = count.value
            rest.removeSubrange((index - 1)...index)
        } else if let index = rest.firstIndex(where: { $0 == "twice" || $0 == "tweemaal" }) {
            times = 2
            rest.remove(at: index)
        }
        var modifiers: Set<KeyModifier> = []
        var key: String?
        var index = 0
        while index < rest.count {
            let word = rest[index]
            guard key == nil else { return nil }
            if word == "plus", index + 1 < rest.count {
                // "command plus s": only a key of its own at the end ("command plus").
            } else if let modifier = modifierNames[word] {
                modifiers.insert(modifier)
            } else if word == "page", index + 1 < rest.count, ["up", "down"].contains(rest[index + 1]) {
                key = rest[index + 1] == "up" ? "pageUp" : "pageDown"
                index += 1
            } else if let name = keyNames[word] {
                key = name
            } else if word.count == 1 {
                key = word
            } else if word.hasPrefix("f"), let number = Int(word.dropFirst()), (1...12).contains(number) {
                key = word
            } else if !modifiers.isEmpty || first.hasPrefix("toets"), let number = SpokenText.number(at: index, in: rest), number.value < 10 {
                key = String(number.value)
            } else {
                return nil
            }
            index += 1
        }
        guard let key else { return nil }
        return .press(KeyPress(key: key, modifiers: modifiers), times: min(max(times, 1), 50))
    }

    /// "Druk op enter", "kopieer": keys that go with writing.
    static func keyboard(_ words: [String]) -> PilotCommand? {
        keys(words) ?? editing[words.joined(separator: " ")].map { .press($0, times: 1) }
    }

    /// Everyday editing, said without "druk op".
    private static let editing: [String: KeyPress] = {
        func cmd(_ key: String, _ more: KeyModifier...) -> KeyPress { KeyPress(key: key, modifiers: Set([.command] + more)) }
        var table: [String: KeyPress] = [:]
        func add(_ phrases: [String], _ press: KeyPress) { for phrase in phrases { table[phrase] = press } }
        add(["kopieer", "kopieer dit", "kopieren", "copy", "copy that", "copy this"], cmd("c"))
        add(["knip", "knippen", "knip dit", "knip dat", "cut", "cut that", "cut this"], cmd("x"))
        add(["ongedaan maken", "maak ongedaan", "maak dat ongedaan", "maak dit ongedaan", "maak het ongedaan", "ongedaan", "herstel", "herstel dat", "zet dat terug", "undo", "undo that", "undo this", "undo it"], cmd("z"))
        add(["opnieuw uitvoeren", "redo"], cmd("z", .shift))
        add(["alles selecteren", "selecteer alles", "select all"], cmd("a"))
        add(["opslaan", "bewaar", "bewaar dit", "sla op", "sla dit op", "sla het op", "save", "save this", "save it"], cmd("s"))
        add(["maak dit vet", "maak het vet", "maak dat vet", "vet", "dikgedrukt", "maak dit dikgedrukt", "make this bold", "make it bold", "bold"], cmd("b"))
        add(["maak dit cursief", "maak het cursief", "cursief", "maak dit schuin", "make this italic", "make it italic", "italic"], cmd("i"))
        add(["onderstreep dit", "onderstrepen", "onderstreep", "maak dit onderstreept", "underline this", "underline"], cmd("u"))
        add(["nieuw tabblad", "new tab"], cmd("t"))
        add(["nieuw venster", "new window"], cmd("n"))
        add(["sluit tabblad", "sluit het tabblad", "sluit venster", "sluit het venster", "close tab", "close the tab", "close window", "close the window"], cmd("w"))
        add(["vernieuw", "vernieuwen", "ververs", "refresh", "reload"], cmd("r"))
        add(["ga terug", "terug", "go back"], cmd("["))
        add(["ga vooruit", "vooruit", "go forward"], cmd("]"))
        add(["minimaliseer", "minimaliseer venster", "minimize", "minimize window"], cmd("m"))
        add(["volgend tabblad", "volgende tabblad", "next tab"], KeyPress(key: "tab", modifiers: [.control]))
        add(["vorig tabblad", "vorige tabblad", "previous tab"], KeyPress(key: "tab", modifiers: [.control, .shift]))
        add(["enter", "return"], KeyPress(key: "return"))
        add(["escape"], KeyPress(key: "escape"))
        return table
    }()

    // MARK: Pointer and scrolling

    private static func direction(_ words: [String]) -> SpokenDirection? {
        let text = " " + words.joined(separator: " ") + " "
        let table: [(SpokenDirection, [String])] = [
            (.up, [" omhoog ", " naar boven ", " up ", " boven "]), (.down, [" omlaag ", " naar beneden ", " naar onder ", " down ", " beneden "]),
            (.left, [" links ", " naar links ", " left "]), (.right, [" rechts ", " naar rechts ", " right "]),
        ]
        return table.first { $0.1.contains { text.contains($0) } }?.0
    }

    private func scroll(_ words: [String]) -> PilotCommand? {
        guard ["scroll", "scrol", "scrollen", "scrolde"].contains(words[0]) else { return nil }
        let rest = Set(words.dropFirst())
        if !rest.isDisjoint(with: ["begin", "top", "start"]) { return .scroll(.up, .end) }
        if !rest.isDisjoint(with: ["einde", "eind", "bottom"]) { return .scroll(.down, .end) }
        let amount: ScrollAmount = !rest.isDisjoint(with: ["helemaal", "all"]) ? .end
            : !rest.isDisjoint(with: ["beetje", "stukje", "bit", "little"]) ? .little : .page
        return .scroll(Self.direction(words) ?? .down, amount)
    }

    private func pointer(_ words: [String]) -> PilotCommand? {
        var rest = words
        if ["beweeg", "verplaats", "zet", "move", "ga"].contains(rest[0]) { rest.removeFirst() }
        while let word = rest.first, ["de", "the"].contains(word) { rest.removeFirst() }
        guard let noun = rest.first, ["muis", "cursor", "muisaanwijzer", "aanwijzer", "mouse", "pointer"].contains(noun) else { return nil }
        rest.removeFirst()
        guard !rest.isEmpty else { return nil }
        if !Set(rest).isDisjoint(with: ["midden", "center", "centre", "middle"]) { return .pointer(.center) }
        if let direction = Self.direction(rest) {
            let little = !Set(rest).isDisjoint(with: ["beetje", "stukje", "bit", "little"])
            let distance = rest.indices.lazy.compactMap { index in
                ["een", "a"].contains(rest[index]) ? nil : SpokenText.number(at: index, in: rest)?.value
            }.first
            // "naar rechts", "een beetje omhoog", "200 omlaag"; anything else is a name.
            let known: Set<String> = ["naar", "to", "the", "een", "a", "beetje", "stukje", "bit", "little", "pixels", "pixel", "punten", "points",
                                      "omhoog", "omlaag", "boven", "beneden", "onder", "links", "rechts", "up", "down", "left", "right", "by"]
            if rest.allSatisfy({ known.contains($0) || SpokenText.number(at: 0, in: [$0]) != nil }) {
                return .pointer(.by(direction, distance ?? (little ? 25 : 120)))
            }
        }
        while let word = rest.first, ["naar", "to", "op", "on"].contains(word) { rest.removeFirst() }
        guard !rest.isEmpty else { return nil }
        return .pointer(.to(target(rest)))
    }

    // MARK: Approving

    private static let approveWords: Set<String> = [
        "approve", "goedkeuren", "goedkeur", "goedgekeurd", "toestemming", "permission", "toestaan", "allow", "accepteer", "accept", "accepteren",
        "akkoord", "sta", "authorize",
    ]
    /// Words that say how, not what about.
    private static let approvalGlue: Set<String> = [
        "geef", "give", "keur", "goed", "het", "dit", "dat", "de", "the", "it", "this", "that", "om", "te", "to", "voor", "for", "toe", "mag",
        "maar", "druk", "op", "press", "klik", "click", "on", "knop", "button", "als", "wanneer", "zodra", "indien", "if", "when", "whenever", "once",
        "er", "hij", "ze", "zij", "ie", "je", "me", "mij", "wordt", "word", "worden", "is", "gevraagd", "vraagt", "vraag", "vragen", "gevraagt",
        "verschijnt", "komt", "asks", "asked", "ask", "appears", "prompted", "requested", "a", "een", "naar", "altijd", "always", "elke", "keer",
        "every", "time", "steeds", "telkens", "my", "mijn", "i", "ik", "you", "asking", "about", "over", "alles", "everything", "ga", "gaat", "wil", "wants",
        "ja", "yes", "dan", "then", "ook", "also", "u", "i'm", "im", "am", "get", "gets", "being", "wants",
    ]
    private static let conditionWords: Set<String> = ["als", "wanneer", "zodra", "indien", "if", "when", "whenever", "once", "telkens"]
    private static let askWords: Set<String> = ["gevraagd", "gevraagt", "vraagt", "vraag", "vragen", "verschijnt", "komt", "asks", "asked", "ask", "asking", "appears", "prompted", "requested", "wil", "wants"]

    private static func mentionsApproval(_ words: [String]) -> Bool {
        if !Set(words).isDisjoint(with: approveWords.subtracting(["sta"])) { return true }
        return (words.contains("keur") && words.contains("goed")) || (words.contains("sta") && words.contains("toe"))
    }

    private func standingOrder(_ words: [String]) -> StandingOrder? {
        let set = Set(words)
        guard !set.isDisjoint(with: Self.conditionWords), !set.isDisjoint(with: Self.askWords), Self.mentionsApproval(words) else { return nil }
        var rest = words
        let app = Self.takeApp(&rest, apps: apps)
        let topic = rest.filter { !Self.approvalGlue.contains($0) && !Self.approveWords.contains($0) }.joined(separator: " ")
        let every = !set.isDisjoint(with: ["altijd", "always", "elke", "every", "steeds", "telkens", "whenever"])
        return StandingOrder(topic: topic, app: app, everyTime: every)
    }

    private func approval(_ words: [String]) -> PilotCommand? {
        var rest = words
        let app = Self.takeApp(&rest, apps: apps)
        if [["weiger"], ["weigeren"], ["weiger", "dit"], ["weiger", "het"], ["deny"], ["deny", "it"], ["reject"], ["reject", "it"], ["sta", "niet", "toe"],
            ["sta", "dit", "niet", "toe"], ["keur", "af"], ["dont", "allow"]].contains(rest) {
            return .deny(app: app)
        }
        // "Klik op approve" names a button; that is a click like any other.
        guard let first = rest.first, !Self.clickVerbs.contains(first), Self.mentionsApproval(rest), !rest.contains("niet"), !rest.contains("not") else { return nil }
        guard ["geef", "give", "keur", "sta", "approve", "allow", "accepteer", "accept", "akkoord", "authorize", "goedkeuren", "toestaan"].contains(first) else { return nil }
        let topic = rest.filter { !Self.approvalGlue.contains($0) && !Self.approveWords.contains($0) }.joined(separator: " ")
        return .approve(topic: topic.isEmpty ? nil : topic, app: app)
    }

    // MARK: Clicking

    static let clickVerbs: Set<String> = [
        "klik", "klikken", "klikt", "kliek", "click", "kies", "selecteer", "select", "choose", "druk", "druck", "press", "tap", "tik", "duw", "push", "hit",
    ]

    private static let kinds: [String: ElementKind] = [
        "knop": .button, "knopje": .button, "button": .button,
        "vinkje": .checkbox, "vink": .checkbox, "checkbox": .checkbox, "selectievakje": .checkbox, "aanvinkvakje": .checkbox, "vakje": .checkbox,
        "checkmark": .checkbox, "tickbox": .checkbox, "schakelaar": .checkbox, "switch": .checkbox, "toggle": .checkbox,
        "keuzerondje": .radio, "link": .link, "koppeling": .link, "tabblad": .tab, "tab": .tab, "veld": .field, "tekstveld": .field,
        "invoerveld": .field, "zoekveld": .field, "field": .field, "icoon": .image, "icoontje": .image, "icon": .image, "afbeelding": .image,
        "rij": .row, "row": .row, "regel": .row,
    ]
    private static let ordinals: [String: Int] = [
        "eerste": 1, "tweede": 2, "derde": 3, "vierde": 4, "vijfde": 5, "zesde": 6, "laatste": -1, "onderste": -1, "bovenste": 1,
        "first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5, "sixth": 6, "last": -1,
    ]
    private static let nearWords: Set<String> = ["bij", "naast", "achter", "beside", "near", "voor", "for", "van", "of"]

    private func click(_ words: [String]) -> PilotCommand? {
        if let command = Self.keys(words) { return command }
        var rest = words
        var kind: ClickKind = .single
        switch rest[0] {
        case "dubbelklik", "dubbelklikken", "doubleclick":
            kind = .double
            rest.removeFirst()
        case "rechtsklik", "rechterklik", "rightclick", "rechtermuisknop", "rechtermuisklik":
            kind = .right
            rest.removeFirst()
        case "dubbel", "double", "rechts", "right":
            guard rest.count > 1, ["klik", "klikken", "click"].contains(rest[1]) else { return nil }
            kind = rest[0].hasPrefix("r") ? .right : .double
            rest.removeFirst(2)
        default:
            guard Self.clickVerbs.contains(rest[0]) else { return nil }
            rest.removeFirst()
        }
        if rest.first == "met", rest.count > 2, rest[1] == "rechts" { // "klik met rechts op"
            kind = .right
            rest.removeFirst(2)
        }
        while let word = rest.first, ["op", "on", "at"].contains(word) { rest.removeFirst() }
        if rest.isEmpty || ["hier", "here", "dit", "this"].contains(rest.joined(separator: " ")) { return .clickHere(kind) }
        if kind == .single, let number = SpokenText.number(rest.first == "nummer" || rest.first == "number" ? Array(rest.dropFirst()) : rest) {
            return .pick(number)
        }
        return .click(target(rest), kind)
    }

    /// "vink akkoord aan", "zet wifi uit", "zet een vinkje bij rapport".
    private func switchOnOff(_ words: [String]) -> PilotCommand? {
        guard words.count > 1, ["vink", "zet", "turn", "check", "uncheck", "tick"].contains(words[0]) else { return nil }
        var rest = Array(words.dropFirst())
        var desired: Bool?
        if words[0] == "check" || words[0] == "tick" { desired = true }
        if words[0] == "uncheck" { desired = false }
        if let last = rest.last, ["aan", "on"].contains(last) { desired = true; rest.removeLast() }
        else if let last = rest.last, ["uit", "off"].contains(last) { desired = false; rest.removeLast() }
        else if words[0] == "turn", ["on", "off"].contains(rest[0]) { desired = rest.removeFirst() == "on" }
        else if words[0] == "zet" || words[0] == "vink" {
            guard rest.contains(where: { Self.kinds[$0] == .checkbox }) else { return nil }
            desired = true
        }
        guard desired != nil, !rest.isEmpty else { return nil }
        var target = target(rest)
        target.kind = .checkbox
        target.desired = desired
        return .click(target, .single)
    }

    /// Reads "het tweede vinkje bij rapport in chrome".
    func target(_ words: [String]) -> SpokenTarget {
        var rest = words
        var result = SpokenTarget()
        result.app = Self.takeApp(&rest, apps: apps)
        let articles: Set<String> = ["de", "het", "een", "the", "a", "an", "die", "dat", "deze", "that"]
        func dropArticles() { while rest.count > 1, let word = rest.first, articles.contains(word) { rest.removeFirst() } }
        dropArticles()
        if rest.count > 1, let ordinal = Self.ordinals[rest[0]] {
            result.ordinal = ordinal
            rest.removeFirst()
        }
        // The kind of control, at the front ("knop opslaan") or the end ("opslaan knop").
        if let kind = Self.kinds[rest[0]] {
            result.kind = kind
            rest.removeFirst()
            if let word = rest.first, Self.nearWords.contains(word), rest.count > 1 {
                rest.removeFirst()
                dropArticles()
                result.near = rest.joined(separator: " ")
                rest = []
            }
        } else if rest.count > 1, let last = rest.last, let kind = Self.kinds[last] {
            result.kind = kind
            rest.removeLast()
        } else if let index = rest.firstIndex(where: { ["bij", "naast", "beside"].contains($0) }), index > 0, index + 1 < rest.count {
            // "opslaan bij rapport": a name and what it's beside.
            result.near = rest[(index + 1)...].filter { !articles.contains($0) }.joined(separator: " ")
            rest = Array(rest[..<index])
            if rest.count > 1, let last = rest.last, let kind = Self.kinds[last] {
                result.kind = kind
                rest.removeLast()
            }
        }
        dropArticles()
        result.phrase = rest.joined(separator: " ")
        return result
    }

    /// Takes "in Chrome" off the end when it names an app Nib knows.
    static func takeApp(_ words: inout [String], apps: [String]) -> String? {
        guard let index = words.lastIndex(where: { ["in", "op", "on"].contains($0) }), index > 0, index + 1 < words.count else { return nil }
        // In "geef toestemming in Claude als …" the name is followed by the condition.
        let tail = Array(words[(index + 1)...])
        for length in stride(from: min(tail.count, 3), through: 1, by: -1) {
            let after = tail.dropFirst(length).first
            guard after == nil || conditionWords.contains(after ?? "") || after == "om" || after == "to" else { continue }
            let name = tail[..<length].joined(separator: " ")
            guard let app = AppName.match(name, in: apps) else { continue }
            words.removeSubrange(index..<(index + 1 + length))
            return app
        }
        return nil
    }

    // MARK: Words

    private static let typeVerbs: Set<String> = ["typ", "type", "tiep", "typen", "tik"]
    static let writeVerbs: Set<String> = [
        "schrijf", "herschrijf", "vertaal", "beantwoord", "antwoord", "verbeter", "maak", "vat", "kort", "write", "rewrite", "translate", "reply", "answer",
        "improve", "fix", "make", "shorten", "summarize", "summarise",
    ]

    private static let answers: [String: PilotCommand] = {
        var table: [String: PilotCommand] = [:]
        for phrase in ["ja", "yes", "yep", "klopt", "doe maar", "oke", "ok", "ja doe maar", "do it", "go ahead"] { table[phrase] = .yes }
        for phrase in ["nee", "no", "stop", "annuleer", "annuleren", "cancel", "laat maar", "never mind", "stop maar", "toch niet", "toch maar niet", "laat maar zitten", "doe maar niet", "doe dat maar niet", "hou maar op", "houd maar op", "forget it"] { table[phrase] = .no }
        for phrase in ["stop met luisteren", "stop luisteren", "luister niet meer", "stop listening"] { table[phrase] = .stopListening }
        for phrase in ["raster", "toon raster", "toon het raster", "laat raster zien", "show grid", "grid"] { table[phrase] = .showGrid }
        for phrase in ["verberg raster", "verberg het raster", "verberg", "hide", "hide grid"] { table[phrase] = .hide }
        return table
    }()

    static func withoutPoliteness(_ words: [String]) -> [String] {
        var words = words
        let openers = [["hey", "nib"], ["he", "nib"], ["oke", "nib"], ["ok", "nib"], ["nib"], ["kun", "je"], ["kan", "je"], ["wil", "je"], ["zou", "je"], ["mag", "je"],
                       ["can", "you"], ["could", "you"], ["please"], ["alsjeblieft"], ["en"], ["even"],
                       ["dan"], ["oh"], ["oke"], ["ok"], ["okay"], ["nou"], ["eh"], ["uh"], ["uhm"], ["ehm"]]
        var changed = true
        while changed {
            changed = false
            for opener in openers where words.count > opener.count && Array(words.prefix(opener.count)) == opener {
                words.removeFirst(opener.count)
                changed = true
            }
            for closer in ["alsjeblieft", "graag", "please", "even"] where words.count > 1 && words.last == closer {
                words.removeLast()
                changed = true
            }
        }
        return words
    }

    static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,;!?…")))
    }

    /// The text after its first `count` words, as it was said. With `after`, everything up to
    /// and including that word (the verb) goes.
    private static func dropping(_ count: Int, wordsFrom text: String, after verb: String? = nil) -> String? {
        var rest = Substring(text)
        var left = count
        while left > 0 {
            rest = rest.drop { $0.isWhitespace }
            let word = rest.prefix { !$0.isWhitespace }
            guard !word.isEmpty else { return nil }
            rest = rest.dropFirst(word.count)
            let normalized = SpokenText.normalize(String(word))
            if let verb { if normalized == verb { left = 0 } } else { left -= max(1, normalized.split(separator: " ").count) }
        }
        let result = rest.trimmingCharacters(in: .whitespaces)
        return result.isEmpty ? nil : result
    }
}

/// Finding an app by a spoken name.
nonisolated enum AppName {
    /// "chrome" → "Google Chrome", "word" → "Microsoft Word", "vs code" → "Visual Studio Code".
    static func match(_ spoken: String, in apps: [String]) -> String? {
        let wanted = SpokenText.normalize(spoken)
        guard wanted.count > 1 else { return nil }
        let alias = ["vs code": "visual studio code", "vscode": "visual studio code", "verkenner": "finder", "systeeminstellingen": "system settings",
                     "instellingen": "system settings", "berichten": "messages", "agenda": "calendar", "notities": "notes"][wanted]
        var best: (name: String, score: Double)?
        for app in apps {
            let name = SpokenText.normalize(app)
            let words = name.split(separator: " ").map(String.init)
            var score = 0.0
            if name == wanted || name == alias { score = 1 }
            else if words.contains(wanted) { score = 0.95 - 0.01 * Double(words.count) }
            else if name.hasPrefix(wanted + " ") || name.hasSuffix(" " + wanted) { score = 0.93 }
            else if wanted.count > 3 {
                let whole = SpokenText.similarity(name, wanted)
                let part = words.filter { $0.count > 3 }.map { SpokenText.similarity($0, wanted) }.max() ?? 0
                score = max(whole, part - 0.03)
                if score < 0.8 { score = 0 }
            }
            if score > (best?.score ?? 0) { best = (app, score) }
        }
        return best?.name
    }
}

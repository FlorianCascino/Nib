import Foundation

/// The Mac's own knobs, turned without a model and without looking at the screen.
nonisolated enum MacAction: Equatable, Codable, Sendable {
    enum Media: String, Codable, Sendable { case playPause, next, previous }
    enum Place: String, Codable, Sendable { case left, right, top, bottom, full, center, otherScreen }

    /// 0–100.
    case volume(Int)
    case louder(Bool)
    case mute(Bool)
    case media(Media)
    case darkMode(Bool)
    case wifi(Bool)
    case window(Place)
    /// Of the whole screen, or of a part you choose.
    case screenshot(isPart: Bool)
    case lock
}

/// Sentences about Nib's own sections and about the Mac itself. Only when every word is
/// accounted for: "zet het geluid uit in die video" is about something else.
nonisolated enum DirectPhrase {
    static func parse(_ spoken: [String], now: Date = .now) -> PilotCommand? {
        guard (1...14).contains(spoken.count) else { return nil }
        var words = spoken
        // "Tot vijf uur" and "25 minuten" can stand anywhere.
        let minutes = takeUntil(&words, now: now) ?? takeDuration(&words)
        let said = Set(words)
        func has(_ any: String...) -> Bool { !said.isDisjoint(with: any) }
        /// Nothing in the sentence but these and the small words.
        func only(_ known: String...) -> Bool { said.subtracting(known).subtracting(small).isEmpty }
        let joined = words.joined(separator: " ")

        // Focus
        let timers = ["focus", "focustimer", "focussessie", "focussen", "focusblok", "timer", "pomodoro", "sessie", "session", "concentratie"]
        if !said.isDisjoint(with: timers), said.subtracting(timers).subtracting(small).subtracting(["start", "begin", "zet", "set", "doe", "stop", "stoppen", "beeindig", "end", "pauzeer", "pauze", "pause", "hervat", "resume", "verder", "ga", "opnieuw", "uit", "aan", "op", "off", "cancel", "annuleer", "run"]).isEmpty {
            if has("stop", "stoppen", "beeindig", "end", "uit", "off", "cancel", "annuleer") { return .nib(.stopTimer) }
            if has("pauzeer", "pauze", "pause") { return .nib(.pauseTimer) }
            if has("hervat", "resume", "verder") { return .nib(.resumeTimer) }
            // "Timer" alone could be a page; a length or a verb makes it one of these.
            if minutes != nil || has("start", "begin", "zet", "set", "run", "doe") || joined == "focus" { return .nib(.focus(minutes: minutes)) }
        }
        if has("pauze", "break"), only("pauze", "break", "start", "neem", "take", "begin", "korte", "short"), minutes != nil || has("start", "neem", "take", "begin") { return .nib(.rest(minutes: minutes)) }

        // Awake
        if has("wakker", "awake"), only("wakker", "awake", "houd", "hou", "keep", "blijf", "stay", "mac", "computer", "laptop", "scherm", "screen", "niet", "meer", "stop", "langer", "no", "dont", "longer", "keeping", "houden") {
            return has("niet", "stop", "no", "dont") ? .nib(.letSleep) : .nib(.stayAwake(minutes: minutes))
        }
        if has("slapen", "slaapstand", "sleep"), has("niet", "geen", "dont", "not"), only("slapen", "slaapstand", "sleep", "niet", "geen", "dont", "not", "laat", "let", "mac", "computer", "laptop", "gaan", "ga", "go", "in") { return .nib(.stayAwake(minutes: minutes)) }

        // Murmur
        if has("opname", "opnemen", "opneemt", "neem", "record", "recording"), only("opname", "opnemen", "neem", "op", "record", "recording", "start", "begin", "stop", "beeindig", "end", "murmur", "gesprek", "vergadering", "overleg", "meeting", "call", "met", "nieuwe", "new", "with", "maak", "klaar"),
           joined != "op", has("opname", "opnemen", "record", "recording") || (said.contains("neem") && said.contains("op")) {
            return .nib(has("stop", "beeindig", "end", "klaar") ? .stopRecording : .record)
        }

        if ["wat heb ik gekopieerd", "wat heb ik net gekopieerd", "wat heb ik als laatste gekopieerd", "wat staat er op mijn klembord", "wat staat er op het klembord", "wat zit er op mijn klembord", "laat zien wat ik gekopieerd heb", "laat mijn klembord zien", "toon mijn klembord", "toon klembord",
            "what did i copy", "what is on my clipboard", "whats on my clipboard", "show my clipboard", "show me what i copied"].contains(joined) { return .nib(.copied) }

        // Clipboard: what isn't there any more. The rest is in WritingPhrase.
        if let first = words.first, ["plak", "paste"].contains(first), words.count > 1 {
            if only("plak", "paste", "vorige", "previous", "item", "ding", "tekst", "text", "one", "thing", "eerdere", "ervoor", "before"), has("vorige", "previous", "eerdere", "ervoor", "before") { return .nib(.paste(1)) }
            for (index, name) in [["tweede", "second"], ["derde", "third"], ["vierde", "fourth"], ["vijfde", "fifth"]].enumerated() where !said.isDisjoint(with: name) {
                if said.subtracting(name).subtracting(small).subtracting(["plak", "paste", "item", "ding", "one", "thing", "laatste", "last"]).isEmpty { return .nib(.paste(index + 1)) }
            }
            // "Plak wat ik vanochtend uit Excel kopieerde", "plak de link die ik uit Slack gekopieerd heb"
            if has("kopieerde", "gekopieerd", "copied") {
                let kind = words.lazy.compactMap { WritingPhrase.kinds[$0] }.first
                let moments: [String: CopiedMoment] = ["vanochtend": .morning, "vanmorgen": .morning, "morning": .morning, "vanmiddag": .afternoon, "afternoon": .afternoon, "vanavond": .evening, "gisteren": .yesterday, "gister": .yesterday, "yesterday": .yesterday, "vandaag": .today, "today": .today]
                let moment = words.lazy.compactMap { moments[$0] }.first
                let about = words.dropFirst().filter { !small.contains($0) && WritingPhrase.kinds[$0] == nil && moments[$0] == nil && !["wat", "what", "kopieerde", "gekopieerd", "copied", "heb", "had", "have", "uit", "from", "net", "earlier", "this", "straks", "daarnet", "eerder", "over", "about", "tekst", "text", "hier", "here", "erin"].contains($0) }
                return .nib(about.isEmpty && kind == nil && moment == nil ? .paste(1) : .pasteAbout(about, kind, moment))
            }
        }

        // Sound
        let sound = ["volume", "geluid", "sound", "audio"]
        if !said.isDisjoint(with: sound) {
            let rest = words.filter { !sound.contains($0) && !small.contains($0) && !["zet", "set", "doe", "put", "turn", "op", "to", "naar", "procent", "percent", "maak", "make"].contains($0) }
            if rest.isEmpty || SpokenText.number(rest) != nil {
                if let value = SpokenText.number(rest), (0...100).contains(value) { return .mac(.volume(value)) }
            } else if rest.count == 1 {
                switch rest[0] {
                case "uit", "off", "dempen", "demp", "mute", "weg": return .mac(.mute(true))
                case "aan", "on", "unmute", "terug": return .mac(.mute(false))
                case "harder", "omhoog", "up", "louder", "hoger": return .mac(.louder(true))
                case "zachter", "omlaag", "down", "quieter", "lager", "softer": return .mac(.louder(false))
                case "maximaal", "vol", "maximum", "max", "full": return .mac(.volume(100))
                case "helft", "half": return .mac(.volume(50))
                default: break
                }
            }
        }
        switch joined {
        case "mute", "demp", "stil", "dempen": return .mac(.mute(true))
        case "unmute": return .mac(.mute(false))
        case "harder", "louder", "wat harder", "iets harder": return .mac(.louder(true))
        case "zachter", "quieter", "softer", "wat zachter", "iets zachter": return .mac(.louder(false))
        default: break
        }

        // Music
        let music = ["muziek", "music", "nummer", "liedje", "song", "track", "spotify", "podcast"]
        if !said.isDisjoint(with: music), said.subtracting(music).subtracting(small).subtracting(["pauzeer", "pauze", "pause", "stop", "speel", "play", "af", "verder", "hervat", "resume", "volgende", "volgend", "next", "vorige", "vorig", "previous", "start", "zet", "aan", "uit", "op", "sla", "over", "skip", "on", "off", "turn"]).isEmpty {
            if has("volgende", "volgend", "next", "skip") || (said.contains("sla") && said.contains("over")) { return .mac(.media(.next)) }
            if has("vorige", "vorig", "previous") { return .mac(.media(.previous)) }
            if has("pauzeer", "pauze", "pause", "stop", "speel", "play", "hervat", "resume", "verder", "start", "aan", "uit", "on", "off"), !said.contains("spotify") || !has("start") { return .mac(.media(.playPause)) }
        }

        // Look and connections
        if joined.contains("donkere modus") || joined.contains("dark mode") || joined.contains("donkere weergave"), only("donkere", "modus", "weergave", "dark", "mode", "zet", "turn", "switch", "aan", "uit", "on", "off", "doe", "naar", "to", "ga") {
            return .mac(.darkMode(!has("uit", "off")))
        }
        if joined.contains("lichte modus") || joined.contains("light mode"), only("lichte", "modus", "light", "mode", "zet", "turn", "switch", "aan", "on", "doe", "naar", "to", "ga") { return .mac(.darkMode(false)) }
        if has("wifi"), has("aan", "uit", "on", "off"), only("wifi", "zet", "turn", "switch", "doe", "aan", "uit", "on", "off") { return .mac(.wifi(has("aan", "on"))) }

        // Windows
        let window = ["venster", "window", "raam", "app"]
        if !said.isDisjoint(with: window), !said.contains("nieuw"), !said.contains("new"),
           said.subtracting(window).subtracting(small).subtracting(["zet", "put", "move", "verplaats", "schuif", "sleep", "naar", "to", "links", "rechts", "left", "right", "boven", "onder", "top", "bottom", "helft", "half", "volledig", "vol", "vullend", "groot", "maximaliseer", "maximize", "full", "midden", "center", "middle", "andere", "other", "tweede", "second", "scherm", "screen", "op", "on", "over", "hele", "whole", "maak", "make", "beeldvullend", "kant", "side"]).isEmpty {
            if has("andere", "other", "tweede", "second"), has("scherm", "screen") { return .mac(.window(.otherScreen)) }
            if has("links", "left") { return .mac(.window(.left)) }
            if has("rechts", "right") { return .mac(.window(.right)) }
            if has("boven", "top") { return .mac(.window(.top)) }
            if has("onder", "bottom") { return .mac(.window(.bottom)) }
            if has("midden", "center", "middle") { return .mac(.window(.center)) }
            if has("volledig", "vol", "vullend", "groot", "maximaliseer", "maximize", "full", "hele", "whole", "beeldvullend") { return .mac(.window(.full)) }
        }

        // A picture, and locking
        if has("schermfoto", "schermafbeelding", "schermafdruk", "screenshot", "screendump"), only("schermfoto", "schermafbeelding", "schermafdruk", "screenshot", "screendump", "maak", "neem", "take", "make", "van", "of", "deel", "part", "stuk", "scherm", "screen", "venster", "window", "hele", "whole", "selectie", "selection") {
            return .mac(.screenshot(isPart: has("deel", "part", "stuk", "selectie", "selection", "venster", "window")))
        }
        if has("vergrendel", "vergrendelen", "lock"), only("vergrendel", "vergrendelen", "lock", "mac", "scherm", "screen", "computer", "laptop") , words.count > 1 { return .mac(.lock) }

        // Slides and pages
        if has("dia", "slide", "pagina", "page", "sheet"), only("dia", "slide", "pagina", "page", "sheet", "ga", "go", "naar", "to", "volgende", "vorige", "next", "previous"), has("volgende", "next", "vorige", "previous") {
            return .press(KeyPress(key: has("volgende", "next") ? "pageDown" : "pageUp"), times: 1)
        }
        return folder(words)
    }

    /// Words that change nothing about what is meant.
    private static let small: Set<String> = ["de", "het", "een", "the", "a", "an", "mijn", "my", "dit", "deze", "die", "dat", "this", "that", "van", "voor", "for", "of", "in", "nu", "now", "maar", "eens", "weer", "again", "ik", "i", "me", "wil", "want", "lang", "long", "met", "with", "nib", "just", "please", "graag", "alsjeblieft", "tot"]

    // MARK: Folders

    private static let folders: [String: String] = [
        "downloads": "Downloads", "download": "Downloads", "documenten": "Documents", "documents": "Documents", "bureaublad": "Desktop", "desktop": "Desktop",
        "afbeeldingen": "Pictures", "pictures": "Pictures", "films": "Movies", "movies": "Movies", "muziekmap": "Music", "thuismap": "", "home": "",
    ]

    /// "Open mijn downloads", "ga naar de map documenten".
    private static func folder(_ words: [String]) -> PilotCommand? {
        guard let first = words.first, ["open", "ga", "go", "toon", "show"].contains(first) else { return nil }
        let rest = words.dropFirst().filter { !["naar", "to", "de", "het", "the", "mijn", "my", "map", "folder"].contains($0) }
        guard rest.count == 1, let name = rest.first.flatMap({ folders[$0] }) else { return nil }
        return .open(name.isEmpty ? "~" : "~/\(name)")
    }

    // MARK: How long

    /// Takes "tot vijf uur" out: the minutes until then.
    private static func takeUntil(_ words: inout [String], now: Date) -> Int? {
        guard let index = words.firstIndex(where: { ["tot", "until", "till"].contains($0) }), index + 1 < words.count else { return nil }
        guard let found = SpokenTime.find(in: ["om"] + words[(index + 1)...]), found.range.lowerBound == 0, let date = found.time.date(after: now) else { return nil }
        words.removeSubrange(index..<(index + found.range.count))
        return max(1, Int((date.timeIntervalSince(now) / 60).rounded()))
    }

    /// Takes "25 minuten", "anderhalf uur" or "een kwartier" out, in minutes.
    private static func takeDuration(_ words: inout [String]) -> Int? {
        for index in words.indices {
            if words[index] == "anderhalf", index + 1 < words.count, ["uur", "uurtje"].contains(words[index + 1]) {
                words.removeSubrange(index...(index + 1))
                return 90
            }
            guard let found = SpokenTime.duration(at: index, in: words) else { continue }
            words.removeSubrange(index..<(index + found.count))
            return max(1, found.seconds / 60)
        }
        return nil
    }
}

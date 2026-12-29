import Foundation

/// Sentences about a FigJam board or a Figma file that need no model.
nonisolated enum FigmaPhrase {
    static func parse(_ said: WorkPhrase.Said) -> [WorkOrder]? {
        let (text, words) = (said.text, said.words)
        let isSticky = said.has(stickies)
        let points = said.has("deze", "die", "dit", "ze", "selectie", "these", "this", "them", "those", "selection", "geselecteerde", "selected")

        if isSticky, ["hoeveel", "how"].contains(said.first), words.count <= 7 { return [WorkOrder(.count, "stickies")] }
        if said.has(WorkPhrase.removing), !said.has(WorkPhrase.thinking), points || isSticky, words.count <= 6 { return [WorkOrder(.delete, "selection")] }
        if points, words.count <= 7, ["maak", "kleur", "make", "color", "colour", "geef", "zet"].contains(said.first), let tint = words.lazy.compactMap({ tints[$0] }).first { return [WorkOrder(.colour, "selection \(tint)")] }

        // "Zet deze in een sectie Ideeën", "maak een sectie Risico's"
        if let match = text.wholeMatch(of: /(?i).*?\b(?:sectie|section|vak|groep|group)\b\s*(?:toe|aan)?\s*(?:met de naam|met de titel|genaamd|called|named|met|voor|with|for)?\s*[:,]?\s*(.*)/), !said.has(WorkPhrase.thinking) {
            let name = WorkPhrase.capitalised(WorkPhrase.trimmed(String(match.1)))
            if points { return [WorkOrder(.group, "selection", [name.isEmpty ? "Groep" : name])] }
            if said.has(WorkPhrase.making), !name.isEmpty, SpokenText.words(name).count <= 6 { return [WorkOrder(.section, "", [name])] }
        }

        if ["orden", "ruim", "rangschik", "arrange", "tidy", "organize", "lijn", "verdeel", "zet", "align"].contains(said.first), words.count <= 9, said.has("raster", "netjes", "grid", "op", "recht", "uit", "neatly", "up", "tidy", "rijtje", "orden", "arrange", "bij") , points || isSticky,
           !said.has("onderwerp", "thema", "themas", "topic", "theme", "themes", "betekenis", "stickies") || said.has("raster", "netjes", "grid", "recht", "neatly", "rijtje") { return [WorkOrder(.tidy, "selection")] }

        if isSticky, let order = sticky(said) { return order }
        if let order = flow(said) { return [order] }
        return nil
    }

    static let stickies: Set<String> = ["sticky", "stickies", "stikkie", "stikkies", "stickie", "stikky", "sticker", "stickers", "stickynote", "postit", "postits", "geeltje", "geeltjes", "plakbriefje", "plakbriefjes", "briefje", "briefjes", "memo", "memos"]
    static let tints: [String: String] = ["geel": "yellow", "gele": "yellow", "yellow": "yellow", "groen": "green", "groene": "green", "green": "green", "blauw": "blue", "blauwe": "blue", "blue": "blue", "roze": "pink", "roos": "pink", "pink": "pink", "rood": "pink", "rode": "pink", "red": "pink", "oranje": "orange", "orange": "orange", "paars": "violet", "paarse": "violet", "purple": "violet", "violet": "violet", "grijs": "gray", "grijze": "gray", "gray": "gray", "grey": "gray"]

    /// "Plaats een sticky met betere zoekfunctie", "drie stickies: prijs, levertijd en service"
    private static func sticky(_ said: WorkPhrase.Said) -> [WorkOrder]? {
        let text = said.text
        let tint = said.words.prefix(8).lazy.compactMap { tints[$0] }.first ?? ""
        // "Maak stickies van wat ik gekopieerd heb", "zet deze regels op stickies"
        if !said.has(WorkPhrase.thinking.subtracting(["elke", "iedere", "alle", "each", "every", "all"])), said.has("gekopieerd", "gekopieerde", "klembord", "copied", "clipboard", "kopie") || (said.has("regel", "line") && said.has("elke", "iedere", "every", "each", "per")) { return [WorkOrder(.sticky, ("copied " + tint).trimmingCharacters(in: .whitespaces))] }
        let names = "(?:sticky\\s?notes?|sticky|stickies|sti[ck]+ies?|stikky|stickers?|post-?its?|geeltjes?|(?:plak)?briefjes?|memo'?s?)"
        guard let head = text.range(of: "(?i)\\b\(names)\\b", options: .regularExpression) else { return nil }
        let before = SpokenText.words(String(text[..<head.lowerBound])), after = String(text[head.upperBound...])
        // "Zet betere zoekfunctie op een sticky"
        if let first = before.first, ["zet", "schrijf", "plaats", "put", "write", "noteer"].contains(first), after.trimmingCharacters(in: .whitespaces).isEmpty || SpokenText.words(after).count <= 1,
           let match = text.wholeMatch(of: /(?i)(?:zet|schrijf|plaats|put|write|noteer)\s+(.+?)\s+(?:op|on)\s+(?:een |a |de |the |gele |groene |blauwe |roze |oranje |paarse |yellow |green |blue |pink )*(?:losse |aparte |separate )?\S+(?:\s\S+)?/) {
            let said = String(match.1)
            guard Set(SpokenText.words(said)).isDisjoint(with: ["dit", "deze", "die", "this", "these", "ideeen", "ideas"]) else { return nil }
            return [WorkOrder(.sticky, tint, items(said, isSeveral: before.contains("losse") || text.contains(/(?i)stickies|geeltjes|post-?its/)))]
        }
        let isMaking = before.isEmpty || before.contains { WorkPhrase.making.contains($0) } || before.allSatisfy { ["een", "a", "nog", "another", "gele", "groene", "blauwe", "roze", "oranje", "paarse"].contains($0) || SpokenText.number([$0]) != nil }
        guard isMaking, let match = after.wholeMatch(of: /(?i)\s*(?:toe|erbij|neer|aan toe)?\s*(?:met de tekst|met daarop|met daarin|met erop|waarop staat|met|saying|that says?|with|voor|for|op het bord|on the board)?\s*(?:de tekst\s+|the text\s+)?\s*[:,]?\s*(.*)/) else { return nil }
        let content = WorkPhrase.trimmed(String(match.1))
        // An empty one, to type in yourself.
        guard !content.isEmpty else { return said.words.count <= 7 && !said.has(WorkPhrase.thinking) ? [WorkOrder(.sticky, tint, [""])] : nil }
        let first = SpokenText.words(content).first ?? ""
        if ["over", "about", "waarop", "waarin", "van", "uit", "from", "bij", "per", "ideeen", "ideas", "ideetjes", "suggesties", "redenen", "oplossingen", "voorbeelden", "vragen", "bezwaren", "risicos", "argumenten"].contains(first) || !Set(SpokenText.words(content).prefix(3)).isDisjoint(with: ["ideeen", "ideas", "ideetjes", "mogelijke", "possible", "verschillende", "suggesties", "deze", "elk", "een voor"]) && SpokenText.words(content).count > 2 { return nil }
        let isSeveral = text[head].lowercased().hasSuffix("s") && !text[head].lowercased().hasSuffix("sticky notes") || text.contains(/(?i)stickies|sticky notes|geeltjes|briefjes|post-?its/)
        return [WorkOrder(.sticky, tint, items(content, isSeveral: isSeveral))]
    }

    private static func items(_ text: String, isSeveral: Bool) -> [String] {
        isSeveral ? WorkPhrase.items(text) : [WorkPhrase.capitalised(text.trimmingCharacters(in: CharacterSet(charactersIn: "\"“”„‘’")))]
    }

    /// "Teken een flow: aanmelden, bevestigen, klaar", "een flow van start naar kassa naar bedankt"
    private static func flow(_ said: WorkPhrase.Said) -> WorkOrder? {
        guard said.has("flow", "flowchart", "stroomschema", "processtappen", "stappen"), said.has(WorkPhrase.making) || said.text.contains(":"),
              let match = said.text.wholeMatch(of: /(?i).*?\b(?:flow|flowchart|stroomschema|stappen|processtappen)\b\s*(?:met de stappen|met|van|with|from|with the steps)?\s*[:,]?\s*(.+)/) else { return nil }
        let content = String(match.1)
        var steps = content.split(separator: /(?i)\s*(?:->|→|\bnaar\b|\bto\b|\bdan\b|\bthen\b|\bdaarna\b)\s*/).map { WorkPhrase.trimmed(String($0)) }.filter { !$0.isEmpty }
        if steps.count < 2 { steps = WorkPhrase.items(content) }
        guard steps.count >= 2, steps.allSatisfy({ SpokenText.words($0).count <= 6 }) else { return nil }
        return WorkOrder(.flow, "", steps.map(WorkPhrase.capitalised))
    }
}

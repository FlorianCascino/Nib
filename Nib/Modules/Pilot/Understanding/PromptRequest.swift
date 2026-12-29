import Foundation

/// "Schrijf een prompt die …": the text is an instruction to an AI, and small models tend
/// to talk about it, carry it out or make things up. Tried with Qwen3.5 4B: without this
/// it wrote "Hier is een prompt voor …", with it the instruction itself.
nonisolated enum PromptRequest {
    static func asks(_ request: String) -> Bool {
        !Set(SpokenText.words(request)).isDisjoint(with: ["prompt", "prompts", "prom"])
    }

    /// Extra instructions for the model that writes it; nil when it isn't a prompt.
    /// - Parameter isForMake: it goes to Figma Make, which builds what the prompt describes.
    static func guidance(for request: String, isForMake: Bool = false) -> String? {
        guard asks(request) else { return nil }
        if isForMake || isAboutMake(request) { return isChange(request) ? makeChange : make(isDutch: SpokenLanguage.isDutch(request)) }
        return """
        The person wants a prompt: the instruction they will send to an AI assistant. Give that instruction itself, spoken to the assistant, in the language of the request: what to do, with what, and in what form the result should come. \
        Two to six sentences, or a short list when there is much to say. Add no features, facts, names or wishes of your own: when something matters and wasn't said, let the assistant ask about it first. \
        Don't carry out the instruction, and don't write "prompt" in it.

        """ + (SpokenLanguage.isDutch(request) ? dutch : english)
    }

    /// "Schrijf een prompt voor Figma Make …", "… voor een prototype van …"
    static func isAboutMake(_ request: String) -> Bool {
        let plain = " " + SpokenText.normalize(request) + " "
        return [" figma make ", " in make ", " voor make ", " for make ", " prototype ", " prototypes ", " klikbaar ", " klikbare ", " clickable "].contains { plain.contains($0) }
    }

    /// Figma's own advice: task, context, elements, behaviour, constraints. A change to
    /// something that is there already needs only the change.
    private static func make(isDutch: Bool) -> String {
        """
        The person wants a prompt for Figma Make, an AI that builds a working prototype of an app or website from a description. Give that prompt itself, in the language of the request. \
        When it is about something new, write these five parts, each one to four short sentences or points, with these words in front: \(isDutch ? "Doel, Context, Onderdelen, Gedrag, Grenzen" : "Goal, Context, Elements, Behaviour, Limits"). \
        The goal is what has to be built. Context is who uses it and why. Elements are the screens and what is on each of them. Behaviour is what happens when someone clicks, fills in or makes a mistake. Limits are the platform, the style and what must not be in it. \
        Work out what the request and the material ask for, and use their words, names and figures. Leave a part out when you would have to make it up. No colours, brands or features that nobody asked for. \
        Don't build it yourself, no code, no introduction.
        """
    }

    /// "… om de knop groter te maken": something is there already.
    static func isChange(_ request: String) -> Bool {
        let words = Set(SpokenText.words(request))
        return !words.isDisjoint(with: ["groter", "kleiner", "verander", "veranderen", "wijzig", "wijzigen", "aanpassen", "aanpast", "verplaats", "verplaatsen", "verwijder", "verwijderen", "verberg", "verbergen", "vervang", "vervangen", "repareer", "repareren", "fix", "herstel", "herstellen", "weghalen", "weghaalt", "toevoegen", "toevoegt",
                                        "bigger", "larger", "smaller", "change", "changes", "move", "moves", "remove", "removes", "hide", "replace", "repair", "adjust"])
    }

    private static let makeChange = """
    The person wants a prompt for Figma Make, an AI that builds prototypes and changes them on request. The prototype exists already; this is about a change to it. \
    Give that prompt itself, spoken to the AI, in the language of the request: what has to change, where, and what that does when someone uses it, in one to four sentences. \
    End with one sentence that everything else has to stay as it is. Add nothing that nobody asked for. No headings, no introduction.

    Example. Request: schrijf een prompt om het menu links te zetten en kleiner te maken
    Answer: Zet het menu aan de linkerkant van het scherm en maak het smaller, zodat de inhoud meer ruimte krijgt. Laat de volgorde en de namen van de menupunten gelijk. Verander verder niets aan het ontwerp.
    """

    private static let dutch = """
    Example. Request: schrijf een prompt om deze link te laten vertalen
    The link: https://voorbeeld.nl/a
    Answer: Open https://voorbeeld.nl/a en vertaal de tekst naar het Nederlands. Houd de opbouw en de tussenkoppen gelijk en vertaal vaktermen alleen als er een gangbaar Nederlands woord voor is. Zet onder de vertaling welke zinnen je lastig vond.
    """
    private static let english = """
    Example. Request: write a prompt to have this link translated
    The link: https://example.org/a
    Answer: Open https://example.org/a and translate the text into English. Keep the structure and the headings, and only translate technical terms when there is a common English word for them. Below the translation, list the sentences you found hard.
    """

    /// What the model is asked, with the copied link spelled out. "En plak de link erin" has
    /// done its work by then.
    static func order(_ request: String, link: String?) -> String {
        guard let link else { return request }
        let plain = request.replacing(/(?i),?\s+(?:en|and)\s+(?:plak|zet|paste|put)\s+[^,.;]{0,40}\b(?:link|url)\b[^,.;]{0,40}$/, with: "")
        return "\(plain)\nThe link: \(link)\nWrite that link out in the text, exactly like that."
    }

    /// Takes "Hier is een prompt voor …:" off the front.
    static func withoutPreamble(_ text: String) -> String {
        guard let match = text.prefixMatch(of: /(?i)(?:natuurlijk|zeker|sure|certainly|of course)?[!,.]?\s*(?:hier is|hieronder staat|hier volgt|here is|here's|below is)[^\n:]{0,120}:\s*\n+/) else { return text }
        let rest = String(text[match.range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        return rest.isEmpty ? text : rest
    }
}

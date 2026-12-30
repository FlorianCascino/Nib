import Foundation

/// What you can say, for the page in the section. Every sentence in here is tried in a test.
nonisolated enum PilotGuide {
    struct Group: Equatable, Sendable {
        var title: String
        var phrases: [String]
    }

    static func groups(dutch: Bool) -> [Group] {
        [Group(title: "While you dictate", phrases: writing(dutch: dutch)),
         Group(title: "Hands-free", phrases: dutch ? ["dicteer", "stop met dicteren", "verstuur het"] : ["dictate", "stop dictating", "send it"]),
         Group(title: "On the screen", phrases: dutch ? ["klik op Opslaan", "scroll naar beneden", "open Outlook"] : ["click Save", "scroll down", "open Outlook"]),
         Group(title: "With numbers", phrases: dutch ? ["toon nummers", "laat de nummers staan", "nummer 12", "nummers weg"] : ["show numbers", "keep the numbers", "number 12", "hide the numbers"]),
         Group(title: "A task", phrases: tasks(dutch: dutch)),
         Group(title: "Later, or every time", phrases: later(dutch: dutch)),
         Group(title: "What you do more often", phrases: dutch ? ["bewaar dit als weekrapport", "doe weekrapport", "onthoud dat mijn weekrapport in Numbers staat"] : ["keep this as weekly report", "do weekly report", "remember that my weekly report is in Numbers"])]
            + WorkApp.allCases.compactMap { app in WorkRoute.phrases(for: app, dutch: dutch).map { Group(title: "In \(app.name.replacing("Microsoft ", with: ""))", phrases: Array($0.prefix(4))) } }
    }

    static func writing(dutch: Bool) -> [String] { dutch ? ["plak de link die ik gekopieerd heb", "nieuwe alinea"] : ["paste the link I copied", "new paragraph"] }

    static func later(dutch: Bool) -> [String] {
        dutch ? ["Elke werkdag om half negen open Outlook en Teams", "Als Murmur klaar is, zet de actiepunten in Herinneringen"]
            : ["Every workday at half past eight open Outlook and Teams", "When Murmur is done, put the action items in Reminders"]
    }

    static func tasks(dutch: Bool) -> [String] {
        dutch ? ["Wat staat er morgen in mijn agenda?", "Zet de afspraak uit deze mail in mijn agenda", "Zoek het voorstel van vorige week", "Vat deze pagina samen", "Laat zien waar ik de donkere modus aanzet"]
            : ["What's on my calendar tomorrow?", "Put the appointment in this mail in my calendar", "Find the proposal from last week", "Summarize this page", "Show me where to turn on dark mode"]
    }
}

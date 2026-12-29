import Foundation

/// Where a sentence goes: something about Pilot itself, a command the rules know, or a
/// task for a model.
nonisolated enum PilotRoute: Equatable, Sendable {
    case phrase(PilotPhrase)
    case commands([PilotCommand])
    case task(TaskRequest)
    /// A cough, or a word that means nothing by itself.
    case nothing

    init(_ sentence: String, parser: CommandParser, routines: [Routine] = [], mode: PilotMode = .act) {
        let text = TaskRequest.withoutName(sentence.trimmingCharacters(in: .whitespacesAndNewlines))
        if let phrase = PilotPhrase(text, routines: routines, apps: parser.apps) {
            self = .phrase(phrase)
            return
        }
        // Showing and rehearsing are for tasks: a rule would just do it.
        let request = TaskRequest(sentence: text, mode: mode)
        if mode == .act, request.mode == .act, !request.isInBackground, let commands = parser.parse(text) {
            self = .commands(commands)
            return
        }
        self = SpokenText.words(text).count < 2 && text.count < 5 ? .nothing : .task(request)
    }
}

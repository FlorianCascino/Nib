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
        // "Laat zien wat ik gekopieerd heb" isn't about being shown how.
        if case .nib(.copied)? = DirectPhrase.parse(CommandParser.withoutPoliteness(SpokenText.words(text))) {
            self = .commands([.nib(.copied)])
            return
        }
        // Showing and rehearsing are for tasks: a rule would just do it.
        let request = TaskRequest(sentence: text, mode: mode)
        if mode == .act, request.mode == .act, !request.isInBackground {
            // "Zet deze stickies om in een prompt": a text about what is there.
            if WorkRoute.isPromptFrom(text, front: parser.front) {
                self = .commands([.write(text)])
                return
            }
            let commands = parser.parse(text)
            switch WorkRoute.find(text, front: parser.front, isTyping: parser.isTyping, general: commands) {
            case .orders(let app, let orders)?:
                self = .commands([.work(app, orders)])
                return
            case .task(let app, let isNew)?:
                var request = request
                request.work = app
                request.isNewDocument = isNew
                self = .task(request)
                return
            case nil: break
            }
            if let commands {
                self = .commands(commands)
                return
            }
        }
        self = SpokenText.words(text).count < 2 && text.count < 5 ? .nothing : .task(request)
    }
}

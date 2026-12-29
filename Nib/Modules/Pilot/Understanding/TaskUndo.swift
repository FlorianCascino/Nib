import Foundation

/// How to take back what a task did, from the steps as they were recorded.
nonisolated enum TaskUndo: Equatable, Sendable {
    /// Every step has an opposite: these, in this order, without a model.
    case steps([RecordedStep])
    /// Something else happened as well, so a model has to work out the way back.
    case task(String)
    /// Only things that leave nothing behind: opening, scrolling.
    case nothing
    /// It sent something, and that doesn't come back.
    case sent

    init(_ request: TaskRequest, _ steps: [RecordedStep]) {
        let isDutch = SpokenLanguage.isDutch(request.text)
        var back: [RecordedStep] = []
        var isClear = true
        for step in steps.reversed() {
            switch step.action {
            case .open, .scroll: continue
            case .set(let isOn):
                var opposite = step
                opposite.action = .set(!isOn)
                back.append(opposite)
            case .type:
                var undo = step
                undo.action = .press(KeyPress(key: "z", modifiers: [.command]), times: 1)
                undo.kind = nil
                undo.label = ""
                back.append(undo)
            case .press(let key, _) where ["tab", "up", "down", "left", "right", "escape", "pageUp", "pageDown", "home", "end"].contains(key.key) && key.modifiers.isEmpty: continue
            case .click, .press, .menu:
                if Self.sends(step) { self = .sent; return }
                isClear = false
            }
        }
        if isClear { self = back.isEmpty ? .nothing : .steps(back); return }
        let done = steps.compactMap(Self.described).suffix(12).joined(separator: "; ")
        self = .task(isDutch ? "Maak ongedaan wat net gedaan is voor “\(request.text)”. Gedaan: \(done)" : "Undo what was just done for “\(request.text)”. Done: \(done)")
    }

    private static func sends(_ step: RecordedStep) -> Bool {
        let words = Set(SpokenText.words(step.label) + { if case .menu(let path) = step.action { SpokenText.words(path.last ?? "") } else { [] } }())
        return !words.isDisjoint(with: ["send", "verstuur", "versturen", "verzend", "verzenden", "stuur", "zend", "submit", "indienen", "publish", "publiceer", "publiceren", "plaats", "plaatsen", "betaal", "pay", "bestel", "bestellen"])
    }

    private static func described(_ step: RecordedStep) -> String? {
        let place = step.appName.isEmpty ? "" : " in \(step.appName)"
        return switch step.action {
        case .open, .scroll: nil
        case .click: "clicked “\(step.label.prefix(50))”\(place)"
        case .set(let isOn): "turned “\(step.label.prefix(50))” \(isOn ? "on" : "off")\(place)"
        case .type(let text): "typed “\(text.prefix(60))”\(place)"
        case .press(let key, _): "pressed \(key.symbol)\(place)"
        case .menu(let path): "chose \(path.joined(separator: " > "))\(place)"
        }
    }
}

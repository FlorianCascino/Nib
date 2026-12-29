import Foundation

/// Something for another section of Nib, asked by voice. Sections don't know each other, so
/// it goes over the event bus; the one that can do it answers.
nonisolated enum NibRequest: Equatable, Codable, Sendable {
    /// Minutes; nil takes the length from that section's settings.
    case focus(minutes: Int?)
    case rest(minutes: Int?)
    case pauseTimer, resumeTimer, stopTimer
    /// Nil: until it is turned off.
    case stayAwake(minutes: Int?)
    case letSleep
    case record, stopRecording
    /// 0 is what is on the clipboard now, 1 what was there before it.
    case paste(Int)
    /// The latest thing in the clipboard history that has these words in it or comes from
    /// that app, and is of that kind and from that time.
    case pasteAbout([String], CopiedKind?, CopiedMoment? = nil)
    /// The latest links (or other texts) together, each on its own line, in the order they
    /// were copied. `skip` leaves out the newest ones; `count` 0 is all of today's.
    case pasteSeveral(CopiedKind?, skip: Int, count: Int)
    /// What was copied last, to look at.
    case copied
    /// What came in and is still there.
    case alerts
    /// The app or page of the newest alert, or of the one that has these words.
    case openAlert([String])
    /// What waits for a decision in Project Office.
    case decisions
    case decide(approve: Bool, about: [String])
    /// The action points of the newest recording in Murmur.
    case actionPoints

    /// The reply is something to read.
    var isQuestion: Bool { self == .copied || self == .alerts || self == .decisions || self == .actionPoints }

    /// Whether all of these words, as they were understood, are somewhere in the text.
    static func names(_ words: [String], _ parts: String?...) -> Bool {
        let text = parts.compactMap(\.self).joined(separator: " ").folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        return words.allSatisfy(text.contains)
    }

    /// The section it is for, by its name in Nib.
    var section: String {
        switch self {
        case .focus, .rest, .pauseTimer, .resumeTimer, .stopTimer: "Focus"
        case .stayAwake, .letSleep: "Awake"
        case .record, .stopRecording, .actionPoints: "Murmur"
        case .paste, .pasteAbout, .pasteSeveral, .copied: "Clipboard"
        case .alerts, .openAlert: "Alerts"
        case .decisions, .decide: "Project Office"
        }
    }
}

/// Where a section leaves its answer. Nothing in it: that section is off.
@MainActor
final class NibReply: Equatable {
    /// The language it was asked in.
    let isDutch: Bool
    private(set) var text: String?
    private(set) var isGood = true
    /// Something from the clipboard history, for whoever asked to paste.
    private(set) var content: PasteContent?
    /// Nothing has happened yet: this needs a yes first.
    private(set) var action: (() async -> (text: String, isGood: Bool))?

    init(isDutch: Bool = false) { self.isDutch = isDutch }

    /// Something in the language it was asked in.
    func answer(_ dutch: String, _ english: String, isGood: Bool = true) { answer(isDutch ? dutch : english, isGood: isGood) }

    func answer(_ text: String, isGood: Bool = true) {
        self.text = text
        self.isGood = isGood
    }

    func give(_ content: PasteContent) {
        self.content = content
        text = ""
    }

    /// Asks for a yes, and does it only then.
    func ask(_ question: String, action: @escaping () async -> (text: String, isGood: Bool)) {
        text = question
        self.action = action
    }

    nonisolated static func == (lhs: NibReply, rhs: NibReply) -> Bool { lhs === rhs }
}

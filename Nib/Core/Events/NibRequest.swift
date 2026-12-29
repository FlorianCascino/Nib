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
    /// The latest thing in the clipboard history that has these words in it or comes from that app.
    case pasteAbout([String])

    /// The section it is for, by its name in Nib.
    var section: String {
        switch self {
        case .focus, .rest, .pauseTimer, .resumeTimer, .stopTimer: "Focus"
        case .stayAwake, .letSleep: "Awake"
        case .record, .stopRecording: "Murmur"
        case .paste, .pasteAbout: "Clipboard"
        }
    }
}

/// Where a section leaves its answer. Nothing in it: that section is off.
@MainActor
final class NibReply: Equatable {
    private(set) var text: String?
    private(set) var isGood = true

    func answer(_ text: String, isGood: Bool = true) {
        self.text = text
        self.isGood = isGood
    }

    nonisolated static func == (lhs: NibReply, rhs: NibReply) -> Bool { lhs === rhs }
}

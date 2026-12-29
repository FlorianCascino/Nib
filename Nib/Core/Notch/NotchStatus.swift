import SwiftUI

extension Notification.Name {
    /// Post to close the notch panel, e.g. before pasting into the previous app.
    static let nibClosePanel = Notification.Name("nib.closePanel")
}

/// What a status dot's colour means. The same colours mean the same thing everywhere.
nonisolated enum StatusTone: Int, Codable, Sendable, Comparable {
    /// Running fine: a model loaded, the Mac kept awake.
    case good
    /// Busy: Claude Code writing, a watched process running.
    case busy
    /// Live: Murmur is recording. Purple, so it never reads as an error.
    case live
    /// Needs a look: something waits for you, memory pressure is elevated.
    case attention
    /// Something is wrong: memory pressure is critical, a task failed.
    case critical

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    var color: Color {
        switch self {
        case .good: Color(red: 0.30, green: 0.85, blue: 0.48)
        case .busy: Color(red: 0.38, green: 0.72, blue: 1.0)
        case .live: Color(red: 0.72, green: 0.50, blue: 1.0)
        case .attention: Color(red: 1.0, green: 0.70, blue: 0.20)
        case .critical: Color(red: 1.0, green: 0.33, blue: 0.33)
        }
    }
}

/// What a status says Nib is doing, for the scene behind the notch. Higher wins.
nonisolated enum NotchActivity: Int, Sendable, Comparable {
    /// Claude Code writing, a watched process running.
    case working = 1
    /// A llama.cpp model is loaded.
    case serving = 2
    /// Pilot listens to you or works on your screen.
    case piloting = 3
    /// Murmur is recording.
    case recording = 4

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// A small sign a module shows beside the closed notch, so you see at a glance that
/// something runs and whether it's fine. Hover the notch for the label.
struct NotchStatus: Identifiable, Equatable {
    /// Stable per item, e.g. "systemStats.llama".
    let id: String
    var tone: StatusTone
    /// Shown in the open panel and to VoiceOver, e.g. "Model loaded: llama-server".
    var label: String
    /// Short text instead of a dot, e.g. the timer's "12:04". Nil shows a dot.
    var text: String?
    /// Breathes softly while true (work in progress). Calm mode and Reduce Motion keep it still.
    var pulses = false
    /// The panel section to open when this status is clicked or hovered.
    var moduleID: String
    /// What it means for the scene; recording and serving also bring the mascot out
    /// beside the notch.
    var activity: NotchActivity? = nil
}

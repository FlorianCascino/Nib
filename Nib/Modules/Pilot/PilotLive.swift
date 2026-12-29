import Foundation

/// What Pilot is doing at this moment, for the section, the line under the notch and the
/// companion on the screen.
@MainActor
@Observable
final class PilotLive {
    struct Question: Equatable {
        enum Kind: Equatable { case yesNo, open }
        var text: String
        var kind: Kind
    }

    enum Phase: Equatable { case looking, thinking, working, waiting, paused }

    /// The last task went wrong: where, and what might help.
    struct Failure: Equatable {
        var request: TaskRequest
        var reason: String
        /// The step it was at.
        var step: String?
        /// A better model that is on this Mac.
        var better: LlamaModel?
    }
    var failure: Failure?

    /// The task that runs now.
    var request: TaskRequest?
    var steps: [StepRecord] = []
    var phase: Phase = .looking
    var started: Date?
    /// "Holo4-35B-A3B": who does the thinking.
    var engine = ""
    /// The last thing Nib said in this task.
    var said: String?
    var question: Question?
    /// Tasks that wait for this one.
    var queue: [TaskRequest] = []

    var isRunning: Bool { request != nil }

    func begin(_ request: TaskRequest) {
        self.request = request
        failure = nil
        steps = []
        phase = .looking
        started = .now
        said = nil
        engine = ""
    }

    func end() {
        request = nil
        started = nil
        question = nil
    }

    /// The same step comes by when it starts and when it is done.
    func update(_ step: StepRecord) {
        if let index = steps.lastIndex(where: { $0.id == step.id }) { steps[index] = step } else { steps.append(step) }
    }

    /// A few words about now.
    var line: String {
        if let question { return question.text }
        switch phase {
        case .paused: return "Your turn. Nib goes on when you let go."
        case .looking: return steps.isEmpty ? "Looking…" : steps.last?.text ?? "Looking…"
        case .thinking: return steps.isEmpty ? "Thinking…" : "Thinking about the next step…"
        case .working, .waiting: return steps.last?.text ?? "Working…"
        }
    }
}

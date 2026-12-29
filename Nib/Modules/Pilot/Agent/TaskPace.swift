import Foundation

/// Where the time of a task went, in seconds.
nonisolated struct TaskPace: Equatable, Codable, Sendable {
    /// Reading the screen.
    var looking = 0.0
    /// Waiting for the model.
    var thinking = 0.0
    /// Pressing and typing.
    var acting = 0.0
    /// Waiting for an app, or for you.
    var waiting = 0.0
    /// Times the model was asked.
    var turns = 0
    var model = ModelSpeed()

    mutating func add(_ speed: ModelSpeed) {
        model.read += speed.read
        model.reused += speed.reused
        model.readTime += speed.readTime
        model.written += speed.written
        model.writeTime += speed.writeTime
    }

    /// "looked 1.2 s, thought 6.4 s, did 2.1 s, waited 0.8 s"
    var summary: String {
        [("looked", looking), ("thought", thinking), ("did", acting), ("waited", waiting)].filter { $0.1 >= 0.05 }.map { "\($0.0) \(Self.seconds($0.1))" }.joined(separator: ", ")
    }

    /// "read 2,400 and wrote 90 tokens a second". Nil when the model didn't tell.
    var speed: String? {
        guard model.readTime > 0, model.writeTime > 0, model.read > 0, model.written > 0 else { return nil }
        return "read \(Int(Double(model.read) / model.readTime)) and wrote \(Int(Double(model.written) / model.writeTime)) tokens a second"
    }

    static func seconds(_ value: Double) -> String { "\((value * 10).rounded() / 10) s" }
}

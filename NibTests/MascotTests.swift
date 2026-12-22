import Foundation
import Testing
@testable import Nib

@MainActor
@Suite struct MascotTests {
    func makeController() -> (EventBus, MascotController) {
        let defaults = UserDefaults(suiteName: "nib.tests.\(UUID().uuidString)") ?? .standard
        let bus = EventBus()
        return (bus, MascotController(events: bus, defaults: defaults, reduceMotion: true))
    }

    @Test func everyFrameIs16x16() {
        for state in MascotState.allCases {
            for frame in MascotArt.sprite(for: state).frames {
                #expect(frame.isRectangular, "\(state) has ragged rows")
                #expect(frame.width == 16 && frame.height == 16, "\(state) is \(frame.width)×\(frame.height)")
            }
        }
    }

    @Test func eventsMapToStates() {
        let (bus, mascot) = makeController()
        #expect(mascot.state == .idle)

        bus.post(.copied(sourceApp: nil))
        #expect(mascot.state == .munch)

        bus.post(.actionFailed(reason: "x"))
        #expect(mascot.state == .confused)

        // A lower-priority reaction doesn't interrupt a higher one.
        bus.post(.pasted)
        #expect(mascot.state == .confused)
    }

    @Test func restingStateFollowsTimerAndIdle() {
        let (bus, mascot) = makeController()
        bus.post(.timerStarted)
        #expect(mascot.state == .focus)
        bus.post(.breakStarted)
        #expect(mascot.state == .sleep)
        bus.post(.timerFinished(kind: .shortBreak))
        #expect(mascot.state == .idle)
        bus.post(.userIdle)
        #expect(mascot.state == .sleep)
        bus.post(.userActive)
        #expect(mascot.state == .idle)
    }

    @Test func finishingFocusCelebrates() {
        let (bus, mascot) = makeController()
        bus.post(.timerStarted)
        bus.post(.timerFinished(kind: .focus))
        #expect(mascot.state == .celebrate)
    }

    @Test func reduceMotionFreezesOnStillFrame() {
        let (bus, mascot) = makeController()
        bus.post(.copied(sourceApp: nil))
        #expect(mascot.frame == MascotArt.stillFrame(for: .munch))
    }

    @Test func celebrateReturnsToRestingAfterTwoSeconds() async throws {
        let (bus, mascot) = makeController()
        bus.post(.timerFinished(kind: .focus))
        #expect(mascot.state == .celebrate)
        // A busy build machine can wake a task late, so wait for the change, not for a moment.
        let deadline = ContinuousClock.now + .seconds(15)
        while mascot.state != .idle, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(mascot.state == .idle)
    }
}

@MainActor
@Suite struct MascotPressureTests {
    @Test func strainedOnlyWhilePressureIsHigh() {
        let bus = EventBus()
        let mascot = MascotController(events: bus,
                                      defaults: UserDefaults(suiteName: "nib.tests.\(UUID().uuidString)") ?? .standard,
                                      reduceMotion: true)
        bus.post(.memoryPressureChanged(.warning))
        #expect(mascot.state == .strained)
        bus.post(.memoryPressureChanged(.critical))
        #expect(mascot.state == .strained)
        bus.post(.memoryPressureChanged(.normal))
        #expect(mascot.state == .idle)
    }
}

@MainActor
@Suite struct MascotActivityTests {
    func makeController() -> (EventBus, MascotController) {
        let defaults = UserDefaults(suiteName: "nib.tests.\(UUID().uuidString)") ?? .standard
        let bus = EventBus()
        return (bus, MascotController(events: bus, defaults: defaults, reduceMotion: true))
    }

    @Test func worksWhileSomethingRuns() {
        let (bus, mascot) = makeController()
        bus.post(.activityChanged(source: "claude", active: true))
        #expect(mascot.state == .working)
        bus.post(.activityChanged(source: "process.12", active: true))
        bus.post(.activityChanged(source: "claude", active: false))
        #expect(mascot.state == .working)
        bus.post(.activityChanged(source: "process.12", active: false))
        #expect(mascot.state == .idle)
    }

    @Test func wavesWhenSomethingNeedsYou() {
        let (bus, mascot) = makeController()
        bus.post(.needsAttention(title: "Codex needs you", detail: nil))
        #expect(mascot.state == .attention)
        bus.post(.copied(sourceApp: nil))
        #expect(mascot.state == .attention)
    }
}

import Foundation
import Testing
@testable import Nib

@Suite struct TimerEngineTests {
    let t0 = Date(timeIntervalSince1970: 1_000_000)
    var config: TimerConfig {
        TimerConfig(focus: 25 * 60, shortBreak: 5 * 60, longBreak: 15 * 60, longBreakEvery: 4,
                    autoStartBreaks: true, autoStartFocus: false)
    }

    @Test func startPauseResumeMath() {
        var engine = TimerEngine(config: config)
        #expect(engine.start(now: t0) == [.started(.focus)])
        #expect(engine.remaining(at: t0.addingTimeInterval(60)) == 24 * 60)

        engine.pause(now: t0.addingTimeInterval(600))
        // Time passing while paused doesn't count.
        #expect(engine.remaining(at: t0.addingTimeInterval(5_000)) == 15 * 60)

        engine.resume(now: t0.addingTimeInterval(5_000))
        #expect(engine.remaining(at: t0.addingTimeInterval(5_060)) == 14 * 60)
        #expect(engine.isRunning)
    }

    @Test func finishingFocusAutoStartsShortBreak() {
        var engine = TimerEngine(config: config)
        engine.start(now: t0)
        #expect(engine.tick(now: t0.addingTimeInterval(24 * 60)).isEmpty)

        let outputs = engine.tick(now: t0.addingTimeInterval(25 * 60))
        #expect(outputs.count == 2)
        guard case .finished(let session) = outputs.first else {
            Issue.record("expected finished")
            return
        }
        #expect(session.completed && session.kind == .focus)
        #expect(outputs.last == .started(.shortBreak))
        #expect(engine.phase == .shortBreak)
    }

    @Test func breakEndsIdleWhenFocusDoesNotAutoStart() {
        var engine = TimerEngine(config: config)
        engine.start(now: t0)
        engine.tick(now: t0.addingTimeInterval(25 * 60))
        engine.tick(now: t0.addingTimeInterval(30 * 60))
        #expect(engine.isIdle)
        #expect(engine.phase == .focus)
    }

    @Test func longBreakEveryFourthSession() {
        var engine = TimerEngine(config: config)
        var now = t0
        var breaks: [TimerKind] = []
        for _ in 0..<5 {
            engine.start(.focus, now: now)
            now = now.addingTimeInterval(25 * 60)
            engine.tick(now: now)
            breaks.append(engine.phase)
            now = now.addingTimeInterval(engine.remaining(at: now))
            engine.tick(now: now)
        }
        #expect(breaks == [.shortBreak, .shortBreak, .shortBreak, .longBreak, .shortBreak])
    }

    @Test func sleepingAcrossTheEndCompletesTheSession() {
        var engine = TimerEngine(config: config)
        engine.start(now: t0)
        // Mac asleep from minute 10 to minute 40: one tick on wake.
        let outputs = engine.tick(now: t0.addingTimeInterval(40 * 60))
        guard case .finished(let session) = outputs.first else {
            Issue.record("expected finished")
            return
        }
        #expect(session.end == t0.addingTimeInterval(25 * 60))
        #expect(session.completed)
        // The break starts from wake time, not from the missed end.
        #expect(engine.remaining(at: t0.addingTimeInterval(40 * 60)) == 5 * 60)
    }

    @Test func skipDoesNotCountTowardsLongBreak() {
        var engine = TimerEngine(config: config)
        engine.start(now: t0)
        let outputs = engine.skip(now: t0.addingTimeInterval(60))
        #expect(engine.completedInCycle == 0)
        #expect(engine.phase == .shortBreak)
        if case .stopped(let session) = outputs.first {
            #expect(!session.completed)
        } else {
            Issue.record("expected stopped")
        }
    }

    @Test func stopReturnsToIdleFocus() {
        var engine = TimerEngine(config: config)
        engine.start(.shortBreak, now: t0)
        engine.stop(now: t0.addingTimeInterval(10))
        #expect(engine.isIdle)
        #expect(engine.phase == .focus)
    }

    @Test func customDuration() {
        var engine = TimerEngine(config: config)
        engine.start(.focus, duration: 50 * 60, now: t0)
        #expect(engine.remaining(at: t0) == 50 * 60)
        #expect(engine.progress(at: t0.addingTimeInterval(25 * 60)) == 0.5)
    }

    @Test func statsCountCompletedFocusOnly() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let today = calendar.startOfDay(for: now)
        let yesterday = today.addingTimeInterval(-86_400)
        let stats = FocusStats.make(from: [
            (.focus, today.addingTimeInterval(3600), today.addingTimeInterval(3600 + 1500), true),
            (.focus, today.addingTimeInterval(7200), today.addingTimeInterval(7200 + 1500), true),
            (.focus, today.addingTimeInterval(9000), today.addingTimeInterval(9000 + 300), false),
            (.shortBreak, today.addingTimeInterval(5000), today.addingTimeInterval(5300), true),
            (.focus, yesterday.addingTimeInterval(3600), yesterday.addingTimeInterval(3600 + 1500), true),
        ], now: now, calendar: calendar)
        #expect(stats.todaySessions == 2)
        #expect(stats.todayMinutes == 50)
        #expect(stats.lastSevenDays.count == 7)
        #expect(stats.lastSevenDays[5].sessions == 1)
    }
}

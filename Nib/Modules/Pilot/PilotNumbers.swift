import AppKit

/// Numbers that stay on the screen, "laat de nummers staan". It looks a few times a second
/// whether the app in front shows something else, and then counts again; what is still there
/// keeps its number. While you talk or Nib works they stand still, so the number you are
/// saying is the one you saw.
@MainActor
final class NumberKeeper {
    private struct Shown {
        var reading: ScreenReading
        var numbers: StandingNumbers
        var since: Date
    }

    private(set) var isOn = false
    var isFrozen: () -> Bool = { false }
    /// Out of the way while you dictate, while a task runs and while Nib's panel is open.
    var isHidden: () -> Bool = { false }

    private let overlay: PilotOverlay
    private let frontApp: () -> NSRunningApplication?
    private var shown: Shown?
    /// What was there before, for a number that was on your lips when the screen changed.
    private var before: Shown?
    private var loop: Task<Void, Never>?
    private var isEagerUntil = Date.distantPast
    private var lastUse = Date.now

    /// Time between seeing a number and the first word that was heard.
    static let reaction: TimeInterval = 0.4
    /// Unused this long, they go away by themselves.
    static let limit: TimeInterval = 600

    init(overlay: PilotOverlay, frontApp: @escaping () -> NSRunningApplication?) {
        self.overlay = overlay
        self.frontApp = frontApp
    }

    func start(with reading: ScreenReading?) {
        lastUse = .now
        if let reading { show(reading) }
        guard !isOn else { return }
        isOn = true
        loop = Task { [weak self] in await self?.watch() }
    }

    func stop() {
        guard isOn else { return }
        isOn = false
        loop?.cancel()
        loop = nil
        shown = nil
        before = nil
        overlay.show(standing: [])
    }

    /// Something was done, so the screen is about to change.
    func refreshSoon() {
        guard isOn else { return }
        lastUse = .now
        isEagerUntil = .now.addingTimeInterval(3)
    }

    /// What had this number when you started to say it.
    func thing(_ number: Int, saidAt: Date?) -> (reading: ScreenReading, id: Int)? {
        guard isOn, let shown else { return nil }
        if let saidAt, let before, shown.since > saidAt.addingTimeInterval(-Self.reaction), !shown.numbers.agrees(with: before.numbers, on: number),
           let old = before.numbers.things[number] { return (before.reading, old.id) }
        return shown.numbers.things[number].map { (shown.reading, $0.id) }
    }

    /// Everything on a screen that gets a number.
    static func numbered(_ snapshot: ScreenSnapshot) -> [Int] {
        let all = snapshot.actionable.filter { $0.isEnabled && !$0.isCovered && $0.kind != .row && $0.frame.width >= 6 && $0.frame.height >= 6 }
        return ElementMatcher.withoutDoubles(all.prefix(600).map { ($0, 1) }).prefix(300).map(\.0.id)
    }

    private func show(_ reading: ScreenReading) {
        let elements = Self.numbered(reading.snapshot).map { reading.snapshot.elements[$0] }
        let isSameApp = shown?.reading.snapshot.pid == reading.snapshot.pid
        let numbers = (isSameApp ? shown?.numbers : nil)?.numbers(for: elements) ?? StandingNumbers().numbers(for: elements)
        before = shown
        shown = Shown(reading: reading, numbers: StandingNumbers(elements, numbers: numbers), since: .now)
        overlay.show(standing: zip(numbers, elements).map { PilotOverlay.Mark(number: $0, frame: $1.frame) })
    }

    private func watch() async {
        let clock = ContinuousClock()
        var app: pid_t? = shown?.reading.snapshot.pid
        var layout: Int?
        var readAt = clock.now
        var cost = Duration.milliseconds(200)
        while !Task.isCancelled {
            if Date.now.timeIntervalSince(lastUse) > Self.limit { return stop() }
            guard !isHidden(), !PilotWaiting.isScreenLocked, let front = frontApp(), !SafetyGate.isPrivate(front.bundleIdentifier) else {
                overlay.show(standing: [])
                app = nil
                try? await Task.sleep(for: .milliseconds(300))
                continue
            }
            guard !isFrozen() else {
                try? await Task.sleep(for: .milliseconds(120))
                continue
            }
            let target = ScreenReader.Target(front)
            let now = await ScreenReader.layout(target)
            guard !Task.isCancelled else { return }
            let isOther = app != target.pid, hasChanged = isOther || (layout != nil && now != layout)
            let age = clock.now - readAt
            // Now and then anyhow: a change can sit further down than the quick look goes.
            if hasChanged || age > max(.seconds(5), cost * 15), now != nil {
                if hasChanged { overlay.isStandingOld = true }
                // A page that never stands still doesn't get read all the time.
                if isOther || age > cost * 4 {
                    let began = clock.now
                    let reading = await ScreenReader.read(target)
                    cost = clock.now - began
                    guard !Task.isCancelled else { return }
                    guard !isFrozen(), !isHidden(), frontApp()?.processIdentifier == target.pid else { continue }
                    show(reading)
                    (app, layout, readAt) = (target.pid, now, clock.now)
                }
            } else if layout == nil {
                layout = now
            }
            try? await Task.sleep(for: .milliseconds(isEagerUntil > .now ? 180 : 450))
        }
    }
}

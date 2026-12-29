import AppKit
import Observation

enum MascotState: String, CaseIterable, Sendable {
    case idle, munch, paste, focus, working, attention, celebrate, sleep, confused, strained

    /// Higher wins when two short reactions overlap.
    var priority: Int {
        switch self {
        case .idle, .focus, .working, .sleep, .strained: 0
        case .munch, .paste: 1
        case .celebrate: 2
        case .confused, .attention: 3
        }
    }

    /// How long a short reaction plays before falling back to the resting state.
    var transientDuration: Duration? {
        switch self {
        case .munch, .paste: .milliseconds(600)
        case .celebrate, .confused: .seconds(2)
        case .attention: .seconds(3)
        case .idle, .focus, .working, .sleep, .strained: nil
        }
    }

    var spokenDescription: String {
        switch self {
        case .idle: "idle"
        case .munch: "munching a copy"
        case .paste: "pasting"
        case .focus: "focusing"
        case .working: "watching something run"
        case .attention: "waving, something needs you"
        case .celebrate: "celebrating"
        case .sleep: "sleeping"
        case .confused: "confused"
        case .strained: "sweating, memory pressure is high"
        }
    }
}

/// Maps app events to mascot states and drives the frame animation.
/// Timers only run while something is animating, so idle CPU stays near zero.
@MainActor
@Observable
final class MascotController {
    static let calmModeKey = "mascot.calmMode"

    private(set) var state: MascotState = .idle
    /// Current frame, for the panel.
    private(set) var frame: SpriteFrame = MascotArt.base
    /// Frame for the small notch silhouette: frozen per state in calm mode.
    var notchFrame: SpriteFrame {
        calmMode || reduceMotion ? MascotArt.stillFrame(for: state) : frame
    }

    private(set) var reduceMotion: Bool
    var calmMode: Bool {
        didSet {
            defaults.set(calmMode, forKey: Self.calmModeKey)
            restartAnimation()
        }
    }
    /// Set by the panel; in calm mode the idle blink only runs while the panel is open.
    var isPanelVisible = false {
        didSet { if oldValue != isPanelVisible { restartAnimation() } }
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var subscription: EventSubscription?
    @ObservationIgnored private var motionObserver: NSObjectProtocol?
    @ObservationIgnored private var animationTask: Task<Void, Never>?
    @ObservationIgnored private var transientTask: Task<Void, Never>?
    @ObservationIgnored private var transient: MascotState?

    @ObservationIgnored private var timerRunning = false
    @ObservationIgnored private var onBreak = false
    @ObservationIgnored private var userIdle = false
    @ObservationIgnored private var memoryPressure: MemoryPressureLevel = .normal
    /// Sources (e.g. "claude", a watched process) that report work in progress.
    @ObservationIgnored private var activeSources: Set<String> = []

    init(events: EventBus, defaults: UserDefaults = .standard, reduceMotion: Bool? = nil) {
        self.defaults = defaults
        self.calmMode = defaults.bool(forKey: Self.calmModeKey)
        self.reduceMotion = reduceMotion ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        subscription = events.subscribe { [weak self] event in self?.handle(event) }
        if reduceMotion == nil {
            motionObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
                object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                    self?.restartAnimation()
                }
            }
        }
        show(.idle)
    }

    /// The state the mascot rests in when no short reaction is playing.
    var restingState: MascotState {
        if memoryPressure > .normal { return .strained }
        if timerRunning && !onBreak { return .focus }
        if !activeSources.isEmpty { return .working }
        if onBreak || userIdle { return .sleep }
        return .idle
    }

    func handle(_ event: AppEvent) {
        switch event {
        case .copied:
            react(.munch)
        case .pasted:
            react(.paste)
        case .timerStarted:
            timerRunning = true
            onBreak = false
            settle()
        case .timerPaused, .timerStopped:
            timerRunning = false
            onBreak = false
            settle()
        case .timerFinished(let kind):
            timerRunning = false
            onBreak = false
            if kind == .focus { react(.celebrate) } else { settle() }
        case .breakStarted:
            timerRunning = false
            onBreak = true
            settle()
        case .actionFailed:
            react(.confused)
        case .userIdle:
            userIdle = true
            settle()
        case .userActive:
            userIdle = false
            settle()
        case .memoryPressureChanged(let level):
            memoryPressure = level
            settle()
        case .activityChanged(let source, let active):
            if active { activeSources.insert(source) } else { activeSources.remove(source) }
            settle()
        case .needsAttention:
            react(.attention)
        case .taskFinished:
            react(.celebrate)
        case .noticeRemoved, .noticeOpened, .pilot, .mascotAway, .panelShown, .asked, .recordingFinished, .actionPoints, .modelRan:
            break
        }
    }

    /// Plays a short reaction, unless a more important one is already playing.
    private func react(_ reaction: MascotState) {
        if let transient, transient.priority > reaction.priority { return }
        transient = reaction
        show(reaction)
        transientTask?.cancel()
        let duration = reaction.transientDuration ?? .seconds(1)
        transientTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled, let self else { return }
            self.transient = nil
            self.show(self.restingState)
        }
    }

    /// Shows the resting state unless a reaction is still playing.
    private func settle() {
        guard transient == nil else { return }
        show(restingState)
    }

    private func show(_ newState: MascotState) {
        state = newState
        restartAnimation()
    }

    private func restartAnimation() {
        animationTask?.cancel()
        animationTask = nil
        let sprite = MascotArt.sprite(for: state)

        if reduceMotion {
            frame = MascotArt.stillFrame(for: state)
            return
        }
        frame = sprite.firstFrame

        if sprite.frames.count > 1 {
            animationTask = Task { [weak self] in
                await self?.play(sprite)
            }
        } else if state == .idle, !calmMode || isPanelVisible {
            animationTask = Task { [weak self] in
                await self?.blinkLoop()
            }
        }
    }

    private func play(_ sprite: Sprite) async {
        repeat {
            for next in sprite.frames {
                frame = next
                try? await Task.sleep(for: sprite.frameDuration)
                if Task.isCancelled { return }
            }
        } while sprite.loops
    }

    private func blinkLoop() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(Int.random(in: 3500...6500)))
            if Task.isCancelled { return }
            // Mostly a blink, now and then a little tuft wiggle.
            if Int.random(in: 0..<4) == 0 {
                for next in [MascotArt.tuftRight, MascotArt.base, MascotArt.tuftRight] {
                    frame = next
                    try? await Task.sleep(for: .milliseconds(160))
                    if Task.isCancelled { return }
                }
            } else {
                frame = MascotArt.blink
                try? await Task.sleep(for: .milliseconds(140))
                if Task.isCancelled { return }
            }
            frame = MascotArt.base
        }
    }
}

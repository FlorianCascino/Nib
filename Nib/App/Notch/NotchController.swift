import AppKit
import Observation
import SwiftUI

/// A borderless panel that sits over the notch. It never moves: the black shape inside
/// grows and shrinks. While closed it lets every click through to the menu bar.
final class NotchPanel: NSPanel {
    init(frame: NSRect) {
        super.init(contentRect: frame,
                   styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        // Above the menu bar, below the clipboard picker and menus.
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        isReleasedWhenClosed = false
        ignoresMouseEvents = true
        acceptsMouseMovedEvents = true
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        animationBehavior = .none
    }

    /// Only while open. The closed panel is always on screen, and macOS would hand it the
    /// keyboard when the clipboard picker closes, so the ⌘V for your text field ended here.
    var acceptsKeyboard = false

    override var canBecomeKey: Bool { acceptsKeyboard }
    override var canBecomeMain: Bool { false }
}

/// Nib's home: shows the mascot and status dots beside the notch, opens the panel when
/// the pointer touches the notch, and closes it on a click outside.
///
/// Two steps: resting the pointer on the notch (`openDelay`) shows a small scene of Nib
/// doing what the Mac is doing, with the section icons under it; resting on an icon opens
/// the full panel at that section.
/// Clicking Nib goes one step further from the scene (to the overview), and one step back
/// from the open panel (to the scene).
/// Closing: a click anywhere outside, `esc`, or, if you never clicked inside, moving the
/// pointer away for `leaveDelay`.
@MainActor
@Observable
final class NotchController {
    enum Phase: Equatable { case closed, peeking, scene, open }

    struct Peek: Equatable {
        var title: String
        var detail: String?
        var tone: StatusTone
        var notice: Notice?
        /// Wider, for a spoken sentence; stays until the Pilot section ends it.
        var isPilot = false
    }

    static let openDelay: Duration = .milliseconds(35)
    static let leaveDelay: Duration = .milliseconds(380)
    static let peekDuration: Duration = .seconds(4)
    /// How long the message stays after the pointer left it.
    static let peekLeaveDelay: Duration = .milliseconds(1200)
    static let selectedSectionKey = "notch.selectedSection"
    /// Not a module: the overview you get by clicking Nib.
    static let homeSection = "home"

    private(set) var phase: Phase = .closed
    private(set) var geometry: NotchGeometry
    private(set) var peek: Peek?
    /// The pointer is on the message: it stays, and shows Open and Remove.
    private(set) var isPeekHovered = false
    /// The module whose section is showing in the open panel.
    var selectedSection: String {
        didSet { UserDefaults.standard.set(selectedSection, forKey: Self.selectedSectionKey) }
    }
    /// True after a click inside the open panel: then only a click outside closes it.
    private(set) var isPinned = false
    /// Back in the scene after a click beside it: it waits until the pointer has been there.
    @ObservationIgnored private var waitsForPointer = false

    @ObservationIgnored let model: AppModel
    @ObservationIgnored private var panel: NotchPanel?
    @ObservationIgnored private var monitors: [Any] = []
    @ObservationIgnored private var openTask: Task<Void, Never>?
    @ObservationIgnored private var closeTask: Task<Void, Never>?
    @ObservationIgnored private var peekTask: Task<Void, Never>?
    @ObservationIgnored private var screenObserver: NSObjectProtocol?
    @ObservationIgnored private var closeObserver: NSObjectProtocol?
    @ObservationIgnored private var subscription: EventSubscription?

    init(model: AppModel) {
        self.model = model
        let stored = UserDefaults.standard.string(forKey: Self.selectedSectionKey) ?? ""
        self.selectedSection = stored == "voice" ? "pilot" : stored
        if let screen = NotchGeometry.preferredScreen() {
            geometry = NotchGeometry.from(screen)
        } else {
            geometry = NotchGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                     notchSize: NotchGeometry.fallbackNotchSize, hasNotch: false)
        }
    }

    // MARK: Lifecycle

    func start() {
        let panel = NotchPanel(frame: geometry.windowFrame)
        let hosting = NSHostingView(rootView: NotchView(controller: self)
            .environment(model)
            .modelContainer(model.modelContainer))
        hosting.sizingOptions = []
        hosting.autoresizingMask = [.width, .height]
        hosting.frame = NSRect(origin: .zero, size: geometry.windowSize)
        panel.contentView = hosting
        panel.orderFrontRegardless()
        self.panel = panel

        installMonitors()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.relayout() }
        }
        closeObserver = NotificationCenter.default.addObserver(forName: .nibClosePanel, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
        subscription = model.events.subscribe { [weak self] event in
            switch event {
            case .needsAttention(let title, let detail, let notice):
                self?.selectedSection = "alerts"
                self?.showPeek(Peek(title: title, detail: detail, tone: .attention, notice: notice))
            case .taskFinished(let title, let detail, let notice):
                self?.showPeek(Peek(title: title, detail: detail, tone: .good, notice: notice))
            case .pilot(let line):
                self?.showPilot(line)
            case .mascotAway(let isAway):
                self?.isMascotAway = isAway
            case .actionFailed(let reason):
                // The open panel shows this as a toast; closed, it would go unseen.
                self?.showPeek(Peek(title: reason, detail: nil, tone: .attention, notice: nil))
            default:
                break
            }
        }
    }

    func stop() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
        subscription?.cancel()
        panel?.orderOut(nil)
        panel = nil
    }

    // MARK: Open and close

    var statuses: [NotchStatus] {
        (model.registry.enabledModules + model.registry.busyHiddenModules).flatMap(\.notchStatus)
    }

    /// What stands above a section: not what the section shows itself.
    static func shown(_ statuses: [NotchStatus], above section: (any AssistantModule)?) -> [NotchStatus] {
        guard let section, section.showsOwnStatus else { return statuses }
        return statuses.filter { $0.moduleID != section.id && !($0.activity == .serving && $0.tone == .good) }
    }

    /// Size of the black shape right now.
    var shapeSize: CGSize {
        let wing = closedWing
        switch phase {
        case .closed: return geometry.closedSize(wing: wing)
        case .peeking: return geometry.peekSize(wing: wing, hovered: isPeekHovered || peek?.isPilot == true)
        case .scene: return geometry.sceneSize
        case .open: return geometry.openSize
        }
    }

    /// Both wings are as wide as the wider one, so the shape stays centred on the notch.
    var closedWing: CGFloat {
        max(leadStatus == nil ? 0 : NotchGeometry.leadWing,
            NotchGeometry.wing(forStatuses: closedStatuses))
    }

    /// Width of the closed shape, for the wings.
    var closedWidth: CGFloat { geometry.closedSize(wing: closedWing).width }

    var isExpanded: Bool { phase == .scene || phase == .open }

    /// What Nib himself is busy with, shown beside him in the left wing: a recording,
    /// then a loaded model, then something that needs you.
    var leadStatus: NotchStatus? { Self.lead(of: statuses) }

    /// The dots in the right wing: everything except what Nib already shows.
    var closedStatuses: [NotchStatus] { Self.remaining(statuses, lead: leadStatus) }

    /// The mascot comes out beside the closed notch only when something worth seeing
    /// happens: a recording, a loaded model, something that needs you.
    var showsMascotWhenClosed: Bool { leadStatus != nil }
    /// Out on the screen with Pilot: beside the notch only the sign stays.
    private(set) var isMascotAway = false

    nonisolated static func lead(of statuses: [NotchStatus]) -> NotchStatus? {
        statuses.first { $0.activity == .recording }
            ?? statuses.first { $0.activity == .piloting }
            ?? statuses.first { $0.activity == .serving }
            ?? statuses.first { $0.tone >= .attention && $0.moduleID == "alerts" }
            ?? statuses.first { $0.tone >= .attention }
    }

    /// While recording or piloting, a healthy loaded model folds into that mark; it comes
    /// back as its own green mark afterwards.
    nonisolated static func remaining(_ statuses: [NotchStatus], lead: NotchStatus?) -> [NotchStatus] {
        let others = statuses.filter { status in
            guard let lead else { return true }
            if status.id == lead.id { return false }
            if lead.activity == .recording || lead.activity == .piloting, status.activity == .serving, status.tone == .good { return false }
            return true
        }
        return deduplicated(others, lead: lead)
    }

    /// One plain dot per colour: several things in the same state read as one dot, and a
    /// dot in the lead's colour adds nothing beside it. Marks with text always stay.
    nonisolated static func deduplicated(_ statuses: [NotchStatus], lead: NotchStatus?) -> [NotchStatus] {
        var seen: Set<StatusTone> = []
        if let lead { seen.insert(lead.tone) }
        return statuses.filter { status in
            guard status.text == nil else { return true }
            return seen.insert(status.tone).inserted
        }
    }

    /// The room Nib is in right now.
    var scene: NibScene {
        let activity = statuses.compactMap(\.activity).max()
        switch activity {
        case .recording: return .studio
        case .piloting: return .cockpit
        case .serving: return .server
        default: break
        }
        switch model.mascot.state {
        case .sleep: return .bedroom
        case .working, .focus: return .deskLaptop
        default: return activity == .working ? .deskLaptop : .desk
        }
    }

    /// Step one: the small scene under the notch.
    func showScene() {
        openTask?.cancel()
        closeTask?.cancel()
        guard phase == .closed || phase == .peeking else { return }
        peekTask?.cancel()
        peek = nil
        isPeekHovered = false
        phase = .scene
        panel?.acceptsKeyboard = true
        panel?.ignoresMouseEvents = false
        model.mascot.isPanelVisible = true
        model.events.post(.panelShown(true))
    }

    /// From the open panel back to Nib in his room. The scene is smaller than the panel, so
    /// the pointer can be beside it now; that doesn't close it.
    func returnToScene() {
        guard phase == .open else { return }
        openTask?.cancel()
        closeTask?.cancel()
        closeTask = nil
        phase = .scene
        isPinned = false
        waitsForPointer = true
    }

    func open(section: String? = nil) {
        waitsForPointer = false
        openTask?.cancel()
        closeTask?.cancel()
        if let section { show(section: section) }
        guard phase != .open else { return }
        peekTask?.cancel()
        peek = nil
        isPeekHovered = false
        phase = .open
        panel?.acceptsKeyboard = true
        panel?.ignoresMouseEvents = false
        model.mascot.isPanelVisible = true
        model.events.post(.panelShown(true))
        // After the first frame of the animation, so opening never waits on the disk.
        Task { [weak self] in
            self?.model.permissions.refresh()
            self?.model.updater.scan()
        }
    }

    /// Goes to a section. A hidden one works too: it runs until the panel closes, or
    /// longer when you started something in it.
    func show(section: String) {
        model.registry.borrow(section)
        selectedSection = section
    }

    func close() {
        openTask?.cancel()
        closeTask?.cancel()
        guard isExpanded else { return }
        phase = .closed
        isPinned = false
        waitsForPointer = false
        model.mascot.isPanelVisible = false
        model.events.post(.panelShown(false))
        model.registry.returnBorrowed()
        guard let panel else { return }
        panel.ignoresMouseEvents = true
        panel.acceptsKeyboard = false
        if panel.isKeyWindow {
            // Hand the keyboard back to the app you were using.
            panel.orderOut(nil)
            panel.orderFrontRegardless()
        }
    }

    func toggle() {
        isExpanded ? close() : open()
    }

    /// A short line under the notch for a few seconds, e.g. "Codex is done".
    func showPeek(_ peek: Peek) {
        guard !isExpanded else { return }
        self.peek = peek
        phase = .peeking
        if !isPeekHovered { endPeek(after: Self.peekDuration) }
    }

    /// What the Pilot section hears or does. The line follows along until it is over.
    private func showPilot(_ line: PilotLine?) {
        guard let line else {
            if peek?.isPilot == true { endPeek() }
            return
        }
        guard !isExpanded else { return }
        peekTask?.cancel()
        peek = Peek(title: line.text, detail: line.detail, tone: line.tone, isPilot: true)
        phase = .peeking
    }

    /// Opens the app the message came from.
    func openPeek() {
        guard let notice = peek?.notice else { return }
        endPeek()
        notice.origin?.open()
        model.events.post(.noticeOpened(id: notice.id))
    }

    /// Removes the message, also from the Alerts section.
    func removePeek() {
        let notice = peek?.notice
        endPeek()
        if let notice { model.events.post(.noticeRemoved(id: notice.id)) }
    }

    private func endPeek(after delay: Duration) {
        peekTask?.cancel()
        peekTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.endPeek()
        }
    }

    private func endPeek() {
        peekTask?.cancel()
        guard phase == .peeking else { return }
        phase = .closed
        peek = nil
        isPeekHovered = false
        panel?.ignoresMouseEvents = true
    }

    /// The message line itself, below the notch strip.
    private func updatePeekHover(at point: CGPoint) {
        guard phase == .peeking, peek?.isPilot != true else { return }
        let hovered = geometry.screenRect(for: shapeSize).contains(point)
            && point.y < geometry.screenFrame.maxY - geometry.notchSize.height
        guard hovered != isPeekHovered else { return }
        isPeekHovered = hovered
        panel?.ignoresMouseEvents = !hovered
        if hovered { peekTask?.cancel() } else { endPeek(after: Self.peekLeaveDelay) }
    }

    // MARK: Pointer

    private func installMonitors() {
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.pointerMoved() }
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: { [weak self] event in
            MainActor.assumeIsolated { self?.pointerMoved() }
            return event
        }) { monitors.append(local) }

        if let globalClick = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown], handler: { [weak self] _ in
            // Clicks in other apps: anything outside the panel closes it.
            MainActor.assumeIsolated { self?.clickedOutside() }
        }) { monitors.append(globalClick) }
        if let localClick = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] event in
            MainActor.assumeIsolated { self?.localClick(event) }
            return event
        }) { monitors.append(localClick) }
        if let keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            guard event.keyCode == 53 else { return event } // esc
            let handled = MainActor.assumeIsolated { () -> Bool in
                guard let self, self.isExpanded, event.window === self.panel else { return false }
                self.close()
                return true
            }
            return handled ? nil : event
        }) { monitors.append(keys) }
    }

    private func pointerMoved() {
        let point = NSEvent.mouseLocation
        switch phase {
        case .closed, .peeking:
            updatePeekHover(at: point)
            // The notch, its wings, and the very top edge above them.
            let hot = geometry.screenRect(for: geometry.closedSize(wing: closedWing)).insetBy(dx: -4, dy: -2)
            if hot.contains(point) {
                guard openTask == nil else { return }
                openTask = Task { [weak self] in
                    try? await Task.sleep(for: Self.openDelay)
                    guard !Task.isCancelled, let self else { return }
                    self.openTask = nil
                    if self.geometry.screenRect(for: self.shapeSize).insetBy(dx: -2, dy: -1)
                        .contains(NSEvent.mouseLocation) {
                        self.showScene()
                    }
                }
            } else {
                openTask?.cancel()
                openTask = nil
            }
        case .scene, .open:
            // The window is bigger than the shape: let clicks beside the shape through.
            let overShape = geometry.screenRect(for: shapeSize).contains(point)
            if let panel, panel.ignoresMouseEvents == overShape {
                panel.ignoresMouseEvents = !overShape
            }
            guard !isPinned else { return }
            let inside = geometry.screenRect(for: shapeSize).insetBy(dx: -12, dy: -12).contains(point)
            if inside {
                waitsForPointer = false
                closeTask?.cancel()
                closeTask = nil
            } else if closeTask == nil, !waitsForPointer {
                closeTask = Task { [weak self] in
                    try? await Task.sleep(for: Self.leaveDelay)
                    guard !Task.isCancelled, let self else { return }
                    self.closeTask = nil
                    if !self.isPinned { self.close() }
                }
            }
        }
    }

    private func clickedOutside() {
        guard isExpanded else { return }
        let point = NSEvent.mouseLocation
        if !geometry.screenRect(for: shapeSize).contains(point) {
            close()
        }
    }

    private func localClick(_ event: NSEvent) {
        guard isExpanded else { return }
        if event.window === panel {
            if geometry.screenRect(for: shapeSize).contains(NSEvent.mouseLocation) {
                isPinned = true
                closeTask?.cancel()
                closeTask = nil
            } else {
                close()
            }
        } else {
            // A click in one of Nib's own other windows (Settings, the picker).
            close()
        }
    }

    private func relayout() {
        guard let screen = NotchGeometry.preferredScreen() else { return }
        let fresh = NotchGeometry.from(screen)
        guard fresh != geometry else { return }
        geometry = fresh
        panel?.setFrame(fresh.windowFrame, display: true)
    }
}

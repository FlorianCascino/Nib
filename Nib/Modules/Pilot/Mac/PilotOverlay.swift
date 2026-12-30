import AppKit
import SwiftUI

/// What Nib draws over the other apps: numbers on everything you can press, a ring around
/// the thing it means, and a grid to point anywhere. Clicks go straight through it.
@MainActor
@Observable
final class PilotOverlay {
    struct Mark: Identifiable, Equatable {
        var number: Int
        /// Global points, origin at the top left.
        var frame: CGRect
        var id: Int { number }
    }

    /// Nib on the screen, beside what it works on.
    struct Companion: Equatable {
        /// Where Nib stands: the top left of the sprite, global.
        var spot: CGPoint
        var text: String
        var isThinking = false
        /// An answer or a longer remark gets room for several lines.
        var isCard = false
    }

    private(set) var marks: [Mark] = []
    /// The numbers that stay. Under everything else: a question or the grid comes first.
    private(set) var standing: [Mark] = []
    /// The screen changed and they are being worked out again.
    var isStandingOld = false
    private(set) var ring: CGRect?
    private(set) var grid: CGRect?
    private(set) var companion: Companion?
    /// What you are dictating, just below the cursor until it is typed.
    private(set) var draft: Draft?

    struct Draft: Equatable {
        /// The cursor: global points, origin at the top left.
        var caret: CGRect
        var text: String
    }

    /// The setting. Off: rings and numbers still show, Nib stays at the notch.
    @ObservationIgnored var showsCompanion = true
    /// Tells the notch that Nib is out, so there is never a second one.
    @ObservationIgnored var onAway: ((Bool) -> Void)?
    /// Nib's own panel is open, with Nib in it.
    @ObservationIgnored var isNibHome = false { didSet { if isNibHome { dropCompanion() } } }

    @ObservationIgnored private var panels: [NSPanel] = []
    @ObservationIgnored private var screens: [CGRect] = []
    @ObservationIgnored private var fade: Task<Void, Never>?
    @ObservationIgnored private var leave: Task<Void, Never>?

    static let companionSize = CGSize(width: 36, height: 36)

    func show(marks: [Mark]) { update { self.marks = marks; ring = nil; grid = nil } }
    func show(standing: [Mark]) {
        isStandingOld = false
        guard standing != self.standing else { return }
        guard !standing.isEmpty else {
            self.standing = []
            return closeIfEmpty()
        }
        update(keepsFade: true) { self.standing = standing }
    }
    func show(grid: CGRect) { update { self.grid = grid; marks = []; ring = nil } }

    /// A ring stays until something else shows, or for a moment with `briefly`. With a
    /// `note`, Nib stands beside it and says it.
    func show(ring: CGRect, briefly: Bool = false, note: String? = nil) {
        update {
            self.ring = ring
            marks = []
            grid = nil
            if companion != nil || note != nil, showsCompanion, !isNibHome {
                go(to: Self.spot(beside: ring, on: Self.screen(at: CGPoint(x: ring.midX, y: ring.midY))), text: note ?? companion?.text ?? "", isCard: note != nil)
            }
        }
        guard briefly else { return }
        fade = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled, let self else { return }
            self.ring = nil
            self.closeIfEmpty()
        }
    }

    /// What the task is doing now. Nib comes out when there is something to follow.
    func follow(_ text: String, isThinking: Bool) {
        guard showsCompanion, !isNibHome else { return }
        leave?.cancel()
        let spot = companion?.spot ?? Self.startingSpot()
        guard companion?.text != text || companion?.isThinking != isThinking || companion?.isCard == true else { return }
        update(keepsFade: true) { go(to: spot, text: text, isThinking: isThinking) }
    }

    /// An answer stays long enough to read.
    func show(answer: String, for time: Duration) {
        guard showsCompanion, !isNibHome else { return }
        let spot = companion?.spot ?? Self.startingSpot()
        update { go(to: spot, text: answer, isCard: true) }
        leave = Task { [weak self] in
            try? await Task.sleep(for: time)
            guard !Task.isCancelled else { return }
            self?.dropCompanion()
        }
    }

    private func go(to spot: CGPoint, text: String, isThinking: Bool = false, isCard: Bool = false) {
        leave?.cancel()
        let wasAway = companion != nil
        companion = Companion(spot: spot, text: text, isThinking: isThinking, isCard: isCard)
        if !wasAway { onAway?(true) }
    }

    /// Nib goes back to the notch.
    func dropCompanion() {
        leave?.cancel()
        guard companion != nil else { return }
        companion = nil
        onAway?(false)
        closeIfEmpty()
    }

    /// Rings, numbers and the grid go; Nib goes home a moment later unless there is more.
    func hide() {
        fade?.cancel()
        marks = []
        ring = nil
        grid = nil
        if companion != nil {
            leave?.cancel()
            leave = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(900))
                guard !Task.isCancelled else { return }
                self?.dropCompanion()
            }
        }
        closeIfEmpty()
    }

    /// Without the panels there is nothing to draw, so nothing costs anything.
    private func closeIfEmpty() {
        guard marks.isEmpty, standing.isEmpty, ring == nil, grid == nil, companion == nil, draft == nil else { return }
        panels.forEach { $0.orderOut(nil) }
        panels = []
    }

    private func update(keepsFade: Bool = false, _ change: () -> Void) {
        if !keepsFade { fade?.cancel() }
        change()
        let now = NSScreen.screens.map(Self.topLeftFrame(of:))
        guard panels.isEmpty || screens != now else { return }
        panels.forEach { $0.orderOut(nil) }
        screens = now
        panels = NSScreen.screens.map(makePanel)
    }

    /// The words while they are being said. `nil` takes them away.
    func show(draft: Draft?) {
        guard draft != self.draft else { return }
        guard let draft else {
            self.draft = nil
            return closeIfEmpty()
        }
        update(keepsFade: true) { self.draft = draft }
    }

    // MARK: Where Nib stands

    /// The screen around a point, as the space Nib may stand in.
    private static func screen(at point: CGPoint) -> CGRect {
        let frames = NSScreen.screens.map(topLeftFrame(of:))
        return frames.first { $0.contains(point) } ?? frames.first ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    }

    private static func startingSpot() -> CGPoint {
        let pointer = CGEvent(source: nil)?.location ?? .zero
        return spot(beside: CGRect(x: pointer.x, y: pointer.y, width: 18, height: 22), on: screen(at: pointer))
    }

    /// Beside a thing, never on it: right below it if there is room, else on another side.
    nonisolated static func spot(beside frame: CGRect, on screen: CGRect, size: CGSize = CGSize(width: 36, height: 36)) -> CGPoint {
        let room = screen.insetBy(dx: 8, dy: 8)
        // Something as large as a window: stand inside, at the bottom right.
        if frame.width > screen.width * 0.6, frame.height > screen.height * 0.5 {
            return CGPoint(x: min(frame.maxX, room.maxX) - size.width - 24, y: min(frame.maxY, room.maxY) - size.height - 24)
        }
        let gap: CGFloat = 10
        let choices = [
            CGPoint(x: frame.maxX + gap, y: frame.maxY + gap - 4), CGPoint(x: frame.minX - gap - size.width, y: frame.maxY + gap - 4),
            CGPoint(x: frame.maxX + gap, y: frame.minY - gap - size.height), CGPoint(x: frame.minX - gap - size.width, y: frame.minY - gap - size.height),
            CGPoint(x: frame.midX, y: frame.maxY + gap), CGPoint(x: frame.midX, y: frame.minY - gap - size.height),
        ]
        if let free = choices.first(where: { room.contains(CGRect(origin: $0, size: size)) }) { return free }
        return CGPoint(x: min(max(frame.maxX + gap, room.minX), room.maxX - size.width), y: min(max(frame.maxY + gap, room.minY), room.maxY - size.height))
    }

    private func makePanel(on screen: NSScreen) -> NSPanel {
        let panel = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .screenSaver
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = NSHostingView(rootView: PilotOverlayView(overlay: self, area: Self.topLeftFrame(of: screen)))
        panel.setFrame(screen.frame, display: true)
        panel.orderFrontRegardless()
        return panel
    }

    /// A screen's frame with the origin at the top left of the main screen.
    static func topLeftFrame(of screen: NSScreen) -> CGRect {
        let height = NSScreen.screens.first?.frame.height ?? screen.frame.height
        return CGRect(x: screen.frame.minX, y: height - screen.frame.maxY, width: screen.frame.width, height: screen.frame.height)
    }

    // MARK: Grid

    /// Cell 1…9 of a grid, counted like a phone: left to right, top to bottom.
    nonisolated static func cell(_ number: Int, of grid: CGRect) -> CGRect? {
        guard (1...9).contains(number) else { return nil }
        let column = CGFloat((number - 1) % 3), row = CGFloat((number - 1) / 3)
        return CGRect(x: grid.minX + column * grid.width / 3, y: grid.minY + row * grid.height / 3,
                      width: grid.width / 3, height: grid.height / 3)
    }
}

private struct PilotOverlayView: View {
    let overlay: PilotOverlay
    /// The part of the desktop this screen shows.
    let area: CGRect

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            if overlay.marks.isEmpty, overlay.grid == nil {
                ForEach(overlay.standing.filter { area.intersects($0.frame) }) { label($0) }
                    .opacity(overlay.isStandingOld ? 0.3 : 0.88)
            }
            ForEach(overlay.marks.filter { area.intersects($0.frame) }) { label($0) }
            if let target = overlay.ring, area.intersects(target) { ring(target.insetBy(dx: -5, dy: -5)) }
            if let grid = overlay.grid, area.intersects(grid) {
                ForEach(1..<10, id: \.self) { number in
                    if let frame = PilotOverlay.cell(number, of: grid) { cell(number, frame) }
                }
            }
            if let companion = overlay.companion, area.contains(CGPoint(x: companion.spot.x + 18, y: companion.spot.y + 18)) {
                CompanionView(companion: companion, area: area)
                    .transition(.opacity)
            }
            if let draft = overlay.draft, area.contains(CGPoint(x: draft.caret.midX, y: draft.caret.midY)) { self.draft(draft) }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.82), value: overlay.companion)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private func draft(_ draft: PilotOverlay.Draft) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        let width: CGFloat = 380
        let isLow = draft.caret.maxY - area.minY > area.height - 90
        return Text(draft.text)
            .font(.system(size: 13))
            .foregroundStyle(.white.opacity(0.95))
            // The end is what you are saying now.
            .lineLimit(2)
            .truncationMode(.head)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(shape.fill(Color.black.opacity(0.85)))
            .overlay(shape.strokeBorder(NibColor.lilac.opacity(0.5), lineWidth: 1))
            .frame(width: width, height: 60, alignment: isLow ? .bottomLeading : .topLeading)
            .offset(x: min(max(8, draft.caret.minX - area.minX - 6), area.width - width - 8), y: isLow ? draft.caret.minY - area.minY - 66 : draft.caret.maxY - area.minY + 6)
    }

    private func label(_ mark: PilotOverlay.Mark) -> some View {
        let x: CGFloat = max(0, mark.frame.minX - area.minX - 6)
        let y: CGFloat = max(0, mark.frame.minY - area.minY - 7)
        let shape = RoundedRectangle(cornerRadius: 5)
        return Text(String(mark.number))
            .font(.system(size: 11, weight: .bold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(Color.white)
            .padding(.horizontal, 4)
            .frame(minWidth: 18, minHeight: 16)
            .background(shape.fill(NibColor.lilacShade))
            .overlay(shape.strokeBorder(Color.white.opacity(0.85), lineWidth: 1))
            .fixedSize()
            .offset(x: x, y: y)
    }

    private func ring(_ frame: CGRect) -> some View {
        RoundedRectangle(cornerRadius: 9)
            .strokeBorder(NibColor.lilac, lineWidth: 3)
            .shadow(color: NibColor.lilacShade.opacity(0.9), radius: 6)
            .frame(width: frame.width, height: frame.height)
            .offset(x: frame.minX - area.minX, y: frame.minY - area.minY)
    }

    private func cell(_ number: Int, _ frame: CGRect) -> some View {
        let size: CGFloat = min(28, max(10, frame.height / 3))
        return ZStack {
            Rectangle().fill(Color.black.opacity(0.10))
            Rectangle().strokeBorder(NibColor.lilac.opacity(0.9), lineWidth: 1)
            Text(String(number))
                .font(.system(size: size, weight: .bold, design: .rounded))
                .foregroundStyle(Color.white)
                .shadow(color: .black, radius: 3)
        }
        .frame(width: frame.width, height: frame.height)
        .offset(x: frame.minX - area.minX, y: frame.minY - area.minY)
    }
}

/// Nib with what it is doing in a dark label, like a piece of the notch.
struct CompanionView: View {
    let companion: PilotOverlay.Companion
    let area: CGRect

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let x = companion.spot.x - area.minX, y = companion.spot.y - area.minY
        // The label is on the side with room.
        let isLeft = x > area.width - 380
        ZStack(alignment: .topLeading) {
            sprite.offset(x: x, y: y)
            label
                .frame(width: 340, alignment: isLeft ? .trailing : .leading)
                .offset(x: isLeft ? x - 346 : x + 42, y: companion.isCard && y > area.height * 0.6 ? y - 60 : y + 6)
        }
    }

    /// Two still pictures are enough: open eyes, and a blink now and then while it thinks.
    @ViewBuilder private var sprite: some View {
        if companion.isThinking, !reduceMotion {
            TimelineView(.periodic(from: .now, by: 0.4)) { context in
                let tick = Int(context.date.timeIntervalSinceReferenceDate / 0.4)
                SpriteView(frame: MascotArt.stillFrame(for: tick % 5 == 0 ? .sleep : .working), pixelSize: 2)
                    .offset(y: tick % 2 == 0 ? 0 : -1)
            }
        } else {
            SpriteView(frame: MascotArt.stillFrame(for: .working), pixelSize: 2)
        }
    }

    private var label: some View {
        let shape = RoundedRectangle(cornerRadius: companion.isCard ? 12 : 13, style: .continuous)
        return Text(companion.text)
            .font(.system(size: companion.isCard ? 13 : 12, weight: .medium))
            .foregroundStyle(.white.opacity(0.95))
            .lineLimit(companion.isCard ? 12 : 1)
            .truncationMode(.tail)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, companion.isCard ? 12 : 10)
            .padding(.vertical, companion.isCard ? 9 : 5)
            .background(shape.fill(Color.black.opacity(0.88)))
            .overlay(shape.strokeBorder(NibColor.lilac.opacity(0.55), lineWidth: 1))
            .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
            .opacity(companion.text.isEmpty ? 0 : 1)
    }
}

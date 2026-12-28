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

    private(set) var marks: [Mark] = []
    private(set) var ring: CGRect?
    private(set) var grid: CGRect?

    @ObservationIgnored private var panels: [NSPanel] = []
    @ObservationIgnored private var fade: Task<Void, Never>?

    func show(marks: [Mark]) { update { self.marks = marks; ring = nil; grid = nil } }
    func show(grid: CGRect) { update { self.grid = grid; marks = []; ring = nil } }

    /// A ring stays until something else shows, or for a moment with `briefly`.
    func show(ring: CGRect, briefly: Bool = false) {
        update { self.ring = ring; marks = []; grid = nil }
        guard briefly else { return }
        fade = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    func hide() {
        fade?.cancel()
        marks = []
        ring = nil
        grid = nil
        panels.forEach { $0.orderOut(nil) }
        panels = []
    }

    private func update(_ change: () -> Void) {
        fade?.cancel()
        change()
        guard panels.count != NSScreen.screens.count || panels.isEmpty else { return }
        panels.forEach { $0.orderOut(nil) }
        panels = NSScreen.screens.map(makePanel)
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

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(overlay.marks.filter { area.intersects($0.frame) }) { label($0) }
            if let target = overlay.ring, area.intersects(target) { ring(target.insetBy(dx: -5, dy: -5)) }
            if let grid = overlay.grid, area.intersects(grid) {
                ForEach(1..<10, id: \.self) { number in
                    if let frame = PilotOverlay.cell(number, of: grid) { cell(number, frame) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ignoresSafeArea()
        .accessibilityHidden(true)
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

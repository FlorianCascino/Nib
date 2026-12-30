import AppKit
import SwiftUI

/// Shows and hides the picker, positions it at the caret or mouse, and routes keys.
@MainActor
final class ClipboardPickerController: NSObject, NSWindowDelegate {
    static let size = NSSize(width: 400, height: 460)
    /// Clear room around the picker for the shadow of its glass. Without it the shadow is
    /// cut off at the window's edge, which shows as square corners behind the round ones.
    static let margin: CGFloat = 30

    let model: PickerViewModel
    private let settings: ClipboardSettings
    private var panel: KeyPanel?
    private var keyMonitor: Any?

    init(model: PickerViewModel, settings: ClipboardSettings) {
        self.model = model
        self.settings = settings
        super.init()
        model.onClose = { [weak self] in self?.hide() }
    }

    var isVisible: Bool { panel?.isVisible ?? false }

    func toggle(_ mode: PickerMode) {
        if isVisible, model.mode == mode {
            hide()
        } else {
            show(mode)
        }
    }

    func show(_ mode: PickerMode) {
        model.mode = mode
        model.query = ""
        model.selection = 0
        model.refresh()
        model.presentationCount += 1

        let panel = self.panel ?? makePanel()
        self.panel = panel
        let origin = origin(for: Self.size)
        panel.setFrameOrigin(NSPoint(x: origin.x - Self.margin, y: origin.y - Self.margin))
        panel.makeKeyAndOrderFront(nil)
        installKeyMonitor()
    }

    func hide() {
        removeKeyMonitor()
        panel?.orderOut(nil)
    }

    // MARK: NSWindowDelegate

    func windowDidResignKey(_ notification: Notification) {
        // Clicking anywhere else closes the picker.
        hide()
    }

    // MARK: Private

    private func makePanel() -> KeyPanel {
        let panel = KeyPanel(size: NSSize(width: Self.size.width + 2 * Self.margin, height: Self.size.height + 2 * Self.margin))
        // The glass has its own shadow; the window's would draw a square line around it.
        panel.hasShadow = false
        panel.delegate = self
        let hosting = NSHostingView(rootView: ClipboardPickerView(model: model).nibAccent())
        hosting.frame = NSRect(origin: .zero, size: panel.frame.size)
        hosting.sizingOptions = []
        panel.contentView = hosting
        return panel
    }

    /// Just below the text caret when the app exposes it, else at the mouse; kept on screen.
    private func origin(for size: NSSize) -> NSPoint {
        let anchor: NSPoint
        if let caret = AX.caretRect() {
            anchor = NSPoint(x: caret.minX, y: caret.minY - 4)
        } else {
            let mouse = NSEvent.mouseLocation
            anchor = NSPoint(x: mouse.x, y: mouse.y - 4)
        }
        let screen = NSScreen.screens.first { NSMouseInRect(anchor, $0.frame, false) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(origin: .zero, size: size)

        var origin = NSPoint(x: anchor.x, y: anchor.y - size.height)
        if origin.y < visible.minY { origin.y = min(anchor.y + 24, visible.maxY - size.height) }
        origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - size.width - 8)
        origin.y = min(max(origin.y, visible.minY + 8), visible.maxY - size.height - 8)
        return origin
    }

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let panel = self.panel, event.window === panel else { return event }
            return self.handle(event) ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    /// Returns true when the key was handled (and must not reach the search field).
    private func handle(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let characters = event.charactersIgnoringModifiers?.lowercased() ?? ""

        switch event.keyCode {
        case 53: // esc
            hide()
            return true
        case 125: // down
            model.moveSelection(by: 1)
            return true
        case 126: // up
            model.moveSelection(by: -1)
            return true
        case 36, 76: // return, enter
            let option = modifiers.contains(.option)
            model.pasteSelected(plainText: settings.pastePlainByDefault != option)
            return true
        case 51 where modifiers.contains(.command) || model.query.isEmpty: // ⌫ / ⌘⌫
            model.deleteSelected()
            return true
        default:
            break
        }

        if modifiers == .control, characters == "n" { model.moveSelection(by: 1); return true }
        if modifiers == .control, characters == "p" { model.moveSelection(by: -1); return true }

        if modifiers.contains(.command) {
            if let digit = Int(characters), (1...9).contains(digit) {
                let option = modifiers.contains(.option)
                model.paste(at: digit - 1, plainText: settings.pastePlainByDefault != option)
                return true
            }
            if characters == "p" {
                model.togglePinSelected()
                return true
            }
        }
        return false
    }
}

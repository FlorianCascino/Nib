import AppKit
import Carbon.HIToolbox
import CoreGraphics

/// Moves the pointer, clicks, scrolls, presses keys and types text, the way a person
/// would. Needs Accessibility. Points are global with the origin at the top left of the
/// main screen, as Accessibility and CoreGraphics use them.
@MainActor
final class InputDriver {
    enum Button { case left, right }

    /// Marks events as Nib's own, so Nib doesn't mistake them for yours.
    nonisolated static let signature: Int64 = 0x4E49_42

    private let source: CGEventSource? = {
        let source = CGEventSource(stateID: .combinedSessionState)
        source?.userData = InputDriver.signature
        return source
    }()

    var pointer: CGPoint { CGEvent(source: nil)?.location ?? .zero }

    /// macOS turns this on while a password is being typed; other apps then can't and
    /// shouldn't type.
    var isSecureInputOn: Bool { IsSecureEventInputEnabled() }

    // MARK: Pointer

    /// Glides there in about a tenth of a second, so you can see where it goes.
    func move(to point: CGPoint) async {
        let target = Self.clamped(point)
        let start = pointer
        let steps = 8
        for step in 1...steps {
            let part = Double(step) / Double(steps)
            let eased = part * part * (3 - 2 * part)
            let next = CGPoint(x: start.x + (target.x - start.x) * eased, y: start.y + (target.y - start.y) * eased)
            post(CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: next, mouseButton: .left))
            try? await Task.sleep(for: .milliseconds(12))
        }
    }

    func click(at point: CGPoint, button: Button = .left, count: Int = 1) async {
        await move(to: point)
        let target = Self.clamped(point)
        let (down, up, which): (CGEventType, CGEventType, CGMouseButton) = button == .left
            ? (.leftMouseDown, .leftMouseUp, .left) : (.rightMouseDown, .rightMouseUp, .right)
        for number in 1...max(count, 1) {
            for type in [down, up] {
                let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: target, mouseButton: which)
                event?.setIntegerValueField(.mouseEventClickState, value: Int64(number))
                event?.flags = []
                post(event)
                try? await Task.sleep(for: .milliseconds(18))
            }
        }
    }

    /// Presses, moves in small steps so the app notices the drag, and lets go.
    func drag(from start: CGPoint, to end: CGPoint) async {
        await move(to: start)
        let first = Self.clamped(start), last = Self.clamped(end)
        post(CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: first, mouseButton: .left))
        try? await Task.sleep(for: .milliseconds(120))
        for step in 1...20 {
            let part = Double(step) / 20
            let point = CGPoint(x: first.x + (last.x - first.x) * part, y: first.y + (last.y - first.y) * part)
            post(CGEvent(mouseEventSource: source, mouseType: .leftMouseDragged, mouseCursorPosition: point, mouseButton: .left))
            try? await Task.sleep(for: .milliseconds(14))
        }
        try? await Task.sleep(for: .milliseconds(120))
        // Always let go, also when the task was stopped halfway.
        post(CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: last, mouseButton: .left))
    }

    /// Positive `lines` go down or right.
    func scroll(lines: Int, sideways: Bool = false) async {
        let step = lines < 0 ? -3 : 3
        for _ in 0..<max(abs(lines) / 3, 1) {
            post(CGEvent(scrollWheelEvent2Source: source, units: .line, wheelCount: 2,
                         wheel1: sideways ? 0 : Int32(-step), wheel2: sideways ? Int32(-step) : 0, wheel3: 0))
            try? await Task.sleep(for: .milliseconds(8))
        }
    }

    // MARK: Keyboard

    /// What was put in the app in front last, for as long as no key was pressed after it: an
    /// app made of a web page shows it a moment later than it took it.
    private(set) var written: (text: String, at: Date)?
    private(set) var pressed: Date?
    /// Return was the last key, and nothing was typed since.
    private(set) var isOnNewLine = false

    /// Text that got there another way than by typing.
    func wrote(_ text: String) {
        written = (text, .now)
        isOnNewLine = false
    }

    /// - Parameter pid: only for this app, wherever it is; nil is the app in front.
    func press(_ press: KeyPress, times: Int = 1, pause: Duration = .milliseconds(25), to pid: pid_t? = nil) async -> Bool {
        guard let code = Self.keyCode(press.key) else { return false }
        defer {
            if pid == nil {
                pressed = .now
                written = nil
                isOnNewLine = press.key == "return"
            }
        }
        var flags: CGEventFlags = []
        if press.modifiers.contains(.command) { flags.insert(.maskCommand) }
        if press.modifiers.contains(.option) { flags.insert(.maskAlternate) }
        if press.modifiers.contains(.control) { flags.insert(.maskControl) }
        if press.modifiers.contains(.shift) { flags.insert(.maskShift) }
        for _ in 0..<max(times, 1) {
            for isDown in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: isDown)
                event?.flags = flags
                if let pid {
                    event?.setIntegerValueField(.eventSourceUserData, value: Self.signature)
                    event?.postToPid(pid)
                } else { post(event) }
            }
            try? await Task.sleep(for: pause)
        }
        return true
    }

    /// Types text into whatever has the keyboard, without touching the clipboard.
    func type(_ text: String) async {
        for chunk in Self.chunks(text) {
            let units = Array(chunk.utf16)
            for isDown in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: isDown)
                event?.flags = []
                event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                post(event)
            }
            try? await Task.sleep(for: .milliseconds(6))
        }
        wrote(text)
    }

    /// macOS passes at most 20 UTF-16 units in one key event. Never splits a character.
    nonisolated static func chunks(_ text: String, limit: Int = 20) -> [String] {
        var result: [String] = []
        var current = ""
        for character in text {
            if !current.isEmpty, current.utf16.count + character.utf16.count > limit {
                result.append(current)
                current = ""
            }
            current.append(character)
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    private func post(_ event: CGEvent?) {
        event?.setIntegerValueField(.eventSourceUserData, value: Self.signature)
        event?.post(tap: .cghidEventTap)
    }

    /// Keeps a point on one of the screens.
    private static func clamped(_ point: CGPoint) -> CGPoint {
        let height = NSScreen.screens.first?.frame.height ?? 0
        let frames = NSScreen.screens.map { screen in
            CGRect(x: screen.frame.minX, y: height - screen.frame.maxY, width: screen.frame.width, height: screen.frame.height)
        }
        if frames.isEmpty || frames.contains(where: { $0.contains(point) }) { return point }
        func nearest(_ frame: CGRect) -> CGPoint {
            CGPoint(x: min(max(point.x, frame.minX), frame.maxX - 1), y: min(max(point.y, frame.minY), frame.maxY - 1))
        }
        return frames.map(nearest).min { hypot($0.x - point.x, $0.y - point.y) < hypot($1.x - point.x, $1.y - point.y) } ?? point
    }

    nonisolated static func keyCode(_ key: String) -> Int? {
        let named: [String: Int] = [
            "return": kVK_Return, "escape": kVK_Escape, "tab": kVK_Tab, "space": kVK_Space, "delete": kVK_Delete, "forwardDelete": kVK_ForwardDelete,
            "up": kVK_UpArrow, "down": kVK_DownArrow, "left": kVK_LeftArrow, "right": kVK_RightArrow, "home": kVK_Home, "end": kVK_End,
            "pageUp": kVK_PageUp, "pageDown": kVK_PageDown, ",": kVK_ANSI_Comma, ".": kVK_ANSI_Period, "/": kVK_ANSI_Slash, "-": kVK_ANSI_Minus,
            "=": kVK_ANSI_Equal, "[": kVK_ANSI_LeftBracket, "]": kVK_ANSI_RightBracket,
            "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E, "f": kVK_ANSI_F, "g": kVK_ANSI_G, "h": kVK_ANSI_H,
            "i": kVK_ANSI_I, "j": kVK_ANSI_J, "k": kVK_ANSI_K, "l": kVK_ANSI_L, "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O, "p": kVK_ANSI_P,
            "q": kVK_ANSI_Q, "r": kVK_ANSI_R, "s": kVK_ANSI_S, "t": kVK_ANSI_T, "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X,
            "y": kVK_ANSI_Y, "z": kVK_ANSI_Z, "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3, "4": kVK_ANSI_4, "5": kVK_ANSI_5,
            "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9,
            "f1": kVK_F1, "f2": kVK_F2, "f3": kVK_F3, "f4": kVK_F4, "f5": kVK_F5, "f6": kVK_F6, "f7": kVK_F7, "f8": kVK_F8, "f9": kVK_F9, "f10": kVK_F10,
            "f11": kVK_F11, "f12": kVK_F12,
        ]
        return named[key]
    }
}

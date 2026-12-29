import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Nib's own global-shortcut layer (replaces the KeyboardShortcuts package, whose resource
/// bundle can't live inside an app built with plain `swift build`).
///
/// Shortcuts are registered with Carbon's `RegisterEventHotKey`, which needs no permission.
/// Each `Name` stores its keys in UserDefaults under `KeyboardShortcuts_<name>`.
enum KeyboardShortcuts {

    // MARK: Types

    nonisolated struct Key: Hashable, Sendable {
        let rawValue: Int
        init(rawValue: Int) { self.rawValue = rawValue }

        static let a = Key(rawValue: kVK_ANSI_A)
        static let b = Key(rawValue: kVK_ANSI_B)
        static let c = Key(rawValue: kVK_ANSI_C)
        static let v = Key(rawValue: kVK_ANSI_V)
        static let p = Key(rawValue: kVK_ANSI_P)
        static let space = Key(rawValue: kVK_Space)
    }

    nonisolated struct Shortcut: Hashable, Codable, Sendable, CustomStringConvertible {
        let carbonKeyCode: Int
        let carbonModifiers: Int

        init(carbonKeyCode: Int, carbonModifiers: Int) {
            self.carbonKeyCode = carbonKeyCode
            self.carbonModifiers = carbonModifiers
        }

        init(_ key: Key, modifiers: NSEvent.ModifierFlags = []) {
            self.init(carbonKeyCode: key.rawValue, carbonModifiers: Self.carbon(from: modifiers))
        }

        /// A shortcut from a key press, or nil if it has no usable modifier.
        init?(event: NSEvent) {
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            let isFunctionKey = Self.functionKeys.contains(Int(event.keyCode))
            guard isFunctionKey || !flags.subtracting(.shift).isEmpty else { return nil }
            self.init(carbonKeyCode: Int(event.keyCode), carbonModifiers: Self.carbon(from: flags))
        }

        var modifiers: NSEvent.ModifierFlags {
            var flags: NSEvent.ModifierFlags = []
            if carbonModifiers & controlKey != 0 { flags.insert(.control) }
            if carbonModifiers & optionKey != 0 { flags.insert(.option) }
            if carbonModifiers & shiftKey != 0 { flags.insert(.shift) }
            if carbonModifiers & cmdKey != 0 { flags.insert(.command) }
            return flags
        }

        var description: String {
            var text = ""
            if carbonModifiers & controlKey != 0 { text += "⌃" }
            if carbonModifiers & optionKey != 0 { text += "⌥" }
            if carbonModifiers & shiftKey != 0 { text += "⇧" }
            if carbonModifiers & cmdKey != 0 { text += "⌘" }
            return text + Self.keyName(carbonKeyCode)
        }

        static func carbon(from flags: NSEvent.ModifierFlags) -> Int {
            var value = 0
            if flags.contains(.command) { value |= cmdKey }
            if flags.contains(.option) { value |= optionKey }
            if flags.contains(.control) { value |= controlKey }
            if flags.contains(.shift) { value |= shiftKey }
            return value
        }

        static let functionKeys: Set<Int> = [
            kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
            kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
        ]

        static func keyName(_ code: Int) -> String {
            let names: [Int: String] = [
                kVK_ANSI_A: "A", kVK_ANSI_B: "B", kVK_ANSI_C: "C", kVK_ANSI_D: "D", kVK_ANSI_E: "E",
                kVK_ANSI_F: "F", kVK_ANSI_G: "G", kVK_ANSI_H: "H", kVK_ANSI_I: "I", kVK_ANSI_J: "J",
                kVK_ANSI_K: "K", kVK_ANSI_L: "L", kVK_ANSI_M: "M", kVK_ANSI_N: "N", kVK_ANSI_O: "O",
                kVK_ANSI_P: "P", kVK_ANSI_Q: "Q", kVK_ANSI_R: "R", kVK_ANSI_S: "S", kVK_ANSI_T: "T",
                kVK_ANSI_U: "U", kVK_ANSI_V: "V", kVK_ANSI_W: "W", kVK_ANSI_X: "X", kVK_ANSI_Y: "Y",
                kVK_ANSI_Z: "Z",
                kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3", kVK_ANSI_4: "4",
                kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7", kVK_ANSI_8: "8", kVK_ANSI_9: "9",
                kVK_ANSI_Minus: "-", kVK_ANSI_Equal: "=", kVK_ANSI_LeftBracket: "[", kVK_ANSI_RightBracket: "]",
                kVK_ANSI_Semicolon: ";", kVK_ANSI_Quote: "'", kVK_ANSI_Comma: ",", kVK_ANSI_Period: ".",
                kVK_ANSI_Slash: "/", kVK_ANSI_Backslash: "\\", kVK_ANSI_Grave: "`",
                kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
                kVK_Escape: "⎋", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
                kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
                kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
                kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
                kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17",
                kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
            ]
            return names[code] ?? "#\(code)"
        }
    }

    nonisolated struct Name: Hashable, Sendable {
        let rawValue: String
        let defaultShortcut: Shortcut?

        init(_ name: String, default initialShortcut: Shortcut? = nil) {
            rawValue = name
            defaultShortcut = initialShortcut
        }

        static func == (lhs: Name, rhs: Name) -> Bool { lhs.rawValue == rhs.rawValue }
        func hash(into hasher: inout Hasher) { hasher.combine(rawValue) }

        var defaultsKey: String { "KeyboardShortcuts_\(rawValue)" }
    }

    // MARK: Storage

    /// Stored value for a name whose user explicitly removed its default shortcut.
    private static let clearedMarker = "none"

    static func getShortcut(for name: Name) -> Shortcut? {
        guard let stored = UserDefaults.standard.string(forKey: name.defaultsKey) else {
            return name.defaultShortcut
        }
        guard stored != clearedMarker, let data = stored.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(Shortcut.self, from: data)
    }

    static func setShortcut(_ shortcut: Shortcut?, for name: Name) {
        if let shortcut, let data = try? JSONEncoder().encode(shortcut) {
            UserDefaults.standard.set(String(decoding: data, as: UTF8.self), forKey: name.defaultsKey)
        } else if name.defaultShortcut != nil {
            UserDefaults.standard.set(clearedMarker, forKey: name.defaultsKey)
        } else {
            UserDefaults.standard.removeObject(forKey: name.defaultsKey)
        }
        HotKeyCenter.shared.sync()
        NotificationCenter.default.post(name: shortcutDidChange, object: nil)
    }

    /// Back to the name's default (or no shortcut).
    static func reset(_ names: Name...) {
        for name in names {
            UserDefaults.standard.removeObject(forKey: name.defaultsKey)
        }
        HotKeyCenter.shared.sync()
        NotificationCenter.default.post(name: shortcutDidChange, object: nil)
    }

    static let shortcutDidChange = Notification.Name("NibShortcutDidChange")

    // MARK: Handlers

    /// Pauses every shortcut at once, e.g. while recording keys.
    static var isEnabled: Bool {
        get { HotKeyCenter.shared.isEnabled }
        set { HotKeyCenter.shared.isEnabled = newValue }
    }

    static func onKeyDown(for name: Name, action: @escaping () -> Void) {
        HotKeyCenter.shared.handlers[name] = action
        HotKeyCenter.shared.disabled.remove(name)
        HotKeyCenter.shared.sync()
    }

    static func removeHandler(for name: Name) {
        HotKeyCenter.shared.handlers[name] = nil
        HotKeyCenter.shared.sync()
    }

    static func enable(_ name: Name) { enable([name]) }
    static func disable(_ name: Name) { disable([name]) }

    static func enable(_ names: [Name]) {
        HotKeyCenter.shared.disabled.subtract(names)
        HotKeyCenter.shared.sync()
    }

    static func disable(_ names: [Name]) {
        HotKeyCenter.shared.disabled.formUnion(names)
        HotKeyCenter.shared.sync()
    }
}

// MARK: - Carbon registration

@MainActor
final class HotKeyCenter {
    static let shared = HotKeyCenter()

    var handlers: [KeyboardShortcuts.Name: () -> Void] = [:]
    var disabled: Set<KeyboardShortcuts.Name> = []
    var isEnabled = true {
        didSet { sync() }
    }

    private struct Registration {
        let id: UInt32
        let shortcut: KeyboardShortcuts.Shortcut
        let ref: EventHotKeyRef
    }

    private var registrations: [KeyboardShortcuts.Name: Registration] = [:]
    private var nextID: UInt32 = 1
    private var handlerInstalled = false

    /// Registers exactly the shortcuts that have a handler, a key and are enabled.
    func sync() {
        installHandlerIfNeeded()
        var wanted: [KeyboardShortcuts.Name: KeyboardShortcuts.Shortcut] = [:]
        if isEnabled {
            for name in handlers.keys where !disabled.contains(name) {
                if let shortcut = KeyboardShortcuts.getShortcut(for: name) {
                    wanted[name] = shortcut
                }
            }
        }
        // Unregister first so two names can trade the same keys.
        for (name, registration) in registrations where wanted[name] != registration.shortcut {
            UnregisterEventHotKey(registration.ref)
            registrations[name] = nil
        }
        for (name, shortcut) in wanted where registrations[name] == nil {
            let id = nextID
            nextID += 1
            var ref: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: OSType(0x4E49_4220), id: id) // "NIB "
            let status = RegisterEventHotKey(UInt32(shortcut.carbonKeyCode), UInt32(shortcut.carbonModifiers),
                                             hotKeyID, GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref {
                registrations[name] = Registration(id: id, shortcut: shortcut, ref: ref)
            }
        }
    }

    fileprivate func fire(id: UInt32) {
        guard let name = registrations.first(where: { $0.value.id == id })?.key else { return }
        handlers[name]?()
    }

    private func installHandlerIfNeeded() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), hotKeyEventHandler, 1, &spec, nil, nil)
    }
}

nonisolated private func hotKeyEventHandler(_: EventHandlerCallRef?, event: EventRef?, _: UnsafeMutableRawPointer?) -> OSStatus {
    guard let event else { return OSStatus(eventNotHandledErr) }
    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                   nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
    guard status == noErr else { return status }
    let id = hotKeyID.id
    // Carbon delivers hot key events on the main thread.
    MainActor.assumeIsolated {
        HotKeyCenter.shared.fire(id: id)
    }
    return noErr
}

// MARK: - Recorder

extension KeyboardShortcuts {
    /// Click, then press keys to record a shortcut. Esc cancels, ⌫ clears.
    struct Recorder: View {
        private let title: String?
        private let name: Name

        init(_ title: String, name: Name) {
            self.title = title
            self.name = name
        }

        init(for name: Name) {
            self.title = nil
            self.name = name
        }

        var body: some View {
            if let title {
                LabeledContent(title) { RecorderField(name: name) }
            } else {
                RecorderField(name: name)
            }
        }
    }
}

private struct RecorderField: View {
    let name: KeyboardShortcuts.Name

    @State private var shortcut: KeyboardShortcuts.Shortcut?
    @State private var isRecording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 4) {
            Button {
                isRecording ? stop() : start()
            } label: {
                Text(label)
                    .frame(minWidth: 110)
                    .foregroundStyle(isRecording || shortcut == nil ? .secondary : .primary)
            }
            if shortcut != nil, !isRecording {
                Button {
                    KeyboardShortcuts.setShortcut(nil, for: name)
                    shortcut = nil
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Remove shortcut")
                .accessibilityLabel("Remove shortcut")
            }
        }
        .onAppear { shortcut = KeyboardShortcuts.getShortcut(for: name) }
        .onDisappear { stop() }
        .onReceive(NotificationCenter.default.publisher(for: KeyboardShortcuts.shortcutDidChange)) { _ in
            shortcut = KeyboardShortcuts.getShortcut(for: name)
        }
    }

    private var label: String {
        if isRecording { return "Press keys…" }
        return shortcut?.description ?? "Record shortcut"
    }

    private func start() {
        isRecording = true
        KeyboardShortcuts.isEnabled = false
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if flags.isEmpty, Int(event.keyCode) == kVK_Escape {
                stop()
                return nil
            }
            if flags.isEmpty, Int(event.keyCode) == kVK_Delete || Int(event.keyCode) == kVK_ForwardDelete {
                KeyboardShortcuts.setShortcut(nil, for: name)
                shortcut = nil
                stop()
                return nil
            }
            guard let recorded = KeyboardShortcuts.Shortcut(event: event) else {
                NSSound.beep()
                return nil
            }
            KeyboardShortcuts.setShortcut(recorded, for: name)
            shortcut = recorded
            stop()
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if isRecording { KeyboardShortcuts.isEnabled = true }
        isRecording = false
    }
}

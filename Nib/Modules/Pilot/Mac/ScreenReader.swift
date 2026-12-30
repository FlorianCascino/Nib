import AppKit
import ApplicationServices

/// A control Nib can press later. `AXUIElement` is a reference macOS lets any thread use.
nonisolated struct ElementRef: @unchecked Sendable {
    let element: AXUIElement
}

/// What an app shows, with the references needed to act on it.
nonisolated struct ScreenReading: Sendable {
    var snapshot: ScreenSnapshot
    /// Read with what you would have to scroll to.
    var isWholePage = false
    fileprivate var refs: [ElementRef]

    init(snapshot: ScreenSnapshot = ScreenSnapshot(), refs: [ElementRef] = []) {
        self.snapshot = snapshot
        self.refs = refs
    }

    func ref(_ id: Int) -> ElementRef? { refs.indices.contains(id) ? refs[id] : nil }
}

/// Reads an app's windows through Accessibility: every button, checkbox, link and text
/// with its place on screen. No screenshot and no model; it takes a fraction of a second.
nonisolated enum ScreenReader {
    struct Target: Sendable {
        var pid: pid_t
        var name: String
        var bundleID: String?

        @MainActor
        init(_ app: NSRunningApplication) {
            pid = app.processIdentifier
            name = app.localizedName ?? app.bundleIdentifier ?? "App"
            bundleID = app.bundleIdentifier
        }
    }

    private static let batch: [String] = [
        kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXPositionAttribute,
        kAXSizeAttribute, kAXEnabledAttribute, kAXChildrenAttribute, kAXHelpAttribute, kAXPlaceholderValueAttribute,
        kAXFocusedAttribute,
    ]

    /// Reads off the main thread. Stops at `budget` seconds or `limit` elements, so a huge
    /// web page can't hold things up.
    /// - Parameter wholePage: also what you would have to scroll to, and all of the text in a
    ///   field: for questions about what a page says.
    @concurrent
    static func read(_ target: Target, budget: TimeInterval = 1.5, limit: Int = 6000, wholePage: Bool = false) async -> ScreenReading {
        guard AXIsProcessTrusted() else { return ScreenReading() }
        _ = patience
        let app = AXUIElementCreateApplication(target.pid)
        AXUIElementSetMessagingTimeout(app, 0.6)
        guard answers(app) else { return silent(target) }
        let wasAwake = wake(app, bundleID: target.bundleID)
        var reading = readOnce(app, target, budget: budget, limit: limit, wholePage: wholePage)
        // Chrome and Electron apps build their tree only after being asked; give a page
        // that still looks empty one more chance.
        if !wasAwake, reading.snapshot.actionable.count < 25 {
            try? await Task.sleep(for: .milliseconds(350))
            reading = readOnce(app, target, budget: budget, limit: limit, wholePage: wholePage)
        }
        return reading
    }

    /// One question first: an app that hangs or is still starting would hold up every next
    /// one until its time is over.
    private static func answers(_ app: AXUIElement) -> Bool {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(app, kAXRoleAttribute as CFString, &value) != .cannotComplete
    }

    private static func silent(_ target: Target) -> ScreenReading {
        var snapshot = ScreenSnapshot()
        snapshot.appName = target.name
        snapshot.bundleID = target.bundleID
        snapshot.pid = target.pid
        snapshot.isAnswering = false
        return ScreenReading(snapshot: snapshot)
    }

    /// Parts of an app have a patience of their own, six seconds unless told otherwise.
    /// This sets it for all of them; it only needs doing once.
    private static let patience: Void = {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 1)
    }()

    /// For who asks an app something without reading its screen.
    static func keepPatience() { _ = patience }

    private static let chromium = ["com.google.Chrome", "com.microsoft.edgemac", "com.brave.Browser", "company.thebrowser", "org.chromium", "com.vivaldi"]

    /// Asks Electron apps and Chromium browsers for their full accessibility tree. True when
    /// there is nothing to wait for: it was on already, or this app has no such switch.
    private static func wake(_ app: AXUIElement, bundleID: String?) -> Bool {
        let isBrowser = chromium.contains { bundleID?.hasPrefix($0) == true }
        let name = isBrowser ? "AXEnhancedUserInterface" : "AXManualAccessibility"
        if (attribute(app, name) as? NSNumber)?.boolValue == true { return true }
        return AXUIElementSetAttributeValue(app, name as CFString, kCFBooleanTrue) != .success
    }

    /// The same for an app that was opened just now, so it tells what has the keyboard.
    static func wake(_ app: NSRunningApplication) {
        _ = patience
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.6)
        _ = wake(element, bundleID: app.bundleIdentifier)
    }

    private static func readOnce(_ app: AXUIElement, _ target: Target, budget: TimeInterval, limit: Int, wholePage: Bool = false) -> ScreenReading {
        var walker = Walker(deadline: ProcessInfo.processInfo.systemUptime + budget, limit: limit, wholePage: wholePage)
        walker.reading.isWholePage = wholePage
        walker.reading.snapshot.appName = target.name
        walker.reading.snapshot.bundleID = target.bundleID
        walker.reading.snapshot.pid = target.pid

        // The window you are in first, so its controls come first; then the others.
        var roots: [AXUIElement] = []
        if let focused = AX.element(attribute(app, kAXFocusedWindowAttribute)) {
            roots.append(focused)
            walker.reading.snapshot.windowTitle = String(((attribute(focused, kAXTitleAttribute) as? String) ?? "").prefix(200))
        }
        for window in (attribute(app, kAXWindowsAttribute) as? [AXUIElement]) ?? [] where !roots.contains(where: { CFEqual($0, window) }) {
            if (attribute(window, kAXMinimizedAttribute) as? NSNumber)?.boolValue == true { continue }
            roots.append(window)
        }
        walker.reading.snapshot.hasWindow = !roots.isEmpty
        if roots.isEmpty { roots = (attribute(app, kAXChildrenAttribute) as? [AXUIElement]) ?? [] }
        var windows: [Int] = []
        for root in roots {
            let id = walker.reading.snapshot.elements.count
            walker.walk(root, parent: nil, clip: nil, depth: 0)
            if walker.reading.snapshot.elements.count > id { windows.append(id) }
        }
        if windows.count > 1 { walker.reading.snapshot.markCovered(windows: windows, order: windowFrames(of: target.pid)) }
        // An open menu isn't in any window.
        if let menu = openMenu(app) { walker.walk(menu, parent: nil, clip: nil, depth: 0) }
        return walker.reading
    }

    /// The windows of an app on this screen, front to back.
    private static func windowFrames(of pid: pid_t) -> [CGRect] {
        let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        return list.compactMap { window in
            guard (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid, let bounds = window[kCGWindowBounds as String] as? [String: Any] else { return nil }
            return CGRect(dictionaryRepresentation: bounds as CFDictionary)
        }
    }

    private static func openMenu(_ app: AXUIElement) -> AXUIElement? {
        guard let focused = AX.element(attribute(app, kAXFocusedUIElementAttribute)) else { return nil }
        var current: AXUIElement? = focused
        for _ in 0..<6 {
            guard let element = current else { return nil }
            if (attribute(element, kAXRoleAttribute) as? String) == kAXMenuRole { return element }
            current = AX.element(attribute(element, kAXParentAttribute))
        }
        return nil
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    // MARK: Walking the tree

    private struct Walker {
        var reading = ScreenReading()
        let deadline: TimeInterval
        let limit: Int
        let wholePage: Bool

        init(deadline: TimeInterval, limit: Int, wholePage: Bool) {
            self.deadline = deadline
            self.limit = limit
            self.wholePage = wholePage
        }

        mutating func walk(_ element: AXUIElement, parent: Int?, clip: CGRect?, depth: Int, isInWeb: Bool = false) {
            guard depth < 60 else { return }
            guard reading.snapshot.elements.count < limit, ProcessInfo.processInfo.systemUptime < deadline else {
                reading.snapshot.isComplete = false
                return
            }
            var raw: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(element, ScreenReader.batch as CFArray, AXCopyMultipleAttributeOptions(), &raw) == .success,
                  let values = raw as? [AnyObject], values.count == ScreenReader.batch.count else { return }

            func text(_ index: Int) -> String {
                (values[index] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            }
            let role = text(0), subrole = text(1)
            // Its arrows and empty ends count as buttons; nobody means those.
            guard role != kAXScrollBarRole else { return }
            var frame = CGRect.zero
            if let position = AX.axValue(values[5]), let size = AX.axValue(values[6]) {
                AXValueGetValue(position, .cgPoint, &frame.origin)
                AXValueGetValue(size, .cgSize, &frame.size)
            }
            let children = (values[8] as? [AXUIElement]) ?? []
            let kind = ScreenReader.kind(role: role, subrole: subrole)

            // Scrolled out of view: a person can't see it, so a sentence can't mean it.
            // Containers without a size of their own still get read.
            // A question is about the whole page, but not about the thousands of rows of a list.
            let isOutOfView = clip.map { !frame.isEmpty && !$0.intersects(frame) } ?? false && kind != .menuItem
            if isOutOfView, !wholePage || (role == "AXRow" && !isInWeb) { return }
            let isScroll = role == "AXScrollArea" || role == "AXWebArea" || role == kAXWindowRole
            var inner = clip
            if isScroll, !frame.isEmpty { inner = clip.map { $0.intersection(frame) } ?? frame }

            var label = text(2)
            if label.isEmpty { label = text(3) }
            if kind == .text || kind == .row, label.isEmpty || role == kAXStaticTextRole { label = text(4).isEmpty ? label : text(4) }
            if kind == .field, label.isEmpty { label = text(10) }
            if label.isEmpty { label = text(9) }

            let id = reading.snapshot.elements.count
            var item = ScreenElement(id: id, parent: parent, kind: kind, label: String(label.prefix(wholePage && kind == .text ? 3000 : 400)), frame: frame)
            item.isOutOfView = isOutOfView
            item.isEnabled = (values[7] as? NSNumber)?.boolValue ?? true
            if kind == .checkbox || kind == .radio, let number = values[4] as? NSNumber { item.isOn = number.intValue != 0 }
            item.end = id + 1
            // Asking every element which actions it has doubles the time; pressing one that
            // can't be pressed just fails, and then the pointer does it.
            switch kind {
            case .button, .checkbox, .radio, .link, .tab, .menuItem: item.canPress = true
            default: break
            }
            if kind == .field {
                item.isSecure = subrole == "AXSecureTextField"
                if !item.isSecure {
                    let value = text(4)
                    item.value = String(value.prefix(wholePage ? 20_000 : 400))
                    if value.utf16.count > 400 { item.valueLength = value.count }
                }
                item.isFocused = (values[11] as? NSNumber)?.boolValue ?? false
            } else if role == "AXPopUpButton" || role == "AXMenuButton" {
                let chosen = text(4)
                if !chosen.isEmpty, chosen != item.label { item.value = String(chosen.prefix(120)) }
            }
            item.isDialog = role == "AXSheet" || ["AXDialog", "AXSystemDialog", "AXApplicationDialog", "AXApplicationAlertDialog", "AXApplicationAlert"].contains(subrole)
            if role == "AXWebArea", reading.snapshot.address == nil, let url = ScreenReader.attribute(element, "AXURL") {
                reading.snapshot.address = (url as? URL)?.absoluteString ?? (url as? String)
            }
            reading.snapshot.elements.append(item)
            reading.refs.append(ElementRef(element: element))

            for child in children { walk(child, parent: id, clip: isOutOfView ? clip : inner, depth: depth + 1, isInWeb: isInWeb || role == "AXWebArea") }

            let end = reading.snapshot.elements.count
            reading.snapshot.elements[id].end = end
            // A web button is often nameless, with its name as text inside.
            if kind.isActionable, reading.snapshot.elements[id].label.isEmpty, end > id + 1 {
                let words = reading.snapshot.elements[(id + 1)..<end].prefix(12).map(\.label).filter { !$0.isEmpty }
                reading.snapshot.elements[id].label = String(words.joined(separator: " ").prefix(120))
            }
        }
    }

    static func kind(role: String, subrole: String) -> ElementKind {
        switch role {
        case "AXButton", "AXMenuButton", "AXPopUpButton", "AXDisclosureTriangle", "AXIncrementor":
            if subrole == "AXSwitch" || subrole == "AXToggle" { return .checkbox }
            if subrole == "AXTabButton" { return .tab }
            return .button
        case "AXCheckBox": return .checkbox
        case "AXRadioButton": return subrole == "AXTabButton" ? .tab : .radio
        case "AXLink": return .link
        case "AXTextField", "AXTextArea", "AXComboBox", "AXSearchField": return .field
        case "AXMenuItem", "AXMenuBarItem": return .menuItem
        case "AXImage": return .image
        case "AXStaticText", "AXHeading": return .text
        case "AXRow", "AXCell": return .row
        default: return .group
        }
    }

    // MARK: Changes

    /// A quick impression of what an app shows, to notice that something changed or that it
    /// has settled. Reads only the first few hundred elements and leaves numbers out, so a
    /// running clock doesn't count. Nil when the app gives no answer.
    @concurrent
    static func pulse(_ target: Target) async -> Int? { await impression(target)?.pulse }

    /// The same, and whether there is a window yet.
    @concurrent
    static func impression(_ target: Target) async -> (pulse: Int, hasWindow: Bool)? {
        let app = AXUIElementCreateApplication(target.pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        guard answers(app) else { return nil }
        let reading = readOnce(app, target, budget: 0.15, limit: 350)
        var hasher = Hasher()
        hasher.combine(reading.snapshot.windowTitle)
        hasher.combine(reading.snapshot.address)
        hasher.combine(reading.snapshot.elements.count < 350 ? reading.snapshot.elements.count : 350)
        for element in reading.snapshot.elements {
            hasher.combine(element.kind)
            hasher.combine(element.label.filter { !$0.isNumber })
            hasher.combine(element.isOn)
            hasher.combine(element.isEnabled)
        }
        return (hasher.finalize(), reading.snapshot.hasWindow)
    }

    /// Which things can be pressed and where they are, for numbers that stay on screen. Nil
    /// when the app gives no answer.
    @concurrent
    static func layout(_ target: Target) async -> Int? {
        guard AXIsProcessTrusted() else { return nil }
        let app = AXUIElementCreateApplication(target.pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        guard answers(app) else { return nil }
        let snapshot = readOnce(app, target, budget: 0.25, limit: 600).snapshot
        var hasher = Hasher()
        hasher.combine(snapshot.windowTitle)
        hasher.combine(snapshot.address)
        // When time ran out, how far it got differs from look to look; the beginning doesn't.
        for element in snapshot.elements.prefix(snapshot.isComplete || snapshot.elements.count >= 600 ? 600 : 120) where element.kind.isActionable {
            hasher.combine(element.kind)
            hasher.combine(element.label.filter { !$0.isNumber })
            hasher.combine(element.isEnabled)
            hasher.combine(Int(element.frame.midX / 4))
            hasher.combine(Int(element.frame.midY / 4))
        }
        return hasher.finalize()
    }

    // MARK: Fields

    enum FieldKind: Sendable { case line, page, password }

    /// Puts the keyboard in a field. Nil when it has none to put there.
    @concurrent
    static func fieldKind(_ ref: ElementRef) async -> FieldKind? {
        guard let role = attribute(ref.element, kAXRoleAttribute) as? String else { return nil }
        if attribute(ref.element, kAXSubroleAttribute) as? String == "AXSecureTextField" { return .password }
        switch role {
        case "AXTextArea": return .page
        case "AXTextField", "AXComboBox", "AXSearchField": return .line
        default: return nil
        }
    }

    @concurrent
    static func isFocused(_ ref: ElementRef) async -> Bool {
        (attribute(ref.element, kAXFocusedAttribute) as? NSNumber)?.boolValue ?? false
    }

    @concurrent
    static func value(_ ref: ElementRef) async -> String? { attribute(ref.element, kAXValueAttribute) as? String }

    /// All the text of something: what is in a field, else the words inside it.
    @concurrent
    static func wholeText(_ ref: ElementRef, limit: Int = 60_000) async -> String? {
        guard attribute(ref.element, kAXSubroleAttribute) as? String != "AXSecureTextField" else { return nil }
        if let value = attribute(ref.element, kAXValueAttribute) as? String, !value.isEmpty { return String(value.prefix(limit)) }
        var parts: [String] = []
        var length = 0
        let end = ProcessInfo.processInfo.systemUptime + 1.5
        func walk(_ element: AXUIElement, _ depth: Int) {
            guard depth < 40, length < limit, ProcessInfo.processInfo.systemUptime < end else { return }
            if attribute(element, kAXRoleAttribute) as? String == kAXStaticTextRole {
                if let text = attribute(element, kAXValueAttribute) as? String, !text.isEmpty {
                    parts.append(text)
                    length += text.count
                }
                return
            }
            for child in AX.children(element) { walk(child, depth + 1) }
        }
        walk(ref.element, 0)
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }

    // MARK: Acting

    /// Whether a control that was read earlier is still there under the same name. Counters
    /// in a name ("Allow (9)") may differ.
    @concurrent
    static func isUnchanged(_ ref: ElementRef, _ element: ScreenElement) async -> Bool {
        guard attribute(ref.element, kAXRoleAttribute) is String else { return false }
        let names = [kAXTitleAttribute, kAXDescriptionAttribute].compactMap { attribute(ref.element, $0) as? String }
        guard element.kind != .row, element.kind != .text, let name = names.first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { return true }
        func plain(_ text: String) -> [String] { SpokenText.words(String(text.prefix(400))).filter { Int($0) == nil } }
        return plain(name.trimmingCharacters(in: .whitespacesAndNewlines)) == plain(element.label)
    }

    /// False when the keyboard is in something that certainly isn't a text field.
    static func takesText() -> Bool {
        _ = patience
        let system = AXUIElementCreateSystemWide()
        guard let focused = AX.element(attribute(system, kAXFocusedUIElementAttribute)), let role = attribute(focused, kAXRoleAttribute) as? String else { return true }
        return !["AXWebArea", "AXButton", "AXLink", "AXCheckBox", "AXRadioButton", "AXMenuButton", "AXPopUpButton", "AXImage"].contains(role)
    }

    /// Presses a control without moving the pointer. False when the app doesn't take it.
    @concurrent
    static func press(_ ref: ElementRef) async -> Bool {
        AXUIElementSetMessagingTimeout(ref.element, 2)
        switch AXUIElementPerformAction(ref.element, kAXPressAction as CFString) {
        // No answer in time is what a button does that opens a question: the press did
        // arrive, and a second one would answer that question.
        case .success, .cannotComplete: return true
        default: break
        }
        return AXUIElementPerformAction(ref.element, kAXPickAction as CFString) == .success
    }

    @concurrent
    static func focus(_ ref: ElementRef) async -> Bool {
        AXUIElementSetAttributeValue(ref.element, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success
    }

    /// Puts text in a field from the outside. True when it is really there.
    @concurrent
    static func set(_ ref: ElementRef, to text: String) async -> Bool {
        _ = AXUIElementSetAttributeValue(ref.element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        guard AXUIElementSetAttributeValue(ref.element, kAXValueAttribute as CFString, text as CFString) == .success else { return false }
        for _ in 0..<5 {
            if attribute(ref.element, kAXValueAttribute) as? String == text { return true }
            try? await Task.sleep(for: .milliseconds(60))
        }
        return false
    }

    /// What is under a point: its name, or that of the button it is part of.
    static func thing(at point: CGPoint) -> (label: String, kind: ElementKind, pid: pid_t)? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.4)
        var found: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &found) == .success, var element = found else { return nil }
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        for _ in 0..<5 {
            AXUIElementSetMessagingTimeout(element, 0.3)
            func text(_ name: String) -> String { (attribute(element, name) as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
            let kind = ScreenReader.kind(role: text(kAXRoleAttribute), subrole: text(kAXSubroleAttribute))
            let label = [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute].map(text).first { !$0.isEmpty } ?? (kind == .text ? text(kAXValueAttribute) : "")
            if !label.isEmpty, label.count < 120 { return (label, kind, pid) }
            guard let parent = AX.element(attribute(element, kAXParentAttribute)) else { break }
            element = parent
        }
        return nil
    }

    /// Where the control is now; it may have moved since it was read.
    @concurrent
    static func frame(_ ref: ElementRef) async -> CGRect? {
        guard let position = AX.axValue(attribute(ref.element, kAXPositionAttribute)),
              let size = AX.axValue(attribute(ref.element, kAXSizeAttribute)) else { return nil }
        var frame = CGRect.zero
        AXValueGetValue(position, .cgPoint, &frame.origin)
        AXValueGetValue(size, .cgSize, &frame.size)
        return frame.isEmpty ? nil : frame
    }

    /// The text selected in the app you are in, when it tells.
    /// Where the document of an app's front window is kept, when the app tells.
    @concurrent
    static func documentPath(of pid: pid_t) async -> String? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        guard let window = AX.element(attribute(app, kAXFocusedWindowAttribute)) ?? AX.element(attribute(app, kAXMainWindowAttribute)) else { return nil }
        return attribute(window, kAXDocumentAttribute) as? String
    }

    static func selectedText() -> String? {
        _ = patience
        let system = AXUIElementCreateSystemWide()
        guard let focused = AX.element(attribute(system, kAXFocusedUIElementAttribute)),
              let text = attribute(focused, kAXSelectedTextAttribute) as? String,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return text
    }

    /// Apps with a window on screen, front to back, without Nib itself.
    @MainActor
    static func visibleApps() -> [Target] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        let list = (CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]]) ?? []
        var seen: Set<pid_t> = [ProcessInfo.processInfo.processIdentifier]
        var result: [Target] = []
        for window in list {
            guard let pid = (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, seen.insert(pid).inserted,
                  let app = NSRunningApplication(processIdentifier: pid) else { continue }
            // Ordinary apps, plus the ones that show macOS's own questions and banners.
            let asks: Set<String> = ["com.apple.notificationcenterui", "com.apple.UserNotificationCenter", "com.apple.coreservices.uiagent"]
            guard app.activationPolicy == .regular || asks.contains(app.bundleIdentifier ?? "") else { continue }
            result.append(Target(app))
        }
        return result
    }
}

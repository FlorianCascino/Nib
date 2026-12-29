import AppKit
import ApplicationServices

/// A web app (or desktop app) whose AI work Nib follows, e.g. Solaria or Figma Make.
nonisolated struct WatchedWebApp: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var name: String
    /// Comma-separated pieces of the page address or window title, e.g.
    /// "solaria.deloitte.it, Solaria". Case doesn't matter.
    var match: String
    var isOn = true

    var terms: [String] {
        match.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty }
    }

    func matches(title: String, url: String?) -> Bool {
        let haystack = (title + " " + (url ?? "")).lowercased()
        return terms.contains { haystack.contains($0) }
    }

    /// GroundUp isn't here: it tells Nib itself when a task ends (`Nib --notify --source groundup`).
    static let defaults: [WatchedWebApp] = [
        WatchedWebApp(name: "Figma Make", match: "figma.com/make, Figma Make"),
        WatchedWebApp(name: "Solaria", match: "solaria.deloitte.it, Solaria"),
    ]
}

/// Decides from snapshots of a page whether an AI is working on it, and when the whole run
/// is over. An agent works in steps with pauses in between, so a pause alone isn't the end:
///
/// - While the page shows a stop button, the run goes on, however long the text stands still.
///   Once that button is gone, `quietAfterStop` seconds of silence end the run.
/// - A page where Nib saw no such button has to stand still for `quiet` seconds.
///
/// Typing or a single change starts nothing; text that keeps changing by itself does.
nonisolated struct ActivityTracker: Sendable {
    enum Event: Equatable, Sendable { case started, finished(seconds: Int) }

    var quiet: TimeInterval = 90
    var quietAfterStop: TimeInterval = 15
    /// Changes needed within `window` seconds to count as working.
    var changesToStart = 3
    var window: TimeInterval = 15
    /// Not read for this long means the page was out of sight.
    var gap: TimeInterval = 20
    /// How long a page out of sight is remembered.
    var memory: TimeInterval = 2 * 3600

    private(set) var isWorking = false
    private var last: Int?
    private var lastSeen: Date?
    private var changes: [Date] = []
    private var startedAt: Date?
    /// The last sign of work: changed text or a stop button.
    private var lastSign: Date?
    /// When the page came back into sight.
    private var returnedAt: Date?
    /// The page has been without a stop button, so having one means something. A button
    /// that is always there says nothing.
    private var stopMeansWork = false
    private var runShowedStop = false

    /// `byPerson`: you were just clicking, typing or scrolling in this page.
    mutating func observe(_ fingerprint: Int, showsStop: Bool = false, byPerson: Bool = false, at now: Date) -> Event? {
        defer {
            last = fingerprint
            lastSeen = now
        }
        if let lastSeen, now.timeIntervalSince(lastSeen) > gap { returnedAt = now }
        if !showsStop { stopMeansWork = true }
        let stoppable = showsStop && stopMeansWork
        let changed = last.map { $0 != fingerprint } ?? false

        guard isWorking else {
            if changed, !byPerson { changes.append(now) }
            changes.removeAll { now.timeIntervalSince($0) > window }
            guard stoppable || changes.count >= changesToStart else { return nil }
            isWorking = true
            runShowedStop = stoppable
            startedAt = changes.first ?? now
            lastSign = now
            return .started
        }
        if stoppable { runShowedStop = true }
        if stoppable || changed {
            lastSign = now
            return nil
        }
        guard let lastSign, let startedAt else { return nil }
        let silentSince = max(lastSign, returnedAt ?? lastSign)
        guard now.timeIntervalSince(silentSince) >= (runShowedStop ? quietAfterStop : quiet) else { return nil }
        isWorking = false
        runShowedStop = false
        changes.removeAll()
        self.startedAt = nil
        return .finished(seconds: max(Int(lastSign.timeIntervalSince(startedAt)), 0))
    }

    func isForgotten(at now: Date) -> Bool {
        lastSeen.map { now.timeIntervalSince($0) > memory } ?? false
    }
}

/// Reads open windows through Accessibility: their titles, the address of the page in
/// them, and a fingerprint of the page's text. Only windows that match a watched app are
/// read further than their title.
nonisolated enum WebPageReader {
    struct Page: Sendable {
        var app: String
        var pid: pid_t
        var title: String
        var url: String?
        var fingerprint: Int
        /// There is a button that stops the AI.
        var showsStop: Bool
        var isFocused: Bool
    }

    /// Browsers and the Figma app. Other apps count when their name matches a watched app.
    static let browserIDs: Set<String> = [
        "com.apple.Safari", "com.apple.SafariTechnologyPreview", "com.google.Chrome",
        "company.thebrowser.Browser", "com.microsoft.edgemac", "com.brave.Browser",
        "org.mozilla.firefox", "com.figma.Desktop", "com.vivaldi.Vivaldi", "com.operasoftware.Opera",
    ]

    struct Target: Sendable {
        var pid: pid_t
        var name: String
        var isFrontmost: Bool
    }

    static func pages(in targets: [Target], matching apps: [WatchedWebApp]) -> [(WatchedWebApp, Page)] {
        var found: [(WatchedWebApp, Page)] = []
        for target in targets {
            let element = AXUIElementCreateApplication(target.pid)
            AXUIElementSetMessagingTimeout(element, 0.5)
            // Chromium and Electron build their accessibility tree only when asked.
            AXUIElementSetAttributeValue(element, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            let focused: AXUIElement? = value(element, kAXFocusedWindowAttribute)
            for window in (value(element, kAXWindowsAttribute) as [AXUIElement]?) ?? [] {
                let title: String = value(window, kAXTitleAttribute) ?? ""
                let area = webArea(in: window)
                let url = area.flatMap { (value($0, "AXURL") as URL?)?.absoluteString }
                let byName = apps.first { app in app.terms.contains { target.name.lowercased().contains($0) } }
                guard let app = apps.first(where: { $0.matches(title: title, url: url) }) ?? byName else { continue }
                var hasher = Hasher()
                var count = 0
                var showsStop = false
                collectText(from: area ?? window, into: &hasher, showsStop: &showsStop, count: &count, depth: 0)
                let isFocused = target.isFrontmost && focused.map { CFEqual($0, window) } == true
                found.append((app, Page(app: target.name, pid: target.pid, title: title, url: url,
                                        fingerprint: hasher.finalize(), showsStop: showsStop, isFocused: isFocused)))
            }
        }
        return found
    }

    private static func value<T>(_ element: AXUIElement, _ attribute: String) -> T? {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &raw) == .success else { return nil }
        return raw as? T
    }

    private static func webArea(in element: AXUIElement) -> AXUIElement? {
        var queue: [(AXUIElement, Int)] = [(element, 0)]
        var visited = 0
        while !queue.isEmpty, visited < 300 {
            let (current, depth) = queue.removeFirst()
            visited += 1
            if (value(current, kAXRoleAttribute) as String?) == "AXWebArea" { return current }
            guard depth < 10 else { continue }
            for child in (value(current, kAXChildrenAttribute) as [AXUIElement]?) ?? [] {
                queue.append((child, depth + 1))
            }
        }
        return nil
    }

    /// The part of a text that counts as content. Short labels and every digit are left
    /// out: elapsed-time counters ("Thinking… 14s"), spinners and status words keep
    /// changing while a page sits idle, and would keep it "working" until it's reloaded.
    static func stableText(_ text: String) -> String? {
        let letters = String(text.unicodeScalars.filter { !CharacterSet.decimalDigits.contains($0) })
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return letters.count >= minimumTextLength ? letters : nil
    }

    static let minimumTextLength = 24

    /// "Stop", "Stop generating", "Interrompi": the button chat pages show while the AI works.
    static func isStopLabel(_ label: String) -> Bool {
        let words = label.lowercased().split { !$0.isLetter }.map(String.init)
        guard let first = words.first, words.count <= 4,
              ["stop", "stoppen", "interrompi", "ferma"].contains(first) else { return false }
        let other: Set<String> = ["sharing", "recording", "listening", "dictation", "microphone", "video", "audio",
                                  "playing", "reading", "following", "watching"]
        return other.isDisjoint(with: words)
    }

    /// Text on the page, not in text fields, so your own typing doesn't count. Reads from the
    /// end: that's where a conversation grows, and a long one has more than fits the limit.
    private static func collectText(from element: AXUIElement, into hasher: inout Hasher, showsStop: inout Bool,
                                    count: inout Int, depth: Int) {
        guard count < 4000, depth < 40 else { return }
        count += 1
        let role: String = value(element, kAXRoleAttribute) ?? ""
        if role == "AXTextField" || role == "AXTextArea" || role == "AXComboBox" { return }
        if role == "AXStaticText", let text: String = value(element, kAXValueAttribute),
           let stable = stableText(text) {
            hasher.combine(stable)
        }
        if role == "AXButton", !showsStop {
            let labels = [value(element, kAXTitleAttribute) as String?, value(element, kAXDescriptionAttribute) as String?]
            showsStop = labels.contains { $0.map(isStopLabel) ?? false }
        }
        for child in ((value(element, kAXChildrenAttribute) as [AXUIElement]?) ?? []).reversed() {
            collectText(from: child, into: &hasher, showsStop: &showsStop, count: &count, depth: depth + 1)
        }
    }
}

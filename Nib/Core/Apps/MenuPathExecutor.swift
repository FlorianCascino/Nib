import AppKit
import ApplicationServices

enum ShortcutActionError: LocalizedError, Equatable {
    case accessibilityMissing
    case appNotRunning
    case noMenuBar
    case menuItemNotFound(String)
    case menuItemDisabled(String)
    case pressFailed(String)
    case emptyAction

    var errorDescription: String? {
        switch self {
        case .accessibilityMissing: "Nib needs Accessibility permission to run app shortcuts."
        case .appNotRunning: "The app isn't running."
        case .noMenuBar: "Couldn't read the app's menus."
        case .menuItemNotFound(let title): "Menu item “\(title)” not found."
        case .menuItemDisabled(let title): "“\(title)” is greyed out right now."
        case .pressFailed(let title): "Couldn't press “\(title)”."
        case .emptyAction: "This shortcut has no action yet."
        }
    }
}

/// Presses menu items through the Accessibility API, and lists an app's menu items.
nonisolated enum MenuPathExecutor {
    @MainActor
    static func press(path: [String], in app: NSRunningApplication) throws {
        try press(path: path, pid: app.processIdentifier)
    }

    /// The same, away from the main thread: a busy app may take its time to answer.
    @concurrent
    static func pressLater(path: [String], pid: pid_t) async throws { try press(path: path, pid: pid) }

    private static func press(path: [String], pid: pid_t) throws {
        guard AXIsProcessTrusted() else { throw ShortcutActionError.accessibilityMissing }
        guard !path.isEmpty else { throw ShortcutActionError.emptyAction }
        let appElement = AXUIElementCreateApplication(pid)
        guard let menuBar = AX.element(AX.attribute(appElement, kAXMenuBarAttribute)) else {
            throw ShortcutActionError.noMenuBar
        }
        var current = menuBar
        for title in path {
            guard let match = menuItems(of: current).first(where: { titlesMatch(AX.string($0, kAXTitleAttribute), title) }) else {
                throw ShortcutActionError.menuItemNotFound(title)
            }
            current = match
        }
        let leafTitle = path.last ?? ""
        if AX.bool(current, kAXEnabledAttribute) == false {
            throw ShortcutActionError.menuItemDisabled(leafTitle)
        }
        switch AXUIElementPerformAction(current, kAXPressAction as CFString) {
        // An item that opens a dialog often answers only when that is closed again.
        case .success, .cannotComplete: return
        default: throw ShortcutActionError.pressFailed(leafTitle)
        }
    }

    /// Every pressable leaf item, as title paths. Skips the Apple menu.
    @MainActor
    static func allPaths(in app: NSRunningApplication, maxDepth: Int = 4, limit: Int = 3000) -> [[String]] {
        allPaths(pid: app.processIdentifier, maxDepth: maxDepth, limit: limit)
    }

    /// The same, away from the main thread: Word has over a thousand menu items.
    @concurrent
    static func readPaths(pid: pid_t) async -> [[String]] { allPaths(pid: pid, maxDepth: 4, limit: 3000, skipsSystemMenus: true) }

    /// Only the menu with this title, which is most often enough and many times quicker.
    @concurrent
    static func readPaths(pid: pid_t, menu title: String) async -> [[String]] { allPaths(pid: pid, maxDepth: 4, limit: 3000, skipsSystemMenus: true, only: title) }

    /// macOS fills these itself, by asking other programs; reading them can hold up an app.
    private static let systemMenus: Set<String> = ["services", "voorzieningen", "share", "deel", "delen"]

    private static func allPaths(pid: pid_t, maxDepth: Int, limit: Int, skipsSystemMenus: Bool = false, only: String? = nil) -> [[String]] {
        guard AXIsProcessTrusted() else { return [] }
        let appElement = AXUIElementCreateApplication(pid)
        guard let menuBar = AX.element(AX.attribute(appElement, kAXMenuBarAttribute)) else { return [] }
        var results: [[String]] = []

        func walk(_ element: AXUIElement, prefix: [String]) {
            guard results.count < limit, prefix.count < maxDepth else { return }
            for item in menuItems(of: element) {
                guard let title = AX.string(item, kAXTitleAttribute)?.trimmingCharacters(in: .whitespaces),
                      !title.isEmpty else { continue }
                let path = prefix + [title]
                if skipsSystemMenus, systemMenus.contains(normalize(title)) { continue }
                let children = menuItems(of: item)
                if children.isEmpty {
                    results.append(path)
                } else {
                    walk(item, prefix: path)
                }
            }
        }

        for (index, topItem) in AX.children(menuBar).enumerated() where index > 0 {
            guard let title = AX.string(topItem, kAXTitleAttribute), !title.isEmpty else { continue }
            if let only, !titlesMatch(title, only) { continue }
            walk(topItem, prefix: [title])
        }
        return results
    }

    /// Items directly under a menu bar, menu bar item, menu or submenu item.
    static func menuItems(of element: AXUIElement) -> [AXUIElement] {
        let role = AX.string(element, kAXRoleAttribute)
        if role == kAXMenuBarRole || role == kAXMenuRole {
            return AX.children(element)
        }
        if let menu = AX.children(element).first(where: { AX.string($0, kAXRoleAttribute) == kAXMenuRole }) {
            return AX.children(menu)
        }
        return []
    }

    /// Case-, whitespace- and ellipsis-insensitive title comparison.
    nonisolated static func titlesMatch(_ actual: String?, _ wanted: String) -> Bool {
        guard let actual else { return false }
        return normalize(actual) == normalize(wanted)
    }

    nonisolated static func normalize(_ title: String) -> String {
        var value = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for suffix in ["…", "..."] where value.hasSuffix(suffix) {
            value = String(value.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces)
        }
        return value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

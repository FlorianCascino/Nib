import AppKit
import ApplicationServices

/// Small, safe helpers over the Accessibility C API.
nonisolated enum AX {
    static func element(_ value: CFTypeRef?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(value, to: AXUIElement.self)
    }

    static func axValue(_ value: CFTypeRef?) -> AXValue? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        return unsafeDowncast(value, to: AXValue.self)
    }

    static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    static func string(_ element: AXUIElement, _ name: String) -> String? {
        attribute(element, name) as? String
    }

    static func children(_ parent: AXUIElement) -> [AXUIElement] {
        guard let array = attribute(parent, kAXChildrenAttribute) as? [AnyObject] else { return [] }
        return array.compactMap { AX.element($0) }
    }

    static func bool(_ element: AXUIElement, _ name: String) -> Bool? {
        (attribute(element, name) as? NSNumber)?.boolValue
    }

    /// Screen rect of the text caret in the focused app, in Cocoa coordinates
    /// (origin bottom-left of the main screen). Nil when the app doesn't expose it.
    @MainActor
    static func caretRect() -> CGRect? {
        let system = AXUIElementCreateSystemWide()
        guard let focused = element(attribute(system, kAXFocusedUIElementAttribute)),
              let range = attribute(focused, kAXSelectedTextRangeAttribute) else { return nil }
        var boundsRef: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            focused, kAXBoundsForRangeParameterizedAttribute as CFString, range, &boundsRef
        ) == .success, let boundsValue = axValue(boundsRef) else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(boundsValue, .cgRect, &rect), rect != .zero else { return nil }
        // AX uses top-left origin of the primary screen.
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }
}

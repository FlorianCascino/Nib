import AppKit
import Testing
@testable import Nib

/// The picker borrows the keyboard. Once it closes, the closed notch panel may not pick it
/// up, or the ⌘V meant for your text field lands in Nib and only beeps.
///
/// Don't put windows on screen in a test: that ends the test process halfway, with exit code 0.
@MainActor
@Suite struct PickerFocusTests {
    @Test func notchTakesTheKeyboardOnlyWhileOpen() {
        let notch = NotchPanel(frame: NSRect(x: 0, y: 0, width: 300, height: 100))
        #expect(!notch.canBecomeKey)
        notch.acceptsKeyboard = true
        #expect(notch.canBecomeKey)
    }
}

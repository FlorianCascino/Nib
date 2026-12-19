import Testing
@testable import Nib

@Suite struct ShortcutChipTests {
    @Test func splitsModifiersFromKey() {
        #expect(ShortcutChip.keys(in: "⌘⇧V") == ["⌘", "⇧", "V"])
        #expect(ShortcutChip.keys(in: "⌥↩") == ["⌥", "↩"])
        #expect(ShortcutChip.keys(in: "F12") == ["F12"])
    }

    @Test func spokenDescription() {
        #expect(ShortcutChip.spokenDescription(of: "⌘⇧V") == "Command Shift V")
    }
}

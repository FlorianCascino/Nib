import AppKit
import Foundation
import Testing
@testable import Nib

@MainActor
@Suite struct AppShortcutsTests {
    let fileURL = FileManager.default.temporaryDirectory
        .appending(path: "nib-tests-\(UUID().uuidString)")
        .appending(path: "app-shortcuts.json")

    static let powerPoint = AppProfile(
        bundleID: "com.microsoft.Powerpoint",
        name: "PowerPoint",
        bindings: [
            ShortcutBinding(title: "Align left", action: .menuPath(path: ["Arrange", "Align", "Align Left"])),
            ShortcutBinding(title: "Off", action: .keys(strokes: [.commandV]), isEnabled: false),
        ]
    )

    static let word = AppProfile(
        bundleID: "com.microsoft.Word",
        name: "Word",
        bindings: [ShortcutBinding(title: "Sig", action: .pasteText(text: "Best regards"))]
    )

    @Test func activeBindingsMatchOnlyTheFrontmostApp() {
        let store = ProfileStore(fileURL: fileURL, presets: { [Self.powerPoint, Self.word] })
        #expect(store.activeBindings(forBundleID: "com.microsoft.Powerpoint").map(\.title) == ["Align left"])
        #expect(store.activeBindings(forBundleID: "com.microsoft.powerpoint").count == 1)
        #expect(store.activeBindings(forBundleID: "com.apple.Safari").isEmpty)
        #expect(store.activeBindings(forBundleID: nil).isEmpty)
    }

    @Test func disabledProfileHasNoActiveBindings() {
        var off = Self.word
        off.isEnabled = false
        let store = ProfileStore(fileURL: fileURL, presets: { [off] })
        #expect(store.activeBindings(forBundleID: "com.microsoft.Word").isEmpty)
    }

    @Test func jsonRoundTrip() throws {
        let profiles = [Self.powerPoint, Self.word]
        let decoded = try ProfileStore.decode(ProfileStore.encode(profiles))
        #expect(decoded == profiles)
    }

    @Test func savesAndReloads() {
        let store = ProfileStore(fileURL: fileURL, presets: { [Self.powerPoint] })
        store.addProfile(bundleID: "com.microsoft.Excel", name: "Excel")

        let reloaded = ProfileStore(fileURL: fileURL, presets: { [] })
        #expect(reloaded.profiles.map(\.name) == ["PowerPoint", "Excel"])
        #expect(reloaded.profiles.first?.bindings == Self.powerPoint.bindings)
    }

    @Test func handWrittenJSONNeedsNoIDs() throws {
        let json = """
        [{"bundleID": "com.microsoft.Excel",
          "bindings": [{"title": "Values", "action": {"menuPath": {"path": ["Edit", "Paste Special…"]}}}]}]
        """
        let profiles = try ProfileStore.decode(Data(json.utf8))
        #expect(profiles.first?.name == "com.microsoft.Excel")
        #expect(profiles.first?.bindings.first?.isEnabled == true)
        #expect(profiles.first?.bindings.first?.action == .menuPath(path: ["Edit", "Paste Special…"]))
    }

    @Test func menuTitlesMatchLoosely() {
        #expect(MenuPathExecutor.titlesMatch("Paste Special…", "paste special"))
        #expect(MenuPathExecutor.titlesMatch("  Align   Left ", "Align Left"))
        #expect(!MenuPathExecutor.titlesMatch("Align Right", "Align Left"))
        #expect(!MenuPathExecutor.titlesMatch(nil, "Align Left"))
    }

    @Test func shortcutNamesAreStableAndDotFree() {
        let binding = Self.word.bindings[0]
        #expect(binding.shortcutName == binding.shortcutName)
        #expect(!binding.shortcutName.rawValue.contains("."))
    }

    @Test func keyStrokeDisplay() {
        let stroke = KeyStroke(keyCode: 9, modifiers: NSEvent.ModifierFlags([.command, .option, .shift]).rawValue)
        #expect(stroke.displayString == "⌥⇧⌘V")
    }
}

@MainActor
@Suite struct OfficePresetsTests {
    @Test func presetsShipDisabledForThreeApps() {
        let profiles = OfficePresets.load(from: Bundle(for: AppModelBundleMarker.self))
        #expect(profiles.map(\.bundleID) == ["com.microsoft.Powerpoint", "com.microsoft.Word", "com.microsoft.Excel"])
        #expect(profiles.flatMap(\.bindings).allSatisfy { !$0.isEnabled })
    }
}

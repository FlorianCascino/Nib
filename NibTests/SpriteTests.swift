import Testing
@testable import Nib

@Suite struct SpriteTests {
    let base = SpriteFrame([
        "..#..",
        ".#f#.",
        "#fof#",
    ])

    @Test func dimensionsAndRoles() {
        #expect(base.width == 5)
        #expect(base.height == 3)
        #expect(base.isRectangular)
        #expect(base.role(x: 2, y: 0) == .outline)
        #expect(base.role(x: 2, y: 2) == .eye)
        #expect(base.role(x: 0, y: 0) == .clear)
        #expect(base.role(x: 99, y: 99) == .clear)
    }

    @Test func templateCutsOutEyes() {
        #expect(PixelRole.eye.isOpaqueInTemplate == false)
        #expect(PixelRole.fill.isOpaqueInTemplate)
    }

    @Test func editingHelpers() {
        let shifted = base.shiftedUp(1)
        #expect(shifted.rows == [".#f#.", "#fof#", "....."])

        let set = base.setting([(x: 0, y: 0, character: "s")])
        #expect(set.character(x: 0, y: 0) == "s")

        let stamped = base.stamping(["z.", ".z"], atX: 3, y: 0)
        #expect(stamped.rows[0] == "..#z.")
        #expect(stamped.rows[1] == ".#f#z")
    }

    @MainActor
    @Test func menuBarImageIsTemplateAndMenuBarHeight() {
        let image = MenuBarSpriteRenderer.image(for: base)
        #expect(image.isTemplate)
        #expect(image.size.height == MenuBarSpriteRenderer.height)
    }
}

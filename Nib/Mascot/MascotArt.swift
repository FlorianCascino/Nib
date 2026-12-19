import Foundation

/// Nib's frames: a round ink drop with a pointed, pen-nib tip and two dot eyes.
/// Original artwork, 16×16. The panel shows it at 2× (32×32 pt), the menu bar at 1×.
///
/// Legend: `#` outline, `f` fill, `h` highlight, `o` eye/mouth, `a` accent,
/// `s` sparkle, `z` detail (Zz, ?), `d` sweat, `.` clear.
enum MascotArt {
    static let base = SpriteFrame([
        "................",
        ".......##.......",
        ".......##.......",
        "......#ff#......",
        "......#ff#......",
        ".....#ffff#.....",
        "....#ffffff#....",
        "...#fhffffff#...",
        "..#fhffffffff#..",
        "..#fhoffffoff#..",
        "..#ffoffffoff#..",
        "..#ffffffffff#..",
        "..#ffffffffff#..",
        "...#ffffffff#...",
        "....##ffff##....",
        "......####......",
    ])

    // MARK: Building blocks

    /// Eyes closed to a single dot-row (blink, sleep, focus squint).
    static let eyesClosed = base.replacingRows([
        9: "..#fhffffffff#..",
        10: "..#ffoffffoff#..",
    ])

    static let mouthOpen = base.replacingRows([
        12: "..#ffffooffff#..",
        13: "...#fffoofff#...",
    ])

    static let mouthShut = base.replacingRows([
        12: "..#fffoooofff#..",
    ])

    /// Happy ^ ^ eyes.
    static let happy = base.replacingRows([
        9: "..#fhoffffoff#..",
        10: "..#fofoffofof#..",
    ])

    /// Headband across the brow, knot trailing on the right, eyes narrowed.
    static let headband = eyesClosed.replacingRows([
        7: "...#aaaaaaaa#...",
    ]).setting([(x: 14, y: 8, character: "a"), (x: 15, y: 9, character: "a")])

    static let sweatDrop = ["d.", "dd"]

    static let zSmall = ["zzz", ".z.", "zzz"]
    static let questionMark = ["zzz", "..z", ".zz", "...", ".z."]

    static func sparkles(_ variant: Int, on frame: SpriteFrame) -> SpriteFrame {
        let pixels: [(x: Int, y: Int, character: Character)] = variant == 0
            ? [(1, 2, "s"), (14, 4, "s"), (0, 10, "s"), (15, 13, "s")]
            : [(2, 0, "s"), (13, 1, "s"), (15, 8, "s"), (0, 13, "s")]
        return frame.setting(pixels)
    }

    // MARK: States

    static func sprite(for state: MascotState) -> Sprite {
        switch state {
        case .idle:
            Sprite(frames: [base])
        case .munch:
            Sprite(frames: [mouthOpen, mouthShut, mouthOpen, mouthShut, base],
                   frameDuration: .milliseconds(110))
        case .paste:
            Sprite(frames: [base.shiftedUp(1), base.shiftedUp(1), base],
                   frameDuration: .milliseconds(120))
        case .focus:
            Sprite(frames: [headband])
        case .celebrate:
            Sprite(frames: [
                sparkles(0, on: happy.shiftedUp(1)),
                sparkles(1, on: happy),
            ], frameDuration: .milliseconds(250), loops: true)
        case .sleep:
            Sprite(frames: [
                eyesClosed.stamping(zSmall, atX: 12, y: 0),
                eyesClosed.stamping(zSmall, atX: 11, y: 1),
            ], frameDuration: .milliseconds(1200), loops: true)
        case .strained:
            Sprite(frames: [
                base.stamping(sweatDrop, atX: 12, y: 3),
                base.stamping(sweatDrop, atX: 12, y: 4),
            ], frameDuration: .milliseconds(700), loops: true)
        case .confused:
            Sprite(frames: [
                base.stamping(questionMark, atX: 12, y: 0),
                base.stamping(questionMark, atX: 12, y: 1),
            ], frameDuration: .milliseconds(400), loops: true)
        }
    }

    /// Frame used when motion is reduced: the most telling single frame.
    static func stillFrame(for state: MascotState) -> SpriteFrame {
        switch state {
        case .celebrate: sparkles(0, on: happy)
        case .munch: mouthOpen
        default: sprite(for: state).firstFrame
        }
    }

    static let blink = eyesClosed
}

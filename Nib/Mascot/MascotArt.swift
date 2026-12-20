import Foundation

/// Nib's frames: a small blocky critter with a pointed pen-nib tuft on its head, two tall
/// eyes, blush dots, stubby arms and two feet. Flat colour, no outline. Original artwork,
/// 16×16. The notch shows it at 1× as a silhouette, the panel at 2× in colour.
///
/// Legend: `f` body, `h` highlight, `#` shade, `o` eye, `b` blush, `a` accent (headband),
/// `s` sparkle, `z` detail (Zz, ?, !), `d` sweat, `.` clear.
enum MascotArt {
    static let base = SpriteFrame([
        "................",
        "................",
        ".......hf.......",
        ".......ff.......",
        "......ffff......",
        "...fhffffffff...",
        "..fhffffffffff..",
        "..fffoffffofff..",
        "..fffoffffofff..",
        ".fffbffffffbfff.",
        ".ffffffffffffff.",
        "..ffffffffffff..",
        "..############..",
        "...ff......ff...",
        "................",
        "................",
    ])

    // MARK: Building blocks

    /// Eyes shut to a line (blink, sleep, focus squint).
    static let eyesClosed = base.replacingRows([
        7: "..ffffffffffff..",
        8: "..ffooffffooff..",
    ])

    /// Eyes looking left / right (working).
    static let lookLeft = base.replacingRows([
        7: "..ffoffffoffff..",
        8: "..ffoffffoffff..",
    ])
    static let lookRight = base.replacingRows([
        7: "..ffffoffffoff..",
        8: "..ffffoffffoff..",
    ])

    /// Happy ^ ^ eyes.
    static let happy = base.replacingRows([
        7: "..fffoffffofff..",
        8: "..ffofoffofoff..",
    ])

    /// Open mouth between the blush dots (catching a copy).
    static let mouthOpen = base.replacingRows([
        10: ".ffffffooffffff.",
    ])

    /// Tuft leaning right, for a wiggle.
    static let tuftRight = base.replacingRows([
        2: "........hf......",
        3: ".......ff.......",
    ])

    /// Tuft drooping (confused, tired).
    static let tuftDroop = base.replacingRows([
        2: "................",
        3: "........ff......",
        4: "......fffff.....",
    ])

    /// Arms raised next to the head.
    static func armsUp(_ frame: SpriteFrame) -> SpriteFrame {
        frame.setting([
            (x: 1, y: 9, character: "."), (x: 14, y: 9, character: "."),
            (x: 1, y: 10, character: "."), (x: 14, y: 10, character: "."),
            (x: 1, y: 6, character: "f"), (x: 1, y: 7, character: "f"),
            (x: 14, y: 6, character: "f"), (x: 14, y: 7, character: "f"),
        ])
    }

    /// One arm waving (needs attention).
    static func waving(_ frame: SpriteFrame, high: Bool) -> SpriteFrame {
        frame.setting([
            (x: 14, y: 9, character: "."), (x: 14, y: 10, character: "."),
            (x: 14, y: high ? 5 : 7, character: "f"), (x: 14, y: high ? 6 : 8, character: "f"),
        ])
    }

    /// Headband across the brow, knot trailing on the right, eyes narrowed.
    static let headband = eyesClosed.replacingRows([
        6: "..faaaaaaaaaaaa.",
    ]).setting([(x: 15, y: 7, character: "a")])

    /// Body squashed one row (landing after a hop, munching).
    static let squash = SpriteFrame(Array(base.rows.prefix(4)) + Array(base.rows[5...]) + ["................"])
        .shiftedDown(1)

    static let sweatDrop = ["d.", "dd"]
    static let zSmall = ["zzz", "..z", ".z.", "zzz"]
    static let questionMark = ["zz", ".z", "z.", "..", "z."]
    static let exclamation = ["z", "z", "z", ".", "z"]

    static func sparkles(_ variant: Int, on frame: SpriteFrame) -> SpriteFrame {
        let pixels: [(x: Int, y: Int, character: Character)] = variant == 0
            ? [(1, 2, "s"), (14, 3, "s"), (0, 12, "s"), (15, 13, "s")]
            : [(3, 0, "s"), (12, 1, "s"), (15, 9, "s"), (0, 7, "s")]
        return frame.setting(pixels)
    }

    // MARK: States

    static func sprite(for state: MascotState) -> Sprite {
        switch state {
        case .idle:
            Sprite(frames: [base])
        case .munch:
            Sprite(frames: [mouthOpen, squash, mouthOpen, base],
                   frameDuration: .milliseconds(120))
        case .paste:
            Sprite(frames: [squash, base.shiftedUp(1), base.shiftedUp(2), base.shiftedUp(1), base],
                   frameDuration: .milliseconds(90))
        case .focus:
            Sprite(frames: [headband])
        case .working:
            Sprite(frames: [lookLeft, base, lookRight, base],
                   frameDuration: .milliseconds(700), loops: true)
        case .attention:
            Sprite(frames: [
                waving(base, high: true).stamping(exclamation, atX: 1, y: 0),
                waving(base, high: false).stamping(exclamation, atX: 1, y: 0),
            ], frameDuration: .milliseconds(260), loops: true)
        case .celebrate:
            Sprite(frames: [
                sparkles(0, on: armsUp(happy).shiftedUp(1)),
                sparkles(1, on: armsUp(happy)),
            ], frameDuration: .milliseconds(250), loops: true)
        case .sleep:
            Sprite(frames: [
                eyesClosed.stamping(zSmall, atX: 12, y: 0),
                eyesClosed.stamping(zSmall, atX: 13, y: 1),
            ], frameDuration: .milliseconds(1200), loops: true)
        case .strained:
            Sprite(frames: [
                base.stamping(sweatDrop, atX: 13, y: 3),
                base.stamping(sweatDrop, atX: 13, y: 4),
            ], frameDuration: .milliseconds(700), loops: true)
        case .confused:
            Sprite(frames: [
                tuftDroop.stamping(questionMark, atX: 12, y: 0),
                tuftDroop.stamping(questionMark, atX: 12, y: 1),
            ], frameDuration: .milliseconds(400), loops: true)
        }
    }

    /// Frame used when motion is reduced: the most telling single frame.
    static func stillFrame(for state: MascotState) -> SpriteFrame {
        switch state {
        case .celebrate: sparkles(0, on: armsUp(happy))
        case .munch: mouthOpen
        case .working: lookLeft
        default: sprite(for: state).firstFrame
        }
    }

    static let blink = eyesClosed
}

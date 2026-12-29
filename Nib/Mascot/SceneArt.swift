import Foundation

/// Where Nib is when you peek behind the notch. Each scene is a small pixel room with the
/// mascot in it, doing what the Mac is doing.
enum NibScene: String, Sendable, CaseIterable {
    /// At a desk: with the laptop open while something works, just a mug when idle.
    case desk, deskLaptop
    /// In a server room fanning the GPU while a llama.cpp model is loaded.
    case server
    /// Wearing headphones at a mic while Murmur records.
    case studio
    /// At the wheel, eyes on the road, while Pilot listens or works.
    case cockpit
    /// Asleep in bed.
    case bedroom
}

/// Scene artwork, 48×20, built from small prop grids around the current mascot frame.
/// Props use the scene roles of `PixelRole` (`w` wood, `k` metal, `y` warm, `c` glow, …).
enum SceneArt {
    static let width = 48
    static let height = 20

    static let desk = [
        "wwwwwwwwwwwwwwwwwwwwwwwwww",
        "WWWWWWWWWWWWWWWWWWWWWWWWWW",
        ".W......................W.",
        ".W......................W.",
        ".W......................W.",
        ".W......................W.",
    ]

    static let laptopLid = [
        "KKKKKKKKKK",
        "KKKKppKKKK",
        "KKKKKKKKKK",
        "KKKKKKKKKK",
    ]

    static let mug = ["ppp.", "pppK", "ppp."]
    static let steam = [[".c.", "c..", "..."], ["c..", ".c.", "c.."]]

    static let rackUnits = 8

    static func rack(tick: Int, phase: Int) -> [String] {
        var rows = ["kkkkkkkkkk"]
        for unit in 0..<rackUnits {
            rows.append("kKKKKKKKKk")
            let busy = (unit + tick + phase) % 3 == 0
            rows.append(busy ? "kKlllllyKk" : "kKlllllgKk")
        }
        rows.append("kkkkkkkkkk")
        return rows
    }

    static let fan = [
        ["yy..", "yyy.", ".yyk", "...k"],
        ["....", "yyy.", "yyyk", "...k"],
    ]
    static let gpu = ["kkkkk", "kcccK", "kcKcK", "kcccK", "kkkkk"]
    static let wind = [["c.c.", ".c.c"], [".c.c", "c.c."]]

    static let mic = ["KK", "KK", "kk", ".k", ".k", ".k", ".k", "kkk"]
    static let bed = [
        "pppp................",
        "pppp................",
        "wwwwwwwwwwwwwwwwwwww",
        "W..................W",
    ]
    static let moon = [".yy", "y..", "y..", ".yy"]

    /// The windscreen, with a road that comes closer.
    static let windscreen = [
        [
            ".kkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkk.",
            "k...................................sk",
            "k.....s..............................k",
            "k....................s...............k",
            "k....................................k",
            "k............................s.......k",
            "k....................................k",
        ],
        [
            ".kkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkk.",
            "k....s...............................k",
            "k...................................sk",
            "k...................s................k",
            "k....................................k",
            "k..............................s.....k",
            "k....................................k",
        ],
    ]

    static let dashboard = [
        "KKKKKKKKKKKKKKKKKKKKKKKKKKKKKKKKKKKKKK",
        "kkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkkk",
        "kkgkykkkkkkkkkkkkkkkkkkkkkkkkkkclclckk",
        "kkkkkkkkkkkkkkkkkkkkkkkkkkkkkkllclclkk",
    ]
    static let wheel = [
        "..wwwwww..",
        ".w......w.",
        "w..wwww..w",
        "ww.wyyw.ww",
        ".wwwwwwww.",
    ]

    /// How many prop frames a scene cycles through.
    static func propFrames(_ scene: NibScene) -> Int {
        switch scene {
        case .bedroom: 1
        default: 2
        }
    }

    /// The scene with `mascot` (a 16×16 frame) in it, at animation step `tick`.
    static func frame(_ scene: NibScene, mascot: SpriteFrame, tick: Int) -> SpriteFrame {
        let t = tick % 2
        var canvas = SpriteFrame(Array(repeating: String(repeating: ".", count: width), count: height))
        switch scene {
        case .desk, .deskLaptop:
            canvas = canvas.stamping(mascot.rows, atX: 16, y: 1)
                .stamping(desk, atX: 11, y: 14)
            if scene == .deskLaptop { canvas = canvas.stamping(laptopLid, atX: 19, y: 10) }
            canvas = canvas.stamping(mug, atX: 31, y: 11)
                .stamping(steam[t], atX: 31, y: 8)
        case .server:
            canvas = canvas.stamping(rack(tick: tick, phase: 0), atX: 1, y: 0)
                .stamping(rack(tick: tick, phase: 1), atX: 37, y: 0)
                .stamping([String(repeating: "k", count: 24)], atX: 12, y: 19)
                .stamping(holdingUp(mascot).rows, atX: 13, y: 4)
                .stamping(fan[t], atX: 26, y: 7)
                .stamping(gpu, atX: 31, y: 14)
                .stamping(wind[t], atX: 30, y: 11)
        case .studio:
            canvas = canvas.stamping([String(repeating: "k", count: 30)], atX: 9, y: 19)
                .stamping(withHeadphones(mascot).rows, atX: 16, y: 4)
                .stamping(mic, atX: 11, y: 12)
                .stamping(soundBars(t), atX: 34, y: 10)
            if t == 0 { canvas = canvas.stamping(["rr", "rr"], atX: 3, y: 2) }
        case .cockpit:
            canvas = canvas.stamping(windscreen[t], atX: 5, y: 1)
                .stamping(mascot.rows, atX: 16, y: 3)
                .stamping(dashboard, atX: 5, y: 16)
                .stamping(wheel, atX: t == 0 ? 19 : 20, y: 13)
        case .bedroom:
            canvas = canvas.stamping(moon, atX: 40, y: 1)
                .stamping(mascot.rows, atX: 16, y: 3)
                .stamping(bed, atX: 12, y: 15)
        }
        return canvas
    }

    /// Right arm raised, to hold the fan.
    static func holdingUp(_ frame: SpriteFrame) -> SpriteFrame {
        frame.setting([
            (x: 14, y: 9, character: "."), (x: 14, y: 10, character: "."),
            (x: 14, y: 7, character: "f"), (x: 14, y: 8, character: "f"),
        ])
    }

    /// Headband and ear cups.
    static func withHeadphones(_ frame: SpriteFrame) -> SpriteFrame {
        var pixels: [(x: Int, y: Int, character: Character)] = []
        for x in 2...13 where frame.character(x: x, y: 4) == "." {
            pixels.append((x, 4, "k"))
        }
        for y in 5...8 {
            pixels.append((1, y, "K"))
            pixels.append((14, y, "K"))
        }
        pixels.append((2, 5, "k"))
        pixels.append((13, 5, "k"))
        return frame.setting(pixels)
    }

    static func soundBars(_ t: Int) -> [String] {
        let heights = t == 0 ? [2, 4, 3, 5, 1] : [4, 2, 5, 3, 3]
        return (0..<6).map { row in
            String((0..<9).map { column -> Character in
                guard column % 2 == 0 else { return "." }
                return 6 - heights[column / 2] <= row ? "c" : "."
            })
        }
    }
}

import SwiftUI

/// What a character in a sprite grid stands for.
enum PixelRole: Sendable {
    case clear
    case outline
    case fill
    case highlight
    case eye
    /// Coloured details such as the focus headband.
    case accent
    case sparkle
    /// Decorations drawn next to the body: Zz, question mark.
    case detail
    /// Sweat drop (memory pressure).
    case sweat
    /// Cheeks.
    case blush
    // Scene props.
    case wood, woodDark, metal, metalLight, screen, paper, led, warm, glow, rec

    /// Grid characters and their roles.
    static func role(for character: Character) -> PixelRole {
        switch character {
        case "#": .outline
        case "f": .fill
        case "h": .highlight
        case "o": .eye
        case "a": .accent
        case "s": .sparkle
        case "z": .detail
        case "d": .sweat
        case "b": .blush
        case "w": .wood
        case "W": .woodDark
        case "k": .metal
        case "K": .metalLight
        case "l": .screen
        case "p": .paper
        case "g": .led
        case "y": .warm
        case "c": .glow
        case "r": .rec
        default: .clear
        }
    }

    /// In the monochrome menu bar image, eyes and accents are cut out of the
    /// silhouette so they stay visible.
    var isOpaqueInTemplate: Bool {
        switch self {
        case .outline, .fill, .highlight, .sparkle, .detail, .sweat, .blush: true
        case .clear, .eye, .accent: false
        case .wood, .woodDark, .metal, .metalLight, .screen, .paper, .led, .warm, .glow, .rec: true
        }
    }
}

/// One frame: equal-length rows of grid characters, top row first.
struct SpriteFrame: Hashable, Sendable {
    let rows: [String]
    let width: Int
    let height: Int
    private let grid: [[Character]]

    init(_ rows: [String]) {
        self.rows = rows
        self.grid = rows.map(Array.init)
        self.height = rows.count
        self.width = grid.map(\.count).max() ?? 0
    }

    /// True when every row has the same length.
    var isRectangular: Bool { grid.allSatisfy { $0.count == width } }

    func character(x: Int, y: Int) -> Character {
        guard y >= 0, y < height, x >= 0, x < grid[y].count else { return "." }
        return grid[y][x]
    }

    func role(x: Int, y: Int) -> PixelRole {
        PixelRole.role(for: character(x: x, y: y))
    }

    // MARK: Editing helpers, used to derive animation frames from a base frame.

    /// Replaces whole rows.
    func replacingRows(_ replacements: [Int: String]) -> SpriteFrame {
        var rows = self.rows
        for (index, row) in replacements where rows.indices.contains(index) {
            rows[index] = row
        }
        return SpriteFrame(rows)
    }

    /// Sets single pixels: (x, y, character).
    func setting(_ pixels: [(x: Int, y: Int, character: Character)]) -> SpriteFrame {
        var grid = self.grid
        for pixel in pixels where grid.indices.contains(pixel.y) && grid[pixel.y].indices.contains(pixel.x) {
            grid[pixel.y][pixel.x] = pixel.character
        }
        return SpriteFrame(grid.map { String($0) })
    }

    /// Stamps a small grid onto this frame with its top-left at (x, y). "." in the stamp is skipped.
    func stamping(_ stamp: [String], atX x: Int, y: Int) -> SpriteFrame {
        var pixels: [(x: Int, y: Int, character: Character)] = []
        for (dy, row) in stamp.enumerated() {
            for (dx, character) in row.enumerated() where character != "." {
                pixels.append((x + dx, y + dy, character))
            }
        }
        return setting(pixels)
    }

    /// Moves the whole image down by `count` rows (rows falling off the bottom are lost).
    func shiftedDown(_ count: Int) -> SpriteFrame {
        guard count > 0 else { return self }
        let blank = String(repeating: ".", count: width)
        let kept = Array(rows.dropLast(count))
        return SpriteFrame(Array(repeating: blank, count: min(count, height)) + kept)
    }

    /// Moves the whole image up by `count` rows (rows falling off the top are lost).
    func shiftedUp(_ count: Int) -> SpriteFrame {
        guard count > 0 else { return self }
        let blank = String(repeating: ".", count: width)
        let kept = Array(rows.dropFirst(count))
        return SpriteFrame(kept + Array(repeating: blank, count: min(count, height)))
    }
}

/// An animation: frames shown for `frameDuration` each.
struct Sprite: Sendable {
    let frames: [SpriteFrame]
    var frameDuration: Duration = .milliseconds(150)
    /// Loop forever, or play once and hold the last frame.
    var loops = false

    var firstFrame: SpriteFrame { frames.first ?? SpriteFrame([]) }
}

/// Colours for each role in the full-colour (panel) rendering.
struct SpritePalette: Sendable {
    var outline: Color
    var fill: Color
    var highlight: Color
    var eye: Color
    var accent: Color
    var sparkle: Color
    var detail: Color
    var sweat: Color = Color(red: 0.45, green: 0.80, blue: 0.98)
    var blush: Color = Color(red: 1.0, green: 0.62, blue: 0.72)

    func color(for role: PixelRole) -> Color? {
        switch role {
        case .clear: nil
        case .outline: outline
        case .fill: fill
        case .highlight: highlight
        case .eye: eye
        case .accent: accent
        case .sparkle: sparkle
        case .detail: detail
        case .sweat: sweat
        case .blush: blush
        case .wood: Color(red: 0.59, green: 0.42, blue: 0.28)
        case .woodDark: Color(red: 0.41, green: 0.29, blue: 0.20)
        case .metal: Color(red: 0.23, green: 0.24, blue: 0.28)
        case .metalLight: Color(red: 0.36, green: 0.38, blue: 0.44)
        case .screen: Color(red: 0.59, green: 0.63, blue: 0.71)
        case .paper: Color(red: 0.92, green: 0.92, blue: 0.94)
        case .led: StatusTone.good.color
        case .warm: Color(red: 1.0, green: 0.78, blue: 0.27)
        case .glow: Color(red: 0.43, green: 0.78, blue: 1.0)
        case .rec: StatusTone.critical.color
        }
    }

    /// Nib in colour: lilac body, pink cheeks.
    static let nib = SpritePalette(
        outline: NibColor.lilacShade,
        fill: NibColor.lilac,
        highlight: NibColor.lilacLight,
        eye: Color(red: 0.10, green: 0.08, blue: 0.19),
        accent: Color(red: 1.0, green: 0.42, blue: 0.42),
        sparkle: NibColor.sparkle,
        detail: Color.white.opacity(0.85)
    )

    /// The small silhouette next to the notch: soft white on black, so the colour dots
    /// beside it are the only colour.
    static let silhouette = SpritePalette(
        outline: Color.white.opacity(0.72),
        fill: Color.white.opacity(0.9),
        highlight: Color.white,
        eye: .black,
        accent: Color.white.opacity(0.55),
        sparkle: NibColor.sparkle,
        detail: Color.white.opacity(0.9),
        sweat: Color(red: 0.45, green: 0.80, blue: 0.98),
        blush: Color.white.opacity(0.9)
    )

    /// High-contrast variant (Increase Contrast).
    static let highContrast = SpritePalette(
        outline: NibColor.lilacShade,
        fill: NibColor.lilac,
        highlight: NibColor.lilacLight,
        eye: .black,
        accent: .red,
        sparkle: .orange,
        detail: .white
    )
}

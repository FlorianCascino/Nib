import SwiftUI

/// 8 pt spacing grid.
enum Spacing {
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 16
    static let l: CGFloat = 24
    static let xl: CGFloat = 32
}

enum Radius {
    static let card: CGFloat = 12
    static let row: CGFloat = 8
    static let chip: CGFloat = 4
}

enum NibFont {
    static let timerDigits = Font.system(size: 44, weight: .medium, design: .monospaced)
    static let menuBarDigits = Font.system(size: 12, weight: .medium, design: .monospaced)
    static let shortcut = Font.system(size: 11, weight: .medium, design: .monospaced)
    static let caption = Font.caption
}

enum NibColor {
    /// The mascot's ink colour, used as the app accent unless the user prefers the system accent.
    static let ink = Color(red: 0.33, green: 0.36, blue: 0.93)
    static let inkLight = Color(red: 0.62, green: 0.66, blue: 1.0)
    static let sparkle = Color(red: 1.0, green: 0.78, blue: 0.25)

    /// Settings key: when true, use the system accent colour instead of the mascot's ink.
    static let useSystemAccentKey = "appearance.useSystemAccent"

    static func accent(useSystemAccent: Bool) -> Color {
        useSystemAccent ? .accentColor : ink
    }
}

/// Applies Nib's accent colour (or the system accent, per the user's setting) as the tint.
struct NibAccentModifier: ViewModifier {
    @AppStorage(NibColor.useSystemAccentKey) private var useSystemAccent = false

    func body(content: Content) -> some View {
        content.tint(NibColor.accent(useSystemAccent: useSystemAccent))
    }
}

extension View {
    func nibAccent() -> some View { modifier(NibAccentModifier()) }
}

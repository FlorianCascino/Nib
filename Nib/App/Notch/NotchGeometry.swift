import AppKit

/// Where the notch is and how big Nib's shapes are around it. Pure values, so the sizes
/// can be unit tested without a screen.
nonisolated struct NotchGeometry: Equatable, Sendable {
    /// The screen Nib lives on, in global coordinates (bottom-left origin).
    var screenFrame: CGRect
    /// The hardware notch, or a pretend one on screens without a notch.
    var notchSize: CGSize
    var hasNotch: Bool

    /// Width of the open panel.
    static let openWidth: CGFloat = 580
    /// The open panel's height below the notch strip: it fits the section, between these.
    static let minOpenHeight: CGFloat = 190
    static let maxOpenHeight: CGFloat = 440
    /// Room for the mascot and what it's doing, in the left wing.
    static let leadWing: CGFloat = 40
    /// Width of each wing beside the closed notch when there's nothing extra to show.
    static let minimumWing: CGFloat = 30
    /// Height of the line that drops below the notch for a short message.
    static let peekLineHeight: CGFloat = 30

    static let fallbackNotchSize = CGSize(width: 190, height: 24)

    /// Size of the window: big enough for the tallest open panel. It never moves or
    /// resizes; only the black shape inside it changes size, and clicks outside the shape
    /// go through to the apps below.
    var windowSize: CGSize {
        CGSize(width: Self.openWidth + 40, height: notchSize.height + Self.maxOpenHeight + 30)
    }

    /// The window frame, centred on the notch and touching the top of the screen.
    var windowFrame: CGRect {
        let size = windowSize
        return CGRect(x: screenFrame.midX - size.width / 2, y: screenFrame.maxY - size.height,
                      width: size.width, height: size.height)
    }

    /// Closed shape: the notch plus a wing on each side (none when there's nothing to show).
    func closedSize(wing: CGFloat) -> CGSize {
        CGSize(width: notchSize.width + 2 * max(wing, 0), height: notchSize.height)
    }

    /// Scene shape: the little room under the notch, with a caption and the section icons.
    static let sceneContentSize = CGSize(width: 420, height: 112)
    static let scenePixel: CGFloat = 2.5

    var sceneSize: CGSize {
        CGSize(width: max(Self.sceneContentSize.width, notchSize.width + 120),
               height: notchSize.height + Self.sceneContentSize.height)
    }

    func peekSize(wing: CGFloat) -> CGSize {
        let closed = closedSize(wing: wing)
        return CGSize(width: max(closed.width, notchSize.width + 2 * 110),
                      height: notchSize.height + Self.peekLineHeight)
    }

    /// The open panel at its tallest.
    var openSize: CGSize { openSize(height: Self.maxOpenHeight) }

    /// The open panel for content `height` points tall below the notch strip.
    func openSize(height: CGFloat) -> CGSize {
        CGSize(width: Self.openWidth,
               height: notchSize.height + min(max(height, Self.minOpenHeight), Self.maxOpenHeight))
    }

    /// A shape of `size` hanging from the top centre of the screen, in screen coordinates.
    func screenRect(for size: CGSize) -> CGRect {
        CGRect(x: screenFrame.midX - size.width / 2, y: screenFrame.maxY - size.height,
               width: size.width, height: size.height)
    }

    /// Reads the notch from a screen. Screens without one get a pretend notch the height
    /// of the menu bar.
    @MainActor
    static func from(_ screen: NSScreen) -> NotchGeometry {
        let frame = screen.frame
        if screen.safeAreaInsets.top > 0,
           let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            let width = frame.width - left.width - right.width
            return NotchGeometry(screenFrame: frame,
                                 notchSize: CGSize(width: max(width, 120), height: screen.safeAreaInsets.top),
                                 hasNotch: true)
        }
        let menuBar = frame.maxY - screen.visibleFrame.maxY
        let height = menuBar > 10 ? menuBar : fallbackNotchSize.height
        return NotchGeometry(screenFrame: frame,
                             notchSize: CGSize(width: fallbackNotchSize.width, height: height),
                             hasNotch: false)
    }

    /// The built-in screen with a notch if there is one, else the main screen.
    @MainActor
    static func preferredScreen() -> NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens.first
    }

    /// Wing width needed for the given status items beside the notch.
    static func wing(forStatuses statuses: [NotchStatus]) -> CGFloat {
        guard !statuses.isEmpty else { return 0 }
        var width: CGFloat = 14
        for (index, status) in statuses.prefix(4).enumerated() {
            if index > 0 { width += 5 }
            width += status.text == nil ? 7 : CGFloat(status.text?.count ?? 0) * 7 + 4
        }
        return max(minimumWing, width)
    }
}

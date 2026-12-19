import SwiftUI

/// Draws one sprite frame with crisp square pixels at an integer scale.
struct SpriteView: View {
    let frame: SpriteFrame
    var pixelSize: CGFloat = 2
    var palette: SpritePalette = .nib

    var body: some View {
        Canvas(rendersAsynchronously: false) { context, _ in
            for y in 0..<frame.height {
                var x = 0
                // Merge runs of the same role into one rect per row.
                while x < frame.width {
                    let role = frame.role(x: x, y: y)
                    var end = x + 1
                    while end < frame.width, frame.role(x: end, y: y) == role { end += 1 }
                    if let color = palette.color(for: role) {
                        let rect = CGRect(x: CGFloat(x) * pixelSize, y: CGFloat(y) * pixelSize,
                                          width: CGFloat(end - x) * pixelSize, height: pixelSize)
                        context.fill(Path(rect), with: .color(color))
                    }
                    x = end
                }
            }
        }
        .frame(width: CGFloat(frame.width) * pixelSize, height: CGFloat(frame.height) * pixelSize)
        .accessibilityHidden(true)
    }
}

#if DEBUG
enum TestSprites {
    static let heart = SpriteFrame([
        ".##..##.",
        "#ff##ff#",
        "#fhffff#",
        "#ffffff#",
        ".#ffff#.",
        "..#ff#..",
        "...##...",
        "........",
    ])
}

#Preview("Sprite scales") {
    HStack(alignment: .bottom, spacing: 24) {
        SpriteView(frame: TestSprites.heart, pixelSize: 1)
        SpriteView(frame: TestSprites.heart, pixelSize: 2)
        SpriteView(frame: TestSprites.heart, pixelSize: 4)
        Image(nsImage: MenuBarSpriteRenderer.image(for: TestSprites.heart))
    }
    .padding(24)
}
#endif

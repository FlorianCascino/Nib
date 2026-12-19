import AppKit

/// Turns a sprite frame into a monochrome template `NSImage` for the menu bar,
/// so it adapts to light and dark menu bars automatically.
enum MenuBarSpriteRenderer {
    /// Height of the menu bar image in points.
    static let height: CGFloat = 18

    private static var cache: [SpriteFrame: NSImage] = [:]

    static func image(for frame: SpriteFrame) -> NSImage {
        if let cached = cache[frame] { return cached }
        let image = render(frame)
        if cache.count > 64 { cache.removeAll() }
        cache[frame] = image
        return image
    }

    private static func render(_ frame: SpriteFrame) -> NSImage {
        // One point per sprite pixel, drawn at 2× for Retina, padded to the menu bar height.
        let pointsPerPixel = max(1, Int(height) / max(frame.height, 1))
        let scale = 2
        let widthPoints = frame.width * pointsPerPixel
        let heightPoints = Int(height)
        let topPadding = (heightPoints - frame.height * pointsPerPixel) / 2

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: max(widthPoints * scale, 1),
            pixelsHigh: heightPoints * scale,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return NSImage(size: NSSize(width: widthPoints, height: heightPoints)) }

        let clear = NSColor(deviceRed: 0, green: 0, blue: 0, alpha: 0)
        let ink = NSColor(deviceRed: 0, green: 0, blue: 0, alpha: 1)
        let block = pointsPerPixel * scale
        for py in 0..<rep.pixelsHigh {
            for px in 0..<rep.pixelsWide {
                rep.setColor(clear, atX: px, y: py)
            }
        }
        for y in 0..<frame.height {
            for x in 0..<frame.width where frame.role(x: x, y: y).isOpaqueInTemplate {
                // NSBitmapImageRep pixel coordinates start at the top-left.
                let originX = x * block
                let originY = (topPadding * scale) + y * block
                for dy in 0..<block {
                    for dx in 0..<block {
                        rep.setColor(ink, atX: originX + dx, y: originY + dy)
                    }
                }
            }
        }
        rep.size = NSSize(width: widthPoints, height: heightPoints)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        image.isTemplate = true
        return image
    }
}

import AppKit
@preconcurrency import ScreenCaptureKit
import Vision

/// The second way to find something: read the words in a picture of the window, with the
/// text recognition built into macOS. For apps that tell Accessibility nothing.
nonisolated enum ScreenText {
    static var isAllowed: Bool { CGPreflightScreenCaptureAccess() }

    static func askPermission() { CGRequestScreenCaptureAccess() }

    struct Picture: Sendable {
        var image: CGImage
        /// What it shows, in points with the origin at the top left.
        var area: CGRect
    }

    /// A picture of a part of the screen, without Nib in it: the notch repeats what you
    /// said, and Nib would find those words and click itself.
    @concurrent
    static func picture(of area: CGRect) async -> Picture? {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) else { return nil }
        func shared(_ display: SCDisplay) -> CGRect { display.frame.intersection(area) }
        guard let display = content.displays.max(by: { shared($0).width * shared($0).height < shared($1).width * shared($1).height }) else { return nil }
        let part = shared(display)
        guard part.width > 1, part.height > 1 else { return nil }
        let nib = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let filter = SCContentFilter(display: display, excludingApplications: nib, exceptingWindows: [])
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = part.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        configuration.width = Int(part.width * CGFloat(filter.pointPixelScale))
        configuration.height = Int(part.height * CGFloat(filter.pointPixelScale))
        configuration.showsCursor = false
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration) else { return nil }
        return Picture(image: image, area: part)
    }

    /// Lines of text in the picture as elements a target can be matched against.
    @concurrent
    static func read(_ image: CGImage, in area: CGRect) async -> ScreenSnapshot {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["nl-NL", "en-US"]
        try? VNImageRequestHandler(cgImage: image).perform([request])
        var snapshot = ScreenSnapshot()
        for line in request.results ?? [] {
            guard let text = line.topCandidates(1).first?.string else { continue }
            let box = line.boundingBox // 0…1, origin at the bottom left
            let frame = CGRect(x: area.minX + box.minX * area.width, y: area.minY + (1 - box.maxY) * area.height,
                               width: box.width * area.width, height: box.height * area.height)
            let id = snapshot.elements.count
            snapshot.elements.append(ScreenElement(id: id, parent: nil, kind: .button, label: text, frame: frame, end: id + 1))
        }
        return snapshot
    }

    static func jpeg(_ image: CGImage, longestSide: Int) -> Data? {
        let scale = min(1, Double(longestSide) / Double(max(image.width, image.height)))
        let width = Int(Double(image.width) * scale), height = Int(Double(image.height) * scale)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let small = context.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: small).representation(using: .jpeg, properties: [.compressionFactor: 0.85])
    }
}

import AppKit
import ScreenCaptureKit
import Vision

/// The second way to find something: read the words in a picture of the window, with the
/// text recognition built into macOS. For apps that tell Accessibility nothing.
nonisolated enum ScreenText {
    static var isAllowed: Bool { CGPreflightScreenCaptureAccess() }

    static func askPermission() { CGRequestScreenCaptureAccess() }

    /// A picture of a part of the screen, in points with the origin at the top left.
    static func picture(of area: CGRect) async -> CGImage? {
        try? await SCScreenshotManager.captureImage(in: area)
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

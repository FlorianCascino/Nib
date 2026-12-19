import AppKit
import Foundation
import SwiftData
import Testing
@testable import Nib

@MainActor
@Suite struct ClipboardStoreTests {
    let store: ClipboardStore

    init() throws {
        let container = try Persistence.makeContainer(models: AppModel.models, inMemory: true)
        store = ClipboardStore(context: ModelContext(container))
    }

    func text(_ value: String) -> ClipSnapshot {
        ClipSnapshot(kind: .text, text: value)
    }

    @Test func dedupMovesExistingItemToTop() {
        let start = Date(timeIntervalSince1970: 1_000)
        store.add(text("A"), now: start)
        store.add(text("B"), now: start.addingTimeInterval(1))
        store.add(text("A"), now: start.addingTimeInterval(2))

        let items = store.allItems()
        #expect(items.map(\.text) == ["A", "B"])
    }

    @Test func richAndPlainWithSameTextAreOneItem() {
        store.add(text("Hello"))
        store.add(ClipSnapshot(kind: .richText, text: "Hello", rtfData: Data("{\\rtf1 Hello}".utf8)))
        let items = store.allItems()
        #expect(items.count == 1)
        #expect(items.first?.kind == .richText)
    }

    @Test func limitPrunesOldestUnpinned() {
        let start = Date(timeIntervalSince1970: 1_000)
        for index in 0..<5 {
            store.add(text("\(index)"), now: start.addingTimeInterval(Double(index)))
        }
        // Pin the oldest: it must survive.
        if let oldest = store.allItems().last { store.togglePin(oldest) }

        store.prune(limit: 2)

        let remaining = Set(store.allItems().compactMap(\.text))
        #expect(remaining == ["0", "3", "4"])
    }

    @Test func clearKeepsPinned() {
        store.add(text("keep"))
        store.add(text("drop"))
        if let keep = store.allItems().first(where: { $0.text == "keep" }) { store.togglePin(keep) }
        store.clear()
        #expect(store.allItems().compactMap(\.text) == ["keep"])
    }
}

@MainActor
@Suite struct PasteboardReaderTests {
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("nib-tests-\(UUID().uuidString)"))

    @Test func concealedTypeIsSkipped() {
        let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
        pasteboard.declareTypes([.string, concealed], owner: nil)
        pasteboard.setString("hunter2", forType: .string)
        pasteboard.setData(Data(), forType: concealed)

        #expect(PasteboardReader().read(pasteboard, sourceBundleID: nil) == nil)
        pasteboard.releaseGlobally()
    }

    @Test func transientTypeIsSkipped() {
        let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
        pasteboard.declareTypes([.string, transient], owner: nil)
        pasteboard.setString("temp", forType: .string)
        pasteboard.setData(Data(), forType: transient)

        #expect(PasteboardReader().read(pasteboard, sourceBundleID: nil) == nil)
        pasteboard.releaseGlobally()
    }

    @Test func plainTextIsRead() {
        pasteboard.clearContents()
        pasteboard.setString("hello", forType: .string)
        let snapshot = PasteboardReader().read(pasteboard, sourceBundleID: "com.apple.TextEdit")
        #expect(snapshot?.kind == .text)
        #expect(snapshot?.text == "hello")
        #expect(snapshot?.sourceBundleID == "com.apple.TextEdit")
        pasteboard.releaseGlobally()
    }

    @Test func textTypeCanBeTurnedOff() {
        pasteboard.clearContents()
        pasteboard.setString("hello", forType: .string)
        let reader = PasteboardReader(storeText: false, storeRichText: false)
        #expect(reader.read(pasteboard, sourceBundleID: nil) == nil)
        pasteboard.releaseGlobally()
    }
}

@Suite struct ImageProcessingTests {
    static func makePNG(width: Int, height: Int) -> Data? {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage().flatMap(ImageProcessing.pngData(from:))
    }

    @Test func imageOverCapIsDownscaled() throws {
        let big = try #require(Self.makePNG(width: 4000, height: 1000))
        let capped = try #require(ImageProcessing.cappedPNG(from: big))
        let size = try #require(ImageProcessing.pixelSize(of: capped))
        #expect(max(size.width, size.height) == CGFloat(ImageProcessing.maxPixelSize))
        #expect(size.width / size.height == 4)
    }

    @Test func smallImageKeepsItsSize() throws {
        let small = try #require(Self.makePNG(width: 300, height: 200))
        let capped = try #require(ImageProcessing.cappedPNG(from: small))
        #expect(ImageProcessing.pixelSize(of: capped) == CGSize(width: 300, height: 200))
    }
}

import AppKit
import ImageIO
import SwiftUI

/// One clipboard item: source app icon, title or thumbnail, age, optional ⌘N badge.
struct ClipRowView: View {
    let item: ClipItem
    var shortcutNumber: Int?
    var isSelected = false
    /// The notch panel's dense list: one 30 pt line with a hover highlight.
    var compact = false

    @State private var isHovered = false

    var body: some View {
        if compact { compactBody } else { fullBody }
    }

    private var compactBody: some View {
        HStack(spacing: 8) {
            sourceIcon.scaleEffect(0.9)
            if item.isPinned {
                Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(.orange)
                    .accessibilityLabel("Pinned")
            }
            if item.kind == .image, let thumbnail = Thumbnails.image(for: item) {
                Image(nsImage: thumbnail)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 80, maxHeight: 22, alignment: .leading)
                    .clipShape(RoundedRectangle(cornerRadius: 3))
            } else {
                Text(item.title.trimmingCharacters(in: .whitespacesAndNewlines))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.9))
            }
            Spacer(minLength: Spacing.s)
            Text(item.lastUsedAt, format: .relative(presentation: .numeric, unitsStyle: .narrow))
                .font(.system(size: 10))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.35))
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .frame(height: 30)
        .background(
            RoundedRectangle(cornerRadius: Radius.row, style: .continuous)
                .fill(Color.white.opacity(isHovered ? 0.08 : 0))
        )
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
    }

    private var fullBody: some View {
        HStack(spacing: Spacing.s) {
            sourceIcon
            content
            Spacer(minLength: Spacing.xs)
            VStack(alignment: .trailing, spacing: 2) {
                if let shortcutNumber {
                    ShortcutChip("⌘\(shortcutNumber)")
                }
                Text(item.lastUsedAt, format: .relative(presentation: .numeric, unitsStyle: .narrow))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, Spacing.s)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: Radius.row, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.22) : Color.clear)
        )
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var sourceIcon: some View {
        if let icon = AppIconCache.icon(for: item.sourceBundleID) {
            Image(nsImage: icon).resizable().frame(width: 18, height: 18)
        } else {
            Image(systemName: iconName).frame(width: 18, height: 18).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var content: some View {
        HStack(spacing: Spacing.xs) {
            if item.isPinned {
                Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.orange)
                    .accessibilityLabel("Pinned")
            }
            if item.kind == .image, let thumbnail = Thumbnails.image(for: item) {
                Image(nsImage: thumbnail)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 120, maxHeight: 44, alignment: .leading)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            } else {
                Text(item.title)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .font(.callout)
            }
        }
    }

    private var iconName: String {
        switch item.kind {
        case .text: "text.alignleft"
        case .richText: "textformat"
        case .image: "photo"
        case .files: "doc"
        }
    }

    private var accessibilityText: String {
        var parts = [item.kind == .image ? "Image" : item.title]
        if let app = AppIconCache.name(for: item.sourceBundleID) { parts.append("from \(app)") }
        if let shortcutNumber { parts.append("Command \(shortcutNumber)") }
        return parts.joined(separator: ", ")
    }
}

/// Small cached thumbnails for image clips.
enum Thumbnails {
    private static var cache: [UUID: NSImage] = [:]

    static func image(for item: ClipItem) -> NSImage? {
        if let cached = cache[item.id] { return cached }
        guard let data = item.imageData,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 240,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width / 2, height: cgImage.height / 2))
        if cache.count > 200 { cache.removeAll() }
        cache[item.id] = image
        return image
    }
}

/// A snippet row in the picker.
struct SnippetRowView: View {
    let snippet: SnippetEntry
    var shortcutNumber: Int?
    var isSelected = false

    var body: some View {
        HStack(spacing: Spacing.s) {
            Image(systemName: "text.quote").frame(width: 18, height: 18).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(snippet.title.isEmpty ? snippet.text : snippet.title)
                    .lineLimit(1).font(.callout)
                Text(snippet.folderTitle).font(.caption2).foregroundStyle(.tertiary)
            }
            Spacer(minLength: Spacing.xs)
            if let shortcutNumber { ShortcutChip("⌘\(shortcutNumber)") }
        }
        .padding(.horizontal, Spacing.s)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: Radius.row, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.22) : Color.clear)
        )
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Snippet \(snippet.title), \(snippet.folderTitle)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

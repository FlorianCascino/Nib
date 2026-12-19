import Foundation
import SwiftData

/// History operations on top of SwiftData.
@MainActor
final class ClipboardStore {
    let context: ModelContext

    init(context: ModelContext) {
        self.context = context
    }

    /// Adds a snapshot. If the same content is already stored, it moves to the top instead.
    @discardableResult
    func add(_ snapshot: ClipSnapshot, now: Date = .now) -> ClipItem {
        let hash = snapshot.contentHash
        if let existing = item(withHash: hash) {
            existing.lastUsedAt = now
            if let source = snapshot.sourceBundleID { existing.sourceBundleID = source }
            // Keep the richest version (e.g. rich text after plain).
            if snapshot.kind == .richText, existing.kind == .text {
                existing.kindRaw = ClipKind.richText.rawValue
                existing.rtfData = snapshot.rtfData
                existing.htmlData = snapshot.htmlData
            }
            save()
            return existing
        }
        let item = ClipItem(snapshot: snapshot, now: now)
        context.insert(item)
        save()
        return item
    }

    /// All items, most recently used first.
    func allItems() -> [ClipItem] {
        let descriptor = FetchDescriptor<ClipItem>(sortBy: [SortDescriptor(\.lastUsedAt, order: .reverse)])
        return (try? context.fetch(descriptor)) ?? []
    }

    func item(withHash hash: String) -> ClipItem? {
        var descriptor = FetchDescriptor<ClipItem>(predicate: #Predicate { $0.contentHash == hash })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    /// Keeps the `limit` most recent unpinned items. Pinned items never expire.
    func prune(limit: Int) {
        let descriptor = FetchDescriptor<ClipItem>(
            predicate: #Predicate { !$0.isPinned },
            sortBy: [SortDescriptor(\.lastUsedAt, order: .reverse)]
        )
        guard let unpinned = try? context.fetch(descriptor), unpinned.count > limit else { return }
        for item in unpinned.dropFirst(max(limit, 0)) {
            context.delete(item)
        }
        save()
    }

    func markUsed(_ item: ClipItem, now: Date = .now) {
        item.lastUsedAt = now
        save()
    }

    func togglePin(_ item: ClipItem) {
        item.isPinned.toggle()
        save()
    }

    func delete(_ item: ClipItem) {
        context.delete(item)
        save()
    }

    /// Removes all history; pinned items stay unless `includingPinned`.
    func clear(includingPinned: Bool = false) {
        for item in allItems() where includingPinned || !item.isPinned {
            context.delete(item)
        }
        save()
    }

    private func save() {
        try? context.save()
    }
}

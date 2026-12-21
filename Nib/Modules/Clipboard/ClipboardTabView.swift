import SwiftData
import SwiftUI

/// The Clipboard section in the notch panel.
struct ClipboardTabView: View {
    let module: ClipboardModule

    @Query(sort: \ClipItem.lastUsedAt, order: .reverse) private var items: [ClipItem]
    @State private var query = ""
    @State private var confirmClear = false
    @State private var copiedID: UUID?
    @State private var copiedTask: Task<Void, Never>?

    private var filtered: [ClipItem] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return items }
        return items
            .compactMap { item in FuzzyMatcher.score(trimmed, in: item.searchableText).map { (item, $0) } }
            .sorted { $0.1 > $1.1 }
            .map(\.0)
    }

    var body: some View {
        let list = filtered
        let pinned = list.filter(\.isPinned)
        let recent = list.filter { !$0.isPinned }

        VStack(spacing: Spacing.s) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.45))
                TextField("Search \(items.count) items", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                if !items.isEmpty {
                    Button("Clear") { confirmClear = true }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.5))
                        .help("Clear history (pinned items stay)")
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(Capsule().fill(Color.white.opacity(0.07)))
            .padding(.horizontal, Spacing.l)

            if list.isEmpty {
                EmptyState(title: items.isEmpty ? "Nothing copied yet" : "No matches",
                           systemImage: "doc.on.clipboard",
                           message: items.isEmpty ? "Copy something, or press ⌘⇧V anywhere." : nil)
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if !pinned.isEmpty {
                            header("Pinned")
                            ForEach(pinned) { row($0) }
                        }
                        if !recent.isEmpty {
                            if !pinned.isEmpty { header("Recent") }
                            ForEach(recent) { row($0) }
                        }
                    }
                    .padding(.horizontal, Spacing.m)
                    .padding(.bottom, Spacing.s)
                }
            }
        }
        .confirmationDialog("Clear clipboard history?", isPresented: $confirmClear) {
            Button("Clear History", role: .destructive) { module.store?.clear() }
        } message: {
            Text("Pinned items stay.")
        }
    }

    private func header(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, Spacing.s)
            .padding(.top, Spacing.xs)
            .accessibilityAddTraits(.isHeader)
    }

    private func row(_ item: ClipItem) -> some View {
        Button {
            copy(item)
        } label: {
            ClipRowView(item: item, compact: true)
                .overlay(alignment: .trailing) {
                    if copiedID == item.id {
                        Label("Copied", systemImage: "checkmark")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .frame(height: 20)
                            .background(Capsule().fill(NibColor.lilacShade))
                            .padding(.trailing, Spacing.s)
                            .transition(.opacity)
                    }
                }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Copy") { copy(item) }
            Button("Copy as Plain Text") { copy(item, plainText: true) }
            Divider()
            Button("Paste") { paste(item, plainText: false) }
            Button("Paste as Plain Text") { paste(item, plainText: true) }
            Divider()
            Button(item.isPinned ? "Unpin" : "Pin") { module.store?.togglePin(item) }
            Button("Delete", role: .destructive) { module.store?.delete(item) }
        }
        .accessibilityHint("Copies it to the clipboard")
    }

    private func copy(_ item: ClipItem, plainText: Bool = false) {
        module.copy(item, plainText: plainText || module.settings.pastePlainByDefault)
        withAnimation(.easeOut(duration: 0.15)) { copiedID = item.id }
        copiedTask?.cancel()
        copiedTask = Task {
            try? await Task.sleep(for: .seconds(1.4))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.3)) { copiedID = nil }
        }
    }

    private func paste(_ item: ClipItem, plainText: Bool) {
        // Close the notch panel so the previous app gets focus back.
        NotificationCenter.default.post(name: .nibClosePanel, object: nil)
        module.paste(item, plainText: plainText)
    }
}

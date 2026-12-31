import SwiftUI

struct ClipboardPickerView: View {
    @Bindable var model: PickerViewModel
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            searchField
            Divider().opacity(0.5)
            if model.entries.isEmpty {
                EmptyState(title: model.query.isEmpty ? "Nothing here yet" : "No matches",
                           systemImage: model.query.isEmpty ? "doc.on.clipboard" : "magnifyingglass",
                           message: model.query.isEmpty ? "Copy something and it shows up here." : nil)
                    .frame(maxHeight: .infinity)
            } else {
                list
            }
            Divider().opacity(0.5)
            footer
        }
        .frame(width: ClipboardPickerController.size.width, height: ClipboardPickerController.size.height)
        .clipShape(shape)
        .nibGlass(in: shape)
        .overlay { shape.strokeBorder(Color.primary.opacity(0.12), lineWidth: 1).allowsHitTesting(false) }
        .background { shadow }
        .padding(ClipboardPickerController.margin)
        .onAppear { searchFocused = true }
        .onChange(of: model.presentationCount) { searchFocused = true }
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 16, style: .continuous) }

    /// Only around the picker: under the glass it would make it grey.
    private var shadow: some View {
        shape.fill(.black)
            .shadow(color: .black.opacity(0.3), radius: 10, y: 4)
            .mask {
                Rectangle().padding(-ClipboardPickerController.margin)
                    .overlay { shape.blendMode(.destinationOut) }
                    .compositingGroup()
            }
            .allowsHitTesting(false)
    }

    private var searchField: some View {
        HStack(spacing: Spacing.s) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(model.mode.placeholder, text: $model.query)
                .textFieldStyle(.plain)
                .font(.title3)
                .focused($searchFocused)
                .accessibilityLabel(model.mode.placeholder)
            Text(model.title).font(.caption).foregroundStyle(.secondary)
        }
        .padding(Spacing.m)
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if !model.historyEntries.isEmpty, !model.snippetEntries.isEmpty {
                        sectionHeader("History")
                    }
                    rows(model.historyEntries, offset: 0)
                    if !model.snippetEntries.isEmpty {
                        sectionHeader("Snippets")
                        rows(model.snippetEntries, offset: model.historyEntries.count)
                    }
                }
                .padding(Spacing.s)
            }
            .onChange(of: model.selection) { _, selection in
                if let id = model.entries[safe: selection]?.id {
                    proxy.scrollTo(id)
                }
            }
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, Spacing.s)
            .padding(.top, Spacing.xs)
            .accessibilityAddTraits(.isHeader)
    }

    private func rows(_ entries: [PickerEntry], offset: Int) -> some View {
        ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
            let position = offset + index
            let number = position < 9 ? position + 1 : nil
            Group {
                switch entry {
                case .clip(let item):
                    ClipRowView(item: item, shortcutNumber: number, isSelected: position == model.selection)
                case .snippet(let snippet):
                    SnippetRowView(snippet: snippet, shortcutNumber: number, isSelected: position == model.selection)
                }
            }
            .id(entry.id)
            .onTapGesture { model.paste(at: position, plainText: false) }
            .onHover { inside in if inside { model.selection = position } }
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            hint("↩", "Paste")
            hint("⌥↩", "Plain")
            hint("⌘P", "Pin")
            hint("⌘⌫", "Delete")
            Spacer(minLength: 0)
            hint("esc", "Close")
        }
        .padding(.horizontal, Spacing.m)
        .padding(.vertical, Spacing.s)
    }

    private func hint(_ keys: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            ShortcutChip(keys)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        // One line each, never "Plai-n".
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

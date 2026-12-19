import SwiftUI

/// A glass segmented control: one capsule per item, the selected one tinted.
struct GlassTabBar<ID: Hashable>: View {
    struct Item: Identifiable {
        let id: ID
        let title: String
        let systemImage: String
    }

    let items: [Item]
    @Binding var selection: ID
    var showsTitles = true

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        GlassEffectContainer(spacing: Spacing.xs) {
            HStack(spacing: Spacing.xs) {
                ForEach(items) { item in
                    tab(item)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tabs")
    }

    private func tab(_ item: Item) -> some View {
        let isSelected = item.id == selection
        return Button {
            selection = item.id
        } label: {
            Group {
                if showsTitles {
                    Label(item.title, systemImage: item.systemImage)
                        .labelStyle(.titleAndIcon)
                } else {
                    Image(systemName: item.systemImage)
                }
            }
            .font(.callout.weight(isSelected ? .semibold : .regular))
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .padding(.horizontal, Spacing.s)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .foregroundStyle(isSelected ? Color.primary : Color.secondary)
        .nibGlass(in: Capsule(), tint: isSelected ? Color.accentColor.opacity(0.35) : nil, interactive: true)
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }
}

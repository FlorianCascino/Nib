import SwiftUI

// One layout for every section in the panel, so buttons are always in the same place:
//
//   ┌──────────────────────────────────────────────────────────────┐
//   │ ● what's going on (or search / page tabs)   [other] [Primary]│  ← SectionTopBar
//   │ a note or error, when there is one                           │  ← SectionNote
//   │                                                              │
//   │ the section's own content                                    │
//   └──────────────────────────────────────────────────────────────┘
//
// - Left of the top bar: the state, in a dot and a few words (or the search field, or
//   page tabs, when the section is about finding something).
// - Right of the top bar: the actions. Icon tools first, then buttons that open
//   something (a companion app, its settings), and the main action last, in lilac.
// - No buttons along the bottom edge.

/// The bar at the top of a section.
struct SectionTopBar<Leading: View, Actions: View>: View {
    let leading: Leading
    let actions: Actions

    init(@ViewBuilder leading: () -> Leading, @ViewBuilder actions: () -> Actions) {
        self.leading = leading()
        self.actions = actions()
    }

    var body: some View {
        HStack(spacing: Spacing.s) {
            leading
            Spacer(minLength: Spacing.s)
            HStack(spacing: 6) { actions }
                .fixedSize()
        }
        .frame(height: 28)
    }
}

extension SectionTopBar where Actions == EmptyView {
    init(@ViewBuilder leading: () -> Leading) {
        self.leading = leading()
        self.actions = EmptyView()
    }
}

/// The usual left side: a coloured dot and the state in a few words.
struct SectionState: View {
    let text: String
    var tone: StatusTone? = nil
    var detail: String? = nil

    var body: some View {
        HStack(spacing: Spacing.s) {
            Circle()
                .fill(tone?.color ?? Color.white.opacity(0.25))
                .frame(width: 7, height: 7)
            Text(text)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(1)
            if let detail {
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.45))
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A text button in the top bar. `prominent` is the section's main action.
struct SectionButton: View {
    let title: String
    var systemImage: String? = nil
    var prominent = false
    var destructive = false
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let systemImage {
                    Image(systemName: systemImage).font(.system(size: 10, weight: .semibold))
                }
                Text(title).font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(Capsule().fill(prominent ? NibColor.lilacShade : Color.white.opacity(0.08)))
            .contentShape(Capsule())
            .opacity(isEnabled ? 1 : 0.45)
        }
        .buttonStyle(.plain)
    }

    private var foreground: Color {
        if destructive { return Color(red: 1, green: 0.45, blue: 0.42) }
        return prominent ? .white : .white.opacity(0.85)
    }
}

/// An icon-only tool in the top bar.
struct SectionIconButton: View {
    let systemImage: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.65))
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.white.opacity(0.06)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}

/// The two things you can do with a notification, shown while the pointer is on it.
/// The same in the Alerts section and in the line under the notch.
struct NoticeButtons: View {
    let origin: NoticeOrigin?
    let open: () -> Void
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            if let origin {
                pill("Open \(origin.name)", action: open)
            }
            pill("Remove", action: remove)
        }
        .fixedSize()
    }

    private func pill(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(1)
                .padding(.horizontal, 9)
                .frame(height: 22)
                .background(Capsule().fill(Color.white.opacity(0.14)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// One line under the top bar: an error (orange) or a hint.
struct SectionNote: View {
    let text: String
    var isWarning = true

    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(isWarning ? Color.orange : Color.white.opacity(0.5))
            .lineLimit(2)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension View {
    /// Same margins in every section: 24 pt from the sides, close under the section bar.
    func sectionPadding() -> some View {
        padding(.horizontal, Spacing.l)
            .padding(.top, Spacing.xs)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

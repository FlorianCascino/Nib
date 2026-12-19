import SwiftUI

#if DEBUG
private struct DesignSystemGallery: View {
    @State private var tab = "clipboard"
    @State private var toasts = ToastCenter()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.m) {
                GlassTabBar(items: [
                    .init(id: "clipboard", title: "Clipboard", systemImage: "doc.on.clipboard"),
                    .init(id: "shortcuts", title: "Shortcuts", systemImage: "command"),
                    .init(id: "timer", title: "Focus", systemImage: "timer"),
                ], selection: $tab)

                GlassCard {
                    VStack(alignment: .leading, spacing: Spacing.s) {
                        Text("Glass card").font(.headline)
                        Text("Content sits on the glass. Don't nest glass inside.")
                            .foregroundStyle(.secondary)
                        HStack {
                            ShortcutChip("⌘⇧V")
                            ShortcutChip("⌃⌥L")
                            ShortcutChip("⌥↩")
                        }
                    }
                }

                HStack {
                    Button("Glass") {}.buttonStyle(.glass)
                    Button("Prominent") {}.buttonStyle(.glassProminent)
                    Button("Show toast") { toasts.show("Copied to clipboard", style: .success) }
                    Button("Error toast") { toasts.show("Accessibility permission missing", style: .error) }
                }

                ToastView(toast: Toast(message: "Something went right", style: .success))

                EmptyState(title: "No clips yet", systemImage: "doc.on.clipboard",
                           message: "Copy something and it shows up here.")
                    .frame(height: 180)
            }
            .padding(Spacing.m)
        }
        .frame(width: 360, height: 560)
        .toastOverlay(toasts)
        .nibAccent()
    }
}

#Preview("Light") {
    DesignSystemGallery().preferredColorScheme(.light)
}

#Preview("Dark") {
    DesignSystemGallery().preferredColorScheme(.dark)
}
#endif

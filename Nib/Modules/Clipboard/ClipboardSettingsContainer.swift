import SwiftUI

/// Settings → Clipboard, with a General and a Snippets tab.
struct ClipboardSettingsContainer: View {
    let module: ClipboardModule
    @State private var tab = Tab.general

    enum Tab: Hashable { case general, snippets }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Section", selection: $tab) {
                Text("General").tag(Tab.general)
                Text("Snippets").tag(Tab.snippets)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .padding(.top, Spacing.m)

            switch tab {
            case .general:
                ClipboardSettingsView(module: module, settings: module.settings)
            case .snippets:
                if let store = module.snippetStore {
                    SnippetEditorView(store: store)
                } else {
                    EmptyState(title: "Clipboard is off", systemImage: "doc.on.clipboard",
                               message: "Turn the Clipboard module on in General.")
                }
            }
        }
    }
}

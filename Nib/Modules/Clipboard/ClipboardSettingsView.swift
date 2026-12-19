import AppKit
import KeyboardShortcuts
import SwiftUI
import UniformTypeIdentifiers

struct ClipboardSettingsView: View {
    let module: ClipboardModule
    @Bindable var settings: ClipboardSettings
    @State private var confirmClear = false

    var body: some View {
        Form {
            Section("Shortcuts") {
                KeyboardShortcuts.Recorder("Clipboard and snippets:", name: .clipboardPicker)
                KeyboardShortcuts.Recorder("History only:", name: .clipboardHistory)
                KeyboardShortcuts.Recorder("Snippets only:", name: .snippetsPicker)
                KeyboardShortcuts.Recorder("Paste previous item:", name: .pastePreviousItem)
                KeyboardShortcuts.Recorder("Paste as plain text:", name: .pastePlainText)
            }

            Section("History") {
                Picker("Keep", selection: $settings.historyLimit) {
                    ForEach([50, 100, 200, 300, 500, 750, 1000], id: \.self) { value in
                        Text("\(value) items").tag(value)
                    }
                }
                .onChange(of: settings.historyLimit) { module.applyHistoryLimit() }
                Text("Pinned items never expire.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("Paste as plain text by default", isOn: $settings.pastePlainByDefault)
                Button("Clear History…", role: .destructive) { confirmClear = true }
            }

            Section("Store") {
                Toggle("Plain text", isOn: $settings.storeText)
                Toggle("Rich text (RTF, HTML)", isOn: $settings.storeRichText)
                Toggle("Images", isOn: $settings.storeImages)
                Toggle("Files", isOn: $settings.storeFiles)
            }

            Section {
                ForEach(settings.excludedBundleIDs, id: \.self) { bundleID in
                    HStack {
                        if let icon = AppIconCache.icon(for: bundleID) {
                            Image(nsImage: icon).resizable().frame(width: 18, height: 18)
                        }
                        Text(AppIconCache.name(for: bundleID) ?? bundleID)
                        Spacer()
                        Button {
                            settings.excludedBundleIDs.removeAll { $0 == bundleID }
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Remove \(AppIconCache.name(for: bundleID) ?? bundleID)")
                    }
                }
                Button("Add App…") { addExcludedApp() }
            } header: {
                Text("Never record copies from")
            } footer: {
                Text("Password managers that mark their copies as concealed are skipped automatically.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Clear clipboard history?", isPresented: $confirmClear) {
            Button("Clear History", role: .destructive) { module.store?.clear() }
        } message: {
            Text("Pinned items stay.")
        }
    }

    private func addExcludedApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        panel.prompt = "Exclude"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            if let bundleID = Bundle(url: url)?.bundleIdentifier, !settings.excludedBundleIDs.contains(bundleID) {
                settings.excludedBundleIDs.append(bundleID)
            }
        }
    }
}

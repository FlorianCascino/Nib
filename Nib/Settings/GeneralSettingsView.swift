import SwiftUI

struct GeneralSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var launchAtLogin = LaunchAtLogin()
    @AppStorage(NibColor.useSystemAccentKey) private var useSystemAccent = false

    var body: some View {
        Form {
            Section("Startup") {
                Toggle("Open Nib at login", isOn: Binding(
                    get: { launchAtLogin.isEnabled },
                    set: { launchAtLogin.set($0) }
                ))
                if launchAtLogin.needsApproval {
                    HStack {
                        Text("Approve Nib in Login Items to finish.").foregroundStyle(.orange)
                        Button("Open Login Items") { launchAtLogin.openLoginItemsSettings() }
                    }
                }
                if let error = launchAtLogin.lastError {
                    Text(error).font(.caption).foregroundStyle(.orange)
                }
            }

            Section("Modules") {
                ForEach(model.registry.modules, id: \.id) { module in
                    Toggle(isOn: Binding(
                        get: { model.registry.isEnabled(module.id) },
                        set: { model.registry.setEnabled($0, for: module.id) }
                    )) {
                        Label(module.title, systemImage: module.systemImage)
                        if module.worksInBackground { Text("Off only takes it out of the bar. Its shortcuts and history keep working.") }
                    }
                }
            }

            Section("Appearance") {
                Picker("Accent colour", selection: $useSystemAccent) {
                    Text("Nib lilac").tag(false)
                    Text("System accent").tag(true)
                }
                Toggle("Calm mode (no animation next to the notch)", isOn: Binding(
                    get: { model.mascot.calmMode },
                    set: { model.mascot.calmMode = $0 }
                ))
                Text("Nib also stops animating when Reduce Motion is on.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Permissions") {
                LabeledContent("Accessibility") {
                    if model.permissions.isAccessibilityTrusted {
                        Text("Granted").foregroundStyle(.secondary)
                    } else {
                        Button("Open System Settings") {
                            model.permissions.promptForAccessibility()
                            model.permissions.openAccessibilitySettings()
                        }
                    }
                }
                LabeledContent("Notifications") {
                    if model.permissions.notificationsAllowed {
                        Text("Allowed").foregroundStyle(.secondary)
                    } else {
                        Button("Allow") { Task { await model.permissions.requestNotifications() } }
                    }
                }
                Button("Show Welcome Guide…") { model.showOnboarding() }
            }

            Section {
                Button("Quit Nib", role: .destructive) { NSApp.terminate(nil) }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("General")
        .onAppear {
            model.permissions.refresh()
            launchAtLogin.refresh()
        }
    }
}

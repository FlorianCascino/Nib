import SwiftUI

enum SettingsPage: Hashable {
    case general
    case module(String)
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var selection: SettingsPage? = .general

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Label("General", systemImage: "gearshape").tag(SettingsPage.general)
                Section("Modules") {
                    ForEach(model.registry.enabledModules, id: \.id) { module in
                        Label(module.title, systemImage: module.systemImage)
                            .tag(SettingsPage.module(module.id))
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200)
        } detail: {
            detail
        }
        .frame(minWidth: 680, minHeight: 460)
    }

    @ViewBuilder
    private var detail: some View {
        switch selection {
        case .module(let id):
            if let module = model.registry.module(withID: id), model.registry.isEnabled(id) {
                module.settingsView
                    .navigationTitle(module.title)
            } else {
                GeneralSettingsView()
            }
        case .general, .none:
            GeneralSettingsView()
        }
    }
}

struct GeneralSettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            Section("Modules") {
                ForEach(model.registry.modules, id: \.id) { module in
                    Toggle(isOn: Binding(
                        get: { model.registry.isEnabled(module.id) },
                        set: { model.registry.setEnabled($0, for: module.id) }
                    )) {
                        Label(module.title, systemImage: module.systemImage)
                    }
                }
            }
            Section("Mascot") {
                Toggle("Calm mode (no animation in the menu bar)", isOn: Binding(
                    get: { model.mascot.calmMode },
                    set: { model.mascot.calmMode = $0 }
                ))
            }
            Section("Permissions") {
                LabeledContent("Accessibility") {
                    Text(model.permissions.isAccessibilityTrusted ? "Granted" : "Not granted")
                        .foregroundStyle(model.permissions.isAccessibilityTrusted ? Color.secondary : Color.orange)
                }
                Button("Show Welcome Guide…") { model.showOnboarding() }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("General")
        .onAppear { model.permissions.refresh() }
    }
}

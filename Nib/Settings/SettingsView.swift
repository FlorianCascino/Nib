import SwiftUI

enum SettingsPage: Hashable {
    case general
    case module(String)
    case about
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var selection: SettingsPage? = .general

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Label("General", systemImage: "gearshape").tag(SettingsPage.general)
                Section("Modules") {
                    ForEach(model.registry.modulesWithSettings, id: \.id) { module in
                        Label(module.title, systemImage: module.systemImage)
                            .tag(SettingsPage.module(module.id))
                    }
                }
                Label("About", systemImage: "info.circle").tag(SettingsPage.about)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200)
        } detail: {
            detail
        }
        .frame(minWidth: 760, minHeight: 520)
        .nibAccent()
    }

    @ViewBuilder
    private var detail: some View {
        switch selection {
        case .module(let id):
            if let module = model.registry.modulesWithSettings.first(where: { $0.id == id }) {
                module.settingsView
                    .navigationTitle(module.title)
            } else {
                GeneralSettingsView()
            }
        case .about:
            AboutView()
        case .general, .none:
            GeneralSettingsView()
        }
    }
}

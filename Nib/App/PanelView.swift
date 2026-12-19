import SwiftUI

struct PanelView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    @AppStorage("panel.selectedTab") private var selectedTab = ""

    var body: some View {
        let modules = model.registry.enabledModules
        VStack(spacing: 0) {
            header
            if modules.isEmpty {
                ContentUnavailableView("No modules enabled",
                                       systemImage: "square.dashed",
                                       description: Text("Turn modules on in Settings → General."))
            } else {
                Picker("Module", selection: $selectedTab) {
                    ForEach(modules, id: \.id) { module in
                        Label(module.title, systemImage: module.systemImage).tag(module.id)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal, 16)
                .padding(.bottom, 8)

                currentModule(in: modules)?.panelView
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: 360, height: 480)
    }

    private var header: some View {
        HStack {
            Image(systemName: "drop.fill")
            Text("Nib").font(.headline)
            Spacer()
            Button {
                NSApp.activate()
                openSettings()
            } label: {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.borderless)
            .help("Settings")
            .accessibilityLabel("Settings")
            Button {
                NSApp.terminate(nil)
            } label: {
                Image(systemName: "power")
            }
            .buttonStyle(.borderless)
            .keyboardShortcut("q")
            .help("Quit Nib")
            .accessibilityLabel("Quit Nib")
        }
        .padding(16)
    }

    private func currentModule(in modules: [any AssistantModule]) -> (any AssistantModule)? {
        modules.first { $0.id == selectedTab } ?? modules.first
    }
}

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
                GlassTabBar(
                    items: modules.map { .init(id: $0.id, title: $0.title, systemImage: $0.systemImage) },
                    selection: Binding(
                        get: { currentModule(in: modules)?.id ?? "" },
                        set: { selectedTab = $0 }
                    ),
                    showsTitles: modules.count <= 3
                )
                .padding(.horizontal, Spacing.m)
                .padding(.bottom, Spacing.s)

                currentModule(in: modules)?.panelView
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: 360, height: 480)
        .toastOverlay(model.toasts)
        .nibAccent()
    }

    private var header: some View {
        HStack {
            Image(systemName: "drop.fill")
            Text("Nib").font(.headline)
            Spacer()
            #if DEBUG
            Menu {
                Button("Test paste") { model.debugTestPaste() }
            } label: {
                Image(systemName: "ladybug")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Debug")
            #endif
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
        .padding(Spacing.m)
    }

    private func currentModule(in modules: [any AssistantModule]) -> (any AssistantModule)? {
        modules.first { $0.id == selectedTab } ?? modules.first
    }
}

import SwiftUI

struct PanelView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    @AppStorage("panel.selectedTab") private var selectedTab = ""

    var body: some View {
        let modules = model.registry.enabledModules
        VStack(spacing: 0) {
            header
            updateBanner
            if modules.isEmpty {
                ContentUnavailableView("No modules enabled",
                                       systemImage: "square.dashed",
                                       description: Text("Turn modules on in Settings → General."))
            } else {
                GlassTabBar(
                    items: modules.map { GlassTabBar<String>.Item(id: $0.id, title: $0.title, systemImage: $0.systemImage) },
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
            permissionFooter
        }
        .frame(width: 360, height: 480)
        .toastOverlay(model.toasts)
        .nibAccent()
        .onAppear {
            model.mascot.isPanelVisible = true
            model.permissions.refresh()
            model.updater.scan()
        }
        .onDisappear { model.mascot.isPanelVisible = false }
    }

    private var header: some View {
        HStack {
            MascotView(controller: model.mascot)
            Text("Nib").font(.headline)
            Spacer()
            #if DEBUG
            Menu {
                Button("Test paste") { model.debugTestPaste() }
                Divider()
                Button("Event: copied") { model.debugFire(.copied(sourceApp: nil)) }
                Button("Event: pasted") { model.debugFire(.pasted) }
                Button("Event: timer started") { model.debugFire(.timerStarted) }
                Button("Event: timer finished") { model.debugFire(.timerFinished(kind: .focus)) }
                Button("Event: break started") { model.debugFire(.breakStarted) }
                Button("Event: timer stopped") { model.debugFire(.timerStopped) }
                Button("Event: action failed") { model.debugFire(.actionFailed(reason: "Debug failure")) }
                Button("Event: user idle") { model.debugFire(.userIdle) }
                Button("Event: user active") { model.debugFire(.userActive) }
                Button("Event: pressure warning") { model.debugFire(.memoryPressureChanged(.warning)) }
                Button("Event: pressure normal") { model.debugFire(.memoryPressureChanged(.normal)) }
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

    /// Shown when a newer build sits in the Updates folder.
    @ViewBuilder
    private var updateBanner: some View {
        let updater = model.updater
        if let build = updater.available {
            HStack(spacing: Spacing.s) {
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(.tint)
                Text(updater.lastError ?? "Build \(build.number) is ready (you have \(updater.currentBuild)).")
                    .font(.caption)
                    .foregroundStyle(updater.lastError == nil ? Color.primary : Color.red)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button(updater.isInstalling ? "Installing…" : "Install build \(build.number)") {
                    updater.install()
                }
                .buttonStyle(.glassProminent)
                .controlSize(.small)
                .disabled(updater.isInstalling)
            }
            .padding(Spacing.s)
            .nibGlass(cornerRadius: Radius.row, tint: .accentColor.opacity(0.12))
            .padding(.horizontal, Spacing.s)
            .padding(.bottom, Spacing.s)
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder
    private var permissionFooter: some View {
        if !model.permissions.isAccessibilityTrusted {
            HStack(spacing: Spacing.s) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text("Accessibility is off: Nib can copy but not paste or run app shortcuts.")
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Fix") {
                    model.permissions.promptForAccessibility()
                    model.permissions.openAccessibilitySettings()
                }
                .buttonStyle(.glass)
                .controlSize(.small)
            }
            .padding(Spacing.s)
            .nibGlass(cornerRadius: Radius.row, tint: .orange.opacity(0.15))
            .padding(Spacing.s)
            .accessibilityElement(children: .combine)
        }
    }

    private func currentModule(in modules: [any AssistantModule]) -> (any AssistantModule)? {
        modules.first { $0.id == selectedTab } ?? modules.first
    }
}

import AppKit
import SwiftUI

/// The overview you get by clicking Nib: no section of its own, but every section, what
/// is on, and the things that belong to Nib himself (keep awake, settings, updates, quit).
struct NotchHomeView: View {
    let controller: NotchController

    private let columns = Array(repeating: GridItem(.flexible(), spacing: Spacing.s), count: 4)

    var body: some View {
        let model = controller.model
        let modules = model.registry.enabledModules
        VStack(alignment: .leading, spacing: Spacing.m) {
            LazyVGrid(columns: columns, spacing: Spacing.s) {
                ForEach(modules, id: \.id) { module in
                    let tone = module.notchStatus.map(\.tone).max()
                    Button {
                        controller.selectedSection = module.id
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Image(systemName: module.systemImage)
                                    .font(.system(size: 14, weight: .medium))
                                Spacer(minLength: 0)
                                if let tone {
                                    Circle().fill(tone.color).frame(width: 6, height: 6)
                                }
                            }
                            Text(module.title)
                                .font(.system(size: 12, weight: .medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: Radius.card).fill(Color.white.opacity(0.06)))
                        .contentShape(RoundedRectangle(cornerRadius: Radius.card))
                    }
                    .buttonStyle(.plain)
                    .help("Open \(module.title)")
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: Spacing.s) {
                if let awake = model.registry.module(withID: "keepAwake") as? KeepAwakeModule {
                    HomeAction(title: awake.isOn ? "Keeping awake" : "Keep awake",
                               systemImage: awake.isOn ? "cup.and.saucer.fill" : "cup.and.saucer",
                               tint: awake.isOn ? StatusTone.good.color : nil) {
                        awake.toggle()
                    }
                }
                HomeAction(title: "Settings", systemImage: "gearshape") {
                    controller.close()
                    model.openSettings()
                }
                HomeAction(title: "Check for update", systemImage: "arrow.down.circle") {
                    model.updater.scan()
                    if model.updater.available == nil {
                        model.toasts.show("Nib \(model.updater.currentLabel) is the newest in Updates.")
                    }
                }
                Spacer(minLength: 0)
                Text("Nib \(model.updater.currentLabel)")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.4))
                HomeAction(title: "Quit", systemImage: "power") {
                    NSApp.terminate(nil)
                }
            }
        }
        .padding(.horizontal, Spacing.l)
    }
}

private struct HomeAction: View {
    let title: String
    let systemImage: String
    var tint: Color? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(tint ?? Color.white.opacity(0.8))
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(Capsule().fill(Color.white.opacity(0.08)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

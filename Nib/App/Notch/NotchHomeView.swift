import AppKit
import SwiftUI

/// The overview you get by clicking Nib: no section of its own, but every section (also
/// the ones you left out of the section bar), what is on, and the things that belong to Nib himself (keep awake, settings, updates, quit).
struct NotchHomeView: View {
    let controller: NotchController

    private let columns = Array(repeating: GridItem(.flexible(), spacing: Spacing.s), count: 4)

    var body: some View {
        let model = controller.model
        let hidden = model.registry.hiddenModules
        VStack(alignment: .leading, spacing: Spacing.m) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: Spacing.s) {
                    LazyVGrid(columns: columns, spacing: Spacing.s) {
                        ForEach(model.registry.enabledModules, id: \.id) { module in
                            SectionTile(module: module) { controller.show(section: module.id) }
                        }
                    }
                    if !hidden.isEmpty {
                        Text("Not in the bar")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.45))
                            .padding(.top, Spacing.xs)
                        LazyVGrid(columns: columns, spacing: Spacing.s) {
                            ForEach(hidden, id: \.id) { module in
                                SectionTile(module: module, compact: true) { controller.show(section: module.id) }
                            }
                        }
                    }
                }
            }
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

/// One section in the overview. Sections that aren't in the bar get a smaller tile.
private struct SectionTile: View {
    let module: any AssistantModule
    var compact = false
    let action: () -> Void

    var body: some View {
        let layout = compact ? AnyLayout(HStackLayout(spacing: Spacing.s))
                             : AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
        Button(action: action) {
            layout {
                HStack {
                    Image(systemName: module.systemImage)
                        .font(.system(size: compact ? 12 : 14, weight: .medium))
                    if !compact {
                        Spacer(minLength: 0)
                        dot
                    }
                }
                Text(module.title)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                if compact {
                    Spacer(minLength: 0)
                    if module.isBusy { dot }
                }
            }
            .foregroundStyle(.white.opacity(compact ? 0.65 : 0.85))
            .padding(.horizontal, 10)
            .padding(.vertical, compact ? 8 : 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Radius.card).fill(Color.white.opacity(compact ? 0.04 : 0.06)))
            .contentShape(RoundedRectangle(cornerRadius: Radius.card))
        }
        .buttonStyle(.plain)
        .help("Open \(module.title)")
    }

    @ViewBuilder
    private var dot: some View {
        if let tone = module.notchStatus.map(\.tone).max() {
            Circle().fill(tone.color).frame(width: 6, height: 6)
        }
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

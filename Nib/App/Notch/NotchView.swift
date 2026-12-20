import SwiftUI

/// Everything Nib draws at the notch: the closed notch with the mascot and status dots,
/// the short message line, and the open panel.
struct NotchView: View {
    let controller: NotchController

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let size = controller.shapeSize
        let isOpen = controller.isExpanded
        let bottom: CGFloat = switch controller.phase {
        case .open: 26
        case .scene: 22
        case .peeking: 16
        case .closed: 9
        }
        ZStack(alignment: .top) {
            NotchShape(topRadius: isOpen ? 10 : 6, bottomRadius: bottom)
                .fill(Color.black)
                .frame(width: size.width, height: size.height)
                .shadow(color: .black.opacity(isOpen ? 0.45 : 0), radius: 18, y: 8)
                .overlay(alignment: .top) {
                    content
                        .frame(width: size.width, height: size.height, alignment: .top)
                        .clipShape(NotchShape(topRadius: isOpen ? 10 : 6, bottomRadius: bottom))
                }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.34, dampingFraction: 0.86),
                   value: controller.phase)
        .animation(.easeInOut(duration: 0.25), value: size)
        .environment(\.colorScheme, .dark)
        .nibAccent()
    }

    @ViewBuilder
    private var content: some View {
        switch controller.phase {
        case .closed:
            ClosedNotchContent(controller: controller)
                .transition(.opacity)
        case .peeking:
            VStack(spacing: 0) {
                ClosedNotchContent(controller: controller)
                if let peek = controller.peek {
                    PeekLine(peek: peek)
                }
            }
            .transition(.opacity)
        case .scene:
            SceneNotchContent(controller: controller)
                .transition(.opacity)
        case .open:
            OpenNotchContent(controller: controller)
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
        }
    }
}

// MARK: - Closed

/// Status dots on the right wing; on the left, the mascot peeks out from behind the notch
/// while something worth seeing happens (recording, a loaded model, something for you).
private struct ClosedNotchContent: View {
    let controller: NotchController

    var body: some View {
        let geometry = controller.geometry
        let statuses = controller.statuses
        let wing = max(0, (controller.closedWidth - geometry.notchSize.width) / 2)
        HStack(spacing: 0) {
            ZStack(alignment: .trailing) {
                if controller.showsMascotWhenClosed {
                    SpriteView(frame: closedFrame, pixelSize: 1, palette: .silhouette)
                        .padding(.trailing, 4)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                        .accessibilityLabel("Nib, \(controller.model.mascot.state.spokenDescription)")
                }
            }
            .frame(width: wing, height: geometry.notchSize.height, alignment: .trailing)
            .clipped()
            .animation(.spring(response: 0.45, dampingFraction: 0.8), value: controller.showsMascotWhenClosed)
            Color.clear.frame(width: geometry.notchSize.width)
            HStack(spacing: 5) {
                ForEach(statuses.prefix(4)) { status in
                    StatusMark(status: status)
                }
            }
            .frame(width: wing, height: geometry.notchSize.height)
        }
        .frame(height: geometry.notchSize.height)
    }

    /// Headphones while recording; otherwise the plain mascot.
    private var closedFrame: SpriteFrame {
        let frame = controller.model.mascot.notchFrame
        return controller.scene == .studio ? SceneArt.withHeadphones(frame) : frame
    }
}

// MARK: - Scene

/// Step one of opening: Nib in a little room doing what the Mac does, a line saying what
/// that is, and the section icons. Resting on an icon opens that section.
private struct SceneNotchContent: View {
    let controller: NotchController

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let scene = controller.scene
        let modules = controller.model.registry.enabledModules
        VStack(spacing: 6) {
            Color.clear.frame(height: controller.geometry.notchSize.height - 4)
            TimelineView(.periodic(from: .now, by: 0.4)) { context in
                let tick = reduceMotion ? 0 : Int(context.date.timeIntervalSinceReferenceDate / 0.4)
                SpriteView(frame: SceneArt.frame(scene, mascot: controller.model.mascot.frame, tick: tick),
                           pixelSize: NotchGeometry.scenePixel, palette: .nib)
            }
            .accessibilityElement()
            .accessibilityLabel(caption)
            Text(caption)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.6))
                .lineLimit(1)
            SectionBar(controller: controller, modules: modules, selected: nil, compact: true)
        }
        .frame(maxWidth: .infinity)
    }

    private var caption: String {
        if let main = controller.statuses.max(by: { ($0.activity?.rawValue ?? 0) < ($1.activity?.rawValue ?? 0) }) {
            return main.label
        }
        switch controller.model.mascot.state {
        case .sleep: return "Nib is asleep. Nothing running."
        default: return "All quiet. Rest on an icon to open it."
        }
    }
}

/// One status: a coloured dot, or short text such as the timer's mm:ss.
struct StatusMark: View {
    let status: NotchStatus
    var size: CGFloat = 7

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(MascotController.calmModeKey) private var calmMode = false
    @State private var breathe = false

    var body: some View {
        Group {
            if let text = status.text {
                Text(text)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(status.tone.color)
            } else {
                Circle()
                    .fill(status.tone.color)
                    .frame(width: size, height: size)
                    .shadow(color: status.tone.color.opacity(0.7), radius: breathe ? 3 : 1)
                    .opacity(breathe ? 0.55 : 1)
            }
        }
        .onAppear { updateBreathing() }
        .onChange(of: status.pulses) { updateBreathing() }
        .accessibilityElement()
        .accessibilityLabel(status.label)
        .help(status.label)
    }

    private func updateBreathing() {
        guard status.pulses, !reduceMotion, !calmMode else {
            breathe = false
            return
        }
        withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) {
            breathe = true
        }
    }
}

/// A message under the notch for a few seconds.
private struct PeekLine: View {
    let peek: NotchController.Peek

    var body: some View {
        HStack(spacing: Spacing.s) {
            Circle().fill(peek.tone.color).frame(width: 7, height: 7)
            Text(peek.title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
            if let detail = peek.detail {
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
        .lineLimit(1)
        .padding(.horizontal, Spacing.m)
        .frame(height: NotchGeometry.peekLineHeight)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Open

private struct OpenNotchContent: View {
    let controller: NotchController

    var body: some View {
        let model = controller.model
        let modules = model.registry.enabledModules
        let current = modules.first { $0.id == controller.selectedSection } ?? modules.first
        VStack(spacing: 0) {
            header(current: current)
            SectionBar(controller: controller, modules: modules, selected: current?.id)
                .padding(.top, Spacing.xs)
            statusRow
            banners
            Group {
                if let current {
                    current.panelView
                } else {
                    EmptyState(title: "No sections on",
                               systemImage: "square.dashed",
                               message: "Turn sections on in Settings → General.")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.top, Spacing.xs)
            .padding(.bottom, Spacing.s)
        }
        .toastOverlay(model.toasts)
    }

    /// The strip beside the notch: mascot and section name on the left, settings on the right.
    private func header(current: (any AssistantModule)?) -> some View {
        let geometry = controller.geometry
        let side = (geometry.openSize.width - geometry.notchSize.width) / 2
        return HStack(spacing: 0) {
            HStack(spacing: Spacing.s) {
                MascotView(controller: controller.model.mascot, pixelSize: 1.25)
                Text(current?.title ?? "Nib")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                Spacer(minLength: 0)
            }
            .padding(.leading, Spacing.l)
            .frame(width: side)
            Color.clear.frame(width: geometry.notchSize.width)
            HStack(spacing: Spacing.m) {
                Spacer(minLength: 0)
                if controller.model.registry.isEnabled("keepAwake"),
                   let awake = controller.model.registry.module(withID: "keepAwake") as? KeepAwakeModule {
                    Button {
                        awake.toggle()
                    } label: {
                        Image(systemName: awake.isOn ? "cup.and.saucer.fill" : "cup.and.saucer")
                            .foregroundStyle(awake.isOn ? StatusTone.good.color : Color.white.opacity(0.6))
                    }
                    .help(awake.isOn ? "Stop keeping the Mac awake" : "Keep the Mac awake")
                    .accessibilityLabel(awake.isOn ? "Stop keeping the Mac awake" : "Keep the Mac awake")
                }
                Button {
                    controller.close()
                    controller.model.openSettings()
                } label: {
                    Image(systemName: "gearshape")
                }
                .help("Settings")
                .accessibilityLabel("Settings")
                Button {
                    NSApp.terminate(nil)
                } label: {
                    Image(systemName: "power")
                }
                .help("Quit Nib")
                .accessibilityLabel("Quit Nib")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white.opacity(0.6))
            .padding(.trailing, Spacing.l)
            .frame(width: side)
        }
        .frame(height: max(geometry.notchSize.height, 28))
    }

    /// Everything that is on right now, in words. Click one to jump to its section.
    @ViewBuilder
    private var statusRow: some View {
        let statuses = controller.statuses
        if !statuses.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Spacing.s) {
                    ForEach(statuses) { status in
                        Button {
                            controller.selectedSection = status.moduleID
                        } label: {
                            HStack(spacing: 6) {
                                Circle().fill(status.tone.color).frame(width: 6, height: 6)
                                Text(status.label).lineLimit(1)
                            }
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.75))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Color.white.opacity(0.07)))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, Spacing.l)
            }
            .padding(.top, Spacing.s)
        }
    }

    @ViewBuilder
    private var banners: some View {
        let model = controller.model
        let updater = model.updater
        if let build = updater.available {
            HStack(spacing: Spacing.s) {
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(.tint)
                Text(updater.lastError ?? "Nib \(build.label) is ready (you have \(updater.currentLabel)).")
                    .font(.caption)
                    .foregroundStyle(updater.lastError == nil ? Color.white : Color.red)
                Spacer(minLength: 0)
                if updater.needsAppManagement {
                    Button("Allow…") { updater.openAppManagementSettings() }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                }
                Button(updater.isInstalling ? "Installing…" : "Install \(build.label)") {
                    updater.install()
                }
                .buttonStyle(.glassProminent)
                .controlSize(.small)
                .disabled(updater.isInstalling)
            }
            .padding(Spacing.s)
            .background(RoundedRectangle(cornerRadius: Radius.row).fill(Color.white.opacity(0.08)))
            .padding(.horizontal, Spacing.l)
            .padding(.top, Spacing.s)
            .accessibilityElement(children: .combine)
        }
        if !model.permissions.isAccessibilityTrusted {
            HStack(spacing: Spacing.s) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text("Accessibility is off: Nib can copy but not paste or run app shortcuts.")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.85))
                Spacer(minLength: 0)
                Button("Fix") {
                    model.permissions.promptForAccessibility()
                    model.permissions.openAccessibilitySettings()
                }
                .buttonStyle(.glass)
                .controlSize(.small)
            }
            .padding(Spacing.s)
            .background(RoundedRectangle(cornerRadius: Radius.row).fill(Color.orange.opacity(0.14)))
            .padding(.horizontal, Spacing.l)
            .padding(.top, Spacing.s)
            .accessibilityElement(children: .combine)
        }
    }
}

/// Section icons under the notch. Resting the pointer on one for a moment switches to it,
/// so you can glide from the notch straight to what you need; a click works too.
private struct SectionBar: View {
    let controller: NotchController
    let modules: [any AssistantModule]
    let selected: String?
    /// In the scene: icons only, and resting on one opens the full panel there.
    var compact = false

    @State private var hoverTask: Task<Void, Never>?
    @Namespace private var highlight

    var body: some View {
        HStack(spacing: 4) {
            ForEach(modules, id: \.id) { module in
                let isSelected = module.id == selected
                Button {
                    if compact { controller.open(section: module.id) } else { controller.selectedSection = module.id }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: module.systemImage)
                            .font(.system(size: 12, weight: .medium))
                        if isSelected, !compact {
                            Text(module.title).font(.system(size: 12, weight: .medium))
                        }
                    }
                    .foregroundStyle(isSelected ? Color.white : Color.white.opacity(0.5))
                    .padding(.horizontal, compact ? 8 : 10)
                    .frame(height: 26)
                    .background {
                        if isSelected {
                            Capsule().fill(Color.white.opacity(0.12))
                                .matchedGeometryEffect(id: "selection", in: highlight)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(module.title)
                .accessibilityLabel(module.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .onHover { hovering in
                    hoverTask?.cancel()
                    guard hovering, !isSelected else { return }
                    hoverTask = Task {
                        try? await Task.sleep(for: .milliseconds(compact ? 140 : 110))
                        guard !Task.isCancelled else { return }
                        if compact { controller.open(section: module.id) } else { controller.selectedSection = module.id }
                    }
                }
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: selected)
    }
}

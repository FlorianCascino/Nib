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
        .animation(reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.26, dampingFraction: 0.9),
                   value: size)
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
                    PeekLine(controller: controller, peek: peek)
                }
            }
            .transition(.opacity)
        case .scene:
            SceneNotchContent(controller: controller)
                .transition(.opacity)
        case .open:
            OpenNotchContent(controller: controller)
                .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.16).delay(0.04)),
                                        removal: .opacity.animation(.easeOut(duration: 0.08))))
        }
    }
}

// MARK: - Closed

/// Left wing: Nib peeks out from behind the notch with a small sign of what he's doing
/// (sound bars while recording, a pointer while Pilot works, a server with blinking lights while a model is loaded,
/// "!" when something needs you), in that status's colour. Right wing: the other dots,
/// tucked against the notch.
private struct ClosedNotchContent: View {
    let controller: NotchController

    var body: some View {
        let geometry = controller.geometry
        let wing = controller.closedWing
        HStack(spacing: 0) {
            ZStack(alignment: .trailing) {
                if let lead = controller.leadStatus {
                    HStack(spacing: 4) {
                        LeadGlyph(status: lead)
                        if !controller.isMascotAway { SpriteView(frame: closedFrame, pixelSize: 1, palette: .silhouette) }
                    }
                    .padding(.trailing, 6)
                    .fixedSize()
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Nib: \(lead.label)")
                }
            }
            .frame(width: wing, height: geometry.notchSize.height, alignment: .trailing)
            .clipped()
            .animation(.spring(response: 0.45, dampingFraction: 0.85), value: controller.leadStatus?.id)
            Color.clear.frame(width: geometry.notchSize.width)
            HStack(spacing: 5) {
                ForEach(controller.closedStatuses.prefix(4)) { status in
                    StatusMark(status: status)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .padding(.leading, 7)
            .frame(width: wing, height: geometry.notchSize.height, alignment: .leading)
            .animation(.easeOut(duration: 0.2), value: controller.closedStatuses.map(\.id))
        }
        .frame(height: geometry.notchSize.height)
    }

    /// Headphones while recording; otherwise the plain mascot.
    private var closedFrame: SpriteFrame {
        let frame = controller.model.mascot.notchFrame
        return controller.leadStatus?.activity == .recording ? SceneArt.withHeadphones(frame) : frame
    }
}

/// The small sign beside Nib: says in shape and colour what the dot means. Calm: it moves
/// twice a second at most, and holds still in calm mode or with Reduce Motion.
private struct LeadGlyph: View {
    let status: NotchStatus

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(MascotController.calmModeKey) private var calmMode = false

    var body: some View {
        let still = reduceMotion || calmMode
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let tick = still ? 0 : Int(context.date.timeIntervalSinceReferenceDate / 0.5)
            glyph(tick: tick)
        }
        .frame(width: 11, height: 14)
        .foregroundStyle(status.tone.color)
        .shadow(color: status.tone.color.opacity(0.55), radius: 2)
    }

    @ViewBuilder
    private func glyph(tick: Int) -> some View {
        switch status.activity {
        case .recording?:
            let heights: [[CGFloat]] = [[5, 10, 7], [9, 6, 11], [6, 11, 8], [10, 7, 5]]
            let row = heights[tick % heights.count]
            HStack(spacing: 1.5) {
                ForEach(0..<3, id: \.self) { index in
                    Capsule().frame(width: 2.5, height: row[index])
                }
            }
            .animation(.easeInOut(duration: 0.45), value: tick)
        case .piloting?:
            // A pointer with a spark: Nib is at the wheel. Nothing like Murmur's bars.
            Image(systemName: tick % 2 == 0 ? "cursorarrow.rays" : "cursorarrow")
                .font(.system(size: 11, weight: .semibold))
                .contentTransition(.identity)
        case .serving?:
            VStack(spacing: 1.5) {
                ForEach(0..<3, id: \.self) { index in
                    HStack(spacing: 1.5) {
                        RoundedRectangle(cornerRadius: 0.75).frame(width: 6, height: 2.5).opacity(0.5)
                        Circle().frame(width: 2.5, height: 2.5)
                            .opacity((tick + index) % 3 == 0 ? 1 : 0.3)
                    }
                }
            }
            .animation(.easeInOut(duration: 0.3), value: tick)
        default:
            Text("!")
                .font(.system(size: 12, weight: .heavy, design: .rounded))
                .opacity(tick % 4 == 0 ? 0.6 : 1)
                .animation(.easeInOut(duration: 0.4), value: tick)
        }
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
            Button {
                controller.open(section: NotchController.homeSection)
            } label: {
                TimelineView(.periodic(from: .now, by: 0.4)) { context in
                    let tick = reduceMotion ? 0 : Int(context.date.timeIntervalSinceReferenceDate / 0.4)
                    SpriteView(frame: SceneArt.frame(scene, mascot: controller.model.mascot.frame, tick: tick),
                               pixelSize: NotchGeometry.scenePixel, palette: .nib)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open the Nib overview")
            .accessibilityLabel(caption)
            .accessibilityHint("Opens the Nib overview")
            legend
            SectionBar(controller: controller, modules: modules, selected: nil, compact: true)
        }
        .frame(maxWidth: .infinity)
    }

    /// What each dot beside the notch means, in the same colours: the key to the wings.
    @ViewBuilder
    private var legend: some View {
        let statuses = controller.statuses
        if statuses.isEmpty {
            Text(caption)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.6))
                .lineLimit(1)
        } else {
            HStack(spacing: Spacing.m) {
                ForEach(statuses.prefix(3)) { status in
                    HStack(spacing: 5) {
                        Circle().fill(status.tone.color).frame(width: 6, height: 6)
                        Text(status.label).lineLimit(1)
                    }
                }
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.white.opacity(0.7))
            .padding(.horizontal, Spacing.m)
        }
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
    let controller: NotchController
    let peek: NotchController.Peek

    var body: some View {
        HStack(spacing: Spacing.s) {
            Circle().fill(peek.tone.color).frame(width: 7, height: 7)
            Text(peek.title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
            if controller.isPeekHovered {
                Spacer(minLength: 0)
                NoticeButtons(origin: peek.notice?.origin,
                              open: { controller.openPeek() },
                              remove: { controller.removePeek() })
            } else if let detail = peek.detail {
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
        .lineLimit(1)
        // While you talk, the newest words stay in view.
        .truncationMode(peek.isPilot ? .head : .tail)
        .padding(.horizontal, Spacing.m)
        .frame(height: NotchGeometry.peekLineHeight)
        .accessibilityElement(children: controller.isPeekHovered ? .contain : .combine)
    }
}

// MARK: - Open

private struct OpenNotchContent: View {
    let controller: NotchController

    var body: some View {
        let model = controller.model
        let modules = model.registry.enabledModules
        let isHome = controller.selectedSection == NotchController.homeSection
        let current = isHome ? nil : (selectedModule ?? modules.first)
        VStack(spacing: 0) {
            header(current: current)
            SectionBar(controller: controller, modules: modules, selected: current?.id)
                .padding(.top, Spacing.xs)
            statusRow(current: current)
            banners
            Group {
                if isHome {
                    NotchHomeView(controller: controller)
                } else if let current {
                    current.panelView
                } else {
                    EmptyState(title: "No sections on",
                               systemImage: "square.dashed",
                               message: "Turn sections on in Settings → General.")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.top, Spacing.s)
            .padding(.bottom, Spacing.m)
        }
        .toastOverlay(model.toasts)
    }

    /// The chosen section, also when it's a hidden one opened from the overview.
    private var selectedModule: (any AssistantModule)? {
        let registry = controller.model.registry
        guard registry.isUsable(controller.selectedSection) else { return nil }
        return registry.module(withID: controller.selectedSection)
    }

    /// The strip beside the notch: mascot and section name on the left, settings on the right.
    private func header(current: (any AssistantModule)?) -> some View {
        let geometry = controller.geometry
        let side = (geometry.openSize.width - geometry.notchSize.width) / 2
        return HStack(spacing: 0) {
            HStack(spacing: Spacing.s) {
                Button {
                    controller.returnToScene()
                } label: {
                    HStack(spacing: Spacing.s) {
                        MascotView(controller: controller.model.mascot, pixelSize: 1.25)
                        Text(current?.title ?? "Nib")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.9))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Back to Nib")
                .accessibilityLabel("Back to Nib")
                Spacer(minLength: 0)
            }
            .padding(.leading, Spacing.l)
            .frame(width: side)
            Color.clear.frame(width: geometry.notchSize.width)
            HStack(spacing: Spacing.m) {
                Spacer(minLength: 0)
                // Always here, also when the Awake section is hidden: it's the quickest way in.
                if let awake = controller.model.registry.module(withID: "keepAwake") as? KeepAwakeModule {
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
    private func statusRow(current: (any AssistantModule)?) -> some View {
        let statuses = NotchController.shown(controller.statuses, above: current)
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
                        try? await Task.sleep(for: .milliseconds(90))
                        guard !Task.isCancelled else { return }
                        if compact { controller.open(section: module.id) } else { controller.selectedSection = module.id }
                    }
                }
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: selected)
    }
}

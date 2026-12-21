import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Panel tab

/// Shows the shortcuts that work in the app you were just using.
struct AppShortcutsTabView: View {
    let module: AppShortcutsModule
    @Environment(AppModel.self) private var model

    var body: some View {
        let app = model.frontmost.lastExternalApp
        let bindings = module.store.activeBindings(forBundleID: app?.bundleIdentifier)
            .filter { KeyboardShortcuts.getShortcut(for: $0.shortcutName) != nil }

        VStack(alignment: .leading, spacing: Spacing.s) {
            SectionTopBar {
                HStack(spacing: Spacing.s) {
                    if let icon = AppIconCache.icon(for: app?.bundleIdentifier) {
                        Image(nsImage: icon).resizable().frame(width: 18, height: 18)
                    }
                    Text(app?.localizedName ?? "No app")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                }
            } actions: {
                SectionButton(title: "Edit shortcuts") { model.openSettings() }
            }
            .padding(.horizontal, Spacing.l)
            .padding(.top, Spacing.xs)

            if bindings.isEmpty {
                EmptyState(title: "No shortcuts here",
                           systemImage: "command",
                           message: "Add shortcuts for \(app?.localizedName ?? "this app") in Settings → App Shortcuts.")
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(bindings) { binding in
                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(binding.title).font(.callout)
                                    Text(binding.action.summary).font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                                }
                                Spacer()
                                if let chip = ShortcutChip(name: binding.shortcutName) { chip }
                            }
                            .padding(.horizontal, Spacing.s)
                            .padding(.vertical, 6)
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .padding(.horizontal, Spacing.s)
                }
            }
        }
    }
}

// MARK: - Settings

struct AppShortcutsSettingsView: View {
    let module: AppShortcutsModule
    @State private var selectedProfileID: AppProfile.ID?

    private var store: ProfileStore { module.store }

    var body: some View {
        // A plain HStack: HSplitView inside the settings split view grew past the window
        // whenever a long line (bundle id, hint text) asked for more width.
        HStack(spacing: 0) {
            profileList.frame(width: 200)
            Divider()
            Group {
                if let id = selectedProfileID, let profile = store.profile(withID: id) {
                    ProfileEditor(module: module, profile: profile)
                } else {
                    EmptyState(title: "Pick an app", systemImage: "command",
                               message: "Shortcuts only work while their app is in front.")
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            if selectedProfileID == nil { selectedProfileID = store.profiles.first?.id }
        }
    }

    private var profileList: some View {
        VStack(spacing: 0) {
            List(selection: $selectedProfileID) {
                ForEach(store.profiles) { profile in
                    HStack {
                        if let icon = AppIconCache.icon(for: profile.bundleID) {
                            Image(nsImage: icon).resizable().frame(width: 18, height: 18)
                        } else {
                            Image(systemName: "app").frame(width: 18, height: 18)
                        }
                        Text(profile.name)
                        Spacer()
                        if !profile.isEnabled {
                            Text("Off").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .tag(profile.id)
                }
            }
            if let error = store.loadError {
                Text(error).font(.caption).foregroundStyle(.orange).padding(4)
            }
            HStack(spacing: 0) {
                Button { addApp() } label: { Image(systemName: "plus").frame(width: 24, height: 20) }
                    .accessibilityLabel("Add app")
                Button {
                    if let id = selectedProfileID {
                        store.removeProfile(id)
                        selectedProfileID = store.profiles.first?.id
                    }
                } label: { Image(systemName: "minus").frame(width: 24, height: 20) }
                    .disabled(selectedProfileID == nil)
                    .accessibilityLabel("Remove app")
                Spacer()
            }
            .buttonStyle(.borderless)
            .padding(4)
        }
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Add"
        guard panel.runModal() == .OK, let url = panel.url,
              let bundleID = Bundle(url: url)?.bundleIdentifier else { return }
        let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        selectedProfileID = store.addProfile(bundleID: bundleID, name: name).id
    }
}

private struct ProfileEditor: View {
    let module: AppShortcutsModule
    let profile: AppProfile
    @State private var editing: ShortcutBinding?

    private var store: ProfileStore { module.store }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(profile.name).font(.title3.weight(.semibold)).lineLimit(1)
                Text(profile.bundleID).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: Spacing.s)
                Toggle("Enabled", isOn: Binding(
                    get: { profile.isEnabled },
                    set: { value in
                        var copy = profile
                        copy.isEnabled = value
                        store.update(copy)
                    }
                ))
                .toggleStyle(.switch)
            }
            .padding(Spacing.m)

            List {
                ForEach(profile.bindings) { binding in
                    BindingRow(binding: binding,
                               onToggle: { setEnabled(binding, $0) },
                               onEdit: { editing = binding },
                               onDelete: { delete(binding) })
                }
                .onMove { source, destination in
                    var copy = profile
                    copy.bindings.move(fromOffsets: source, toOffset: destination)
                    store.update(copy)
                }
            }

            HStack {
                Button("Add Shortcut") {
                    let binding = ShortcutBinding(title: "New shortcut", action: .menuPath(path: []))
                    var copy = profile
                    copy.bindings.append(binding)
                    store.update(copy)
                    editing = binding
                }
                Text("Turn a shortcut on, then click its recorder and press the keys.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(Spacing.m)
        }
        .sheet(item: $editing) { binding in
            BindingEditorSheet(module: module, profile: profile, binding: binding) { updated in
                var copy = profile
                if let index = copy.bindings.firstIndex(where: { $0.id == updated.id }) {
                    copy.bindings[index] = updated
                    store.update(copy)
                }
            }
        }
    }

    private func setEnabled(_ binding: ShortcutBinding, _ enabled: Bool) {
        var copy = profile
        guard let index = copy.bindings.firstIndex(where: { $0.id == binding.id }) else { return }
        copy.bindings[index].isEnabled = enabled
        store.update(copy)
    }

    private func delete(_ binding: ShortcutBinding) {
        var copy = profile
        copy.bindings.removeAll { $0.id == binding.id }
        KeyboardShortcuts.reset(binding.shortcutName)
        store.update(copy)
    }
}

private struct BindingRow: View {
    let binding: ShortcutBinding
    let onToggle: (Bool) -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: Spacing.s) {
            Toggle("", isOn: Binding(get: { binding.isEnabled }, set: onToggle))
                .labelsHidden()
                .accessibilityLabel("Enable \(binding.title)")
            VStack(alignment: .leading, spacing: 1) {
                Text(binding.title).lineLimit(1)
                Text("\(binding.action.kind.title): \(binding.action.summary)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .layoutPriority(-1)
            Spacer(minLength: Spacing.xs)
            KeyboardShortcuts.Recorder(for: binding.shortcutName)
                .fixedSize()
                .disabled(!binding.isEnabled)
            Button("Edit…", action: onEdit)
            Button(role: .destructive, action: onDelete) {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Delete \(binding.title)")
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Binding editor

private struct BindingEditorSheet: View {
    let module: AppShortcutsModule
    let profile: AppProfile
    @State var binding: ShortcutBinding
    let onSave: (ShortcutBinding) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var showMenuPicker = false

    init(module: AppShortcutsModule, profile: AppProfile, binding: ShortcutBinding,
         onSave: @escaping (ShortcutBinding) -> Void) {
        self.module = module
        self.profile = profile
        self._binding = State(initialValue: binding)
        self.onSave = onSave
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text("Shortcut for \(profile.name)").font(.headline)
            Form {
                TextField("Name", text: $binding.title)
                Picker("Action", selection: Binding(
                    get: { binding.action.kind },
                    set: { kind in if kind != binding.action.kind { binding.action = .empty(kind) } }
                )) {
                    ForEach(ShortcutAction.Kind.allCases) { Text($0.title).tag($0) }
                }
                detail
            }
            .formStyle(.grouped)

            HStack {
                Button("Try in \(profile.name)") { module.test(binding.action, bundleID: profile.bundleID) }
                    .help("Runs the action now in \(profile.name) (it must be running)")
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    onSave(binding)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.glassProminent)
            }
        }
        .padding(Spacing.l)
        .frame(width: 520, height: 440)
        .sheet(isPresented: $showMenuPicker) {
            MenuPickerSheet(bundleID: profile.bundleID, appName: profile.name) { path in
                binding.action = .menuPath(path: path)
                if binding.title == "New shortcut", let last = path.last { binding.title = last }
            }
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch binding.action {
        case .menuPath(let path):
            TextField("Menu path", text: Binding(
                get: { path.joined(separator: " › ") },
                set: { text in
                    binding.action = .menuPath(path: text
                        .components(separatedBy: "›")
                        .map { $0.trimmingCharacters(in: .whitespaces) }
                        .filter { !$0.isEmpty })
                }
            ), prompt: Text("Arrange › Align › Align Left"))
            Button("Pick from Menu…") { showMenuPicker = true }
            Text("Titles must match the app's menu in its current language.")
                .font(.caption).foregroundStyle(.secondary)
        case .keys(let strokes):
            KeyStrokeRecorder(strokes: Binding(
                get: { strokes },
                set: { binding.action = .keys(strokes: $0) }
            ))
        case .pasteText(let text):
            TextEditor(text: Binding(
                get: { text },
                set: { binding.action = .pasteText(text: $0) }
            ))
            .font(.body.monospaced())
            .frame(minHeight: 120)
        }
    }
}

/// Records a sequence of key presses (each press is appended).
private struct KeyStrokeRecorder: View {
    @Binding var strokes: [KeyStroke]
    @State private var isRecording = false
    @State private var monitor: Any?

    var body: some View {
        LabeledContent("Keys") {
            HStack {
                Text(strokes.isEmpty ? "None" : strokes.map(\.displayString).joined(separator: "  "))
                    .font(NibFont.shortcut)
                    .foregroundStyle(isRecording ? Color.accentColor : Color.primary)
                Spacer()
                Button(isRecording ? "Stop" : "Record") { isRecording ? stop() : start() }
                Button("Clear") { strokes = [] }.disabled(strokes.isEmpty)
            }
        }
        .onDisappear { stop() }
        .accessibilityHint("Press Record, then type the keys to send")
    }

    private func start() {
        isRecording = true
        // Don't let Nib's own global shortcuts fire while recording.
        KeyboardShortcuts.isEnabled = false
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53, event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty {
                stop()
                return nil
            }
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            strokes.append(KeyStroke(keyCode: event.keyCode, modifiers: mods.rawValue))
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if isRecording { KeyboardShortcuts.isEnabled = true }
        isRecording = false
    }
}

/// Lists the target app's menu items (read via Accessibility) to pick from.
private struct MenuPickerSheet: View {
    let bundleID: String
    let appName: String
    let onPick: ([String]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var paths: [[String]] = []
    @State private var query = ""
    @State private var loaded = false
    @State private var problem: String?

    private var filtered: [[String]] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return paths }
        return paths.filter { FuzzyMatcher.score(trimmed, in: $0.joined(separator: " ")) != nil }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text("\(appName) menu").font(.headline)
            TextField("Search menu items", text: $query)
                .textFieldStyle(.roundedBorder)
            if let problem {
                EmptyState(title: "Can't read the menu", systemImage: "exclamationmark.triangle", message: problem)
            } else {
                List(filtered, id: \.self) { path in
                    Button {
                        onPick(path)
                        dismiss()
                    } label: {
                        Text(path.joined(separator: " › ")).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(Spacing.l)
        .frame(width: 480, height: 480)
        .onAppear(perform: load)
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        guard AXIsProcessTrusted() else {
            problem = "Allow Accessibility for Nib in System Settings first."
            return
        }
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else {
            problem = "Open \(appName) first, then try again."
            return
        }
        paths = MenuPathExecutor.allPaths(in: app)
        if paths.isEmpty { problem = "\(appName) didn't report any menu items." }
    }
}

import SwiftUI

/// Recent alerts on the left, processes you can watch on the right.
struct AlertsView: View {
    let module: AlertsModule

    @State private var query = ""
    @State private var matches: [ProcessList.Entry] = []

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            SectionTopBar {
                SectionState(text: module.alerts.isEmpty ? "No alerts" : "\(module.alerts.count) recent",
                             tone: module.watched.isEmpty ? nil : .busy,
                             detail: module.watched.isEmpty ? nil : "watching \(module.watched.count)")
            } actions: {
                SectionButton(title: "Clear") { module.clear() }
                    .disabled(module.alerts.isEmpty)
            }
            HStack(alignment: .top, spacing: Spacing.l) {
                recent
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                watchColumn
                    .frame(width: 230)
            }
        }
        .sectionPadding()
        .onAppear { module.markAllSeen() }
        .onChange(of: module.alerts.count) { module.markAllSeen() }
    }

    @ViewBuilder
    private var recent: some View {
        if module.alerts.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.s) {
                Text("Nothing yet").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                Text(hint)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.55))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Text("Recent").font(.caption).foregroundStyle(.white.opacity(0.55))
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(module.alerts) { alert in
                            AlertRow(alert: alert,
                                     open: { module.open(alert.id) },
                                     remove: { module.remove(alert.id) })
                        }
                    }
                }
            }
        }
    }

    private var hint: String {
        if module.claudeState != .connected && module.codexState != .connected {
            return "Connect Claude Code or Codex in Settings → Alerts, or watch a running process here. Scripts can call “/Applications/Nib.app/Contents/MacOS/Nib --notify \"Done\"”."
        }
        return "When Claude Code or Codex finishes or needs you, it shows up here."
    }

    private var watchColumn: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Tell me when a process ends").font(.caption).foregroundStyle(.white.opacity(0.55))
            ForEach(module.watched) { process in
                HStack(spacing: 6) {
                    Circle().fill(StatusTone.busy.color).frame(width: 6, height: 6)
                    Text(process.name).lineLimit(1)
                    Spacer()
                    Button {
                        module.unwatch(pid: process.pid)
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Stop watching \(process.name)")
                }
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.85))
            }
            TextField("Process name, e.g. llama-server", text: $query)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12))
                .onChange(of: query) { search() }
            ForEach(matches.prefix(5)) { process in
                Button {
                    module.watch(process)
                    query = ""
                    matches = []
                } label: {
                    HStack {
                        Text(process.name).lineLimit(1)
                        Spacer()
                        Text("\(process.pid)").foregroundStyle(.white.opacity(0.4)).monospacedDigit()
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.85))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func search() {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard needle.count >= 2 else {
            matches = []
            return
        }
        let watchedPIDs = Set(module.watched.map(\.pid))
        matches = ProcessList.userProcesses()
            .filter { $0.name.lowercased().contains(needle) && !watchedPIDs.contains($0.pid) }
            .sorted { $0.name.count < $1.name.count }
    }
}

private struct AlertRow: View {
    let alert: NibAlert
    let open: () -> Void
    let remove: () -> Void

    @State private var isHovered = false

    /// On hover the time makes room for the two things you can do with an alert.
    var body: some View {
        HStack(spacing: Spacing.s) {
            Circle()
                .fill(alert.kind == .attention ? StatusTone.attention.color : StatusTone.good.color)
                .frame(width: 7, height: 7)
            VStack(alignment: .leading, spacing: 1) {
                Text(alert.title).font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
                if let detail = alert.detail {
                    Text(detail).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            if isHovered {
                NoticeButtons(origin: alert.origin, open: open, remove: remove)
            } else {
                Text(alert.date, style: .relative)
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.4))
            }
        }
        .frame(minHeight: 22)
        .padding(.vertical, 5)
        .padding(.horizontal, Spacing.s)
        .background(RoundedRectangle(cornerRadius: Radius.row).fill(Color.white.opacity(alert.seen ? 0.03 : 0.08)))
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Remove", remove)
        .accessibilityAction(named: "Open app") { if alert.origin != nil { open() } }
    }
}

struct AlertsSettingsView: View {
    @Bindable var module: AlertsModule

    var body: some View {
        Form {
            Section("Claude Code") {
                connection(state: module.claudeState,
                           explanation: "Adds two hooks to ~/.claude/settings.json: one when Claude finishes a reply, one when it waits for your permission or input. A backup is kept next to the file.",
                           connect: { module.perform(HookInstaller.connectClaude) },
                           disconnect: { module.perform(HookInstaller.disconnectClaude) })
            }
            Section("Codex") {
                connection(state: module.codexState,
                           explanation: "Adds a notify line to ~/.codex/config.toml so Codex tells Nib when it finishes a turn. A backup is kept next to the file.",
                           connect: { module.perform(HookInstaller.connectCodex) },
                           disconnect: { module.perform(HookInstaller.disconnectCodex) })
            }
            if let error = module.lastError {
                Text(error).foregroundStyle(.orange)
            }
            Section("macOS notifications") {
                Toggle("When something needs me", isOn: $module.notifyAttention)
                Toggle("When something is done", isOn: $module.notifyDone)
                Text("Nib always shows a short line under the notch and a dot until you open Nib; closing it clears them. These add a macOS notification on top.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Web apps") {
                // Not `ForEach($module.webApps) { $app in`: there `app` reads the list itself, so
                // removing it with `removeAll { $0.id == app.id }` read the list while it was
                // being changed, and macOS stops an app that does that.
                ForEach(module.webApps) { app in
                    let row = module.binding(for: app)
                    HStack {
                        Toggle(isOn: row.isOn) {}
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                        TextField("Name", text: row.name)
                            .frame(width: 120)
                        TextField("Address or title contains", text: row.match)
                        Button {
                            module.remove(webApp: app.id)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Remove \(app.name)")
                    }
                }
                Button("Add web app") {
                    module.webApps.append(WatchedWebApp(name: "New app", match: ""))
                }
                Text("Nib reads the browser windows of these sites through Accessibility. You get “… is done” when the whole run is over, not after each step: when the page's stop button has gone, or, on a page without one, when nothing has changed for a minute and a half. Not when you're looking at it. Match on part of the address (solaria.deloitte.it) or the window title, comma separated. Works in Safari, Chrome, Arc, Edge, Brave and the Figma app; the site has to be the visible tab of its window, so give a long run a window of its own.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("From your own scripts") {
                Text("/Applications/Nib.app/Contents/MacOS/Nib --notify \"Export finished\"")
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                Text("Add --event attention for something that needs you. Open goes to the app that ran the command; add --app with a bundle identifier for another one.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { module.refreshHookStates() }
    }

    @ViewBuilder
    private func connection(state: HookInstaller.State, explanation: String,
                            connect: @escaping () -> Void, disconnect: @escaping () -> Void) -> some View {
        switch state {
        case .connected:
            LabeledContent("Connected") {
                Button("Disconnect", action: disconnect)
            }
        case .notInstalled:
            LabeledContent("Not connected") {
                Button("Connect", action: connect)
            }
        case .toolMissing:
            LabeledContent("Not found on this Mac") {
                Button("Connect anyway", action: connect)
            }
        case .conflict(let message):
            Text(message).foregroundStyle(.orange)
        }
        Text(explanation).font(.caption).foregroundStyle(.secondary)
    }
}

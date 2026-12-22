import AppKit
import SwiftUI

struct ProjectOfficeView: View {
    let module: ProjectOfficeModule

    @State private var confirmStop = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            topBar
            if let error = module.lastError {
                SectionNote(text: error)
            }
            content
        }
        .sectionPadding()
        .confirmationDialog("Stop Project Office?", isPresented: $confirmStop) {
            Button("Stop", role: .destructive) { Task { await module.stopServer() } }
        } message: {
            Text("A workflow is running. It pauses until you start Project Office again.")
        }
        .onAppear { module.isVisible = true }
        .onDisappear { module.isVisible = false }
    }

    // MARK: Top bar

    private var topBar: some View {
        SectionTopBar {
            SectionState(text: stateText, tone: stateTone)
        } actions: {
            switch module.state {
            case .notFound:
                EmptyView()
            case .off:
                SectionButton(title: "Start", systemImage: "play.fill", prominent: true) {
                    Task { await module.startServer() }
                }
            case .starting, .stopping:
                SectionButton(title: module.state == .starting ? "Starting…" : "Stopping…", prominent: true) {}
                    .disabled(true)
            case .running:
                SectionIconButton(systemImage: "stop.fill", help: "Stop Project Office") {
                    if module.hasActiveRun { confirmStop = true } else { Task { await module.stopServer() } }
                }
                SectionButton(title: "Open", systemImage: "safari", prominent: true) { module.openInBrowser() }
                    .help("Opens Project Office in your browser")
            }
        }
    }

    private var stateText: String {
        switch module.state {
        case .notFound: return "Not found"
        case .off: return "Off"
        case .starting: return "Starting…"
        case .stopping: return "Stopping…"
        case .running:
            guard let overview = module.overview else { return "Running" }
            if !overview.waiting.isEmpty { return "Waiting for you" }
            if let project = overview.projects.first(where: \.isActive), let run = project.run {
                return "Working: \(project.name), \(run.done) of \(run.total)"
            }
            return "Running"
        }
    }

    private var stateTone: StatusTone? {
        switch module.state {
        case .notFound, .off: return nil
        case .starting, .stopping: return .busy
        case .running:
            if let status = ProjectOfficeNotch.status(for: module.overview) { return status.tone }
            return .good
        }
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        switch module.state {
        case .notFound(let message):
            SectionNote(text: message, isWarning: false)
            Spacer(minLength: 0)
        case .off, .starting, .stopping:
            SectionNote(text: "Project Office runs in the background on this Mac: your library of agents and skills, and the workflows of your projects. Start it to see what waits for you.",
                        isWarning: false)
            Spacer(minLength: 0)
        case .running:
            if let waiting = module.overview?.waiting.first {
                WaitingCard(module: module, waiting: waiting, more: (module.overview?.waiting.count ?? 1) - 1)
            }
            HStack(alignment: .top, spacing: Spacing.l) {
                LibraryColumn(module: module)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                ProjectsColumn(module: module)
                    .frame(width: 210, alignment: .topLeading)
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }
}

// MARK: - Waiting for you

private struct WaitingCard: View {
    let module: ProjectOfficeModule
    let waiting: ProjectOfficeWaiting
    let more: Int

    @State private var requesting = false
    @State private var note = ""

    var body: some View {
        let sending = module.deciding.contains(waiting.id)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: Spacing.s) {
                Circle().fill(StatusTone.attention.color).frame(width: 7, height: 7)
                Text(waiting.projectName).foregroundStyle(.white.opacity(0.55))
                Text(waiting.title).fontWeight(.semibold).foregroundStyle(.white)
                    .lineLimit(1)
                if more > 0 {
                    Text("+\(more) more").foregroundStyle(.white.opacity(0.45))
                }
                Spacer(minLength: 0)
                if let url = waiting.url {
                    Button("Open canvas") { module.openInBrowser(url) }
                        .buttonStyle(.plain)
                        .foregroundStyle(NibColor.lilac)
                }
            }
            if let text = waiting.note {
                Text(text).foregroundStyle(.white.opacity(0.7)).lineLimit(2)
            }
            HStack(spacing: 6) {
                if requesting {
                    TextField("What should change? (optional)", text: $note)
                        .textFieldStyle(.plain)
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .background(Capsule().fill(Color.white.opacity(0.08)))
                        .onSubmit { send(approved: false) }
                    SectionButton(title: "Cancel") {
                        requesting = false
                        note = ""
                    }
                    SectionButton(title: sending ? "Sending…" : "Send", prominent: true) { send(approved: false) }
                } else {
                    Spacer(minLength: 0)
                    SectionButton(title: "Request changes") { requesting = true }
                    SectionButton(title: sending ? "Sending…" : "Approve", systemImage: "checkmark", prominent: true) {
                        send(approved: true)
                    }
                }
            }
            .disabled(sending)
        }
        .font(.system(size: 12))
        .padding(10)
        .background(RoundedRectangle(cornerRadius: Radius.card).fill(StatusTone.attention.color.opacity(0.10)))
        .onChange(of: waiting.id) {
            requesting = false
            note = ""
        }
    }

    private func send(approved: Bool) {
        let text = note
        Task {
            await module.decide(waiting, approved: approved, note: text)
            requesting = false
            note = ""
        }
    }
}

// MARK: - Library

private struct LibraryColumn: View {
    let module: ProjectOfficeModule

    @State private var query = ""
    @State private var results: [ProjectOfficeCapability] = []
    @State private var searchTask: Task<Void, Never>?
    @State private var copiedID: String?
    @State private var copiedTask: Task<Void, Never>?
    @State private var hoveredID: String?

    var body: some View {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        let items = trimmed.isEmpty ? (module.overview?.favorites ?? []) : results
        let favorites = module.favoriteIDs
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.45))
                TextField("Search agents and skills", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
            }
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(Capsule().fill(Color.white.opacity(0.07)))
            if items.isEmpty {
                SectionNote(text: trimmed.isEmpty ? "Search, then star what you use often." : "Nothing found.", isWarning: false)
                    .padding(.horizontal, 2)
            } else {
                ScrollView {
                    VStack(spacing: 1) {
                        ForEach(items) { item in
                            row(item, isFavorite: favorites.contains(item.id))
                        }
                    }
                }
                .scrollIndicators(.never)
            }
        }
        .onChange(of: query) { scheduleSearch() }
    }

    private func row(_ item: ProjectOfficeCapability, isFavorite: Bool) -> some View {
        let hovered = hoveredID == item.id
        let shape = RoundedRectangle(cornerRadius: Radius.row, style: .continuous)
        return HStack(spacing: 0) {
            Button { copy(item) } label: {
                HStack(spacing: Spacing.s) {
                    Image(systemName: item.symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) == nil ? nil : $0 } ?? "sparkles")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(item.rgb.map { Color(red: $0.red, green: $0.green, blue: $0.blue) } ?? NibColor.lilac)
                        .frame(width: 16)
                    Text(item.name).lineLimit(1).foregroundStyle(.white.opacity(0.9))
                    Text(item.type).lineLimit(1).foregroundStyle(.white.opacity(0.4))
                    Spacer(minLength: 0)
                    if copiedID == item.id {
                        Label("Copied", systemImage: "checkmark")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .frame(height: 18)
                            .background(Capsule().fill(NibColor.lilacShade))
                            .transition(.opacity)
                    }
                }
                .padding(.leading, Spacing.s)
                .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(item.description ?? item.name)
            .accessibilityHint("Copies its text, to paste into an AI chat")
            Button {
                Task { await module.setFavorite(item, on: !isFavorite) }
            } label: {
                Image(systemName: isFavorite ? "star.fill" : "star")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(isFavorite ? Color.yellow : Color.white.opacity(0.5))
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(hovered || isFavorite ? 1 : 0)
            .allowsHitTesting(hovered || isFavorite)
            .help(isFavorite ? "Remove from favorites" : "Add to favorites")
            .accessibilityLabel(isFavorite ? "Remove \(item.name) from favorites" : "Add \(item.name) to favorites")
        }
        .font(.system(size: 12))
        .background(shape.fill(Color.white.opacity(hovered ? 0.08 : 0)))
        .contentShape(shape)
        .onHover { inside in
            if inside { hoveredID = item.id } else if hoveredID == item.id { hoveredID = nil }
        }
    }

    /// 200 ms after the last key, and only the newest search counts.
    private func scheduleSearch() {
        searchTask?.cancel()
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else {
            results = []
            return
        }
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            let found = (try? await module.search(text)) ?? []
            guard !Task.isCancelled else { return }
            results = found
        }
    }

    private func copy(_ item: ProjectOfficeCapability) {
        Task {
            guard await module.copyText(item) else { return }
            withAnimation(.easeOut(duration: 0.15)) { copiedID = item.id }
            copiedTask?.cancel()
            copiedTask = Task {
                try? await Task.sleep(for: .seconds(1.4))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.3)) { copiedID = nil }
            }
        }
    }
}

// MARK: - Projects

private struct ProjectsColumn: View {
    let module: ProjectOfficeModule

    @State private var hoveredID: String?

    var body: some View {
        let projects = module.overview?.sortedProjects ?? []
        VStack(alignment: .leading, spacing: 6) {
            Text("Projects").font(.caption).foregroundStyle(.white.opacity(0.55))
                .frame(height: 24, alignment: .leading)
            if projects.isEmpty {
                SectionNote(text: "No projects yet. Make one in Project Office.", isWarning: false)
            } else {
                ScrollView {
                    VStack(spacing: 1) {
                        ForEach(projects) { row($0) }
                    }
                }
                .scrollIndicators(.never)
            }
        }
    }

    private func row(_ project: ProjectOfficeProject) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.row, style: .continuous)
        let hovered = hoveredID == project.id
        return Button {
            module.openInBrowser(project.url)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(dotColor(project))
                        .frame(width: 6, height: 6)
                    Text(project.name).lineLimit(1).foregroundStyle(.white.opacity(0.9))
                    Spacer(minLength: 0)
                    if let run = project.run {
                        Text("\(run.done) of \(run.total)").monospacedDigit().foregroundStyle(.white.opacity(0.5))
                    } else if let last = project.lastRun {
                        Text(last.status.capitalized).foregroundStyle(.white.opacity(0.35))
                    }
                }
                if let run = project.run, run.total > 0 {
                    ProgressView(value: Double(min(run.done, run.total)), total: Double(run.total))
                        .progressViewStyle(.linear)
                        .tint(run.failed.isEmpty ? NibColor.lilac : StatusTone.critical.color)
                        .controlSize(.mini)
                }
            }
            .font(.system(size: 12))
            .padding(.horizontal, Spacing.s)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(Color.white.opacity(hovered ? 0.08 : 0)))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hoveredID = project.id } else if hoveredID == project.id { hoveredID = nil }
        }
        .contextMenu {
            if let command = project.runCommand {
                Button("Copy run command") { module.copy(command) }
            }
            if let mcp = project.mcpUrl {
                Button("Copy MCP address") { module.copy(mcp) }
            }
        }
        .help("Open \(project.name) in Project Office")
    }

    private func dotColor(_ project: ProjectOfficeProject) -> Color {
        guard let run = project.run else { return Color.white.opacity(0.2) }
        if !run.failed.isEmpty { return StatusTone.critical.color }
        if module.overview?.waiting.contains(where: { $0.project == project.id }) == true { return StatusTone.attention.color }
        return StatusTone.busy.color
    }
}

// MARK: - Settings

struct ProjectOfficeSettingsView: View {
    let module: ProjectOfficeModule

    var body: some View {
        Form {
            Section {
                Toggle("Start Project Office when Nib starts", isOn: Binding(
                    get: { module.startAtLaunch }, set: { module.startAtLaunch = $0 }))
                Text("Turning this section off or quitting Nib leaves Project Office running.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                if let service = module.service {
                    LabeledContent("Address") {
                        HStack {
                            Text(module.baseURL?.absoluteString ?? service.url.absoluteString).textSelection(.enabled)
                            Button("Copy") { module.copy(module.baseURL?.absoluteString ?? service.url.absoluteString) }
                        }
                    }
                    LabeledContent("Version", value: module.overview?.version ?? service.version ?? "–")
                    if service.log != nil {
                        Button("Show Log in Finder") { module.showLog() }
                    }
                } else {
                    Text("Open the Project Office app once, so Nib can find it.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }
}

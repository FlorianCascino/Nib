import SwiftUI

// How the section looks, in short. One left edge for everything, no cards and no boxes: size
// and brightness say what matters. The question at the top is the biggest thing, what came of
// the last one stands below it, and what you can do sits at the right. The one drawing is the
// route: a stop for every step Nib took.

/// The Pilot section. Now: say or type a task, and follow it. History: what was asked, with
/// the steps. Routines: tasks and notes you keep. And a page with what you can say.
struct PilotPanelView: View {
    let module: PilotModule

    enum Page: String, CaseIterable { case now = "Now", history = "History", routines = "Routines", phrases = "What you can say" }
    @State private var page: Page
    @AppStorage("pilot.draft") private var draft = ""
    @AppStorage("pilot.knowsAboutClaudeKeys") private var knowsAboutClaudeKeys = false
    @State private var mode = PilotMode.act

    init(module: PilotModule, page: Page = .now) {
        self.module = module
        _page = State(initialValue: page)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            topBar
            if let problem {
                note(problem.text, button: problem.button, isWarning: true, action: problem.action)
            } else if module.settings.bothLanguages, module.otherLanguageState == .missing {
                note("\(module.settings.otherLanguageName) isn't on this Mac yet, so it gets written down as \(module.settings.speaksDutch ? "Dutch" : "English"). macOS gets it from Apple once.", button: "Get \(module.settings.otherLanguageName)", isWarning: true) { module.downloadOtherLanguage() }
            } else if module.claudeUsesSameKeys, !knowsAboutClaudeKeys, page == .now, !module.live.isRunning {
                note("Claude's Quick write uses the same keys. If both answer, choose other keys in Settings.", button: "Got it", isWarning: false) { knowsAboutClaudeKeys = true }
            }
            Group {
                switch page {
                case .now: PilotNowPage(module: module, draft: $draft, mode: $mode)
                case .history: PilotHistoryPage(module: module)
                case .routines: PilotRoutinesPage(module: module)
                case .phrases: PilotPhrasesPage(module: module)
                }
            }
            .padding(.top, 12)
        }
        .sectionPadding()
        .onAppear {
            module.permissions?.refresh()
            module.refreshLanguage()
            mode = module.settings.mode
        }
    }

    private func note(_ text: String, button: String, isWarning: Bool, action: @escaping () -> Void) -> some View {
        HStack(spacing: Spacing.s) {
            Text(text).font(.system(size: 12)).foregroundStyle(isWarning ? StatusTone.attention.color : .white.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Spacing.s)
            SectionButton(title: button, action: action)
        }
        .padding(.top, Spacing.s)
    }

    // MARK: Top bar

    private var topBar: some View {
        SectionTopBar {
            HStack(spacing: 18) {
                ForEach(Page.allCases, id: \.self) { item in
                    Button { page = item } label: {
                        Text(item.rawValue)
                            .font(.system(size: 12, weight: page == item ? .semibold : .medium))
                            .foregroundStyle(.white.opacity(page == item ? 0.95 : 0.5))
                            .frame(height: 28)
                            .contentShape(Rectangle().inset(by: -8))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(page == item ? .isSelected : [])
                }
            }
        } actions: {
            if module.live.isRunning {
                SectionButton(title: "Stop", systemImage: "stop.fill", prominent: true) { module.stopTasks() }
            } else {
                SectionButton(title: module.mode == .handsFree ? "Stop listening" : "Listen hands-free",
                              systemImage: module.mode == .handsFree ? "stop.fill" : "ear", prominent: true) {
                    NotificationCenter.default.post(name: .nibClosePanel, object: nil)
                    module.toggleHandsFree()
                }
                .disabled(problem != nil)
            }
        }
    }

    private struct Problem {
        var text: String
        var button: String
        var action: () -> Void
    }

    /// The first thing that keeps Pilot from working, with the button that fixes it.
    private var problem: Problem? {
        if ProcessInfo.processInfo.environment["NIB_PICTURES"] != nil { return nil } // PROBE
        guard let permissions = module.permissions else { return nil }
        if !permissions.isAccessibilityTrusted {
            return Problem(text: "Nib needs Accessibility to hear the keys and press buttons.", button: "Allow…") {
                permissions.promptForAccessibility()
                permissions.openAccessibilitySettings()
            }
        }
        switch permissions.microphoneStatus {
        case .notDetermined:
            return Problem(text: "Nib needs the microphone, only while you hold a key.", button: "Allow…") { Task { _ = await permissions.requestMicrophone() } }
        case .denied, .restricted:
            return Problem(text: "The microphone is off for Nib.", button: "Open Settings") { permissions.openMicrophoneSettings() }
        default: break
        }
        switch module.languageState {
        case .missing:
            return Problem(text: "\(module.settings.languageName) isn't on this Mac yet. macOS gets it from Apple once.", button: "Get it") { module.downloadLanguage() }
        case .downloading:
            return Problem(text: "macOS is getting \(module.settings.languageName)…", button: "Check") { module.refreshLanguage() }
        case .unsupported:
            return Problem(text: "macOS can't recognise \(module.settings.languageName) on the Mac itself.", button: "Check") { module.refreshLanguage() }
        case .ready, .unknown: return nil
        }
    }
}

// MARK: - Now

private struct PilotNowPage: View {
    let module: PilotModule
    @Binding var draft: String
    @Binding var mode: PilotMode
    /// Another suggestion each time the section opens.
    @AppStorage("pilot.suggestion") private var suggestion = 0

    var body: some View {
        if module.live.isRunning {
            PilotRunningView(module: module, draft: $draft, mode: $mode)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                PilotAskField(module: module, draft: $draft, mode: $mode)
                hint.padding(.top, 6)
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.m) {
                        if let failure = module.live.failure {
                            PilotFailureView(module: module, failure: failure)
                        } else if let last = module.store.entries.first {
                            PilotEntryView(module: module, entry: last, isLast: true).id(last.id)
                        }
                        points
                        waiting
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.never)
                .scrollBounceBehavior(.basedOnSize)
                .padding(.top, 22)
                keys.padding(.top, 14)
            }
            .onAppear { suggestion += 1 }
        }
    }

    /// One thing to try. While you type: what the keys do.
    @ViewBuilder private var hint: some View {
        if draft.isEmpty {
            let all = WorkRoute.phrases(for: WorkApp(bundleID: module.runner?.frontApp()?.bundleIdentifier), dutch: module.settings.speaksDutch) ?? PilotGuide.tasks(dutch: module.settings.speaksDutch)
            let phrase = all[suggestion % all.count]
            Button { draft = phrase } label: {
                Text("Try \(Text("“\(phrase)”").foregroundStyle(.white.opacity(0.8)))").foregroundStyle(.white.opacity(0.5)).lineLimit(1).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .font(.system(size: 12))
            .help("Put it in the field")
        } else {
            Text("Return starts it, ⌥Return adds another task").font(.system(size: 12)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
        }
    }

    /// The four ways to talk to Nib, always in the same place.
    private var keys: some View {
        HStack(alignment: .top, spacing: Spacing.s) {
            if module.mode == .handsFree {
                key(module.settings.speaksDutch ? "“dicteer”" : "“dictate”", "Write in the field you're in")
                key(module.settings.speaksDutch ? "“toon nummers”" : "“show numbers”", "A number on every button")
                key(module.settings.speaksDutch ? "“stop”" : "“stop”", "Or Esc: stops listening")
            } else {
                key("Say what you want", "Hold \(name(module.settings.commandKey))")
                key("Dictate", "Hold \(name(module.settings.dictateKey))")
                key("Listen hands-free", "\(module.settings.commandKey.title) twice")
                if let shortcut = KeyboardShortcuts.getShortcut(for: .pilotQuickAsk) { key("Type from any app", String(describing: shortcut)) }
            }
        }
    }

    private func name(_ key: HoldKey) -> String { key.title.replacing("Right", with: "right").replacing("Left", with: "left") }

    private func key(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.8))
            Text(detail).font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: What waits

    @ViewBuilder private var points: some View {
        if let from = module.points.first?.from {
            VStack(alignment: .leading, spacing: 6) {
                PilotHeading("Action points from \(from)")
                ForEach(module.points) { point in
                    PilotRow(symbol: "checklist", title: point.text, detail: point.owner) {
                        PilotIcon(systemImage: "bell", help: "Put it in Reminders") { module.remind(point) }
                        PilotIcon(systemImage: "play.fill", help: "Let Nib do this") { module.start(point) }
                        PilotIcon(systemImage: "xmark", help: "Leave it") { module.drop(point) }
                    }
                }
            }
        }
    }

    @ViewBuilder private var waiting: some View {
        if !module.waiting.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                PilotHeading("Waiting")
                ForEach(module.waiting.orders) { order in
                    PilotRow(symbol: "checkmark.seal", title: "Approve “\(order.order.topic)” in \(order.appName)",
                             detail: "\(order.usesLeft == 1 ? "Once" : "Up to \(order.usesLeft) times"), until \(order.until.formatted(date: .omitted, time: .shortened))") {
                        PilotIcon(systemImage: "xmark", help: "Don't do this") { module.waiting.remove(order.id) }
                    }
                }
                ForEach(module.waiting.scheduled) { command in
                    PilotRow(symbol: "clock", title: command.spoken,
                             detail: "\(command.date.formatted(date: Calendar.current.isDateInToday(command.date) ? .omitted : .abbreviated, time: .shortened)) in \(command.appName)") {
                        PilotIcon(systemImage: "xmark", help: "Don't do this") { module.waiting.remove(command.id) }
                    }
                    .help("The Mac must be awake and unlocked")
                }
                ForEach(module.waiting.repeating) { command in
                    PilotRow(symbol: "arrow.clockwise", title: command.spoken,
                             detail: command.isOn ? "Next \(command.next.formatted(.dateTime.weekday(.abbreviated).hour().minute()))" : "Off") {
                        PilotSwitch(isOn: command.isOn, help: command.isOn ? "Skip this until you turn it on" : "Do this again") { module.waiting.turn(command.id, on: $0) }
                        PilotIcon(systemImage: "xmark", help: "Remove it") { module.waiting.remove(command.id) }
                    }
                    .help("\(command.repeats.title) at \(command.time)")
                }
                ForEach(module.waiting.whenOrders) { order in
                    PilotRow(symbol: "bolt", title: order.spoken, detail: order.isOn ? (order.everyTime ? "Every time" : "Once") : "Off") {
                        PilotSwitch(isOn: order.isOn, help: order.isOn ? "Skip this until you turn it on" : "Do this again") { module.waiting.turn(order.id, on: $0) }
                        PilotIcon(systemImage: "xmark", help: "Remove it") { module.waiting.remove(order.id) }
                    }
                    .help("When \(order.happening.title)")
                }
            }
        }
    }
}

/// Type what you want. Return starts it, ⌥Return makes a new line: one task per line.
struct PilotAskField: View {
    let module: PilotModule
    @Binding var draft: String
    @Binding var mode: PilotMode
    /// The big question of the section, or a small line below a task that runs.
    var isLarge: Bool
    var onSent: () -> Void
    @FocusState private var isFocused: Bool

    init(module: PilotModule, draft: Binding<String>, mode: Binding<PilotMode>, isLarge: Bool = true, onSent: @escaping () -> Void = {}) {
        self.module = module
        _draft = draft
        _mode = mode
        self.isLarge = isLarge
        self.onSent = onSent
    }

    private var font: Font { .system(size: isLarge ? 21 : 13, weight: isLarge ? .medium : .regular) }
    private var isOpenQuestion: Bool { module.live.question?.kind == .open }
    private var count: Int { TaskRequest.list(draft, mode: mode).count }

    private var prompt: String {
        if isOpenQuestion { return "Your answer" }
        if module.live.isRunning { return "Something for after this" }
        switch module.mode {
        case .idle: return "What should Nib do?"
        case .dictating: return "Writing down what you say…"
        case .commanding, .handsFree: return "Listening. Say it or type it"
        }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            TextField("", text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(font)
                .foregroundStyle(.white.opacity(0.95))
                .tint(NibColor.lilac)
                .lineLimit(1...3)
                .focused($isFocused)
                .onSubmit(send)
                .accessibilityLabel(prompt)
                // Its own prompt turns white when the field doesn't have the keyboard.
                .overlay(alignment: .leading) {
                    if draft.isEmpty { Text(prompt).font(font).foregroundStyle(.white.opacity(0.45)).lineLimit(1).allowsHitTesting(false).accessibilityHidden(true) }
                }
            if !isOpenQuestion {
                Menu {
                    Picker("", selection: $mode) { ForEach(PilotMode.allCases, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.inline).labelsHidden()
                } label: {
                    HStack(spacing: 4) {
                        Text(mode.title).font(.system(size: 12, weight: .medium))
                        Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                    }
                    .foregroundStyle(.white.opacity(0.65))
                    .contentShape(Rectangle().inset(by: -5))
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(mode.explanation)
            }
            Button(action: send) {
                Image(systemName: "arrow.up").font(.system(size: isLarge ? 13 : 10, weight: .bold)).foregroundStyle(.white)
                    .frame(width: isLarge ? 28 : 22, height: isLarge ? 28 : 22).background(Circle().fill(NibColor.lilacShade)).contentShape(Circle())
            }
            .buttonStyle(.plain)
            .opacity(count == 0 ? 0.4 : 1)
            .disabled(count == 0)
            .help(count > 1 ? "Start these \(count) tasks" : "Start")
            .accessibilityLabel("Start")
        }
        .onAppear { isFocused = true }
    }

    private func send() {
        guard count > 0 else { return }
        let text = draft
        draft = ""
        onSent()
        module.submit(text, mode: mode)
    }
}

/// The task that runs: what you asked, the steps as a route, a question when there is one,
/// and what comes after it.
private struct PilotRunningView: View {
    let module: PilotModule
    @Binding var draft: String
    @Binding var mode: PilotMode

    var body: some View {
        let live = module.live
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
                Text(live.request?.text ?? "").font(.system(size: 19, weight: .semibold)).foregroundStyle(.white.opacity(0.95)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if let started = live.started {
                    Text(started, style: .timer).font(.system(size: 12)).monospacedDigit().foregroundStyle(.white.opacity(0.5)).help(live.engine)
                }
            }
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(live.steps) { step in
                            PilotStop(step: step, isLast: step.id == live.steps.last?.id && !hasNow).id(step.id)
                        }
                        if hasNow { now.id("now") }
                        if !live.queue.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                PilotHeading("After this")
                                ForEach(live.queue) { request in
                                    PilotRow(symbol: "arrow.turn.down.right", title: request.text, detail: nil) {
                                        PilotIcon(systemImage: "xmark", help: "Take it out") { module.removeFromQueue(request.id) }
                                    }
                                }
                            }
                            .padding(.top, 14)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.never)
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: live.steps.last?.id) { _, last in if let last { reader.scrollTo(last, anchor: .bottom) } }
                .onChange(of: live.question) { _, question in if question != nil { reader.scrollTo("now", anchor: .bottom) } }
            }
            .padding(.top, 14)
            if live.question?.kind != .open { PilotAskField(module: module, draft: $draft, mode: $mode, isLarge: false).padding(.top, Spacing.s) }
        }
    }

    private var hasNow: Bool { module.live.question != nil || module.live.phase != .working }

    /// Where Nib is now, or what it wants to know.
    @ViewBuilder private var now: some View {
        if let question = module.live.question {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(question.text).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.95)).fixedSize(horizontal: false, vertical: true)
                    if question.kind == .yesNo {
                        HStack(spacing: 6) {
                            SectionButton(title: "No") { module.answer(false) }
                            SectionButton(title: "Yes", prominent: true) { module.answer(true) }
                        }
                        .fixedSize()
                    }
                }
                if question.kind == .open { PilotAskField(module: module, draft: $draft, mode: $mode, isLarge: false) }
            }
            .padding(.leading, PilotStop.indent)
            .overlay(alignment: .topLeading) { PilotDot(color: StatusTone.attention.color, isOpen: true).padding(.top, question.kind == .yesNo ? 7 : 3) }
        } else {
            PilotStop(step: StepRecord(text: module.live.line), isLast: true)
        }
    }
}

/// A task that didn't work out: where it stopped, and what may help.
private struct PilotFailureView: View {
    let module: PilotModule
    let failure: PilotLive.Failure

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                Text(failure.request.text).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.95)).lineLimit(1)
                Spacer(minLength: 0)
                PilotIcon(systemImage: "xmark", help: "Leave it") { module.dismissFailure() }
            }
            Text(failure.reason).font(.system(size: 12)).foregroundStyle(StatusTone.attention.color).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            if let step = failure.step { Text("It stopped at “\(step)”").font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).lineLimit(1) }
            HStack(spacing: 6) {
                SectionButton(title: "Again") { module.retry(failure) }
                if let better = failure.better { SectionButton(title: "With \(better.shortName)") { module.retry(failure, with: better) } }
                if failure.request.mode == .act, !failure.request.isQuestion { SectionButton(title: "I'll point it out") { module.pointItOut(failure) } }
            }
            .padding(.top, 6)
        }
    }
}

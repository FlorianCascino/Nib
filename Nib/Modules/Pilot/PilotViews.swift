import SwiftUI

/// The Pilot section. Now: say or type a task, and follow it. History: what was asked, with
/// the steps. Routines: tasks and notes you keep.
struct PilotPanelView: View {
    let module: PilotModule

    enum Page: String, CaseIterable { case now = "Now", history = "History", routines = "Routines" }
    @State private var page: Page
    @AppStorage("pilot.draft") private var draft = ""
    @State private var mode = PilotMode.act

    init(module: PilotModule, page: Page = .now) {
        self.module = module
        _page = State(initialValue: page)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            topBar
            if let problem {
                HStack(spacing: Spacing.s) {
                    SectionNote(text: problem.text)
                    SectionButton(title: problem.button, action: problem.action)
                }
            } else if module.claudeUsesSameKeys {
                SectionNote(text: "Claude is open and its Quick write may use the same keys. If both answer, turn one off or choose other keys in Settings.", isWarning: false)
            }
            Group {
                switch page {
                case .now: PilotNowPage(module: module, draft: $draft, mode: $mode)
                case .history: PilotHistoryPage(module: module)
                case .routines: PilotRoutinesPage(module: module)
                }
            }
            .padding(.top, Spacing.xs)
        }
        .sectionPadding()
        .onAppear {
            module.permissions?.refresh()
            module.refreshLanguage()
            mode = module.settings.mode
        }
    }

    // MARK: Top bar

    private var topBar: some View {
        SectionTopBar {
            HStack(spacing: 2) {
                ForEach(Page.allCases, id: \.self) { item in
                    Button { page = item } label: {
                        Text(item.rawValue)
                            .font(.system(size: 12, weight: page == item ? .semibold : .medium))
                            .foregroundStyle(.white.opacity(page == item ? 0.95 : 0.5))
                            .padding(.horizontal, 9)
                            .frame(height: 24)
                            .background(Capsule().fill(Color.white.opacity(page == item ? 0.12 : 0)))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(page == item ? .isSelected : [])
                }
            }
            state.padding(.leading, Spacing.s)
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

    @ViewBuilder private var state: some View {
        if module.live.question != nil { SectionState(text: "Waiting for you", tone: .attention) }
        else if module.live.isRunning { SectionState(text: "Working", tone: .busy, detail: module.live.engine) }
        else {
            switch module.mode {
            case .idle: SectionState(text: problem == nil ? "Ready" : "Not ready yet", tone: problem == nil ? .good : .attention)
            case .dictating: SectionState(text: "Dictating", tone: .live)
            case .commanding: SectionState(text: "Listening", tone: .live)
            case .handsFree: SectionState(text: "Listening hands-free", tone: .live)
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

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            PilotAskField(module: module, draft: $draft, mode: $mode)
            if module.live.isRunning {
                PilotRunningView(module: module)
            } else {
                if let failure = module.live.failure { PilotFailureView(module: module, failure: failure) }
                HStack(alignment: .top, spacing: Spacing.m) {
                    examples.frame(width: 262, alignment: .leading)
                    ScrollView { aside }.scrollIndicators(.never)
                }
                .padding(.top, Spacing.xs)
            }
        }
    }

    private var examples: some View {
        VStack(alignment: .leading, spacing: 5) {
            keyRow(module.settings.commandKey, "Hold and say what you want")
            keyRow(module.settings.dictateKey, "Hold to dictate")
            keyRow(module.settings.commandKey, "Tap twice: hands-free")
            if let shortcut = KeyboardShortcuts.getShortcut(for: .pilotQuickAsk) { keyRow(String(describing: shortcut), "Type it, from any app") }
            Text("For example").font(.caption).foregroundStyle(.white.opacity(0.55)).padding(.top, 5)
            ForEach(WorkRoute.phrases(for: WorkApp(bundleID: module.runner?.frontApp()?.bundleIdentifier), dutch: module.settings.speaksDutch) ?? Self.phrases(dutch: module.settings.speaksDutch), id: \.self) { phrase in
                Button { draft = phrase } label: {
                    Text("“\(phrase)”").font(.system(size: 12)).foregroundStyle(.white.opacity(0.85)).lineLimit(1).minimumScaleFactor(0.8).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Put it in the field")
            }
        }
    }

    private func keyRow(_ key: HoldKey, _ text: String) -> some View { keyRow(key.title, text) }

    private func keyRow(_ key: String, _ text: String) -> some View {
        HStack(spacing: Spacing.s) {
            Text(key)
                .font(NibFont.shortcut)
                .foregroundStyle(.white.opacity(0.9))
                .frame(width: 66)
                .frame(height: 20)
                .background(RoundedRectangle(cornerRadius: Radius.chip).fill(Color.white.opacity(0.1)))
            Text(text).font(.system(size: 12)).foregroundStyle(.white.opacity(0.7))
        }
        .accessibilityElement(children: .combine)
    }

    static func phrases(dutch: Bool) -> [String] {
        dutch ? ["Wat staat er morgen in mijn agenda?", "Zet de afspraak uit deze mail in mijn agenda", "Zoek het voorstel van vorige week", "Plak de link die ik gekopieerd heb",
                 "Laat zien waar ik de donkere modus aanzet", "Elke werkdag om half negen open Outlook en Teams", "Als Murmur klaar is, zet de actiepunten in Herinneringen"]
            : ["What's on my calendar tomorrow?", "Put the appointment in this mail in my calendar", "Find the proposal from last week", "Paste the link I copied",
               "Show me where to turn on dark mode", "Every workday at half past eight open Outlook and Teams", "When Murmur is done, put the action items in Reminders"]
    }

    private var aside: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !module.waiting.isEmpty {
                PilotHeading("Waiting")
                ForEach(module.waiting.orders) { order in
                    PilotCard(symbol: "checkmark.seal", title: "Approve “\(order.order.topic)” in \(order.appName)",
                              detail: "\(order.usesLeft == 1 ? "Once" : "Up to \(order.usesLeft) times"), until \(order.until.formatted(date: .omitted, time: .shortened))") {
                        SectionIconButton(systemImage: "xmark", help: "Don't do this") { module.waiting.remove(order.id) }
                    }
                }
                ForEach(module.waiting.repeating) { command in
                    PilotCard(symbol: "arrow.clockwise", title: command.spoken,
                              detail: command.isOn ? "\(command.repeats.title) at \(command.time). Next: \(command.next.formatted(.dateTime.weekday(.abbreviated).hour().minute()))" : "Off") {
                        PilotSwitch(isOn: command.isOn, help: command.isOn ? "Skip this until you turn it on" : "Do this again") { module.waiting.turn(command.id, on: $0) }
                        SectionIconButton(systemImage: "xmark", help: "Remove it") { module.waiting.remove(command.id) }
                    }
                }
                ForEach(module.waiting.whenOrders) { order in
                    PilotCard(symbol: "bolt", title: order.spoken, detail: order.isOn ? "\(order.everyTime ? "Every time" : "Once,") when \(order.happening.title)" : "Off") {
                        PilotSwitch(isOn: order.isOn, help: order.isOn ? "Skip this until you turn it on" : "Do this again") { module.waiting.turn(order.id, on: $0) }
                        SectionIconButton(systemImage: "xmark", help: "Remove it") { module.waiting.remove(order.id) }
                    }
                }
                ForEach(module.waiting.scheduled) { command in
                    PilotCard(symbol: "clock", title: command.spoken,
                              detail: "\(command.date.formatted(date: Calendar.current.isDateInToday(command.date) ? .omitted : .abbreviated, time: .shortened)) in \(command.appName). The Mac must be awake and unlocked.") {
                        SectionIconButton(systemImage: "xmark", help: "Don't do this") { module.waiting.remove(command.id) }
                    }
                }
            }
            if let from = module.points.first?.from {
                PilotHeading("Action points from \(from)")
                ForEach(module.points) { point in
                    PilotCard(symbol: "checklist", title: point.text, detail: point.owner) {
                        SectionIconButton(systemImage: "bell", help: "Put it in Reminders") { module.remind(point) }
                        SectionIconButton(systemImage: "play.fill", help: "Let Nib do this") { module.start(point) }
                        SectionIconButton(systemImage: "xmark", help: "Leave it") { module.drop(point) }
                    }
                }
            }
            if let last = module.store.entries.first {
                PilotHeading("Last")
                PilotEntryRow(module: module, entry: last, isOpen: true)
            } else if module.waiting.isEmpty {
                Text("Say it or type it. Nib does simple things at once, and works through the rest step by step with a model on this Mac. Nothing leaves it.")
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.5)).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct PilotSwitch: View {
    let isOn: Bool
    let help: String
    let turn: (Bool) -> Void

    var body: some View {
        Toggle("", isOn: Binding(get: { isOn }, set: { turn($0) })).labelsHidden().toggleStyle(.switch).controlSize(.mini).help(help)
    }
}

/// Type what you want. Return starts it, ⌥Return makes a new line: one task per line.
struct PilotAskField: View {
    let module: PilotModule
    @Binding var draft: String
    @Binding var mode: PilotMode
    var onSent: () -> Void
    @FocusState private var isFocused: Bool

    init(module: PilotModule, draft: Binding<String>, mode: Binding<PilotMode>, onSent: @escaping () -> Void = {}) {
        self.module = module
        _draft = draft
        _mode = mode
        self.onSent = onSent
    }

    private var isOpenQuestion: Bool { module.live.question?.kind == .open }
    private var count: Int { TaskRequest.list(draft, mode: mode).count }

    var body: some View {
        HStack(alignment: .center, spacing: Spacing.s) {
            TextField(isOpenQuestion ? "Your answer" : (module.live.isRunning ? "What should Nib do after this?" : "What should Nib do?"), text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.95))
                .lineLimit(1...3)
                .focused($isFocused)
                .onSubmit(send)
            if !isOpenQuestion {
                Menu {
                    Picker("", selection: $mode) { ForEach(PilotMode.allCases, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.inline).labelsHidden()
                } label: {
                    Text(mode.title).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.75))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help(mode.explanation)
            }
            Button(action: send) {
                Image(systemName: "arrow.up").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 22, height: 22).background(Circle().fill(NibColor.lilacShade)).contentShape(Circle())
            }
            .buttonStyle(.plain)
            .opacity(count == 0 ? 0.4 : 1)
            .disabled(count == 0)
            .help(count > 1 ? "Start these \(count) tasks" : "Start")
            .accessibilityLabel("Start")
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: Radius.card).fill(Color.white.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: Radius.card).strokeBorder(isFocused ? NibColor.lilac.opacity(0.6) : Color.white.opacity(0.08), lineWidth: 1))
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

/// The task that runs: its steps, a question when there is one, and what comes after it.
private struct PilotRunningView: View {
    let module: PilotModule

    var body: some View {
        let live = module.live
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(live.request?.text ?? "").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.95)).lineLimit(2)
                Spacer(minLength: Spacing.s)
                if let started = live.started {
                    Text(started, style: .timer).font(.system(size: 11)).monospacedDigit().foregroundStyle(.white.opacity(0.45))
                }
            }
            if let question = live.question {
                HStack(spacing: Spacing.s) {
                    Text(question.text).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.95)).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if question.kind == .yesNo {
                        SectionButton(title: "No") { module.answer(false) }
                        SectionButton(title: "Yes", prominent: true) { module.answer(true) }
                    }
                }
                .padding(Spacing.s)
                .background(RoundedRectangle(cornerRadius: Radius.row).fill(StatusTone.attention.color.opacity(0.16)))
            }
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(live.steps) { PilotStepRow(step: $0).id($0.id) }
                        if live.question == nil, live.phase != .working { PilotStepRow(step: StepRecord(text: live.line)).opacity(0.7) }
                        if !live.queue.isEmpty {
                            PilotHeading("After this").padding(.top, 4)
                            ForEach(live.queue) { request in
                                PilotCard(symbol: "text.line.first.and.arrowtriangle.forward", title: request.text, detail: nil) {
                                    SectionIconButton(systemImage: "xmark", help: "Take it out") { module.removeFromQueue(request.id) }
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.never)
                .onChange(of: live.steps.last?.id) { _, last in if let last { reader.scrollTo(last, anchor: .bottom) } }
            }
        }
        .padding(.top, Spacing.xs)
    }
}

/// A task that didn't work out: where it stopped, and what may help.
private struct PilotFailureView: View {
    let module: PilotModule
    let failure: PilotLive.Failure

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                Text(failure.request.text).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.95)).lineLimit(1)
                Spacer(minLength: 0)
                SectionIconButton(systemImage: "xmark", help: "Leave it") { module.dismissFailure() }
            }
            Text(failure.reason + (failure.step.map { ". Stopped at: \($0)" } ?? "")).font(.system(size: 12)).foregroundStyle(.white.opacity(0.75)).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                SectionButton(title: "Again") { module.retry(failure) }
                if let better = failure.better { SectionButton(title: "With \(better.shortName)") { module.retry(failure, with: better) } }
                if failure.request.mode == .act, !failure.request.isQuestion { SectionButton(title: "I'll point it out") { module.pointItOut(failure) } }
            }
        }
        .padding(Spacing.s)
        .background(RoundedRectangle(cornerRadius: Radius.row).fill(StatusTone.attention.color.opacity(0.14)))
    }
}

private struct PilotStepRow: View {
    let step: StepRecord

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
            Image(systemName: symbol).font(.system(size: 9, weight: .bold)).foregroundStyle(color).frame(width: 12)
            Text(step.text).font(.system(size: 12)).foregroundStyle(.white.opacity(0.8)).lineLimit(2)
            Spacer(minLength: 0)
            if step.duration >= 0.1 {
                Text("\(step.duration.formatted(.number.precision(.fractionLength(1)))) s").font(.system(size: 11)).monospacedDigit().foregroundStyle(.white.opacity(0.35))
            }
        }
    }

    private var symbol: String {
        switch step.state {
        case .done: "checkmark"
        case .running: "circle.dotted"
        case .skipped: "minus"
        case .failed: "exclamationmark"
        }
    }

    private var color: Color {
        switch step.state {
        case .done: StatusTone.good.color
        case .running: StatusTone.busy.color
        case .skipped: .white.opacity(0.4)
        case .failed: StatusTone.attention.color
        }
    }
}

// MARK: - History

private struct PilotHistoryPage: View {
    let module: PilotModule
    @State private var opened: UUID?
    @State private var isSure = false

    var body: some View {
        let days = Self.days(module.store.entries)
        if days.isEmpty {
            Text("What you ask and what Nib does with it shows here for 30 days. What you dictate or have typed isn't kept.")
                .font(.system(size: 12)).foregroundStyle(.white.opacity(0.5))
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(days, id: \.day) { day in
                        HStack {
                            PilotHeading(Self.title(day.day))
                            Spacer()
                            if day.day == days.first?.day {
                                Button(isSure ? "Really clear everything?" : "Clear") {
                                    if isSure { module.store.clearEntries() }
                                    isSure.toggle()
                                }
                                .buttonStyle(.plain).font(.caption).foregroundStyle(isSure ? StatusTone.attention.color : .white.opacity(0.55))
                            }
                        }
                        ForEach(day.entries) { entry in
                            PilotEntryRow(module: module, entry: entry, isOpen: opened == entry.id)
                                .contentShape(Rectangle())
                                .onTapGesture { opened = opened == entry.id ? nil : entry.id }
                        }
                    }
                }
            }
            .scrollIndicators(.never)
        }
    }

    static func days(_ entries: [PilotEntry]) -> [(day: Date, entries: [PilotEntry])] {
        let calendar = Calendar.current
        return Dictionary(grouping: entries) { calendar.startOfDay(for: $0.date) }.sorted { $0.key > $1.key }.map { ($0.key, $0.value.sorted { $0.date > $1.date }) }
    }

    private static func title(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }
}

/// One thing you asked. Opened: the steps, and what you can do with it.
private struct PilotEntryRow: View {
    let module: PilotModule
    let entry: PilotEntry
    let isOpen: Bool
    @State private var isKeeping = false
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                Circle().fill(entry.tone.color).frame(width: 6, height: 6)
                VStack(alignment: .leading, spacing: 1) {
                    if !entry.spoken.isEmpty { Text(entry.spoken).foregroundStyle(.white.opacity(0.9)).lineLimit(isOpen ? 4 : 1) }
                    Text(entry.result).foregroundStyle(.white.opacity(isOpen ? 0.75 : 0.5)).lineLimit(isOpen ? 12 : 1).textSelection(.enabled)
                }
                Spacer(minLength: 0)
                Text(entry.date.formatted(date: .omitted, time: .shortened)).monospacedDigit().foregroundStyle(.white.opacity(0.4))
            }
            .font(.system(size: 12))
            if isOpen {
                if let steps = entry.steps {
                    VStack(alignment: .leading, spacing: 3) { ForEach(steps.suffix(12)) { PilotStepRow(step: $0) } }.padding(.leading, 14)
                }
                HStack(spacing: 6) {
                    SectionButton(title: "Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(entry.result, forType: .string)
                    }
                    if !entry.spoken.isEmpty, !entry.spoken.hasSuffix("…") { SectionButton(title: "Again") { module.runAgain(entry) } }
                    if entry.recorded != nil { SectionButton(title: "Keep as routine") { isKeeping.toggle() } }
                    SectionButton(title: "Remove") { module.store.remove(entry: entry.id) }
                    if let detail { Text(detail).font(.system(size: 11)).foregroundStyle(.white.opacity(0.4)).lineLimit(1) }
                }
                .padding(.leading, 14)
                if isKeeping {
                    TextField("Name. What differs each time goes in braces: report for {Philips}", text: $name)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.95))
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(RoundedRectangle(cornerRadius: Radius.row).fill(Color.white.opacity(0.07)))
                        .padding(.leading, 14)
                        .onSubmit {
                            let name = name.trimmingCharacters(in: .whitespaces)
                            guard !name.isEmpty else { return }
                            module.keep(entry, as: name)
                            isKeeping = false
                        }
                }
                if let pace = entry.pace, entry.duration ?? 0 >= 1 {
                    Text([pace.summary, pace.speed.map { "the model \($0)" }].compactMap(\.self).joined(separator: "; "))
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.4)).fixedSize(horizontal: false, vertical: true).padding(.leading, 14)
                }
            }
        }
        .padding(.horizontal, Spacing.s)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: Radius.row).fill(Color.white.opacity(isOpen ? 0.06 : 0)))
    }

    private var detail: String? {
        guard let duration = entry.duration else { return nil }
        return "\(Int(duration.rounded())) s" + (entry.engine.map { " with \($0)" } ?? "")
    }
}

// MARK: - Routines and notes

private struct PilotRoutinesPage: View {
    let module: PilotModule
    @State private var name = ""
    @State private var note = ""

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.m) {
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    PilotHeading("Routines")
                    if module.canKeepLast {
                        field("Keep the last task as…", $name) {
                            module.keepLast(as: name)
                            name = ""
                        }
                    }
                    if module.store.routines.isEmpty {
                        hint(module.settings.speaksDutch ? "Klaar met een taak die je vaker doet? Zeg “bewaar dit als weekrapport”. Daarna is “doe weekrapport” genoeg."
                            : "Done with a task you do more often? Say “keep this as weekly report”. After that, “do weekly report” is enough.")
                    }
                    ForEach(module.store.routines) { routine in
                        PilotCard(symbol: "arrow.trianglehead.2.clockwise", title: routine.title, detail: "\(routine.steps.count) steps" + (routine.lastRun.map { ", last on \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "")) {
                            SectionButton(title: "Run") { module.ask(for: routine) }.disabled(module.live.isRunning)
                            SectionIconButton(systemImage: "trash", help: "Remove this routine") { module.store.remove(routine: routine.id) }
                        }
                    }
                }
            }
            .scrollIndicators(.never)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    PilotHeading("To remember")
                    field("Something Nib should know", $note) {
                        if case .remember(let text, let app)? = PilotPhrase("remember " + note) { module.store.remember(text, app: app) } else { module.store.remember(note, app: nil) }
                        note = ""
                    }
                    if module.store.notes.isEmpty {
                        hint(module.settings.speaksDutch ? "Zeg “onthoud dat mijn weekrapport in Numbers staat”, of voor één app: “onthoud voor Slack: schrijf kort”."
                            : "Say “remember that my weekly report is in Numbers”, or for one app: “remember for Slack: keep it short”.")
                    }
                    ForEach(module.store.notes) { note in
                        PilotCard(symbol: note.app == nil ? "brain" : "app", title: note.text, detail: note.app) {
                            SectionIconButton(systemImage: "xmark", help: "Forget this") { module.store.remove(note: note.id) }
                        }
                    }
                }
            }
            .scrollIndicators(.never)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(.white.opacity(0.5)).fixedSize(horizontal: false, vertical: true)
    }

    private func field(_ title: String, _ text: Binding<String>, save: @escaping () -> Void) -> some View {
        TextField(title, text: text)
            .textFieldStyle(.plain)
            .font(.system(size: 12))
            .foregroundStyle(.white.opacity(0.95))
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: Radius.row).fill(Color.white.opacity(0.07)))
            .onSubmit { if !text.wrappedValue.trimmingCharacters(in: .whitespaces).isEmpty { save() } }
    }
}

// MARK: - Parts

private struct PilotHeading: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.caption).foregroundStyle(.white.opacity(0.55)) }
}

private struct PilotCard<Buttons: View>: View {
    let symbol: String
    let title: String
    let detail: String?
    @ViewBuilder let buttons: () -> Buttons

    var body: some View {
        HStack(spacing: Spacing.s) {
            Image(systemName: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(NibColor.lilac).frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.9)).lineLimit(2)
                if let detail { Text(detail).font(.system(size: 11)).foregroundStyle(.white.opacity(0.5)).lineLimit(2) }
            }
            Spacer(minLength: 0)
            buttons()
        }
        .padding(.horizontal, Spacing.s)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: Radius.row).fill(Color.white.opacity(0.06)))
    }
}

// MARK: - Settings

struct PilotSettingsView: View {
    let module: PilotModule
    @Bindable var settings: PilotSettings
    @State private var models: [LlamaModel] = []
    @State private var appleProblem: String?
    @State private var microphones: [(id: String, name: String)] = []
    @State private var otherState: SpeechListener.LanguageState?

    private func getOther() {
        guard let locale = settings.otherLanguage else { return }
        otherState = .downloading
        Task {
            try? await SpeechListener.download(locale)
            otherState = await SpeechListener.state(of: locale)
        }
    }

    /// The two best that fit for tasks, and the best for pointing.
    private var advice: [ModelAdvice.Pick] {
        let memory = ModelAdvice.memoryOfThisMac + 0.5
        return Array(ModelAdvice.tasks.filter { $0.memory <= memory }.prefix(2)) + ModelAdvice.pointing.filter { $0.memory <= memory }.prefix(1)
    }

    private var hasModel: Bool { ModelAdvice.best(of: models, for: .tasks) != nil || appleProblem == nil }

    /// What "Automatic" comes down to now.
    private var automatic: String {
        if let best = ModelAdvice.best(of: models, for: .tasks) { return "Now \(best.shortName) for tasks" + (appleProblem == nil ? ", and Apple's built-in model for small jobs." : ".") }
        guard let appleProblem else { return "Now Apple's built-in model, which manages one or two steps. For real tasks, get one of the models below." }
        return "No model yet. Get one of the models below. Apple's built-in model can't help: \(appleProblem)."
    }

    var body: some View {
        Form {
            PilotCheckupSection(module: module)
            Section("Speech") {
                Picker("Language", selection: $settings.language) {
                    ForEach(PilotSettings.languages, id: \.id) { Text($0.name).tag($0.id) }
                }
                LabeledContent("On this Mac") {
                    switch module.languageState {
                    case .ready: Text("Yes").foregroundStyle(.secondary)
                    case .downloading: ProgressView().controlSize(.small)
                    case .missing: Button("Get from Apple") { module.downloadLanguage() }
                    case .unsupported: Text("Not available for this language").foregroundStyle(.orange)
                    case .unknown: Text("Checking…").foregroundStyle(.secondary)
                    }
                }
                Picker("Microphone", selection: $settings.microphone) {
                    Text("The one macOS uses").tag("")
                    ForEach(microphones, id: \.id) { Text($0.name).tag($0.id) }
                    if !settings.microphone.isEmpty, !microphones.contains(where: { $0.id == settings.microphone }) { Text("Not connected").tag(settings.microphone) }
                }
                if settings.otherLanguage != nil { Toggle("Listen for \(settings.speaksDutch ? "English" : "Dutch") too", isOn: $settings.bothLanguages) }
                Toggle("Show the words at the cursor while dictating", isOn: $settings.showsDraft)
                if let error = module.lastError { Text(error).font(.caption).foregroundStyle(.orange) }
                if settings.bothLanguages, let state = otherState {
                    LabeledContent("\(settings.speaksDutch ? "English" : "Dutch") speech model") {
                        switch state {
                        case .ready: Text("On this Mac").foregroundStyle(.secondary)
                        case .missing: Button("Get from Apple") { getOther() }
                        case .downloading: ProgressView().controlSize(.small)
                        case .unsupported, .unknown: Text("Not available").foregroundStyle(.orange)
                        }
                    }
                }
                Text("Nib listens with the dictation model that is part of macOS. It runs on this Mac and takes no memory while you're silent. Commands work in Dutch and English in every language.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            SpeechEngineSection(module: module, settings: settings)
            PilotWordsSection(module: module)

            Section("Keys") {
                keyPicker("Hold to dictate", $settings.dictateKey, other: settings.commandKey)
                keyPicker("Hold to give a command", $settings.commandKey, other: settings.dictateKey)
                KeyboardShortcuts.Recorder("Type what you want:", name: .pilotQuickAsk)
                if settings.commandKey == .rightOption {
                    Toggle("The left ⌥ works too", isOn: $settings.leftOptionToo)
                }
                Toggle("Numbers stay on screen after a click", isOn: $settings.keepsNumbers)
                Toggle("While dictating, “paste the link” and “new line” do that", isOn: $settings.ordersInDictation)
                Text("Dictating and something to do in between? Hold ⌥ along with it, say it, and let go of ⌥. For example “paste the link I copied” or “delete the last sentence”.")
                    .font(.caption).foregroundStyle(.secondary)
                Text("Listening hands-free, say “dictate” to write in the field you are in and “stop dictating” for commands again. Holding the keys works then too. “Keep the numbers” leaves the numbers on screen and counts again when it changes, “hide the numbers” takes them away.")
                    .font(.caption).foregroundStyle(.secondary)
                Text("Tap the command key twice to listen hands-free, once to say yes to a question. Esc stops everything. Claude's Quick write uses right ⌘ and right ⌥ too: turn one of the two off, or choose other keys here.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Tasks") {
                Picker("Unless you say otherwise", selection: $settings.mode) {
                    ForEach(PilotMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Text(settings.mode.explanation).font(.caption).foregroundStyle(.secondary)
                Toggle("Count down before sending, deleting or merging", isOn: $settings.askFirst)
                Text("Paying, ordering and signing always wait for your yes, and so does anything hard to undo that you didn't ask for. Passwords and privacy settings Nib leaves to you.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Show the plan of a task first", isOn: $settings.plansFirst)
                Toggle("Nib flies along over the screen", isOn: $settings.showsCompanion)
                Toggle("Read answers aloud", isOn: $settings.speaks)
            }

            PilotWorkSection(module: module)

            Section("Models on this Mac") {
                Picker("Tasks, questions and writing", selection: thinker) {
                    Text("Automatic").tag("automatic")
                    Text("Off").tag("off")
                    ForEach(models) { Text($0.shortName).tag($0.id) }
                    if case .llama(let id) = settings.thinker, !models.contains(where: { $0.id == id }) { Text(LlamaModel(id: id).shortName).tag(id) }
                }
                if settings.thinker == .automatic { Text(automatic).font(.caption).foregroundStyle(hasModel ? Color.secondary : Color.orange) }
                Picker("Finding icons without a name", selection: pointer) {
                    Text("Automatic").tag("automatic")
                    Text("Off").tag("off")
                    ForEach(models) { Text($0.shortName).tag($0.id) }
                    if case .llama(let id) = settings.pointer, !models.contains(where: { $0.id == id }) { Text(LlamaModel(id: id).shortName).tag(id) }
                }
                Picker("A model stays ready for", selection: $settings.stay) {
                    ForEach(LocalReasoner.Stay.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Toggle("Tidy up dictated text with a model", isOn: $settings.tidy).disabled(settings.thinker == .off)
                Text("Simple commands need no model. Otherwise one is loaded when a sentence calls for it. While it is ready, Nib starts sooner; when macOS runs short of memory it leaves early. Get models in the Llama app; for this Mac with \(Int(ModelAdvice.memoryOfThisMac.rounded())) GB:")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(advice) { pick in
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(pick.name)
                            Text("\(pick.size.formatted()) GB. \(pick.note)").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if models.contains(where: { ModelAdvice.pick(for: $0.id, job: .tasks) == pick || ModelAdvice.pick(for: $0.id, job: .pointing) == pick }) {
                            Text("You have it").foregroundStyle(.secondary)
                        } else {
                            Button("Copy name") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(pick.repo, forType: .string)
                            }
                            .help("Copies “\(pick.repo)”, to look it up in the Llama app")
                        }
                    }
                }
            }

            Section("Screen picture") {
                Toggle("Look at a picture of the window when an app doesn't name its buttons", isOn: $settings.lookAtScreen)
                if settings.lookAtScreen {
                    LabeledContent("Screen recording") {
                        if module.permissions?.isScreenRecordingAllowed == true {
                            Text("Allowed").foregroundStyle(.secondary)
                        } else {
                            Button("Allow…") { module.permissions?.requestScreenRecording() }
                        }
                    }
                }
                Text("Optional. The picture is read on this Mac and not kept.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            module.permissions?.refresh()
            module.refreshLanguage()
            appleProblem = LocalReasoner.appleModelProblem
            microphones = MicrophoneFeed.devices()
        }
        .task {
            if let probe = await LlamaServer.probe(), LocalReasoner.isLocal(probe.url) { models = probe.models }
        }
        .onChange(of: settings.language) { module.refreshLanguage() }
        .task(id: "\(settings.language) \(settings.bothLanguages)") {
            guard settings.bothLanguages, let locale = settings.otherLanguage else { return }
            otherState = await SpeechListener.state(of: locale)
        }
        .onChange(of: settings.showsCompanion) { module.applyCompanion() }
        .onChange(of: settings.stay) {
            module.reasoner.stay = settings.stay
            module.speech.stay = settings.stay
        }
        .onChange(of: settings.dictateKey) { module.applyKeys() }
        .onChange(of: settings.commandKey) { module.applyKeys() }
    }

    private func keyPicker(_ title: String, _ selection: Binding<HoldKey>, other: HoldKey) -> some View {
        Picker(title, selection: selection) {
            ForEach(HoldKey.allCases.filter { $0 != .leftOption && ($0 == .none || $0 != other) }) { Text($0.title).tag($0) }
        }
    }

    private var thinker: Binding<String> {
        Binding(get: { settings.thinker.stored }, set: { settings.thinker = LocalReasoner.Choice(stored: $0) })
    }
    private var pointer: Binding<String> {
        Binding(get: { settings.pointer.stored }, set: { settings.pointer = LocalReasoner.Choice(stored: $0) })
    }
}

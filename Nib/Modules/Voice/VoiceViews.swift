import SwiftUI

/// The Voice section: what the keys do, what is waiting to happen, and what was done.
struct VoicePanelView: View {
    let module: VoiceModule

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
            HStack(alignment: .top, spacing: Spacing.m) {
                examples.frame(width: 262, alignment: .leading)
                ScrollView { activity }.scrollIndicators(.never)
            }
            .padding(.top, Spacing.xs)
        }
        .sectionPadding()
        .onAppear {
            module.permissions?.refresh()
            module.refreshLanguage()
        }
    }

    // MARK: Top bar

    private var topBar: some View {
        SectionTopBar {
            switch module.mode {
            case .idle:
                SectionState(text: problem == nil ? "Ready" : "Not ready yet", tone: problem == nil ? .good : .attention, detail: module.settings.languageName)
            case .dictating: SectionState(text: "Dictating", tone: .live)
            case .commanding: SectionState(text: "Listening", tone: .live)
            case .handsFree: SectionState(text: "Listening hands-free", tone: .live, detail: "stops after 3 quiet minutes")
            }
        } actions: {
            SectionButton(title: module.mode == .handsFree ? "Stop listening" : "Listen hands-free",
                          systemImage: module.mode == .handsFree ? "stop.fill" : "waveform", prominent: true) {
                NotificationCenter.default.post(name: .nibClosePanel, object: nil)
                module.toggleHandsFree()
            }
            .disabled(problem != nil)
        }
    }

    private struct Problem {
        var text: String
        var button: String
        var action: () -> Void
    }

    /// The first thing that keeps Voice from working, with the button that fixes it.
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

    // MARK: Examples

    private var examples: some View {
        VStack(alignment: .leading, spacing: 5) {
            keyRow(module.settings.dictateKey, "Hold to dictate")
            keyRow(module.settings.commandKey, "Hold to give a command")
            keyRow(module.settings.commandKey, "Tap twice: hands-free")
            Text("You can say").font(.caption).foregroundStyle(.white.opacity(0.55)).padding(.top, 6)
            ForEach(Self.phrases(dutch: module.settings.speaksDutch), id: \.self) { phrase in
                Text("“\(phrase)”").font(.system(size: 12)).foregroundStyle(.white.opacity(0.85)).lineLimit(1).minimumScaleFactor(0.85)
            }
        }
    }

    private func keyRow(_ key: HoldKey, _ text: String) -> some View {
        HStack(spacing: Spacing.s) {
            Text(key.title)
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
        dutch ? ["Druk op approve", "Klik op het vinkje bij rapport", "Klik om half vier op opslaan", "Geef toestemming om te mergen als dit gevraagd wordt",
                 "Muis naar links", "Scroll omlaag", "Toon nummers", "Vertaal dit naar het Engels"]
            : ["Press approve", "Click the checkbox beside report", "Click save at half past three", "Approve it when it asks to merge",
               "Mouse left", "Scroll down", "Show numbers", "Translate this to Dutch"]
    }

    // MARK: Waiting and done

    private var activity: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !module.waiting.isEmpty {
                heading("Waiting")
                ForEach(module.waiting.orders) { order in
                    WaitingRow(symbol: "checkmark.seal", title: "Approve “\(order.order.topic)” in \(order.appName)",
                               detail: "\(order.usesLeft == 1 ? "Once" : "Up to \(order.usesLeft) times"), until \(order.until.formatted(date: .omitted, time: .shortened))") {
                        module.waiting.remove(order.id)
                    }
                }
                ForEach(module.waiting.scheduled) { command in
                    WaitingRow(symbol: "clock", title: command.spoken,
                               detail: "\(command.date.formatted(date: Calendar.current.isDateInToday(command.date) ? .omitted : .abbreviated, time: .shortened)) in \(command.appName). The Mac must be awake and unlocked.") {
                        module.waiting.remove(command.id)
                    }
                }
            }
            if module.log.isEmpty {
                if module.waiting.isEmpty {
                    Text("What you say and what Nib does with it shows here. It's gone when Nib quits, and nothing leaves this Mac.")
                        .font(.system(size: 12)).foregroundStyle(.white.opacity(0.5)).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                HStack {
                    heading("Done")
                    Spacer(minLength: 0)
                    Button("Clear") { module.clearLog() }.buttonStyle(.plain).font(.caption).foregroundStyle(.white.opacity(0.55))
                }
                ForEach(module.log) { entry in
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                        Circle().fill(entry.tone.color).frame(width: 6, height: 6)
                        VStack(alignment: .leading, spacing: 1) {
                            if !entry.spoken.isEmpty { Text(entry.spoken).foregroundStyle(.white.opacity(0.9)).lineLimit(2) }
                            Text(entry.result).foregroundStyle(.white.opacity(0.55)).lineLimit(2)
                        }
                        Spacer(minLength: 0)
                        Text(entry.date.formatted(date: .omitted, time: .shortened)).monospacedDigit().foregroundStyle(.white.opacity(0.4))
                    }
                    .font(.system(size: 12))
                    .textSelection(.enabled)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.white.opacity(0.55))
    }
}

private struct WaitingRow: View {
    let symbol: String
    let title: String
    let detail: String
    let remove: () -> Void

    var body: some View {
        HStack(spacing: Spacing.s) {
            Image(systemName: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(NibColor.lilac).frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.9)).lineLimit(2)
                Text(detail).font(.system(size: 11)).foregroundStyle(.white.opacity(0.5)).lineLimit(2)
            }
            Spacer(minLength: 0)
            SectionIconButton(systemImage: "xmark", help: "Don't do this", action: remove)
        }
        .padding(.horizontal, Spacing.s)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: Radius.row).fill(Color.white.opacity(0.06)))
    }
}

// MARK: - Settings

struct VoiceSettingsView: View {
    let module: VoiceModule
    @Bindable var settings: VoiceSettings
    @State private var models: [LlamaModel] = []
    @State private var appleProblem: String?

    /// Small models known to point well, for people who look for one.
    static let suggestions: [(name: String, repo: String, note: String)] = [
        ("Deixis 0.8B", "eschatialabs/Deixis-0.8B-GGUF", "about 1 GB in memory, says so when it doesn't see the thing"),
        ("Holo 3.1 4B", "Hcompany/Holo-3.1-4B-GGUF", "about 3.5 GB in memory, points better and can also write"),
    ]

    var body: some View {
        Form {
            Section("Speech") {
                Picker("Language", selection: $settings.language) {
                    ForEach(VoiceSettings.languages, id: \.id) { Text($0.name).tag($0.id) }
                }
                LabeledContent("Speech model") {
                    switch module.languageState {
                    case .ready: Text("On this Mac").foregroundStyle(.secondary)
                    case .downloading: ProgressView().controlSize(.small)
                    case .missing: Button("Get from Apple") { module.downloadLanguage() }
                    case .unsupported: Text("Not available for this language").foregroundStyle(.orange)
                    case .unknown: Text("Checking…").foregroundStyle(.secondary)
                    }
                }
                if let error = module.lastError { Text(error).font(.caption).foregroundStyle(.orange) }
                Text("Nib uses the dictation model that is part of macOS. It runs on this Mac and takes no memory while you're silent. Commands work in Dutch and English in every language.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Keys") {
                keyPicker("Hold to dictate", $settings.dictateKey, other: settings.commandKey)
                keyPicker("Hold to give a command", $settings.commandKey, other: settings.dictateKey)
                Text("Tap the command key twice to listen hands-free, once to say yes to a question. Esc stops everything. Claude's Quick write uses right ⌘ and right ⌥ too: turn one of the two off, or choose other keys here.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Care") {
                Toggle("Count down before sending, deleting, paying or merging", isOn: $settings.askFirst)
                Text("When Nib had to guess which button you meant, it always shows it first and waits for your yes.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Models on demand") {
                Picker("Loose wording and writing", selection: thinker) {
                    Text("Apple's built-in model").tag("automatic")
                    Text("Off").tag("off")
                    ForEach(models) { Text($0.shortName).tag($0.id) }
                    if case .llama(let id) = settings.thinker, !models.contains(where: { $0.id == id }) { Text(LlamaModel(id: id).shortName).tag(id) }
                }
                if let appleProblem, settings.thinker == .automatic {
                    Text(appleProblem).font(.caption).foregroundStyle(.orange)
                }
                Toggle("Tidy up dictated text with this model", isOn: $settings.tidy).disabled(settings.thinker == .off)
                Picker("Finding icons without a name", selection: pointer) {
                    Text("Off").tag("off")
                    ForEach(models) { Text($0.shortName).tag($0.id) }
                    if case .llama(let id) = settings.pointer, !models.contains(where: { $0.id == id }) { Text(LlamaModel(id: id).shortName).tag(id) }
                }
                Text("Ordinary commands need no model at all. One of these is only loaded when a sentence calls for it, and leaves memory again after 5 minutes. The list shows the models in your Llama app; finding icons needs one that can see pictures:")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(Self.suggestions, id: \.repo) { suggestion in
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(suggestion.name)
                            Text(suggestion.note).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Copy name") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(suggestion.repo, forType: .string)
                        }
                        .help("Copies “\(suggestion.repo)”, to look it up in the Llama app")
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
        }
        .task {
            if let probe = await LlamaServer.probe(), LocalReasoner.isLocal(probe.url) { models = probe.models }
        }
        .onChange(of: settings.language) { module.refreshLanguage() }
        .onChange(of: settings.dictateKey) { module.applyKeys() }
        .onChange(of: settings.commandKey) { module.applyKeys() }
    }

    private func keyPicker(_ title: String, _ selection: Binding<HoldKey>, other: HoldKey) -> some View {
        Picker(title, selection: selection) {
            ForEach(HoldKey.allCases.filter { $0 == .none || $0 != other }) { Text($0.title).tag($0) }
        }
    }

    private var thinker: Binding<String> {
        Binding(get: { settings.thinker.stored }, set: { settings.thinker = LocalReasoner.Choice(stored: $0) })
    }
    private var pointer: Binding<String> {
        Binding(get: { settings.pointer.stored }, set: { settings.pointer = LocalReasoner.Choice(stored: $0) })
    }
}

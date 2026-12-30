import SwiftUI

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

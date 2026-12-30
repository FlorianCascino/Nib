import SwiftUI

/// Your own names and terms. One field to add them; a click on a word opens the rest.
struct PilotWordsSection: View {
    let module: PilotModule
    @State private var draft = ""
    @State private var opened: UUID?
    init(module: PilotModule, startsOpen: UUID? = nil) { self.module = module; _opened = State(initialValue: startsOpen) }
    @FocusState private var isAdding: Bool

    private var isDutch: Bool { module.settings.speaksDutch }

    var body: some View {
        Section {
            HStack(spacing: Spacing.s) {
                TextField("Add a word or name", text: $draft, prompt: Text("Add a word or name"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.leading)
                    .focused($isAdding)
                    .onSubmit(add)
                Button("Add", action: add).disabled(WordList.split(draft).isEmpty)
            }
            ForEach(module.store.words) { entry in
                PilotWordRow(entry: entry, isDutch: isDutch, isOpen: opened == entry.id,
                             toggle: { opened = opened == entry.id ? nil : entry.id },
                             change: { module.store.change(word: entry.id, to: $0, heard: $1) },
                             remove: { module.store.remove(word: entry.id) })
            }
        } header: {
            Text("Your words")
        } footer: {
            Text(isDutch
                ? "Nib luistert extra naar deze woorden. Meer tegelijk kan met komma's ertussen. Gaat er toch een fout, klik dan op het woord en vul in wat Nib ervan maakte, of zeg meteen: “nee, het is Deloitte, niet de lojte”."
                : "Nib listens for these. Add several at once with commas in between. Does one still go wrong? Click it and fill in what Nib made of it, or say right away: “no, it's Deloitte, not de lojte”.")
                .font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func add() {
        // Backwards, because the newest goes on top: a list keeps its order.
        for word in WordList.split(draft).reversed() { module.store.learn(word) }
        draft = ""
        isAdding = true
    }
}

/// One word. It gets a copy and hands back changes, so a row that is removed is never read.
private struct PilotWordRow: View {
    let entry: SpokenWord
    let isDutch: Bool
    let isOpen: Bool
    let toggle: () -> Void
    let change: (String, [String]) -> Void
    let remove: () -> Void
    @State private var word = ""
    @State private var heard = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(spacing: Spacing.s) {
                Button(action: toggle) {
                    HStack(spacing: Spacing.s) {
                        Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary).rotationEffect(.degrees(isOpen ? 90 : 0))
                        Text(entry.word)
                        if !isOpen, !entry.heard.isEmpty {
                            Text((isDutch ? "ook voor " : "also for ") + entry.heard.map { "“\($0)”" }.joined(separator: ", ")).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(isOpen ? "Closes it" : "Change it, or say what Nib hears instead")
                Button(action: remove) { Image(systemName: "xmark") }
                    .buttonStyle(.borderless).help("Forget this word").accessibilityLabel("Forget \(entry.word)")
            }
            if isOpen { fields }
        }
    }

    private var fields: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Spacing.m, verticalSpacing: Spacing.s) {
            GridRow {
                Text(isDutch ? "Zo schrijf je het" : "Write it as").foregroundStyle(.secondary)
                field($word, prompt: "Deloitte")
            }
            GridRow {
                Text(isDutch ? "Nib hoort soms" : "Nib sometimes hears").foregroundStyle(.secondary)
                field($heard, prompt: isDutch ? "de lojte, dolwat" : "de lojte, dell it")
            }
        }
        .padding(.leading, Spacing.m)
        .onAppear(perform: fill)
        // Corrected by voice while it is open.
        .onChange(of: entry, fill)
        // Closing the row or Settings keeps what was typed.
        .onDisappear(perform: keep)
    }

    private func field(_ text: Binding<String>, prompt: String) -> some View {
        TextField(prompt, text: text, prompt: Text(prompt))
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.leading)
            .onSubmit {
                keep()
                toggle()
            }
    }

    private func fill() { (word, heard) = (entry.word, entry.heard.joined(separator: ", ")) }

    private func keep() { change(word, WordList.split(heard)) }
}

/// Six sentences read aloud once. Every speech model on this Mac then writes them down, and
/// Nib counts the mistakes. The sound stays in memory and is gone afterwards.
@MainActor
@Observable
final class SpeechTest {
    struct Result: Equatable {
        var text: String
        var wrong: Int
        var words: Int
        var seconds: Double
    }

    enum State: Equatable {
        case idle, reading
        /// The name of the model that is writing them down.
        case comparing(String)
        case done
    }

    private(set) var state = State.idle
    private(set) var index = 0
    private(set) var heard = ""
    private(set) var results: [SpeechEngine: [Result]] = [:]
    private(set) var problem: String?
    private(set) var sentences: [String] = []

    @ObservationIgnored private let listener = SpeechListener()
    @ObservationIgnored private var lastWord = ContinuousClock.now
    @ObservationIgnored private var goesOn = false
    @ObservationIgnored private var task: Task<Void, Never>?

    var isRunning: Bool { state != .idle && state != .done }

    /// "Read it": for who stops halfway a sentence.
    func next() { goesOn = true }

    func begin(settings: PilotSettings, words: [SpokenWord], speech: SpeechEngines) {
        guard !isRunning else { return }
        (results, problem, index, heard) = ([:], nil, 0, "")
        let own = settings.speaksDutch ? SpeechScore.dutch : SpeechScore.english, other = settings.speaksDutch ? SpeechScore.english : SpeechScore.dutch
        // Two languages mixed: then the test is too. Not the same sentences twice.
        sentences = settings.otherLocale == nil ? Array(own.prefix(6)) : Array(own.prefix(4)) + Array(other[4..<6])
        listener.expects = .text
        state = .reading
        task = Task { [weak self] in
            await self?.run(settings, words, speech)
            guard let self, self.state != .idle else { return }
            self.state = self.results.isEmpty ? .idle : .done
        }
    }

    func cancel() {
        task?.cancel()
        state = .idle
        Task { [listener] in await listener.cancel() }
    }

    private func run(_ settings: PilotSettings, _ words: [SpokenWord], _ speech: SpeechEngines) async {
        var sounds: [(sentence: String, wav: Data)] = []
        for (place, sentence) in sentences.enumerated() {
            (index, heard, goesOn) = (place, "", false)
            do {
                try await listener.start(locale: settings.locale, second: settings.otherLocale, hints: words.map(\.word), handsFree: false, microphone: settings.microphone, records: true) { [weak self] update in
                    guard let self, update.text != self.heard else { return }
                    (self.heard, self.lastWord) = (update.text, .now)
                }
            } catch {
                problem = error.localizedDescription
                return
            }
            await waitForEnd(of: sentence)
            guard !Task.isCancelled else { return }
            let clock = ContinuousClock(), start = clock.now
            let text = await listener.finish()
            let time = clock.now - start
            guard !Task.isCancelled else { return }
            guard !text.isEmpty, let wav = listener.takeRecording()?.wav() else {
                problem = "Nothing was heard. Is this the right microphone?"
                return
            }
            sounds.append((sentence, wav))
            results[.system, default: []].append(Self.result(text, sentence, time))
        }
        await speech.refresh()
        for choice in speech.choices where choice.engine != .system {
            if case .missing = choice.state { continue }
            state = .comparing(choice.name)
            let wasThere = await speech.isReady(choice.engine)
            guard await speech.prepare(choice.engine), !Task.isCancelled else {
                if Task.isCancelled { return }
                problem = "\(choice.name) couldn't be tried. \(speech.problem ?? "")"
                continue
            }
            var list: [Result] = []
            for sound in sounds {
                let clock = ContinuousClock(), start = clock.now
                let text = await speech.transcribe(sound.wav, with: choice.engine, within: 40) ?? ""
                guard !Task.isCancelled else { return }
                list.append(Self.result(text, sound.sentence, clock.now - start))
            }
            results[choice.engine] = list
            // One at a time: together they may not fit.
            if !wasThere, choice.engine != settings.speech { await speech.release(choice.engine) }
        }
    }

    /// Goes on by itself when the sentence was read and it is quiet.
    private func waitForEnd(of sentence: String) async {
        let count = SpokenText.words(sentence).count
        lastWord = .now
        while !Task.isCancelled, !goesOn {
            try? await Task.sleep(for: .milliseconds(100))
            let quiet = ContinuousClock.now - lastWord, said = SpokenText.words(heard).count
            if said * 10 >= count * 7, quiet > .milliseconds(1200) { return }
            if said > 0, quiet > .seconds(6) { return }
        }
    }

    private static func result(_ text: String, _ sentence: String, _ time: Duration) -> Result {
        let score = SpeechScore.errors(text, against: sentence)
        return Result(text: text, wrong: score.wrong, words: score.of, seconds: Double(time.components.seconds) + Double(time.components.attoseconds) / 1e18)
    }

    var best: SpeechEngine? { state == .done ? SpeechEngine.best(results.mapValues { $0.reduce(0) { $0 + $1.wrong } }) : nil }

    /// "2 of 58 words wrong, 0.6 s a sentence"
    func summary(_ engine: SpeechEngine) -> String? {
        guard let list = results[engine], !list.isEmpty else { return nil }
        let wrong = list.reduce(0) { $0 + $1.wrong }, words = list.reduce(0) { $0 + $1.words }
        let time = list.reduce(0) { $0 + $1.seconds } / Double(list.count)
        return "\(wrong == 0 ? "Everything right" : "\(wrong) of \(words) words wrong"), \(time.formatted(.number.precision(.fractionLength(1)))) s a sentence"
    }
}

/// Every speech model on this Mac in one list: pick one, or read six sentences aloud and
/// see which one understands you best.
struct SpeechEngineSection: View {
    let module: PilotModule
    @Bindable var settings: PilotSettings
    @State private var test = SpeechTest()

    var body: some View {
        Section("Who writes down what you say") {
            ForEach(choices) { row($0) }
            if test.isRunning { reading } else {
                HStack {
                    Text(verdict).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(test.state == .done ? "Test again" : "Test with my voice") { test.begin(settings: settings, words: module.store.words, speech: module.speech) }
                        .disabled(module.mode != .idle)
                }
            }
            if let problem = test.problem ?? module.speech.problem { Text(problem).font(.caption).foregroundStyle(.orange) }
            if test.state == .done { mistakes }
            if settings.speech != .system {
                Toggle("Also for what you ask, not only for dictating", isOn: $settings.speechForCommands)
                Text("It loads when you start talking and leaves after \(settings.stay.title.lowercased()) without work. Until it is there, macOS does the work. Commands while listening hands-free always go through macOS, because that answers at once.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .task {
            // What is loaded changes outside Nib too.
            while !Task.isCancelled {
                await module.speech.refresh()
                try? await Task.sleep(for: .seconds(4))
            }
        }
        .onDisappear { test.cancel() }
    }

    private var choices: [SpeechEngines.Choice] {
        var all = module.speech.choices
        // Chosen before, and gone since.
        if case .llama(let id) = settings.speech, !all.isEmpty, !all.contains(where: { $0.engine == settings.speech }) {
            all.append(.init(engine: settings.speech, name: LlamaModel(id: id).shortName, origin: "In the Llama app", state: .missing("The Llama app doesn't have it now, or isn't running. macOS does the work.")))
        }
        return all
    }

    private func row(_ choice: SpeechEngines.Choice) -> some View {
        let isChosen = settings.speech == choice.engine
        var missing: String?
        if case .missing(let text) = choice.state { missing = text }
        return Button { choose(choice.engine) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: isChosen ? "largecircle.fill.circle" : "circle").foregroundStyle(isChosen ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(choice.name)
                        if test.best == choice.engine { Text("Best for you").font(.caption).foregroundStyle(StatusTone.good.color) }
                    }
                    Text(test.summary(choice.engine) ?? missing ?? about(choice)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                switch choice.state {
                case .loading: ProgressView().controlSize(.small)
                case .ready where choice.engine != .system: Text("Loaded").font(.caption).foregroundStyle(.secondary)
                default: EmptyView()
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(missing != nil && !isChosen)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private func about(_ choice: SpeechEngines.Choice) -> String {
        guard let bytes = choice.bytes, bytes > 0 else { return choice.origin }
        return "\(choice.origin), \(bytes.formatted(.byteCount(style: .file)))"
    }

    private func choose(_ engine: SpeechEngine) {
        let before = settings.speech
        settings.speech = engine
        module.speech.warm(engine)
        if before != engine { Task { await module.speech.release(before) } }
    }

    private var reading: some View {
        HStack(alignment: .firstTextBaseline) {
            if case .comparing(let name) = test.state {
                ProgressView().controlSize(.small)
                Text("\(name) is writing them down…").foregroundStyle(.secondary)
            } else if test.sentences.indices.contains(test.index) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Read aloud, \(test.index + 1) of \(test.sentences.count)").font(.caption).foregroundStyle(.secondary)
                    Text(test.sentences[test.index]).font(.title3).fixedSize(horizontal: false, vertical: true)
                    Text(test.heard.isEmpty ? "Listening…" : test.heard).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            if test.state == .reading { Button("Next") { test.next() } }
            Button("Stop") { test.cancel() }
        }
    }

    private var verdict: String {
        guard test.state == .done, let best = test.best else { return "Six sentences to read aloud, half a minute. Every model on this Mac then writes them down, and Nib counts the mistakes." }
        guard test.results.count > 1 else { return "Only macOS could be tried. Models from Murmur or the Llama app show up here by themselves." }
        let name = choices.first { $0.engine == best }?.name ?? "macOS"
        if settings.speech == best { return "\(name) does best with your voice, and that is the one you use." }
        return "\(name) does best with your voice. Click it to use it."
    }

    /// Where they went wrong, sentence by sentence.
    private var mistakes: some View {
        DisclosureGroup("What each one wrote") {
            ForEach(test.sentences.indices, id: \.self) { index in
                VStack(alignment: .leading, spacing: 2) {
                    Text(test.sentences[index])
                    ForEach(choices) { choice in
                        if let result = test.results[choice.engine]?[safe: index] {
                            Text("\(choice.name): \(result.wrong == 0 ? "right" : result.text)").font(.caption).foregroundStyle(result.wrong == 0 ? Color.secondary : Color.orange)
                        }
                    }
                }
            }
        }
    }
}

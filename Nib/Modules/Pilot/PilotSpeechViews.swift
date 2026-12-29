import SwiftUI

/// Your own names and terms, and what was heard instead of them.
struct PilotWordsSection: View {
    let module: PilotModule
    @State private var word = ""
    @State private var heard = ""

    var body: some View {
        Section("Your words") {
            HStack {
                TextField("Word or name", text: $word, prompt: Text("Deloitte"))
                TextField("Heard as", text: $heard, prompt: Text("de lojte, optional"))
                Button("Add", action: add).disabled(word.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .labelsHidden()
            .onSubmit(add)
            ForEach(module.store.words) { entry in
                LabeledContent {
                    Button { module.store.remove(word: entry.id) } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).help("Forget this word")
                } label: {
                    Text(entry.word)
                    if !entry.heard.isEmpty { Text("Instead of " + entry.heard.map { "“\($0)”" }.joined(separator: ", ")) }
                }
            }
            Text(module.settings.speaksDutch
                ? "Nib luistert extra naar deze woorden en zet ze goed. Je kunt het ook zeggen, direct nadat het fout ging: “nee, het is Deloitte, niet de lojte”."
                : "Nib listens for these and puts them right. You can also say it, just after it went wrong: “no, it's Deloitte, not de lojte”.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func add() {
        let word = word.trimmingCharacters(in: .whitespaces), heard = heard.trimmingCharacters(in: .whitespaces)
        guard !word.isEmpty else { return }
        module.store.learn(word, heard: heard.isEmpty ? nil : heard)
        (self.word, self.heard) = ("", "")
    }
}

/// Reads ten sentences with you and counts what each speech model gets wrong. The sound
/// stays in memory and is gone after each sentence.
@MainActor
@Observable
final class SpeechComparison {
    struct Result: Equatable {
        var text: String
        var wrong: Int
        var words: Int
        var seconds: Double
    }

    enum State: Equatable { case idle, listening, working }

    private(set) var state = State.idle
    private(set) var index = 0
    private(set) var system: [Result] = []
    private(set) var murmur: [Result] = []
    private(set) var problem: String?
    let sentences: [String]

    @ObservationIgnored private let listener = SpeechListener()
    @ObservationIgnored private let settings: PilotSettings
    @ObservationIgnored private let words: [SpokenWord]

    init(settings: PilotSettings, words: [SpokenWord]) {
        self.settings = settings
        self.words = words
        sentences = settings.speaksDutch ? SpeechScore.dutch : SpeechScore.english
    }

    var isDone: Bool { index >= sentences.count }

    func start() async {
        guard state == .idle, !isDone else { return }
        problem = nil
        state = .listening
        do {
            try await listener.start(locale: settings.locale, hints: words.map(\.word), handsFree: false, microphone: settings.microphone, records: true) { _ in }
        } catch {
            problem = error.localizedDescription
            state = .idle
        }
    }

    func stop() async {
        guard state == .listening else { return }
        state = .working
        defer { state = .idle }
        let sentence = sentences[index]
        let clock = ContinuousClock()
        let start = clock.now
        let heard = await listener.finish().text
        let first = clock.now
        guard !heard.isEmpty, let wav = listener.takeRecording()?.wav() else {
            problem = "Nothing was heard. Try again a little louder."
            return
        }
        func result(_ text: String, _ time: Duration) -> Result {
            let score = SpeechScore.errors(text, against: sentence)
            return Result(text: text, wrong: score.wrong, words: score.of, seconds: Double(time.components.seconds) + Double(time.components.attoseconds) / 1e18)
        }
        if await MurmurSpeech.isReady(), let other = await MurmurSpeech.transcribe(wav, language: nil) {
            murmur.append(result(other, clock.now - first))
        }
        system.append(result(heard, first - start))
        index += 1
    }

    func cancel() async {
        await listener.cancel()
        _ = listener.takeRecording()
        state = .idle
    }

    /// "4 of 96 words wrong, 0.6 s"
    static func summary(_ results: [Result]) -> String {
        guard !results.isEmpty else { return "not tried" }
        let wrong = results.reduce(0) { $0 + $1.wrong }, words = results.reduce(0) { $0 + $1.words }
        let time = results.reduce(0) { $0 + $1.seconds } / Double(results.count)
        return "\(wrong) of \(words) words wrong, \(time.formatted(.number.precision(.fractionLength(1)))) s a sentence"
    }
}

struct SpeechComparisonSection: View {
    let module: PilotModule
    @State private var comparison: SpeechComparison?
    @State private var isMurmurReady: Bool?

    var body: some View {
        Section("Compare speech models") {
            if let comparison {
                if comparison.isDone {
                    Text(verdict(comparison))
                } else {
                    Text("Read aloud (\(comparison.index + 1) of \(comparison.sentences.count)):").font(.caption).foregroundStyle(.secondary)
                    Text("“\(comparison.sentences[comparison.index])”").font(.title3)
                }
                LabeledContent("macOS", value: SpeechComparison.summary(comparison.system))
                if let last = comparison.system.last { Text(last.text).font(.caption).foregroundStyle(.secondary) }
                LabeledContent("Murmur's model", value: isMurmurReady == false && comparison.murmur.isEmpty ? "not loaded" : SpeechComparison.summary(comparison.murmur))
                if let last = comparison.murmur.last { Text(last.text).font(.caption).foregroundStyle(.secondary) }
                if let problem = comparison.problem { Text(problem).font(.caption).foregroundStyle(.orange) }
                HStack {
                    switch comparison.state {
                    case .idle: if !comparison.isDone { Button("Start reading") { Task { await comparison.start() } } }
                    case .listening: Button("I've read it") { Task { await comparison.stop() } }
                    case .working: ProgressView().controlSize(.small)
                    }
                    Spacer()
                    Button(comparison.isDone ? "Close" : "Stop") {
                        Task { await comparison.cancel() }
                        self.comparison = nil
                    }
                }
            } else {
                HStack {
                    Text("Ten sentences to read aloud. Nib counts the mistakes of each model, with your voice and microphone.").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Begin") { comparison = SpeechComparison(settings: module.settings, words: module.store.words) }
                }
                if isMurmurReady == false {
                    Text("Murmur's speech model isn't loaded now, so only macOS can be tried. Start it in Murmur to compare the two.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .task(id: comparison == nil) { isMurmurReady = await MurmurSpeech.isReady() }
        .onDisappear { if let comparison { Task { await comparison.cancel() } } }
    }

    private func verdict(_ comparison: SpeechComparison) -> String {
        guard comparison.murmur.count == comparison.system.count else { return "Done. Only macOS could be tried on every sentence." }
        let system = comparison.system.reduce(0) { $0 + $1.wrong }, murmur = comparison.murmur.reduce(0) { $0 + $1.wrong }
        if abs(system - murmur) <= 2 { return "They do equally well with your voice. macOS is the quicker choice." }
        return system < murmur ? "macOS understands you better. Leave it as it is." : "Murmur's model understands you better. Turn on “Use Murmur's speech model” above."
    }
}

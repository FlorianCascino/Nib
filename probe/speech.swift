// Temporary: how two dictation models hear Dutch and English, word by word.
@preconcurrency import AVFoundation
import CoreMedia
import Speech

let sentences: [(String, String)] = [
    ("en", "I would like to make a proposal for the new homepage. It should be short and clear."),
    ("en", "Can you please write a short reply to Anna about the budget?"),
    ("en", "This paragraph explains how the design system works and why we need it."),
    ("en", "Build a dashboard that shows revenue per month, with a filter for each region."),
    ("en", "In this project we want to test the first version with five users."),
    ("nl", "Ik wil graag een voorstel maken voor de nieuwe homepage. Het moet kort en duidelijk zijn."),
    ("nl", "Kun je een korte reactie schrijven aan Anna over het budget?"),
    ("nl", "Deze alinea legt uit hoe het design system werkt en waarom we het nodig hebben."),
    ("nl", "Bouw een dashboard dat de omzet per maand laat zien, met een filter per regio."),
    ("nl", "In dit project willen we de eerste versie testen met vijf gebruikers."),
    ("nl", "Merge de pull request als alle checks groen zijn."),
    ("de", "Ich möchte gerne einen Vorschlag für die neue Startseite machen. Er soll kurz und klar sein."),
    ("de", "Kannst du bitte eine kurze Antwort an Anna über das Budget schreiben?"),
    ("de", "In diesem Projekt wollen wir die erste Version mit fünf Nutzern testen."),
    ("mix", "Ik heb de tekst nagekeken en hij is goed.|The next part is in English, so please keep it that way.|En nu gaan we weer verder in het Nederlands."),
    ("mix", "Write a landing page for our new product.|Zet daarna de afspraak in mijn agenda."),
]
let start = ContinuousClock.now
func stamp() -> Double { let d = ContinuousClock.now - start; return Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18 }
func out(_ s: String) { print(s); fflush(stdout) }
func run(_ tool: String, _ args: [String]) -> String {
    let p = Process(), pipe = Pipe(); p.executableURL = URL(filePath: tool); p.arguments = args; p.standardOutput = pipe
    try? p.run(); let d = pipe.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit(); return String(decoding: d, as: UTF8.self)
}
let voices = run("/usr/bin/say", ["-v", "?"]).split(separator: "\n").map(String.init)
func voice(_ code: String) -> String? { voices.first { $0.contains(code) && !$0.contains("Eddy") }.map { String($0.split(separator: "  ")[0]).replacing(/\s+[a-z]{2}_[A-Z]{2}.*/, with: "").trimmingCharacters(in: .whitespaces) } }
out("VOICES " + voices.filter { $0.contains("nl_") || $0.contains("en_US") }.joined(separator: " / "))
let dutchVoice = voice("nl_NL") ?? voice("nl_BE") ?? "Xander", englishVoice = voices.contains { $0.hasPrefix("Samantha") } ? "Samantha" : voice("en_US") ?? "Alex"
func make(_ id: String) -> DictationTranscriber {
    DictationTranscriber(locale: Locale(identifier: id), contentHints: [.shortForm], transcriptionOptions: [.punctuation], reportingOptions: [.volatileResults, .frequentFinalization], attributeOptions: [.audioTimeRange, .transcriptionConfidence])
}
out("MAX \(AssetInventory.maximumReservedLocales) RESERVED \(await AssetInventory.reservedLocales.map(\.identifier))")
out("SUPPORTED \(await DictationTranscriber.supportedLocales.map(\.identifier).sorted())")
out("INSTALLED \(await DictationTranscriber.installedLocales.map(\.identifier).sorted())")
out("SPEECHTRANSCRIBER \(SpeechTranscriber.isAvailable) \(await SpeechTranscriber.supportedLocales.map(\.identifier).sorted())")
for id in ["de_DE", "en_US"] {
    out("EQUIVALENT \(id) \(await DictationTranscriber.supportedLocale(equivalentTo: Locale(identifier: id))?.identifier ?? "none")")
    out("STATUS \(id) \(await AssetInventory.status(forModules: [make(id)]))")
    do { if let request = try await AssetInventory.assetInstallationRequest(supporting: [make(id)]) { try await request.downloadAndInstall() } } catch { out("INSTALL \(id) \(error)") }
    out("STATUS \(id) \(await AssetInventory.status(forModules: [make(id)])) at \(stamp())")
}
for (n, item) in sentences.enumerated() {
    let nl = make("de_DE"), en = make("en_US")
    guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [nl, en]) else { out("NOFORMAT"); break }
    // The sound, sentence by sentence with a short pause.
    var buffers: [AVAudioPCMBuffer] = []
    for (k, part) in item.1.split(separator: "|").enumerated() {
        let isDutch = item.0 == "nl" || (item.0 == "mix" && part.contains(/\b(ik|de|het|en|zet)\b/.ignoresCase()) && !part.contains(/\bthe\b|for our/.ignoresCase()))
        let file = URL(filePath: "/tmp/s\(n)-\(k).wav")
        _ = run("/usr/bin/say", ["-v", item.0 == "de" ? "Anna" : isDutch ? dutchVoice : englishVoice, "-o", file.path, "--data-format=LEI16@\(Int(format.sampleRate))", String(part)])
        let audio = try AVAudioFile(forReading: file, commonFormat: format.commonFormat, interleaved: format.isInterleaved)
        let size: AVAudioFrameCount = 1600
        while audio.framePosition < audio.length, let b = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: size) { try audio.read(into: b, frameCount: size); if b.frameLength == 0 { break }; buffers.append(b) }
        for _ in 0..<5 { let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: size)!; b.frameLength = size; buffers.append(b) }
    }
    let analyzer = SpeechAnalyzer(modules: [nl, en], options: .init(priority: .userInitiated, modelRetention: .lingering))
    let (stream, feed) = AsyncStream.makeStream(of: AnalyzerInput.self)
    let began = stamp()
    out("SENTENCE \(n) \(item.0) \(item.1)")
    func follow(_ one: DictationTranscriber, _ name: String) -> Task<Void, Never> {
        Task {
            do {
                for try await result in one.results {
                    let words = result.text.runs.map { r -> String in
                        let t = r.audioTimeRange, c = r.transcriptionConfidence
                        return "\(String(result.text[r.range].characters))|\(t.map { String(format: "%.2f-%.2f", $0.start.seconds, $0.end.seconds) } ?? "-")|\(c.map { String(format: "%.2f", $0) } ?? "-")"
                    }
                    out("R \(n) \(name) \(result.isFinal ? "F" : "v") \(String(format: "%.2f", stamp() - began)) [\(String(format: "%.2f-%.2f", result.range.start.seconds, result.range.end.seconds))] \(words.joined(separator: "~"))")
                }
            } catch { out("ERROR \(name) \(error)") }
        }
    }
    let a = follow(nl, "de"), b = follow(en, "en")
    try await analyzer.start(inputSequence: stream)
    for buffer in buffers {
        feed.yield(AnalyzerInput(buffer: buffer))
        try await Task.sleep(for: .milliseconds(Int(Double(buffer.frameLength) / format.sampleRate * 500)))
    }
    feed.finish()
    try await analyzer.finalizeAndFinishThroughEndOfInput()
    await a.value; await b.value
}
out("DONE \(stamp())")

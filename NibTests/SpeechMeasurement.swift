import AVFoundation
import Foundation
import Speech
import Testing
@testable import Nib

/// Temporary: how well macOS hears Dutch commands, with a synthetic voice.
@Suite struct SpeechMeasurement {
    static let phrases = [
        "Druk op approve", "Klik op het vinkje bij rapport", "Klik om half vier op opslaan", "Klik om kwart over drie op het vinkje",
        "Geef toestemming om te mergen als dit gevraagd wordt", "Muis naar links", "Scroll omlaag", "Toon nummers", "Vertaal dit naar het Engels",
        "Klik op het tweede vinkje", "Druk op enter", "Toets command S", "Open Safari", "Keur het goed", "Dubbelklik op het rapport",
        "Klik op merge pull request", "Typ hallo allemaal", "Muis naar opslaan", "Klik hier", "Druk op annuleren",
    ]

    @Test(.enabled(if: ProcessInfo.processInfo.environment["MEASURE"] != nil), .timeLimit(.minutes(8)))
    func dutch() async throws {
        let locale = Locale(identifier: "nl-NL")
        print("MEASURE state \(await SpeechListener.state(of: locale))")
        let ids = await DictationTranscriber.supportedLocales.map { $0.identifier(.bcp47) }.sorted()
        print("MEASURE dictation locales \(ids.count): \(ids.joined(separator: " "))")
        let other = await SpeechTranscriber.supportedLocales.map { $0.identifier(.bcp47) }.sorted()
        print("MEASURE speech available \(SpeechTranscriber.isAvailable) locales \(other.count): \(other.joined(separator: " "))")
        let old = SFSpeechRecognizer(locale: locale)
        print("MEASURE SFSpeech nl on device \(old?.supportsOnDeviceRecognition == true) available \(old?.isAvailable == true)")
        try await SpeechListener.download(locale)
        print("MEASURE after download \(await SpeechListener.state(of: locale))")
        for hinted in [false, true] {
            var understood = 0
            for phrase in Self.phrases {
                let started = Date.now
                let heard = try await hear(phrase, locale: locale, hints: hinted ? VoiceModule.commandWords + ["Approve", "Rapport", "Opslaan", "Annuleren", "Merge pull request", "Safari"] : [])
                let want = CommandParser(apps: ["Safari"]).parse(phrase), got = CommandParser(apps: ["Safari"]).parse(heard)
                let same = want == got
                if same { understood += 1 }
                print("MEASURE \(hinted ? "hints" : "plain") \(same ? "OK" : "--") | \(phrase) | \(heard) | \(String(format: "%.2f", Date.now.timeIntervalSince(started)))s")
            }
            print("MEASURE \(hinted ? "hints" : "plain") total \(understood)/\(Self.phrases.count)")
        }
    }

    private func hear(_ phrase: String, locale: Locale, hints: [String]) async throws -> String {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).aiff")
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-v", "Xander", "-o", url.path, phrase]
        try say.run()
        say.waitUntilExit()
        let transcriber = SpeechListener.transcriber(for: locale)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        if !hints.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings[.general] = hints
            try await analyzer.setContext(context)
        }
        let results = Task {
            var text = ""
            for try await result in transcriber.results where result.isFinal { text = SpeechListener.joined(text, String(result.text.characters)) }
            return text
        }
        if let last = try await analyzer.analyzeSequence(from: AVAudioFile(forReading: url)) { try await analyzer.finalizeAndFinish(through: last) } else { await analyzer.cancelAndFinishNow() }
        return try await results.value
    }
}

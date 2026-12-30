@preconcurrency import AVFoundation
import CoreAudio
import Speech

/// Turns speech into text with the dictation model that is part of macOS. It runs on this
/// Mac only (`DictationTranscriber` has no online mode), costs no memory while nobody
/// talks, and is the one built-in recogniser that knows Dutch.
@MainActor
final class SpeechListener {
    enum Failure: LocalizedError, Equatable {
        case languageUnsupported, languageMissing, noMicrophone

        var errorDescription: String? {
            switch self {
            case .languageUnsupported: "macOS can't recognise this language on the Mac itself."
            case .languageMissing: "The speech model for this language isn't on this Mac yet. Get it in Nib's Pilot section."
            case .noMicrophone: "No microphone found."
            }
        }
    }

    struct Update: Equatable, Sendable {
        /// Everything heard and settled since the last `isPhraseDone`.
        var text: String
        /// In hands-free listening: a pause ended this phrase.
        var isPhraseDone: Bool
    }

    private(set) var isRunning = false

    private var analyzer: SpeechAnalyzer?
    private var microphone: MicrophoneFeed?
    private var results: Task<Void, Error>?
    private var settled = ""
    private var pending = ""
    private var pause: Task<Void, Never>?
    /// A phrase is being settled: late results belong to it, not to the next one.
    private var isClosingPhrase = false
    private var generation = 0
    /// The same words in the other language, when that was asked for.
    private var other: Task<String, Never>?
    /// What was said, for a second model on this Mac. Only in memory.
    private(set) var recording: AudioRecording?

    /// Silence that ends a command while listening hands-free.
    static let commandPause: Duration = .milliseconds(750)
    /// The same for text: people stop to think in the middle of a sentence.
    static let textPause: Duration = .milliseconds(1400)
    var phrasePause = SpeechListener.commandPause

    /// - Parameters:
    ///   - hints: names on screen and command words, so the model prefers them.
    ///   - handsFree: report a finished phrase at every pause.
    ///   - second: another language to try at the same time, when it is on this Mac.
    ///   - records: keep the sound in memory for `recording`.
    func start(locale: Locale, second: Locale? = nil, hints: [String], handsFree: Bool, microphone device: String = "", records: Bool = false, onUpdate: @escaping (Update) -> Void) async throws {
        generation += 1
        let mine = generation
        if isRunning { await tearDown() }
        guard mine == generation else { return } // released already

        // The microphone opens first: what you say while the model wakes up waits in line.
        let microphone = MicrophoneFeed(device: device)
        try microphone.start()
        self.microphone = microphone
        recording = records ? AudioRecording() : nil
        isRunning = true

        let transcriber = Self.transcriber(for: await DictationTranscriber.supportedLocale(equivalentTo: locale) ?? locale)
        do {
            guard await AssetInventory.status(forModules: [transcriber]) == .installed else { throw Failure.languageMissing }
            var modules: [any SpeechModule] = [transcriber]
            var extra: DictationTranscriber?
            if let second, let supported = await DictationTranscriber.supportedLocale(equivalentTo: second) {
                let one = Self.transcriber(for: supported)
                if await AssetInventory.status(forModules: [one]) == .installed, await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber, one]) != nil {
                    modules.append(one)
                    extra = one
                }
            }
            guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: modules) else { throw Failure.languageUnsupported }
            // Lingering: the model stays ready for the next sentence and macOS drops it after a while.
            let analyzer = SpeechAnalyzer(modules: modules, options: .init(priority: .userInitiated, modelRetention: .lingering))
            if !hints.isEmpty {
                let context = AnalysisContext()
                context.contextualStrings[.general] = hints
                try await analyzer.setContext(context)
            }
            // Released or cancelled while the model was loading.
            guard mine == generation else {
                microphone.stop()
                return
            }
            self.analyzer = analyzer
            results = Task { [weak self] in
                for try await result in transcriber.results {
                    guard let self, mine == self.generation else { return }
                    self.receive(String(result.text.characters), isFinal: result.isFinal, handsFree: handsFree, onUpdate: onUpdate)
                }
            }
            if let extra {
                other = Task {
                    var settled = "", pending = ""
                    do {
                        for try await result in extra.results {
                            let text = String(result.text.characters)
                            if result.isFinal { settled = Self.joined(settled, text); pending = "" } else { pending = text }
                        }
                    } catch {} // the first language still counts
                    return Self.joined(settled, pending)
                }
            }
            try await analyzer.start(inputSequence: microphone.inputs(in: format, keeping: recording))
        } catch {
            if mine == generation { await cancel() }
            throw error
        }
    }

    private func receive(_ text: String, isFinal: Bool, handsFree: Bool, onUpdate: @escaping (Update) -> Void) {
        if isFinal {
            settled = Self.joined(settled, text)
            pending = ""
        } else {
            pending = text
        }
        guard !isClosingPhrase else { return }
        let heard = Self.joined(settled, pending)
        onUpdate(Update(text: heard, isPhraseDone: false))
        guard handsFree, !heard.isEmpty else { return }
        pause?.cancel()
        pause = Task { [weak self] in
            guard let wait = self?.phrasePause else { return }
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled, let self, self.isRunning else { return }
            // Settle what was said and wait for it to arrive, so it doesn't come back in
            // the next phrase.
            self.isClosingPhrase = true
            try? await self.analyzer?.finalize(through: nil)
            for _ in 0..<20 where !self.pending.isEmpty && !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(20))
            }
            self.isClosingPhrase = false
            guard !Task.isCancelled else { return }
            let phrase = Self.joined(self.settled, self.pending)
            self.settled = ""
            self.pending = ""
            if !phrase.isEmpty { onUpdate(Update(text: phrase, isPhraseDone: true)) }
        }
    }

    /// Everything said until now; listening goes on, and what follows counts by itself.
    func cut() async -> String {
        guard isRunning else { return "" }
        let mine = generation
        pause?.cancel()
        for _ in 0..<60 where analyzer == nil && mine == generation && isRunning {
            try? await Task.sleep(for: .milliseconds(50))
        }
        guard mine == generation, let analyzer else { return "" }
        isClosingPhrase = true
        try? await analyzer.finalize(through: nil)
        for _ in 0..<25 where !pending.isEmpty && mine == generation { try? await Task.sleep(for: .milliseconds(20)) }
        guard mine == generation else { return "" }
        isClosingPhrase = false
        let text = Self.joined(settled, pending)
        settled = ""
        pending = ""
        return text
    }

    /// Stops the microphone and returns everything that was said, also in the other
    /// language when that was asked for.
    func finish() async -> (text: String, other: String) {
        guard isRunning else {
            generation += 1 // it was still starting
            return ("", "")
        }
        let mine = generation
        pause?.cancel()
        microphone?.stop()
        // Released before the model was ready: wait for it rather than lose the sentence.
        for _ in 0..<60 where analyzer == nil && mine == generation && isRunning {
            try? await Task.sleep(for: .milliseconds(50))
        }
        if let analyzer {
            try? await analyzer.finalizeAndFinishThroughEndOfInput()
            _ = try? await results?.value
        }
        let second = await other?.value ?? ""
        guard mine == generation else { return ("", "") }
        let text = Self.joined(settled, pending)
        clear()
        return (text, second)
    }

    /// The sound of what was just said, once.
    func takeRecording() -> AudioRecording? {
        defer { recording = nil }
        return recording
    }

    /// The sound since the last time this was asked, while listening goes on.
    func takeSound() -> Data? { recording?.drain() }

    func cancel() async {
        generation += 1
        recording = nil
        if isRunning { await tearDown() }
    }

    private func tearDown() async {
        pause?.cancel()
        microphone?.stop()
        results?.cancel()
        other?.cancel()
        let analyzer = analyzer
        clear()
        await analyzer?.cancelAndFinishNow()
    }

    private func clear() {
        analyzer = nil
        microphone = nil
        results = nil
        other = nil
        pause = nil
        settled = ""
        pending = ""
        isClosingPhrase = false
        isRunning = false
    }

    /// More names to expect, e.g. once the screen has been read.
    func addHints(_ hints: [String]) async {
        guard let analyzer, !hints.isEmpty else { return }
        let context = AnalysisContext()
        context.contextualStrings[.general] = hints
        try? await analyzer.setContext(context)
    }

    nonisolated static func joined(_ first: String, _ second: String) -> String {
        let a = first.trimmingCharacters(in: .whitespaces), b = second.trimmingCharacters(in: .whitespaces)
        return a.isEmpty ? b : (b.isEmpty ? a : a + " " + b)
    }

    // MARK: Languages

    nonisolated static func transcriber(for locale: Locale) -> DictationTranscriber {
        DictationTranscriber(locale: locale, contentHints: [.shortForm], transcriptionOptions: [.punctuation],
                             reportingOptions: [.volatileResults, .frequentFinalization], attributeOptions: [])
    }

    enum LanguageState: Equatable { case unknown, unsupported, missing, downloading, ready }

    static func state(of locale: Locale) async -> LanguageState {
        guard let supported = await DictationTranscriber.supportedLocale(equivalentTo: locale) else { return .unsupported }
        switch await AssetInventory.status(forModules: [transcriber(for: supported)]) {
        case .installed: return .ready
        case .downloading: return .downloading
        case .supported: return .missing
        case .unsupported: return .unsupported
        @unknown default: return .unknown
        }
    }

    /// Asks macOS to fetch the language from Apple. Only ever after a click.
    static func download(_ locale: Locale) async throws {
        guard let supported = await DictationTranscriber.supportedLocale(equivalentTo: locale) else { throw Failure.languageUnsupported }
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber(for: supported)]) {
            try await request.downloadAndInstall()
        }
    }
}

/// The microphone as a stream of audio in the format the model wants. The audio callback
/// runs on its own thread, so nothing here belongs to the main actor.
nonisolated final class MicrophoneFeed: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let raw: AsyncStream<AVAudioPCMBuffer>
    private let continuation: AsyncStream<AVAudioPCMBuffer>.Continuation
    private var isStopped = false
    /// Empty: the one macOS uses.
    private let device: String

    /// Microphones that are connected now.
    static func devices() -> [(id: String, name: String)] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified).devices.map { ($0.uniqueID, $0.localizedName) }
    }

    /// The chosen microphone, when it is there; otherwise macOS's own choice stands.
    private func choose(for input: AVAudioInputNode) {
        guard !device.isEmpty, let unit = input.audioUnit else { return }
        var uid = device as CFString
        var id = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslateUIDToDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let status = withUnsafeMutablePointer(to: &uid) { pointer in
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, UInt32(MemoryLayout<CFString>.size), pointer, &size, &id)
        }
        guard status == noErr, id != kAudioObjectUnknown else { return }
        AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id, UInt32(MemoryLayout<AudioDeviceID>.size))
    }

    init(device: String = "") {
        self.device = device
        (raw, continuation) = AsyncStream.makeStream(of: AVAudioPCMBuffer.self, bufferingPolicy: .unbounded)
    }

    func start() throws {
        let input = engine.inputNode
        choose(for: input)
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw SpeechListener.Failure.noMicrophone }
        let continuation = continuation
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, _ in
            // The engine reuses its buffer, so keep a copy.
            guard let copy = buffer.copy() as? AVAudioPCMBuffer else { return }
            continuation.yield(copy)
        }
        engine.prepare()
        try engine.start()
    }

    func stop() {
        guard !isStopped else { return }
        isStopped = true
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        continuation.finish()
    }

    /// The recorded audio, converted, until `stop`.
    func inputs(in format: AVAudioFormat, keeping recording: AudioRecording? = nil) -> AsyncStream<AnalyzerInput> {
        let (stream, output) = AsyncStream.makeStream(of: AnalyzerInput.self, bufferingPolicy: .unbounded)
        let raw = raw
        Task.detached(priority: .userInitiated) {
            var converter: AudioConverter?
            for await buffer in raw {
                recording?.add(buffer)
                if converter == nil || converter?.input != buffer.format { converter = AudioConverter(from: buffer.format, to: format) }
                if let converted = converter?.convert(buffer) { output.yield(AnalyzerInput(buffer: converted)) }
            }
            output.finish()
        }
        return stream
    }
}

/// Changes sample rate and format of a run of buffers.
nonisolated final class AudioConverter {
    let input: AVAudioFormat
    private let output: AVAudioFormat
    private let converter: AVAudioConverter

    init?(from input: AVAudioFormat, to output: AVAudioFormat) {
        guard let converter = AVAudioConverter(from: input, to: output) else { return nil }
        // Without this the first milliseconds are cut to line up the timing.
        converter.primeMethod = .none
        self.input = input
        self.output = output
        self.converter = converter
    }

    func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * output.sampleRate / input.sampleRate).rounded(.up)) + 32
        guard let result = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else { return nil }
        nonisolated(unsafe) var isGiven = false
        nonisolated(unsafe) let source = buffer
        var error: NSError?
        converter.convert(to: result, error: &error) { _, status in
            if isGiven {
                status.pointee = .noDataNow
                return nil
            }
            isGiven = true
            status.pointee = .haveData
            return source
        }
        return error == nil && result.frameLength > 0 ? result : nil
    }
}

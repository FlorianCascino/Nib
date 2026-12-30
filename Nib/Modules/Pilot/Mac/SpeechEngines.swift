import AVFoundation
import Darwin

/// What was said, in memory only, for a second speech model. Gone as soon as it is used.
nonisolated final class AudioRecording: @unchecked Sendable {
    static let rate = 16_000.0
    /// Ten minutes; nobody holds a key that long.
    private static let limit = Int(rate) * 600

    private let lock = NSLock()
    private var samples: [Int16] = []
    private var converter: AudioConverter?

    static var format: AVAudioFormat? { AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: rate, channels: 1, interleaved: true) }

    func add(_ buffer: AVAudioPCMBuffer) {
        guard let format = Self.format else { return }
        lock.lock()
        defer { lock.unlock() }
        guard samples.count < Self.limit else { return }
        if converter == nil || converter?.input != buffer.format { converter = AudioConverter(from: buffer.format, to: format) }
        guard let converted = converter?.convert(buffer), let data = converted.int16ChannelData else { return }
        samples.append(contentsOf: UnsafeBufferPointer(start: data[0], count: Int(converted.frameLength)))
    }

    /// As a WAV file, without writing one. Nil when hardly anything was said.
    func wav() -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return samples.count > Int(Self.rate / 5) ? Self.wav(samples) : nil
    }

    /// The same, and starts again at nothing.
    func drain() -> Data? {
        lock.lock()
        defer { lock.unlock() }
        defer { samples = [] }
        return samples.count > Int(Self.rate / 5) ? Self.wav(samples) : nil
    }

    static func wav(_ samples: [Int16]) -> Data {
        var data = Data()
        func text(_ text: String) { data.append(contentsOf: text.utf8) }
        func number<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        let size = UInt32(samples.count * 2)
        text("RIFF"); number(36 + size); text("WAVEfmt "); number(UInt32(16)); number(UInt16(1)); number(UInt16(1))
        number(UInt32(rate)); number(UInt32(rate) * 2); number(UInt16(2)); number(UInt16(16)); text("data"); number(size)
        data.append(contentsOf: samples.withUnsafeBytes { Array($0) }) // both are little-endian
        return data
    }
}

/// The speech models on this Mac besides the one of macOS: Nemotron, which Murmur put here,
/// and models in the Llama app that take sound. Loads the chosen one when you start to talk
/// and frees its memory again. Everything goes to 127.0.0.1 and nowhere else.
@MainActor
@Observable
final class SpeechEngines {
    enum State: Equatable {
        case ready, loading
        /// On this Mac, not in memory.
        case asleep
        /// Not on this Mac: what to do about it.
        case missing(String)
    }

    struct Choice: Identifiable, Equatable {
        var engine: SpeechEngine
        var name: String
        var origin: String
        var bytes: Int64?
        var state: State
        var id: SpeechEngine { engine }
    }

    private(set) var choices: [Choice] = []
    private(set) var problem: String?
    /// How long a model that Nib loaded stays in memory.
    @ObservationIgnored var stay = LocalReasoner.Stay.hour

    @ObservationIgnored private let reasoner: LocalReasoner
    /// The copy of Nemotron that Nib started. Kept over a restart, so one that was left
    /// behind doesn't hold on to its memory for ever.
    @ObservationIgnored private var own: pid_t? {
        didSet { UserDefaults.standard.set(own.map(Int.init) ?? 0, forKey: Self.ownKey) }
    }
    @ObservationIgnored private var starting: Task<Void, Never>?
    @ObservationIgnored private var rest: Task<Void, Never>?

    /// The same port as Murmur, so the two share one copy.
    static let port = 9941
    private static let ownKey = "pilot.nemotronProcess"
    private static let nemotron = URL(string: "http://127.0.0.1:\(port)")
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = [:]
        return URLSession(configuration: configuration)
    }()

    init(reasoner: LocalReasoner) { self.reasoner = reasoner }

    func start() {
        let left = pid_t(UserDefaults.standard.integer(forKey: Self.ownKey))
        guard own == nil, left > 0, LlamaPresets.processIDs(named: SpeechServer.processNames).contains(left) else { return }
        own = left
        restLater()
    }

    private var isOwnRunning: Bool { own.map { kill($0, 0) == 0 } ?? false }

    // MARK: What there is

    func refresh() async {
        var found = [Choice(engine: .system, name: "macOS", origin: "Part of the Mac, always ready", state: .ready)]
        found.append(await nemotronChoice())
        if let probe = await LlamaServer.probe(), LocalReasoner.isLocal(probe.url) {
            found += probe.models.filter { SpeechEngine.hears($0.id, hearsSound: $0.hearsSound) }.map {
                Choice(engine: .llama($0.id), name: $0.shortName, origin: "In the Llama app", bytes: $0.diskBytes, state: $0.isLoaded || $0.isSleeping ? .ready : ($0.isLoading ? .loading : .asleep))
            }
        }
        if found != choices { choices = found }
    }

    private func nemotronChoice() async -> Choice {
        let files = Self.files()
        var choice = Choice(engine: .nemotron, name: "Nemotron 3.5 Transcribe", origin: "From Murmur", bytes: files?.bytes, state: .asleep)
        if await isReady(.nemotron) { choice.state = .ready }
        else if starting != nil { choice.state = .loading }
        else if files == nil { choice.state = .missing("Get it in Murmur, under Settings → Transcription. It then works here too.") }
        return choice
    }

    /// The program that runs Nemotron and its weights, where Murmur keeps them.
    private static func files() -> (program: String, weights: URL, bytes: Int64)? {
        let manager = FileManager.default, home = manager.homeDirectoryForCurrentUser
        func setting(_ key: String) -> String { CFPreferencesCopyAppValue(key as CFString, "local.murmur.app" as CFString) as? String ?? "" }
        let programs = [setting("nemoSpeechBinary"), "\(home.path)/.local/bin/nemo-speech", "\(home.path)/Library/Application Support/NeMoSpeech/bin/nemo-speech", "/opt/homebrew/bin/nemo-speech", "/usr/local/bin/nemo-speech"]
        guard let program = programs.first(where: { !$0.isEmpty && manager.isExecutableFile(atPath: $0) }) else { return nil }
        var folders = [home.appending(path: "Library/Application Support/Murmur/Models/Nemotron-3.5-Transcribe")]
        let snapshots = home.appending(path: ".cache/huggingface/hub/models--AtomicChat--NVIDIA-Nemotron-3.5-Transcribe-30B-A4B-GGUF/snapshots")
        folders += (try? manager.contentsOfDirectory(at: snapshots, includingPropertiesForKeys: nil)) ?? []
        for folder in folders {
            let names = (try? manager.contentsOfDirectory(atPath: folder.path)) ?? []
            let sizes = names.map { name in (name: name, bytes: ((try? folder.appending(path: name).resolvingSymlinksInPath().resourceValues(forKeys: [.fileSizeKey]))?.fileSize).map(Int64.init) ?? 0) }
            if let weights = SpeechEngine.weights(in: sizes, preferred: setting("nemotronQuant")) {
                return (program, folder.appending(path: weights), sizes.first { $0.name == weights }?.bytes ?? 0)
            }
        }
        return nil
    }

    // MARK: Loading

    func isReady(_ engine: SpeechEngine) async -> Bool {
        switch engine {
        case .system: return true
        case .nemotron:
            guard let url = Self.nemotron?.appending(path: "ready") else { return false }
            var request = URLRequest(url: url)
            request.timeoutInterval = 1
            guard let (data, response) = try? await Self.session.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 else { return false }
            return ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["ready"] as? Bool ?? true
        case .llama(let id):
            guard let probe = await LlamaServer.probe(), LocalReasoner.isLocal(probe.url) else { return false }
            return probe.models.first { $0.id == id }.map { $0.isLoaded || $0.isSleeping } ?? false
        }
    }

    /// Gets a model ready without anyone waiting for it: until then macOS does the work.
    func warm(_ engine: SpeechEngine) {
        guard engine != .system, starting == nil else { return }
        starting = Task { [weak self] in
            await self?.load(engine)
            self?.starting = nil
            await self?.refresh()
        }
    }

    /// The same for who does wait, such as the test. False when it didn't work out.
    func prepare(_ engine: SpeechEngine) async -> Bool {
        if await isReady(engine) { return true }
        await starting?.value
        warm(engine)
        await starting?.value
        return await isReady(engine)
    }

    private func load(_ engine: SpeechEngine) async {
        problem = nil
        switch engine {
        case .system: return
        case .llama(let id):
            do { _ = try await reasoner.ready(id); reasoner.scheduleUnload() } catch { problem = error.localizedDescription }
        case .nemotron:
            if await isReady(.nemotron) { return restLater() }
            guard !isOwnRunning else { return }
            guard let files = Self.files() else {
                problem = "Nemotron isn't on this Mac. Get it in Murmur, under Settings → Transcription."
                return
            }
            let process = Process()
            process.executableURL = URL(filePath: files.program)
            process.arguments = ["serve", "--asr-model", files.weights.path, "--host", "127.0.0.1", "--port", String(Self.port), "--no-ui", "--read-timeout", "3600", "--write-timeout", "3600", "--max-upload-mb", "1024"]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch {
                problem = "Nemotron couldn't be started: \(error.localizedDescription)"
                return
            }
            own = process.processIdentifier
            // 15 to 35 GB from disk: the first time that takes a while.
            for _ in 0..<600 {
                try? await Task.sleep(for: .seconds(1))
                guard process.isRunning else {
                    problem = "Nemotron stopped while loading. Is there enough memory free?"
                    own = nil
                    return
                }
                if await isReady(.nemotron) { return restLater() }
            }
            stop()
            problem = "Nemotron didn't finish loading."
        }
    }

    /// Frees the memory after a while without work. Murmur may be using this copy for a
    /// recording; as long as it computes, it stays.
    private func restLater() {
        rest?.cancel()
        guard let own, isOwnRunning else { return }
        let time = stay.time
        rest = Task { [weak self] in
            try? await Task.sleep(for: time)
            while !Task.isCancelled, self?.isOwnRunning == true {
                let before = Self.computed(own)
                try? await Task.sleep(for: .seconds(20))
                guard !Task.isCancelled else { return }
                if Self.computed(own) - before < 0.5 { break }
            }
            guard !Task.isCancelled else { return }
            self?.stop()
            await self?.refresh()
        }
    }

    /// Seconds of processor time so far.
    private static func computed(_ pid: pid_t) -> Double {
        var usage = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &usage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        guard status == 0 else { return 0 }
        var base = mach_timebase_info_data_t()
        mach_timebase_info(&base)
        return Double(usage.ri_user_time + usage.ri_system_time) * Double(base.numer) / Double(max(base.denom, 1)) / 1e9
    }

    /// Takes a model out of memory that was only loaded to try it.
    func release(_ engine: SpeechEngine) async {
        switch engine {
        case .system: return
        case .nemotron: stop()
        case .llama(let id): await reasoner.release(id)
        }
        await refresh()
    }

    /// Only what Nib started itself.
    func stop() {
        rest?.cancel()
        if let own, isOwnRunning { kill(own, SIGTERM) }
        own = nil
    }

    // MARK: Reading back

    /// The text of a recording; nil when the model isn't there or takes too long.
    func transcribe(_ wav: Data, with engine: SpeechEngine, within seconds: Double = 12) async -> String? {
        let base: URL, model: String?
        switch engine {
        case .system: return nil
        case .nemotron:
            guard let url = Self.nemotron else { return nil }
            (base, model) = (url, nil)
        case .llama(let id):
            guard let probe = await LlamaServer.probe(), LocalReasoner.isLocal(probe.url) else { return nil }
            (base, model) = (probe.url, id)
        }
        let boundary = "nib-\(UUID().uuidString)"
        var request = URLRequest(url: base.appending(path: "v1/audio/transcriptions"))
        request.httpMethod = "POST"
        request.timeoutInterval = seconds
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var body = Data()
        func add(_ text: String) { body.append(contentsOf: text.utf8) }
        func field(_ name: String, _ value: String) { add("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n") }
        field("response_format", "json")
        if let model {
            field("model", model)
            field("prompt", "Transcribe this recording word for word, in the language that is spoken, with punctuation. Output only the text.")
            field("temperature", "0")
        }
        add("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"speech.wav\"\r\nContent-Type: audio/wav\r\n\r\n")
        body.append(wav)
        add("\r\n--\(boundary)--\r\n")
        request.httpBody = body
        guard let (data, response) = try? await Self.session.data(for: request), let status = (response as? HTTPURLResponse)?.statusCode, status < 400,
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        if engine == .nemotron { restLater() } else { reasoner.scheduleUnload() }
        let reply = object["text"] as? String ?? (((object["choices"] as? [[String: Any]])?.first?["message"]) as? [String: Any])?["content"] as? String
        let clean = SpeechEngine.plain(reply ?? "")
        return clean.isEmpty ? nil : clean
    }
}

import AVFoundation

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

/// The speech model Murmur runs on this Mac (Nemotron, port 9941), when it is loaded. Nib
/// never starts it: it is big, and Murmur knows when it is needed.
nonisolated enum MurmurSpeech {
    static let base = "http://127.0.0.1:9941"

    static func isReady() async -> Bool {
        guard let url = URL(string: base + "/ready") else { return false }
        var request = URLRequest(url: url)
        request.timeoutInterval = 1
        guard let (data, response) = try? await URLSession.shared.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 else { return false }
        return ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["ready"] as? Bool ?? true
    }

    /// The text of a recording; nil when the server isn't there or takes too long.
    static func transcribe(_ wav: Data, language: String?, within seconds: Double = 12) async -> String? {
        guard let url = URL(string: base + "/v1/audio/transcriptions") else { return nil }
        let boundary = "nib-\(UUID().uuidString)"
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = seconds
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var body = Data()
        func add(_ text: String) { body.append(contentsOf: text.utf8) }
        add("--\(boundary)\r\nContent-Disposition: form-data; name=\"response_format\"\r\n\r\njson\r\n")
        if let language { add("--\(boundary)\r\nContent-Disposition: form-data; name=\"language\"\r\n\r\n\(language)\r\n") }
        add("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"speech.wav\"\r\nContent-Type: audio/wav\r\n\r\n")
        body.append(wav)
        add("\r\n--\(boundary)--\r\n")
        request.httpBody = body
        guard let (data, response) = try? await URLSession.shared.data(for: request), let status = (response as? HTTPURLResponse)?.statusCode, status < 400,
              let text = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["text"] as? String else { return nil }
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? nil : clean
    }
}

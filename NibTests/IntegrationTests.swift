import Foundation
import Testing
@testable import Nib

@Suite struct MurmurBridgeTests {
    @Test func parsesState() {
        let state = MurmurBridge.parse([
            "recording": "1", "start": "1000", "level": "0.5",
            "live": "You: hello\nSpeaker 1: hi", "busy": "Standup\tTranscribing 40%",
            "recent": "A1\tWeekly\t12:04\nB2\tOne on one\t30:00",
        ])
        #expect(state.isRecording)
        #expect(state.startedAt == Date(timeIntervalSince1970: 1000))
        #expect(state.liveLines.count == 2)
        #expect(state.busy == [MurmurBridge.Busy(title: "Standup", progress: "Transcribing 40%")])
        #expect(state.recent.map(\.title) == ["Weekly", "One on one"])
    }

    @Test func clock() {
        #expect(MurmurModule.clock(65) == "1:05")
        #expect(MurmurModule.clock(3725) == "1:02:05")
    }
}

@Suite struct LlamaServerTests {
    @Test func parsesRouterModels() {
        let json = #"{"data":[{"id":"ggml-org/gemma-3-12b-it-GGUF:Q4_K_M","status":{"value":"loaded"}},{"id":"qwen.gguf","status":{"value":"unloaded","failed":true}}]}"#
        let models = LlamaServer.parseModels(Data(json.utf8))
        #expect(models.count == 2)
        #expect(models[0].status == "loaded")
        #expect(models[0].shortName == "gemma-3-12b-it")
        #expect(models[1].failed)
        #expect(models[1].shortName == "qwen")
    }

    @Test func singleModelServerCountsAsLoaded() {
        let models = LlamaServer.parseModels(Data(#"{"data":[{"id":"model.gguf"}]}"#.utf8))
        #expect(models.first?.isLoaded == true)
    }

    @Test func readsModelMetadata() {
        let json = #"{"data":[{"id":"m","meta":{"n_ctx_train":131072,"size":4920000000,"n_params":8030000000}}]}"#
        let model = LlamaServer.parseModels(Data(json.utf8)).first
        #expect(model?.contextLength == 131072)
        #expect(model?.sizeBytes == 4_920_000_000)
        #expect(model?.parameters == 8_030_000_000)
    }

    @Test func readsContextAndMemory() {
        let json = #"{"data":[{"id":"ggml-org/gemma-3-4b-it-GGUF:Q4_K_M","status":{"value":"loaded","args":["llama-server","-ctx","4096"]},"memory":{"status":"measured","min":{"n_ctx":4096,"devices":[{"kind":"device","model":4000000000,"context":500000000,"compute":300000000}]},"max":{"n_ctx":131072,"devices":[{"kind":"device","model":4000000000,"context":16500000000,"compute":300000000}]}}}]}"#
        let model = LlamaServer.parseModels(Data(json.utf8)).first
        #expect(model?.currentContext == 4096)
        #expect(model?.memory?.estimate(context: 4096) == 4_800_000_000)
        #expect(model?.memory?.estimate(context: 131_072) == 20_800_000_000)
        #expect(model?.huggingFaceURL?.absoluteString == "https://huggingface.co/ggml-org/gemma-3-4b-it-GGUF")
        #expect(LlamaModel(id: "/Users/me/m.gguf").huggingFaceURL == nil)
    }

    @Test func contextChoicesStopAtTrainedLength() {
        var model = LlamaModel(id: "m")
        model.contextLength = 32_768
        #expect(model.contextChoices == [4096, 8192, 16_384, 32_768])
    }

    @Test func presetFileGetsContextInModelSection() {
        let ini = "version = 1\n\n[*]\nc = 8192\n\n[a/b:Q4]\nngl = 99\nc = 4096\n\n[x]\nc = 1\n"
        let updated = LlamaPresets.settingContext(ini, model: "a/b:Q4", context: 32_768)
        #expect(updated == "version = 1\n\n[*]\nc = 8192\n\n[a/b:Q4]\nngl = 99\nc = 32768\n\n[x]\nc = 1\n")
        let added = LlamaPresets.settingContext("version = 1\n", model: "new", context: 8192)
        #expect(added == "version = 1\n\n[new]\nc = 8192\n")
        #expect(LlamaPresets.presetPath(arguments: ["llama", "serve", "--models-preset", "/x/p.ini"], environment: []) == "/x/p.ini")
        #expect(LlamaPresets.presetPath(arguments: ["llama"], environment: ["LLAMA_ARG_MODELS_PRESET=/y.ini"]) == "/y.ini")
    }

    @Test func readsMemoryInUseOfALoadedModel() {
        let json = #"{"data":[{"id":"m","status":{"value":"loaded","args":["-c","8192"]},"memory":{"min":{"n_ctx":4096,"devices":[{"model":1000,"context":100,"compute":10}]},"max":{"n_ctx":8192,"devices":[{"model":1000,"context":200,"compute":10}]},"effective":{"n_ctx":8192,"devices":[{"model":1000,"context":250,"compute":10}]}}},{"id":"s","status":{"value":"sleeping"}},{"id":"u","status":{"value":"unloaded"}}]}"#
        let models = LlamaServer.parseModels(Data(json.utf8))
        #expect(models[0].memoryInUse == 1260)
        #expect(models[1].isRunning && !models[2].isRunning)
    }

    @Test func readsTheSpeechServerCommandLine() {
        let arguments = ["nemo-speech", "serve", "--asr-model", "/x/NVIDIA-Nemotron-3.5-Transcribe-30B-A4B-Q4_K_M.gguf", "--port", "9941"]
        #expect(MurmurSpeech.value(after: "--port", in: arguments) == "9941")
        let path = MurmurSpeech.value(after: "--asr-model", in: arguments) ?? ""
        #expect(MurmurSpeech.displayName(path) == "Nemotron 3.5 Transcribe 30B A4B Q4_K_M")
    }

    @Test func connectionDetails() throws {
        let server = try #require(URL(string: "http://127.0.0.1:9931"))
        #expect(LlamaServer.apiBase(for: server) == "http://127.0.0.1:9931/v1")
        #expect(LlamaServer.chatEndpoint(for: server) == "http://127.0.0.1:9931/v1/chat/completions")
        #expect(LlamaServer.curlExample(model: "gemma", server: server).contains(#""model":"gemma""#))
    }
}

@Suite struct SceneTests {
    @Test func everySceneIs48x20() {
        for scene in NibScene.allCases {
            for tick in 0..<3 {
                let frame = SceneArt.frame(scene, mascot: MascotArt.base, tick: tick)
                #expect(frame.width == SceneArt.width && frame.height == SceneArt.height, "\(scene)")
                #expect(frame.isRectangular, "\(scene)")
            }
        }
    }
}

@Suite struct WebAppWatcherTests {
    @Test func countersAndShortLabelsDontCount() {
        #expect(WebPageReader.stableText("Thinking… 14s") == nil)
        #expect(WebPageReader.stableText("Stop") == nil)
        #expect(WebPageReader.stableText("Working for 1m 12s on your request now")
                == WebPageReader.stableText("Working for 1m 13s on your request now"))
        #expect(WebPageReader.stableText("Here is the summary of the three interviews you shared.") != nil)
    }

    @Test func matchesAddressOrTitle() {
        let solaria = WatchedWebApp(name: "Solaria", match: "solaria.deloitte.it, Solaria")
        #expect(solaria.matches(title: "Chat", url: "https://solaria.deloitte.it/agents/1"))
        #expect(solaria.matches(title: "Solaria – Agent", url: nil))
        #expect(!solaria.matches(title: "Inbox", url: "https://mail.example.com"))
    }

    @Test func typingOnceIsNotWork() {
        var tracker = ActivityTracker()
        let start = Date(timeIntervalSince1970: 0)
        #expect(tracker.observe(1, at: start) == nil)
        #expect(tracker.observe(2, at: start + 3) == nil)
        #expect(tracker.observe(2, at: start + 30) == nil)
        #expect(!tracker.isWorking)
    }

    @Test func streamingThenQuietIsDone() {
        var tracker = ActivityTracker()
        let start = Date(timeIntervalSince1970: 0)
        _ = tracker.observe(1, at: start)
        _ = tracker.observe(2, at: start + 3)
        _ = tracker.observe(3, at: start + 6)
        #expect(tracker.observe(4, at: start + 9) == .started)
        #expect(tracker.observe(5, at: start + 12) == nil)
        #expect(tracker.observe(5, at: start + 15) == nil)
        #expect(tracker.observe(5, at: start + 21) == nil)
        #expect(poll(&tracker, 5, from: start + 24, until: start + 120) == [.finished(seconds: 9)])
        #expect(!tracker.isWorking)
    }

    /// The same page every 3 seconds, as Nib reads it.
    private func poll(_ tracker: inout ActivityTracker, _ page: Int, stop: Bool = false,
                      from: Date, until: Date) -> [ActivityTracker.Event] {
        stride(from: from.timeIntervalSince1970, through: until.timeIntervalSince1970, by: 3).compactMap {
            tracker.observe(page, showsStop: stop, at: Date(timeIntervalSince1970: $0))
        }
    }

    private let start = Date(timeIntervalSince1970: 0)

    @Test func stepsOfOneRunGiveOneFinish() {
        var tracker = ActivityTracker()
        var events: [ActivityTracker.Event] = []
        events += poll(&tracker, 1, from: start, until: start + 6)
        // Three steps, each silent for a minute while the stop button stays.
        events += poll(&tracker, 2, stop: true, from: start + 9, until: start + 69)
        events += poll(&tracker, 3, stop: true, from: start + 72, until: start + 300)
        // The button blinks away between two steps.
        events += poll(&tracker, 3, from: start + 303, until: start + 309)
        events += poll(&tracker, 4, stop: true, from: start + 312, until: start + 360)
        #expect(events == [.started])
        // The last step brings its text in one go.
        #expect(poll(&tracker, 5, from: start + 363, until: start + 390) == [.finished(seconds: 354)])
    }

    @Test func pausesWithoutAStopButtonAreNotTheEnd() {
        var tracker = ActivityTracker()
        for page in 1...4 { _ = tracker.observe(page, at: start + Double(page) * 3) }
        #expect(tracker.isWorking)
        #expect(poll(&tracker, 4, from: start + 15, until: start + 72).isEmpty)
        #expect(poll(&tracker, 5, from: start + 75, until: start + 150).isEmpty)
        #expect(poll(&tracker, 5, from: start + 153, until: start + 180).count == 1)
    }

    @Test func aStopButtonThatIsAlwaysThereSaysNothing() {
        var tracker = ActivityTracker()
        #expect(poll(&tracker, 1, stop: true, from: start, until: start + 300).isEmpty)
        #expect(!tracker.isWorking)
    }

    @Test func aRunSurvivesAnotherTabInFront() {
        var tracker = ActivityTracker()
        _ = poll(&tracker, 1, from: start, until: start + 3)
        #expect(tracker.observe(2, showsStop: true, at: start + 6) == .started)
        // Ten minutes out of sight, then back with the result.
        #expect(!tracker.isForgotten(at: start + 606))
        #expect(tracker.observe(3, at: start + 606) == nil)
        #expect(poll(&tracker, 3, from: start + 609, until: start + 630).count == 1)
        #expect(tracker.isForgotten(at: start + 9000))
    }

    @Test func clickingAroundIsNotWork() {
        var tracker = ActivityTracker()
        for page in 1...10 { #expect(tracker.observe(page, byPerson: true, at: start + Double(page) * 3) == nil) }
        #expect(!tracker.isWorking)
    }

    @Test func knowsStopButtons() {
        for label in ["Stop", "Stop generating", "Interrompi", "Stop response"] { #expect(WebPageReader.isStopLabel(label)) }
        for label in ["Stop sharing", "Stop recording", "Non-stop", "Send", "", "Stop using this agent for new chats"] {
            #expect(!WebPageReader.isStopLabel(label))
        }
    }
}

@Suite struct CacheCleanerTests {
    @Test func onlyKnownCacheFoldersInsideHome() {
        for spot in CacheSpot.known {
            #expect(spot.path.hasPrefix("~/"))
            // Never a whole Library, Caches or Developer folder: always one tool's cache.
            #expect(!["~/Library", "~/Library/Caches", "~/Library/Developer", "~/"].contains(spot.path))
            #expect(spot.url.path.hasPrefix(FileManager.default.homeDirectoryForCurrentUser.path))
        }
    }

    @Test func measuresAFolder() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "nib-cache-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appending(path: "a/b"), withIntermediateDirectories: true)
        try Data(repeating: 1, count: 10_000).write(to: folder.appending(path: "a/b/file"))
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(CacheSpot.size(of: folder) >= 10_000)
        #expect(CacheSpot.size(of: folder.appending(path: "missing")) == 0)
    }
}

@Suite struct MurmurOptionsTests {
    @Test func readsThePanelChoices() {
        let info = ["recording": "0", "mode": "room", "modeDetail": "Several people share this Mac's microphone",
                    "accurate": "1", "template": "T1", "templates": "T1\tMeeting\nT2\tInterview",
                    "summaryModel": "m1", "audioModel": "m2",
                    "models": "m1\tLFM3 Q8_0\t1\t0\nm2\tOmni\t0\t1"]
        let state = MurmurBridge.parse(info)
        #expect(state.hasOptions)
        #expect(state.mode == "room")
        #expect(state.accurate)
        #expect(state.templates.map(\.name) == ["Meeting", "Interview"])
        #expect(state.models.first?.isLoaded == true)
        #expect(state.models.filter(\.acceptsAudio).map(\.id) == ["m2"])
    }

    @Test func olderMurmurHasNoOptions() {
        #expect(!MurmurBridge.parse(["recording": "0"]).hasOptions)
    }
}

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

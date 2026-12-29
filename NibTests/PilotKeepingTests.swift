import Foundation
import Testing
@testable import Nib

struct ModelAdviceTests {
    private func model(_ id: String, _ status: String = "unloaded") -> LlamaModel { LlamaModel(id: id, status: status) }

    @Test func picksTheBestThatFits() {
        let models = [model("unsloth/Qwen3.5-4B-GGUF:Q4_K_M"), model("Hcompany/Holo4-35B-A3B-GGUF:Q4_K_M"), model("bartowski/tencent_UI-Mate-9B-GGUF:Q4_K_M"), model("ggml-org/gemma-3-12b-it-GGUF")]
        #expect(ModelAdvice.best(of: models, for: .tasks, memory: 64)?.id == "Hcompany/Holo4-35B-A3B-GGUF:Q4_K_M")
        #expect(ModelAdvice.best(of: models, for: .tasks, memory: 18)?.id == "bartowski/tencent_UI-Mate-9B-GGUF:Q4_K_M")
        #expect(ModelAdvice.best(of: models, for: .tasks, memory: 8)?.id == "unsloth/Qwen3.5-4B-GGUF:Q4_K_M")
        #expect(ModelAdvice.best(of: [model("ggml-org/gemma-3-12b-it-GGUF")], for: .tasks, memory: 64) == nil)
    }

    @Test func aLoadedOneThatIsNearlyAsGoodGoesFirst() {
        let models = [model("Hcompany/Holo4-35B-A3B-GGUF:Q4_K_M"), model("unsloth/Qwen3.6-35B-A3B-GGUF:Q4_K_M", "loaded"), model("unsloth/Qwen3.5-4B-GGUF:Q4_K_M", "loaded")]
        #expect(ModelAdvice.best(of: models, for: .tasks, memory: 64)?.id == "unsloth/Qwen3.6-35B-A3B-GGUF:Q4_K_M")
        #expect(ModelAdvice.best(of: [models[0], models[2]], for: .tasks, memory: 64)?.id == "Hcompany/Holo4-35B-A3B-GGUF:Q4_K_M")
    }

    @Test func pointingIsItsOwnJob() {
        let models = [model("eschatialabs/Deixis-0.8B-GGUF:Q8_0"), model("Hcompany/Holo-3.1-4B-GGUF:Q4_K_M")]
        #expect(ModelAdvice.best(of: models, for: .pointing, memory: 64)?.id.contains("Deixis") == true)
        #expect(ModelAdvice.best(of: models, for: .tasks, memory: 64) == nil)
    }

    @Test func aSmallContextGetsASmallScreen() {
        #expect(ModelAdvice.screenLimit(context: 4096) < 4500)
        #expect(ModelAdvice.screenLimit(context: 32_768) == 14_000)
        #expect(ModelAdvice.screenLimit(context: nil) == 9000)
    }

    @Test func readsWhetherAModelSees() {
        let data = Data(#"{"data":[{"id":"a","status":{"value":"loaded"},"architecture":{"input_modalities":["text","image"]}},{"id":"b","architecture":{"input_modalities":["text"]}},{"id":"c"}]}"#.utf8)
        #expect(LlamaServer.parseModels(data).map(\.seesPictures) == [true, false, nil])
    }

    @Test func readsAStreamedAnswer() {
        #expect(LocalReasoner.pieces(in: #"data: {"choices":[{"delta":{"content":"click 3\n"}}]}"#) == [.text("click 3\n")])
        #expect(LocalReasoner.pieces(in: "data: [DONE]").isEmpty)
        #expect(LocalReasoner.pieces(in: ": ping").isEmpty)
        #expect(LocalReasoner.pieces(in: #"data: {"choices":[{"delta":{"role":"assistant","content":null}}]}"#).isEmpty)
        #expect(LocalReasoner.pieces(in: #"data: {"choices":[{"delta":{},"finish_reason":"length"}]}"#) == [.cutOff])
        #expect(LocalReasoner.pieces(in: #"data: {"choices":[],"timings":{"prompt_n":40,"cache_n":900,"prompt_ms":20.0,"predicted_n":8,"predicted_ms":100.0}}"#)
            == [.speed(ModelSpeed(read: 40, reused: 900, readTime: 0.02, written: 8, writeTime: 0.1))])
    }

    @Test func appleStepsBecomeTheSameLines() {
        #expect(PlanLine.parse(ShortStep(action: .click, number: 4, text: "").line) == .click(.element(4), .single))
        #expect(PlanLine.parse(ShortStep(action: .type, number: 2, text: "Hoi \"Anna\"\nGroet").line) == .type("Hoi \"Anna\"\nGroet", into: 2))
        #expect(PlanLine.parse(ShortStep(action: .press, number: 0, text: "cmd+s").line) == .press(KeyPress(key: "s", modifiers: [.command]), times: 1))
        #expect(PlanLine.parse(ShortStep(action: .answer, number: 0, text: "12 januari").line) == .answer("12 januari"))
    }
}

@MainActor
struct PilotStoreTests {
    private let file = FileManager.default.temporaryDirectory.appending(path: "nib-pilot-\(UUID().uuidString).json")

    @Test func keepsWhatMattersBetweenStarts() {
        defer { try? FileManager.default.removeItem(at: file) }
        let store = PilotStore(file: file)
        store.add(PilotEntry(spoken: "zoek iets", result: "gevonden", tone: .good, steps: [StepRecord(text: "Click “A”", state: .done)], mode: .act))
        store.keep(Routine(name: "Ochtend", request: TaskRequest(text: "open alles"), steps: []))
        store.keep(Routine(name: "ochtend", request: TaskRequest(text: "open minder"), steps: []))
        store.remember("Kort schrijven", app: "Slack")
        store.remember("Kort schrijven", app: "Slack")
        store.saveNow()
        let again = PilotStore(file: file)
        #expect(again.contents == store.contents)
        #expect(again.routines.map(\.request.text) == ["open minder"])
        #expect(again.notes(for: "Slack") == ["Kort schrijven"])
        #expect(again.generalNotes.isEmpty)
    }

    @Test func oldEntriesGoAndABrokenFileIsKeptAside() throws {
        let now = Date.now
        let entries = [PilotEntry(date: now, spoken: "a", result: "", tone: .good), PilotEntry(date: now.addingTimeInterval(-40 * 86_400), spoken: "b", result: "", tone: .good)]
        #expect(PilotStore.kept(entries, now: now).map(\.spoken) == ["a"])
        try Data("not json".utf8).write(to: file)
        let store = PilotStore(file: file)
        #expect(store.entries.isEmpty)
        let aside = file.appendingPathExtension("unreadable")
        #expect(FileManager.default.fileExists(atPath: aside.path))
        try? FileManager.default.removeItem(at: aside)
    }
}

@MainActor
struct CompanionTests {
    @Test func standsBesideAndOnTheScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let size = CGSize(width: 36, height: 36)
        for frame in [CGRect(x: 100, y: 100, width: 80, height: 24), CGRect(x: 1420, y: 940, width: 80, height: 24), CGRect(x: 0, y: 0, width: 40, height: 20), CGRect(x: 1490, y: 4, width: 20, height: 20), CGRect(x: 0, y: 40, width: 1512, height: 900)] {
            let spot = CGRect(origin: PilotOverlay.spot(beside: frame, on: screen), size: size)
            #expect(screen.contains(spot), "\(frame)")
            if frame.width < 1000 { #expect(!spot.intersects(frame), "\(frame)") }
        }
    }

    @Test func onlyOneNibAtATime() {
        let overlay = PilotOverlay()
        overlay.isNibHome = true
        var isAway = false
        overlay.onAway = { isAway = $0 }
        overlay.follow("Looking…", isThinking: true)
        #expect(overlay.companion == nil)
        #expect(!isAway)
    }
}

import Foundation
import Testing
@testable import Nib

struct SpeechEngineTests {
    @Test func staysChosen() {
        for engine in [SpeechEngine.system, .nemotron, .llama("ggml-org/Qwen3-ASR-1.7B-GGUF:Q8_0")] { #expect(SpeechEngine(stored: engine.stored) == engine) }
        #expect(SpeechEngine(stored: "") == .system)
    }

    @Test func knowsWhichModelsHear() {
        #expect(SpeechEngine.hears("ggml-org/Qwen3-ASR-1.7B-GGUF:Q8_0", hearsSound: nil))
        #expect(SpeechEngine.hears("ggml-org/Voxtral-Mini-3B-2507-GGUF", hearsSound: nil))
        #expect(SpeechEngine.hears("ggml-org/gemma-3n-E4B-it-GGUF", hearsSound: true))
        #expect(!SpeechEngine.hears("Hcompany/Holo4-27B-GGUF:Q4_K_M", hearsSound: nil))
        #expect(!SpeechEngine.hears("ggml-org/gemma-3-12b-it-GGUF", hearsSound: false))
        // llama.cpp can't run its encoder: that one goes by Murmur's program.
        #expect(!SpeechEngine.hears("AtomicChat/NVIDIA-Nemotron-3.5-Transcribe-30B-A4B-GGUF:Q8_0", hearsSound: true))
    }

    @Test func readsAnswersOfAllKinds() {
        #expect(SpeechEngine.plain("language Dutch<asr_text>Hallo Tom.") == "Hallo Tom.")
        #expect(SpeechEngine.plain("<think>\nhm\n</think>\nHallo Tom.") == "Hallo Tom.")
        #expect(SpeechEngine.plain("[00:01] <spk:0> Hallo Tom.") == "Hallo Tom.")
        #expect(SpeechEngine.plain(" Als a < b en b > c, dan klopt het. ") == "Als a < b en b > c, dan klopt het.")
    }

    @Test func findsTheWeightsMurmurUses() {
        let name = "NVIDIA-Nemotron-3.5-Transcribe-30B-A4B"
        let files: [(name: String, bytes: Int64)] = [("\(name)-Encoder-F16.gguf", 1_670), ("\(name)-Q8_0.gguf", 35_000), ("\(name)-AD-IQ4_NL.gguf", 19_680), ("\(name)-AD-IQ4_NL_L.gguf", 22_550)]
        #expect(SpeechEngine.weights(in: files, preferred: "AD-IQ4_NL_L") == "\(name)-AD-IQ4_NL_L.gguf")
        #expect(SpeechEngine.weights(in: files, preferred: "") == "\(name)-AD-IQ4_NL.gguf")
        #expect(SpeechEngine.weights(in: files, preferred: "AD-Q2_0_L") == "\(name)-AD-IQ4_NL.gguf")
        #expect(SpeechEngine.weights(in: Array(files.dropFirst()), preferred: "") == nil)
    }

    @Test func macOSWinsANearTie() {
        #expect(SpeechEngine.best([.system: 5, .nemotron: 3]) == .system)
        #expect(SpeechEngine.best([.system: 6, .nemotron: 3, .llama("asr"): 2]) == .llama("asr"))
        #expect(SpeechEngine.best([:]) == nil)
    }

    @Test func aPieceGoesOnWithTheSentence() {
        #expect(TextParts.goingOn("En dan nog iets.", after: "Ik wil een plan") == "en dan nog iets.")
        #expect(TextParts.goingOn("En dan nog iets.", after: "Ik wil een plan.") == "En dan nog iets.")
        #expect(TextParts.goingOn("En dan nog iets.", after: "Ik wil een plan\n") == "En dan nog iets.")
        #expect(TextParts.goingOn("Tom komt ook.", after: "Ik wil een plan ") == "Tom komt ook.")
        #expect(TextParts.goingOn("En dan nog iets.", after: "") == "En dan nog iets.")
        #expect(TextParts.goingOn("En dan nog iets.", after: nil) == "En dan nog iets.")
    }
}

import Foundation

/// Which local models do the work in Pilot well, and which of them fits this Mac. Based on
/// published measurements (December 2026) and on tasks tried with Nib's own test screens;
/// the sources are in SPEC.md, Milestone S.
nonisolated enum ModelAdvice {
    enum Job: Sendable {
        /// Plans and carries out tasks, answers questions about the screen, writes.
        case tasks
        /// Finds a thing without a name in a picture.
        case pointing
    }

    struct Pick: Identifiable, Equatable, Sendable {
        var name: String
        /// To look it up in the Llama app.
        var repo: String
        /// Words that are all in the model's id, however it was packed.
        var marks: [String]
        /// The file at the usual compression, in GB.
        var size: Double
        /// The Mac it needs, in GB of memory.
        var memory: Double
        var note: String
        var id: String { repo }
    }

    /// Best first.
    static let tasks: [Pick] = [
        Pick(name: "Holo4 35B-A3B", repo: "Hcompany/Holo4-35B-A3B-GGUF", marks: ["holo4", "35b", "a3b"], size: 21, memory: 36,
             note: "Made for operating a computer, and quick for its size. The best choice on a Mac with 36 GB or more."),
        Pick(name: "Qwen3.6 35B-A3B", repo: "unsloth/Qwen3.6-35B-A3B-GGUF", marks: ["qwen3.6", "35b", "a3b"], size: 21, memory: 36,
             note: "The general model behind Holo4. Just as quick, and good at writing."),
        Pick(name: "Qwen3.8 27B", repo: "unsloth/Qwen3.8-27B-GGUF", marks: ["qwen3.8", "27b"], size: 18, memory: 32,
             note: "The most capable, about three times slower."),
        Pick(name: "UI-Mate 9B", repo: "prithivMLmods/UI-Mate-9B-GGUF", marks: ["ui-mate", "9b"], size: 5.9, memory: 16,
             note: "Made for operating a computer. For a Mac with 16 to 24 GB."),
        Pick(name: "Qwen3.5 9B", repo: "unsloth/Qwen3.5-9B-GGUF", marks: ["qwen3.5", "9b"], size: 6.6, memory: 16,
             note: "A good all-round model for a Mac with 16 to 24 GB."),
        Pick(name: "Qwen3.5 4B", repo: "unsloth/Qwen3.5-4B-GGUF", marks: ["qwen3.5", "4b"], size: 2.7, memory: 8,
             note: "The lightest that manages short tasks."),
    ]

    static let pointing: [Pick] = [
        Pick(name: "Deixis 4B", repo: "Deixis-4B", marks: ["deixis", "4b"], size: 2.9, memory: 16, note: "Points best, and says so when the thing isn't there."),
        Pick(name: "Deixis 0.8B", repo: "eschatialabs/Deixis-0.8B-GGUF", marks: ["deixis", "0.8b"], size: 0.6, memory: 8, note: "The lightest: about 1 GB in memory."),
        Pick(name: "Holo 3.1 4B", repo: "Hcompany/Holo-3.1-4B-GGUF", marks: ["holo-3.1", "4b"], size: 2.7, memory: 16, note: "Points well, but guesses when the thing isn't there."),
    ]

    static func picks(for job: Job) -> [Pick] { job == .tasks ? tasks : pointing }

    static func pick(for model: String, job: Job) -> Pick? {
        let id = model.lowercased().replacingOccurrences(of: "_", with: "-")
        return picks(for: job).first { pick in pick.marks.allSatisfy(id.contains) }
    }

    static var memoryOfThisMac: Double { Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824 }

    /// The best advised model that is there and fits. One that is in memory already goes
    /// first when it is nearly as good: no waiting, and no second model in memory.
    static func best(of models: [LlamaModel], for job: Job, memory: Double = memoryOfThisMac) -> LlamaModel? {
        let order = picks(for: job)
        let fitting = models.compactMap { model -> (LlamaModel, Int)? in
            guard !model.failed, let pick = pick(for: model.id, job: job), pick.memory <= memory + 0.5,
                  let place = order.firstIndex(of: pick) else { return nil }
            return (model, place)
        }.sorted { $0.1 < $1.1 }
        guard let best = fitting.first else { return nil }
        return fitting.first { $0.0.isLoaded && $0.1 <= best.1 + 2 }?.0 ?? best.0
    }

    /// A better one for tasks than the one that was used, when it is there and fits.
    static func better(than name: String, of models: [LlamaModel], memory: Double = memoryOfThisMac) -> LlamaModel? {
        let used = tasks.firstIndex { $0 == pick(for: name, job: .tasks) } ?? tasks.count
        return models.compactMap { model -> (LlamaModel, Int)? in
            guard !model.failed, let pick = pick(for: model.id, job: .tasks), pick.memory <= memory + 0.5, let place = tasks.firstIndex(of: pick), place < used else { return nil }
            return (model, place)
        }.min { $0.1 < $1.1 }?.0
    }

    /// The one to get on this Mac.
    static func advice(for job: Job, memory: Double = memoryOfThisMac) -> Pick? {
        picks(for: job).first { $0.memory <= memory + 0.5 }
    }

    /// Characters of screen a model can take, next to the instructions and its answer.
    static func screenLimit(context: Int?) -> Int {
        guard let context, context > 0 else { return 9000 }
        // The rules take about 1,100 tokens, what happened so far up to 1,200, the answer 400.
        // A list of names is about 3 characters per token.
        return min(max((context - 2700) * 3, 2400), 14_000)
    }

    /// Characters of conversation that fit, with room for a long answer. Longer than this and
    /// a small model loses the thread, whatever its context.
    static func chatLimit(context: Int?) -> Int {
        guard let context, context > 0 else { return 18_000 }
        return min(max((context - context / 4 - 300) * 3, 0), 80_000)
    }
}

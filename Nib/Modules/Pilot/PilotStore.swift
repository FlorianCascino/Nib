import Foundation

/// What Pilot keeps between starts: what was done, routines and things to remember. One
/// file on this Mac that you can empty from the section. Text that was typed isn't in it.
@MainActor
@Observable
final class PilotStore {
    nonisolated struct Contents: Codable, Equatable, Sendable {
        var entries: [PilotEntry] = []
        var routines: [Routine] = []
        var notes: [PilotNote] = []
        var words: [SpokenWord] = []

        init() {}

        /// One list that can't be read doesn't take the others with it.
        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            entries = (try? values.decode([PilotEntry].self, forKey: .entries)) ?? []
            routines = (try? values.decode([Routine].self, forKey: .routines)) ?? []
            notes = (try? values.decode([PilotNote].self, forKey: .notes)) ?? []
            words = (try? values.decode([SpokenWord].self, forKey: .words)) ?? []
        }
    }

    private(set) var contents = Contents()
    @ObservationIgnored private let file: URL?
    @ObservationIgnored private var saving: Task<Void, Never>?

    nonisolated static let lifetime: TimeInterval = 30 * 86_400
    nonisolated static let maximumEntries = 300

    /// - Parameter file: nil keeps everything in memory, for tests.
    init(file: URL? = Persistence.storeURL.deletingLastPathComponent().appending(path: "pilot.json")) {
        self.file = file
        guard let file, let data = try? Data(contentsOf: file) else { return }
        if let read = try? JSONDecoder().decode(Contents.self, from: data) {
            contents = read
            contents.entries = Self.kept(read.entries, now: .now)
        } else {
            // Unreadable: put it aside rather than write over it.
            try? FileManager.default.removeItem(at: file.appendingPathExtension("unreadable"))
            try? FileManager.default.moveItem(at: file, to: file.appendingPathExtension("unreadable"))
        }
    }

    var entries: [PilotEntry] { contents.entries }
    var routines: [Routine] { contents.routines }
    var notes: [PilotNote] { contents.notes }
    var words: [SpokenWord] { contents.words }

    nonisolated static func kept(_ entries: [PilotEntry], now: Date) -> [PilotEntry] {
        Array(entries.filter { now.timeIntervalSince($0.date) < lifetime }.prefix(maximumEntries))
    }

    func add(_ entry: PilotEntry) {
        contents.entries.insert(entry, at: 0)
        contents.entries = Self.kept(contents.entries, now: .now)
        save()
    }

    /// The steps of the same request that went well not long ago, when they mean the same
    /// today. Asked again within minutes, it probably wasn't right the first time.
    func known(_ request: TaskRequest, now: Date = .now) -> [RecordedStep]? {
        guard request.mode == .act, !request.isQuestion, !request.wantsToKnow, !FollowUp.refersBack(request.text) else { return nil }
        let words = SpokenText.normalize(request.text)
        guard let entry = contents.entries.first(where: { SpokenText.normalize($0.spoken) == words && ($0.mode ?? .act) == .act }), entry.tone == .good,
              now.timeIntervalSince(entry.date) > 600, let steps = entry.recorded, !steps.isEmpty, steps.allSatisfy(\.isAlwaysTheSame) else { return nil }
        return steps
    }

    func remove(entry id: UUID) { contents.entries.removeAll { $0.id == id }; save() }
    func clearEntries() { contents.entries.removeAll(); save() }

    /// A routine with the same name is replaced.
    func keep(_ routine: Routine) {
        contents.routines.removeAll { SpokenText.normalize($0.name) == SpokenText.normalize(routine.name) }
        contents.routines.insert(routine, at: 0)
        save()
    }

    func ran(_ id: UUID) {
        guard let index = contents.routines.firstIndex(where: { $0.id == id }) else { return }
        contents.routines[index].lastRun = .now
        save()
    }

    func remove(routine id: UUID) { contents.routines.removeAll { $0.id == id }; save() }

    func remember(_ text: String, app: String?) {
        guard !contents.notes.contains(where: { $0.text == text && $0.app == app }) else { return }
        contents.notes.insert(PilotNote(text: String(text.prefix(300)), app: app), at: 0)
        save()
    }

    /// A word to expect, and what was heard instead of it.
    func learn(_ word: String, heard: String? = nil) {
        let index = contents.words.firstIndex { $0.word.lowercased() == word.lowercased() }
        var entry = index.map { contents.words[$0] } ?? SpokenWord(word: word)
        entry.word = word
        if let heard, !heard.isEmpty, !entry.heard.contains(where: { $0.lowercased() == heard.lowercased() }) { entry.heard.append(heard) }
        if let index { contents.words[index] = entry } else { contents.words.insert(entry, at: 0) }
        // The other way round no longer holds.
        if let heard { contents.words.removeAll { $0.word.lowercased() == heard.lowercased() && $0.id != entry.id } }
        save()
    }

    /// Everything about one word at once, as it was filled in.
    func change(word id: UUID, to word: String, heard: [String]) {
        guard let index = contents.words.firstIndex(where: { $0.id == id }) else { return }
        let word = word.trimmingCharacters(in: .whitespacesAndNewlines)
        var entry = contents.words[index]
        if !word.isEmpty { entry.word = word }
        var seen: Set<String> = [entry.word.lowercased()]
        entry.heard = heard.filter { seen.insert($0.lowercased()).inserted }
        guard entry != contents.words[index] else { return }
        contents.words[index] = entry
        // The same word twice, or a word that is now what was heard instead of this one.
        contents.words.removeAll { $0.id != id && seen.contains($0.word.lowercased()) }
        save()
    }

    func remove(word id: UUID) { contents.words.removeAll { $0.id == id }; save() }

    func remove(note id: UUID) { contents.notes.removeAll { $0.id == id }; save() }

    /// What to tell a model about an app, and in general.
    func notes(for app: String) -> [String] { contents.notes.filter { $0.app == app }.map(\.text) }
    var generalNotes: [String] { contents.notes.filter { $0.app == nil }.map(\.text) }

    /// Written a moment later and off the main thread, so a task never waits for the disk.
    private func save() {
        guard let file else { return }
        saving?.cancel()
        saving = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let self else { return }
            await Self.write(self.contents, to: file)
        }
    }

    /// For when Nib quits.
    func saveNow() {
        guard let file, saving != nil else { return }
        saving?.cancel()
        saving = nil
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(contents).write(to: file, options: [.atomic])
    }

    @concurrent
    private static func write(_ contents: Contents, to file: URL) async {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(contents) else { return }
        try? data.write(to: file, options: [.atomic])
        // Only for you, like your mail.
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}

/// Something you asked Nib to remember, in general or for one app.
nonisolated struct PilotNote: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var text: String
    var app: String?
    var date = Date.now
}

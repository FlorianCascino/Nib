import Foundation
import Observation

/// App profiles, persisted as human-readable JSON in Application Support
/// (easy to back up or hand-edit).
@MainActor
@Observable
final class ProfileStore {
    private(set) var profiles: [AppProfile] = []
    private(set) var loadError: String?

    @ObservationIgnored let fileURL: URL
    /// Called after every change, to re-register shortcuts.
    @ObservationIgnored var onChange: () -> Void = {}

    static var defaultFileURL: URL {
        Persistence.storeURL.deletingLastPathComponent().appending(path: "app-shortcuts.json")
    }

    init(fileURL: URL = ProfileStore.defaultFileURL, presets: () -> [AppProfile] = { [] }) {
        self.fileURL = fileURL
        load(presets: presets)
    }

    // MARK: Queries

    /// Enabled bindings of the enabled profile for `bundleID`.
    func activeBindings(forBundleID bundleID: String?) -> [ShortcutBinding] {
        profiles
            .filter { $0.isEnabled && $0.matches(bundleID: bundleID) }
            .flatMap(\.bindings)
            .filter(\.isEnabled)
    }

    func profile(withID id: AppProfile.ID) -> AppProfile? {
        profiles.first { $0.id == id }
    }

    // MARK: Changes

    func update(_ profile: AppProfile) {
        guard let index = profiles.firstIndex(where: { $0.id == profile.id }) else { return }
        profiles[index] = profile
        changed()
    }

    @discardableResult
    func addProfile(bundleID: String, name: String) -> AppProfile {
        if let existing = profiles.first(where: { $0.matches(bundleID: bundleID) }) { return existing }
        let profile = AppProfile(bundleID: bundleID, name: name)
        profiles.append(profile)
        changed()
        return profile
    }

    func removeProfile(_ id: AppProfile.ID) {
        profiles.removeAll { $0.id == id }
        changed()
    }

    func replaceAll(_ newProfiles: [AppProfile]) {
        profiles = newProfiles
        changed()
    }

    // MARK: Persistence

    private func changed() {
        save()
        onChange()
    }

    func save() {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try Self.encode(profiles).write(to: fileURL, options: .atomic)
        } catch {
            loadError = "Couldn't save app shortcuts: \(error.localizedDescription)"
        }
    }

    private func load(presets: () -> [AppProfile]) {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            profiles = presets()
            if !profiles.isEmpty { save() }
            return
        }
        do {
            profiles = try Self.decode(Data(contentsOf: fileURL))
        } catch {
            loadError = "Couldn't read \(fileURL.lastPathComponent): \(error.localizedDescription)"
            profiles = []
        }
    }

    nonisolated static func encode(_ profiles: [AppProfile]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(profiles)
    }

    nonisolated static func decode(_ data: Data) throws -> [AppProfile] {
        try JSONDecoder().decode([AppProfile].self, from: data)
    }
}

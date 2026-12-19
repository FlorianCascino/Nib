import Foundation

/// Starter bindings for PowerPoint, Word and Excel (English menu titles), shipped
/// disabled and without keys: turn them on and record a shortcut in Settings.
enum OfficePresets {
    static func load() -> [AppProfile] {
        load(from: Bundle.main)
    }

    static func load(from bundle: Bundle) -> [AppProfile] {
        guard let url = bundle.url(forResource: "OfficePresets", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let profiles = try? ProfileStore.decode(data) else { return [] }
        return profiles
    }
}

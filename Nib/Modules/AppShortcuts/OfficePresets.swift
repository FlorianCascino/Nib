import Foundation

/// Starter bindings for PowerPoint, Word and Excel (English menu titles), shipped
/// disabled and without keys: turn them on and record a shortcut in Settings.
enum OfficePresets {
    static func load() -> [AppProfile] {
        (try? ProfileStore.decode(Data(json.utf8))) ?? []
    }
}

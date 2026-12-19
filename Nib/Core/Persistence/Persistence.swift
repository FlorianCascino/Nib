import Foundation
import SwiftData

/// Builds the app's SwiftData container. Models are listed by the app (see `AppModel`),
/// so Core never needs to know about module types.
enum Persistence {
    /// ~/Library/Application Support/Nib/Nib.store (the app isn't sandboxed, so the
    /// default location would be shared with other apps).
    static var storeURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appending(path: "Library/Application Support")
        return base.appending(path: "Nib", directoryHint: .isDirectory).appending(path: "Nib.store")
    }

    static func makeContainer(models: [any PersistentModel.Type], inMemory: Bool = false) throws -> ModelContainer {
        let schema = Schema(models)
        let configuration: ModelConfiguration
        if inMemory {
            configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        } else {
            try FileManager.default.createDirectory(at: storeURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            configuration = ModelConfiguration(schema: schema, url: storeURL)
        }
        return try ModelContainer(for: schema, configurations: [configuration])
    }
}

import AppKit

/// Caches that are safe to throw away: tools rebuild or download them again when needed,
/// and none hold your documents or settings. Nib only moves them to the Trash, so you can
/// still put them back, and skips one while the app that uses it is open.
nonisolated struct CacheSpot: Identifiable, Equatable, Sendable {
    var id: String { path }
    var title: String
    /// What it is and what happens after clearing it.
    var detail: String
    /// Starts with "~/".
    var path: String
    /// Apps that use it: it's left alone while one of them runs.
    var apps: [String] = []
    var size: UInt64 = 0

    var url: URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return path.hasPrefix("~/") ? home.appending(path: String(path.dropFirst(2))) : URL(fileURLWithPath: path)
    }

    static let known: [CacheSpot] = [
        CacheSpot(title: "Xcode build files", detail: "DerivedData. Xcode rebuilds it on the next build.",
                  path: "~/Library/Developer/Xcode/DerivedData", apps: ["com.apple.dt.Xcode"]),
        CacheSpot(title: "Simulator caches", detail: "Rebuilt when a simulator starts.",
                  path: "~/Library/Developer/CoreSimulator/Caches",
                  apps: ["com.apple.iphonesimulator", "com.apple.dt.Xcode"]),
        CacheSpot(title: "Swift packages", detail: "Downloaded again on the next build.",
                  path: "~/Library/Caches/org.swift.swiftpm"),
        CacheSpot(title: "Homebrew downloads", detail: "Installer files of packages already installed.",
                  path: "~/Library/Caches/Homebrew"),
        CacheSpot(title: "npm cache", detail: "Downloaded again when a project installs.",
                  path: "~/.npm/_cacache"),
        CacheSpot(title: "pip cache", detail: "Python downloads. Fetched again when needed.",
                  path: "~/Library/Caches/pip"),
        CacheSpot(title: "Electron app updates", detail: "Leftover update downloads of Electron apps.",
                  path: "~/Library/Caches/electron"),
    ]

    /// Sizes of the spots that exist and hold anything, biggest first.
    @concurrent
    static func scan() async -> [CacheSpot] {
        known.compactMap { spot in
            var spot = spot
            spot.size = size(of: spot.url)
            return spot.size > 0 ? spot : nil
        }
        .sorted { $0.size > $1.size }
    }

    static func size(of url: URL) -> UInt64 {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys,
                                                              options: [], errorHandler: { _, _ in true }) else { return 0 }
        var total: UInt64 = 0
        for case let file as URL in enumerator {
            guard let values = try? file.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            total += UInt64(max(values.totalFileAllocatedSize ?? 0, 0))
        }
        return total
    }
}

@MainActor
@Observable
final class CacheCleaner {
    private(set) var spots: [CacheSpot] = []
    private(set) var isScanning = false
    private(set) var hasScanned = false
    private(set) var lastMessage: String?

    var total: UInt64 { spots.reduce(0) { $0 + $1.size } }

    func scan() async {
        guard !isScanning else { return }
        isScanning = true
        spots = await CacheSpot.scan()
        isScanning = false
        hasScanned = true
    }

    /// The app that keeps this spot busy right now, if any.
    func blockingApp(for spot: CacheSpot) -> String? {
        for id in spot.apps {
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first {
                return app.localizedName ?? id
            }
        }
        return nil
    }

    func moveToTrash(_ spot: CacheSpot) async {
        guard blockingApp(for: spot) == nil else { return }
        do {
            try FileManager.default.trashItem(at: spot.url, resultingItemURL: nil)
            lastMessage = "\(spot.title) moved to the Trash. Empty the Trash to get the space back."
        } catch {
            lastMessage = "Couldn't move \(spot.title) to the Trash: \(error.localizedDescription)"
        }
        await scan()
    }
}

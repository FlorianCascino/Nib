import AppKit
import Foundation
import Observation

/// Installs new builds that land in a fixed folder on this Mac.
///
/// CI publishes `Nib-build-N.zip`; the zip is dropped in
/// `~/Office projects/2612 Assistant/Updates/`. Nib watches that folder, offers
/// "Install build N" in the panel, swaps `/Applications/Nib.app`, relaunches and cleans up
/// the zips and any loose copies. Nib never downloads anything itself.
@MainActor
@Observable
final class Updater {
    /// The newest build in the Updates folder that is newer than the running one.
    private(set) var available: Build?
    private(set) var isInstalling = false
    private(set) var lastError: String?
    /// The last install was blocked by macOS: Nib needs "App Management" to replace itself.
    private(set) var needsAppManagement = false

    /// A zip in the Updates folder: `Nib-0.3.1.zip`, or the older `Nib-build-12.zip`.
    struct Build: Equatable {
        /// Semantic version, when the zip is named by version.
        let version: AppVersion?
        /// CI run number, for the older naming.
        let number: Int
        let zip: URL

        /// "0.3.1", or "build 12".
        var label: String { version.map(\.description) ?? "build \(number)" }
    }

    nonisolated static let updatesFolder = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Office projects/2612 Assistant/Updates", directoryHint: .isDirectory)
    nonisolated static let installedApp = URL(fileURLWithPath: "/Applications/Nib.app", isDirectory: true)

    let currentBuild: Int = Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0
    let currentVersion: AppVersion? = AppVersion(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")

    /// "0.3.0 (build 14)".
    var currentLabel: String {
        currentVersion.map { "\($0) (build \(currentBuild))" } ?? "build \(currentBuild)"
    }

    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var source: DispatchSourceFileSystemObject?

    func start() {
        readLastInstallResult()
        scan()
        watchFolder()
        // Fallback in case the folder is created later or the file event is missed.
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.scan() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        source?.cancel()
        source = nil
    }

    /// Looks for `Nib-build-N.zip` files and removes ones that are not newer than this build.
    func scan() {
        guard !isInstalling else { return }
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: Self.updatesFolder, includingPropertiesForKeys: nil)) ?? []
        var newest: Build?
        for file in files {
            let name = file.lastPathComponent
            if let version = Self.version(ofZipNamed: name) {
                if let currentVersion, version <= currentVersion {
                    try? fm.removeItem(at: file)
                } else if newest?.version == nil || version > (newest?.version ?? version) {
                    newest = Build(version: version, number: 0, zip: file)
                }
            } else if let number = Self.buildNumber(ofZipNamed: name) {
                if number <= currentBuild {
                    try? fm.removeItem(at: file)
                } else if newest == nil || (newest?.version == nil && number > (newest?.number ?? 0)) {
                    // A version-named zip wins over the old naming.
                    newest = Build(version: nil, number: number, zip: file)
                }
            }
        }
        if source == nil { watchFolder() }
        if available != newest { available = newest }
    }

    /// "Nib-0.3.1.zip" → 0.3.1. Finder's "Nib-0.3.1 (1).zip" duplicates count too.
    nonisolated static func version(ofZipNamed name: String) -> AppVersion? {
        guard name.hasPrefix("Nib-"), name.hasSuffix(".zip"), !name.hasPrefix("Nib-build-") else { return nil }
        let middle = name.dropFirst("Nib-".count).dropLast(".zip".count)
        let token = middle.prefix { $0.isNumber || $0 == "." }
        return AppVersion(String(token))
    }

    /// "Nib-build-12.zip" → 12. Finder's "Nib-build-12 (1).zip" duplicates count too.
    nonisolated static func buildNumber(ofZipNamed name: String) -> Int? {
        guard name.hasPrefix("Nib-build-"), name.hasSuffix(".zip") else { return nil }
        let middle = name.dropFirst("Nib-build-".count).dropLast(".zip".count)
        let digits = middle.prefix { $0.isNumber }
        guard !digits.isEmpty else { return nil }
        return Int(digits)
    }

    func install() {
        guard let build = available, !isInstalling else { return }
        isInstalling = true
        lastError = nil
        Task {
            do {
                let staged = try await Self.unpack(build.zip)
                try launchSwapper(stagedApp: staged)
                NSApp.terminate(nil)
            } catch {
                lastError = "Install failed: \(error.localizedDescription)"
                isInstalling = false
            }
        }
    }

    /// Opens System Settings → Privacy & Security → App Management.
    func openAppManagementSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Reads how the last install ended from Updates/update.log.
    private func readLastInstallResult() {
        let log = Self.updatesFolder.appending(path: "update.log")
        guard let text = try? String(contentsOf: log, encoding: .utf8),
              let last = text.components(separatedBy: "--- ").last else { return }
        if let failure = Self.installFailure(inLog: last) {
            lastError = failure
            needsAppManagement = Self.isBlockedByMacOS(last)
        }
    }

    /// App Management shows up as either "Operation not permitted" or, for `mv` out of
    /// /Applications, "Permission denied".
    nonisolated static func isBlockedByMacOS(_ entry: String) -> Bool {
        entry.contains("not permitted") || entry.contains("Permission denied")
    }

    /// Nil when the logged install worked. Pure, for tests.
    nonisolated static func installFailure(inLog entry: String) -> String? {
        guard !entry.contains("\ninstalled") else { return nil }
        if isBlockedByMacOS(entry) {
            return "macOS blocked the update. Allow Nib under App Management, then install again."
        }
        if entry.contains("could not move") || entry.contains("copy failed") || entry.contains("no executable") {
            return "The last update didn't install; your current Nib was kept."
        }
        return nil
    }

    // MARK: Private

    private func watchFolder() {
        let fd = open(Self.updatesFolder.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete],
                                                               queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                // A deleted/renamed folder: drop the watcher, the timer re-attaches it.
                if let event = self.source?.data, event.contains(.delete) || event.contains(.rename) {
                    self.source?.cancel()
                    self.source = nil
                }
                // Let a zip that is still being written settle.
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                    MainActor.assumeIsolated { self?.scan() }
                }
            }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        self.source = source
    }

    /// Unzips into a fresh temp folder and returns the Nib.app inside it.
    @concurrent nonisolated private static func unpack(_ zip: URL) async throws -> URL {
        let staging = FileManager.default.temporaryDirectory
            .appending(path: "nib-update-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        try run("/usr/bin/ditto", ["-x", "-k", zip.path, staging.path])
        let app = staging.appending(path: "Nib.app", directoryHint: .isDirectory)
        guard FileManager.default.fileExists(atPath: app.appending(path: "Contents/MacOS/Nib").path) else {
            throw UpdateError.missingApp
        }
        // Copied files may carry a quarantine flag; this build comes from our own CI.
        try? run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", app.path])
        return app
    }

    nonisolated private static func run(_ tool: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw UpdateError.toolFailed(tool) }
    }

    /// Starts a small shell script that waits for Nib to quit, swaps the app in
    /// /Applications, removes the zips and loose copies, and opens the new Nib.
    private func launchSwapper(stagedApp: URL) throws {
        let running = Bundle.main.bundleURL.standardizedFileURL
        // Remove the running copy too if it isn't the one in /Applications (e.g. a first
        // launch from Downloads or the Updates folder): only one Nib should exist.
        let isLoose = running.path != Self.installedApp.path && running.lastPathComponent == "Nib.app"
        let looseCopy = isLoose ? running.path : ""
        // Swap safely: move the old app aside first, move the new one in, check it has its
        // executable, and only then delete the old copy and the zips. On any failure the old
        // app goes back and the zips stay, so nothing is ever left half-installed.
        // Every step is logged to Updates/update.log.
        let script = """
        LOG="$UPDATES/update.log"
        exec >>"$LOG" 2>&1
        echo "--- $(date) installing $STAGED"
        while kill -0 "$PID" 2>/dev/null; do sleep 0.2; done
        if [ ! -x "$STAGED/Contents/MacOS/Nib" ]; then echo "staged app has no executable"; open "$TARGET"; exit 1; fi
        OLD="$(dirname "$STAGED")/Nib-old.app"
        if [ -e "$TARGET" ]; then
          mv "$TARGET" "$OLD" || { echo "could not move the old app aside"; open "$TARGET"; exit 1; }
        fi
        if ! ditto "$STAGED" "$TARGET" || [ ! -x "$TARGET/Contents/MacOS/Nib" ]; then
          echo "copy failed, restoring the old app"
          rm -rf "$TARGET"
          [ -e "$OLD" ] && mv "$OLD" "$TARGET"
          open "$TARGET"
          exit 1
        fi
        xattr -cr "$TARGET" 2>/dev/null
        rm -rf "$(dirname "$STAGED")"
        if [ -n "$LOOSE" ] && [ "$LOOSE" != "$TARGET" ]; then rm -rf "$LOOSE"; fi
        rm -f "$UPDATES"/Nib-build-*.zip "$UPDATES"/Nib-[0-9]*.zip
        rm -rf "$UPDATES"/Nib.app "$UPDATES"/Nib-build-*/
        echo "installed"
        open "$TARGET"
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        process.environment = [
            "PID": String(ProcessInfo.processInfo.processIdentifier),
            "TARGET": Self.installedApp.path,
            "STAGED": stagedApp.path,
            "LOOSE": looseCopy,
            "UPDATES": Self.updatesFolder.path,
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
        ]
        try process.run()
    }

    enum UpdateError: LocalizedError {
        case missingApp
        case toolFailed(String)

        var errorDescription: String? {
            switch self {
            case .missingApp: "the zip has no Nib.app inside"
            case .toolFailed(let tool): "\((tool as NSString).lastPathComponent) failed"
            }
        }
    }
}

/// major.minor.patch.
nonisolated struct AppVersion: Comparable, Hashable, Sendable, CustomStringConvertible {
    var major: Int
    var minor: Int
    var patch: Int

    init?(_ string: String) {
        let parts = string.split(separator: ".").map { Int($0) }
        guard (2...3).contains(parts.count), parts.allSatisfy({ $0 != nil }) else { return nil }
        major = parts[0] ?? 0
        minor = parts[1] ?? 0
        patch = parts.count > 2 ? (parts[2] ?? 0) : 0
    }

    var description: String { "\(major).\(minor).\(patch)" }

    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }
}

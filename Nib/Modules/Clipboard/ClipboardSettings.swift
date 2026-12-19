import Foundation
import Observation

/// Clipboard preferences, stored in UserDefaults under "clipboard.*".
@MainActor
@Observable
final class ClipboardSettings {
    static let defaultExcludedApps = [
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.apple.keychainaccess",
        "com.bitwarden.desktop",
    ]
    static let historyLimitRange = 50...1000

    @ObservationIgnored private let defaults: UserDefaults

    var historyLimit: Int { didSet { defaults.set(historyLimit, forKey: "clipboard.historyLimit") } }
    var storeText: Bool { didSet { defaults.set(storeText, forKey: "clipboard.storeText") } }
    var storeRichText: Bool { didSet { defaults.set(storeRichText, forKey: "clipboard.storeRichText") } }
    var storeImages: Bool { didSet { defaults.set(storeImages, forKey: "clipboard.storeImages") } }
    var storeFiles: Bool { didSet { defaults.set(storeFiles, forKey: "clipboard.storeFiles") } }
    var excludedBundleIDs: [String] { didSet { defaults.set(excludedBundleIDs, forKey: "clipboard.excluded") } }
    var pastePlainByDefault: Bool { didSet { defaults.set(pastePlainByDefault, forKey: "clipboard.pastePlainByDefault") } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let limit = defaults.object(forKey: "clipboard.historyLimit") as? Int ?? 200
        historyLimit = min(max(limit, Self.historyLimitRange.lowerBound), Self.historyLimitRange.upperBound)
        storeText = defaults.object(forKey: "clipboard.storeText") as? Bool ?? true
        storeRichText = defaults.object(forKey: "clipboard.storeRichText") as? Bool ?? true
        storeImages = defaults.object(forKey: "clipboard.storeImages") as? Bool ?? true
        storeFiles = defaults.object(forKey: "clipboard.storeFiles") as? Bool ?? true
        excludedBundleIDs = defaults.stringArray(forKey: "clipboard.excluded") ?? Self.defaultExcludedApps
        pastePlainByDefault = defaults.bool(forKey: "clipboard.pastePlainByDefault")
    }

    func isExcluded(_ bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return excludedBundleIDs.contains(bundleID)
    }
}

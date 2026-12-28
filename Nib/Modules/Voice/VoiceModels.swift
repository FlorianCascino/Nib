import Foundation

/// Something you said and what came of it.
nonisolated struct VoiceEntry: Identifiable, Equatable, Sendable {
    let id = UUID()
    var date = Date.now
    var spoken: String
    var result: String
    var tone: StatusTone
}

/// A command for later: "klik om half vier op het vinkje".
nonisolated struct ScheduledCommand: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var date: Date
    var spoken: String
    var commands: [VoiceCommand]
    /// The app that was in front when you said it.
    var bundleID: String?
    var appName: String
}

/// A standing order that is watching: "geef toestemming om te mergen als dit gevraagd wordt".
nonisolated struct ActiveOrder: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var order: StandingOrder
    var spoken: String
    var bundleID: String?
    var appName: String
    var until: Date
    var usesLeft: Int

    /// "Every time" still ends: the same evening, and after this many times.
    static let maximumUses = 20
    static let lifetime: TimeInterval = 8 * 3600

    func isActive(at now: Date) -> Bool { usesLeft > 0 && now < until }
}

/// The Voice section's settings, in UserDefaults.
@MainActor
@Observable
final class VoiceSettings {
    enum Key {
        static let language = "voice.language"
        static let dictateKey = "voice.dictateKey"
        static let commandKey = "voice.commandKey"
        static let askFirst = "voice.askBeforeRisky"
        static let tidy = "voice.tidyDictation"
        static let thinker = "voice.textModel"
        static let pointer = "voice.pointingModel"
        static let lookAtScreen = "voice.readScreenPicture"
    }

    static let languages: [(id: String, name: String)] = [
        ("nl-NL", "Nederlands"), ("nl-BE", "Nederlands (België)"), ("en-US", "English (US)"), ("en-GB", "English (UK)"),
        ("de-DE", "Deutsch"), ("fr-FR", "Français"), ("es-ES", "Español"), ("it-IT", "Italiano"),
    ]

    var language: String { didSet { defaults.set(language, forKey: Key.language) } }
    var dictateKey: HoldKey { didSet { defaults.set(dictateKey.rawValue, forKey: Key.dictateKey) } }
    var commandKey: HoldKey { didSet { defaults.set(commandKey.rawValue, forKey: Key.commandKey) } }
    /// Count down before sending, deleting, paying and the like.
    var askFirst: Bool { didSet { defaults.set(askFirst, forKey: Key.askFirst) } }
    /// Let the local model fix punctuation in dictated text.
    var tidy: Bool { didSet { defaults.set(tidy, forKey: Key.tidy) } }
    /// Understands loosely worded commands and rewrites text.
    var thinker: LocalReasoner.Choice { didSet { defaults.set(thinker.stored, forKey: Key.thinker) } }
    /// Finds icons without a name in a picture of the window. Off without a model.
    var pointer: LocalReasoner.Choice { didSet { defaults.set(pointer.stored, forKey: Key.pointer) } }
    /// Read words off a picture of the window when an app names nothing itself.
    var lookAtScreen: Bool { didSet { defaults.set(lookAtScreen, forKey: Key.lookAtScreen) } }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard, preferredLanguages: [String] = Locale.preferredLanguages) {
        self.defaults = defaults
        language = defaults.string(forKey: Key.language) ?? Self.defaultLanguage(preferredLanguages)
        dictateKey = defaults.string(forKey: Key.dictateKey).flatMap(HoldKey.init) ?? .rightCommand
        commandKey = defaults.string(forKey: Key.commandKey).flatMap(HoldKey.init) ?? .rightOption
        askFirst = defaults.object(forKey: Key.askFirst) as? Bool ?? true
        tidy = defaults.bool(forKey: Key.tidy)
        thinker = LocalReasoner.Choice(stored: defaults.string(forKey: Key.thinker))
        pointer = LocalReasoner.Choice(stored: defaults.string(forKey: Key.pointer) ?? "off")
        lookAtScreen = defaults.object(forKey: Key.lookAtScreen) as? Bool ?? true
    }

    var locale: Locale { Locale(identifier: language) }
    var languageName: String { Self.languages.first { $0.id == language }?.name ?? language }
    var speaksDutch: Bool { language.hasPrefix("nl") }

    /// Dutch anywhere in the Mac's languages wins, since commands work in both.
    nonisolated static func defaultLanguage(_ preferred: [String]) -> String {
        if let dutch = preferred.first(where: { $0.hasPrefix("nl") }) { return dutch.hasPrefix("nl-BE") ? "nl-BE" : "nl-NL" }
        return preferred.first?.hasPrefix("en-GB") == true ? "en-GB" : "en-US"
    }
}

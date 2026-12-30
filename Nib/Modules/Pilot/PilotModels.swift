import Foundation

/// Something you said and what came of it.
nonisolated struct PilotEntry: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var date = Date.now
    var spoken: String
    var result: String
    var tone: StatusTone
    /// For a task: what was done, step by step.
    var steps: [StepRecord]?
    var mode: PilotMode?
    /// Seconds it took.
    var duration: Double?
    /// The model that did the thinking.
    var engine: String?
    /// Where the time went.
    var pace: TaskPace?
    /// The steps as they can be done again. What was typed is left out of them.
    var recorded: [RecordedStep]?
}

/// A command for later: "klik om half vier op het vinkje".
nonisolated struct ScheduledCommand: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var date: Date
    var spoken: String
    var commands: [PilotCommand]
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

/// The Pilot section's settings, in UserDefaults.
@MainActor
@Observable
final class PilotSettings {
    enum Key {
        static let language = "pilot.language"
        static let dictateKey = "pilot.dictateKey"
        static let commandKey = "pilot.commandKey"
        static let askFirst = "pilot.askBeforeRisky"
        static let tidy = "pilot.tidyDictation"
        static let thinker = "pilot.textModel"
        static let pointer = "pilot.pointingModel"
        static let lookAtScreen = "pilot.readScreenPicture"
        static let mode = "pilot.mode"
        static let speaks = "pilot.speaksAnswers"
        static let microphone = "pilot.microphone"
        static let companion = "pilot.companion"
        static let stay = "pilot.modelStays"
        static let bothLanguages = "pilot.bothLanguages"
        static let murmurSpeech = "pilot.murmurSpeech"
        static let speech = "pilot.speechEngine"
        static let speechForCommands = "pilot.speechForCommands"
        static let plansFirst = "pilot.plansFirst"
        static let draftAtCursor = "pilot.draftAtCursor"
        static let leftOption = "pilot.leftOptionToo"
        static let orders = "pilot.ordersInDictation"
        static let keepsNumbers = "pilot.keepsNumbers"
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

    /// What a task does unless you say otherwise.
    var mode: PilotMode { didSet { defaults.set(mode.rawValue, forKey: Key.mode) } }
    /// Read answers aloud with the voice of macOS.
    var speaks: Bool { didSet { defaults.set(speaks, forKey: Key.speaks) } }
    /// The microphone to listen with; empty is the one macOS uses.
    var microphone: String { didSet { defaults.set(microphone, forKey: Key.microphone) } }
    /// Nib flies along over the screen while it works.
    var showsCompanion: Bool { didSet { defaults.set(showsCompanion, forKey: Key.companion) } }

    /// The left ⌥ does the same as the right one. Off, because that is a key you also hold
    /// for other things.
    var leftOptionToo: Bool { didSet { defaults.set(leftOptionToo, forKey: Key.leftOption) } }
    /// "Plak de link" and "nieuwe regel" do something while you dictate.
    var ordersInDictation: Bool { didSet { defaults.set(ordersInDictation, forKey: Key.orders) } }

    /// Numbers stay after a click, also when you only say "toon nummers".
    var keepsNumbers: Bool { didSet { defaults.set(keepsNumbers, forKey: Key.keepsNumbers) } }

    /// How long a model that Nib loaded stays ready.
    var stay: LocalReasoner.Stay { didSet { defaults.set(stay.rawValue, forKey: Key.stay) } }

    /// Listen for the other of Dutch and English at the same time. On, because a sentence in
    /// the wrong language comes out as nonsense.
    var bothLanguages: Bool { didSet { defaults.set(bothLanguages, forKey: Key.bothLanguages) } }
    /// Who writes down what you say. macOS always listens along: for the words while you
    /// talk, for commands hands-free, and when the other isn't ready.
    var speech: SpeechEngine { didSet { defaults.set(speech.stored, forKey: Key.speech) } }
    /// Not only for what you dictate, also for what you ask.
    var speechForCommands: Bool { didSet { defaults.set(speechForCommands, forKey: Key.speechForCommands) } }
    /// Show the steps of a bigger task first, and wait for a yes.
    var plansFirst: Bool { didSet { defaults.set(plansFirst, forKey: Key.plansFirst) } }

    /// The words you dictate show below the cursor while you talk.
    var showsDraft: Bool { didSet { defaults.set(showsDraft, forKey: Key.draftAtCursor) } }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard, preferredLanguages: [String] = Locale.preferredLanguages) {
        self.defaults = defaults
        Self.moveOldSettings(in: defaults)
        language = defaults.string(forKey: Key.language) ?? Self.defaultLanguage(preferredLanguages)
        dictateKey = defaults.string(forKey: Key.dictateKey).flatMap(HoldKey.init) ?? .rightCommand
        commandKey = defaults.string(forKey: Key.commandKey).flatMap(HoldKey.init) ?? .rightOption
        askFirst = defaults.object(forKey: Key.askFirst) as? Bool ?? true
        tidy = defaults.bool(forKey: Key.tidy)
        thinker = LocalReasoner.Choice(stored: defaults.string(forKey: Key.thinker))
        pointer = LocalReasoner.Choice(stored: defaults.string(forKey: Key.pointer) ?? "automatic")
        lookAtScreen = defaults.object(forKey: Key.lookAtScreen) as? Bool ?? true
        mode = defaults.string(forKey: Key.mode).flatMap(PilotMode.init) ?? .act
        speaks = defaults.bool(forKey: Key.speaks)
        microphone = defaults.string(forKey: Key.microphone) ?? ""
        showsCompanion = defaults.object(forKey: Key.companion) as? Bool ?? true
        leftOptionToo = defaults.bool(forKey: Key.leftOption)
        ordersInDictation = defaults.object(forKey: Key.orders) as? Bool ?? true
        keepsNumbers = defaults.bool(forKey: Key.keepsNumbers)
        stay = defaults.string(forKey: Key.stay).flatMap(LocalReasoner.Stay.init) ?? .hour
        bothLanguages = defaults.object(forKey: Key.bothLanguages) as? Bool ?? true
        // Up to 0.15 this was a switch for Murmur's model only.
        speech = defaults.string(forKey: Key.speech).map(SpeechEngine.init(stored:)) ?? (defaults.bool(forKey: Key.murmurSpeech) ? .nemotron : .system)
        speechForCommands = defaults.object(forKey: Key.speechForCommands) as? Bool ?? true
        plansFirst = defaults.bool(forKey: Key.plansFirst)
        showsDraft = defaults.object(forKey: Key.draftAtCursor) as? Bool ?? true
    }

    /// Up to 0.12 this section was called Voice. Takes its settings along, once.
    static func moveOldSettings(in defaults: UserDefaults) {
        let marker = "pilot.movedFromVoice"
        guard !defaults.bool(forKey: marker) else { return }
        defaults.set(true, forKey: marker)
        let names = ["language", "dictateKey", "commandKey", "askBeforeRisky", "tidyDictation", "textModel", "pointingModel", "readScreenPicture", "scheduled", "orders"]
        for name in names {
            guard let old = defaults.object(forKey: "voice.\(name)") else { continue }
            if defaults.object(forKey: "pilot.\(name)") == nil { defaults.set(old, forKey: "pilot.\(name)") }
            defaults.removeObject(forKey: "voice.\(name)")
        }
        let old = ModuleRegistry.enabledKey("voice"), new = ModuleRegistry.enabledKey("pilot")
        if let isOn = defaults.object(forKey: old) as? Bool, defaults.object(forKey: new) == nil { defaults.set(isOn, forKey: new) }
        defaults.removeObject(forKey: old)
    }

    var locale: Locale { Locale(identifier: language) }
    var languageName: String { Self.languages.first { $0.id == language }?.name ?? language }
    var speaksDutch: Bool { language.hasPrefix("nl") }
    /// The other language to listen for, when that is on.
    var otherLocale: Locale? { bothLanguages ? otherLanguage : nil }
    var otherLanguageName: String { speaksDutch ? "English" : "Dutch" }
    var otherLanguage: Locale? { speaksDutch ? Locale(identifier: "en-US") : (language.hasPrefix("en") ? Locale(identifier: "nl-NL") : nil) }

    /// Dutch anywhere in the Mac's languages wins, since commands work in both.
    nonisolated static func defaultLanguage(_ preferred: [String]) -> String {
        if let dutch = preferred.first(where: { $0.hasPrefix("nl") }) { return dutch.hasPrefix("nl-BE") ? "nl-BE" : "nl-NL" }
        return preferred.first?.hasPrefix("en-GB") == true ? "en-GB" : "en-US"
    }
}

import Foundation
import Observation

/// Focus timer preferences, stored under "timer.*".
@MainActor
@Observable
final class TimerSettings {
    @ObservationIgnored private let defaults: UserDefaults

    var focusMinutes: Int { didSet { save(focusMinutes, "focusMinutes") } }
    var shortBreakMinutes: Int { didSet { save(shortBreakMinutes, "shortBreakMinutes") } }
    var longBreakMinutes: Int { didSet { save(longBreakMinutes, "longBreakMinutes") } }
    var longBreakEvery: Int { didSet { save(longBreakEvery, "longBreakEvery") } }
    var autoStartBreaks: Bool { didSet { save(autoStartBreaks, "autoStartBreaks") } }
    var autoStartFocus: Bool { didSet { save(autoStartFocus, "autoStartFocus") } }
    var playSound: Bool { didSet { save(playSound, "playSound") } }
    var showInMenuBar: Bool { didSet { save(showInMenuBar, "showInMenuBar") } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func int(_ key: String, _ fallback: Int) -> Int { defaults.object(forKey: "timer.\(key)") as? Int ?? fallback }
        func bool(_ key: String, _ fallback: Bool) -> Bool { defaults.object(forKey: "timer.\(key)") as? Bool ?? fallback }
        focusMinutes = int("focusMinutes", 25)
        shortBreakMinutes = int("shortBreakMinutes", 5)
        longBreakMinutes = int("longBreakMinutes", 15)
        longBreakEvery = int("longBreakEvery", 4)
        autoStartBreaks = bool("autoStartBreaks", true)
        autoStartFocus = bool("autoStartFocus", false)
        playSound = bool("playSound", true)
        showInMenuBar = bool("showInMenuBar", true)
    }

    var config: TimerConfig {
        TimerConfig(focus: TimeInterval(focusMinutes * 60),
                    shortBreak: TimeInterval(shortBreakMinutes * 60),
                    longBreak: TimeInterval(longBreakMinutes * 60),
                    longBreakEvery: longBreakEvery,
                    autoStartBreaks: autoStartBreaks,
                    autoStartFocus: autoStartFocus)
    }

    private func save(_ value: Any, _ key: String) {
        defaults.set(value, forKey: "timer.\(key)")
    }
}

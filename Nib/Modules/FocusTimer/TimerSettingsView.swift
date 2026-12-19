import KeyboardShortcuts
import SwiftUI

struct TimerSettingsView: View {
    @Bindable var settings: TimerSettings
    let controller: FocusTimerController?

    var body: some View {
        Form {
            Section("Durations") {
                Stepper("Focus: \(settings.focusMinutes) min", value: $settings.focusMinutes, in: 5...120, step: 5)
                Stepper("Short break: \(settings.shortBreakMinutes) min", value: $settings.shortBreakMinutes, in: 1...30)
                Stepper("Long break: \(settings.longBreakMinutes) min", value: $settings.longBreakMinutes, in: 5...60, step: 5)
                Stepper("Long break after \(settings.longBreakEvery) focus sessions",
                        value: $settings.longBreakEvery, in: 2...8)
            }
            Section("Flow") {
                Toggle("Start breaks automatically", isOn: $settings.autoStartBreaks)
                Toggle("Start focus automatically after a break", isOn: $settings.autoStartFocus)
                Toggle("Play a sound when a session ends", isOn: $settings.playSound)
            }
            Section("Menu bar") {
                Toggle("Show remaining time next to Nib", isOn: $settings.showInMenuBar)
                KeyboardShortcuts.Recorder("Start / pause:", name: .focusTimerToggle)
            }
        }
        .formStyle(.grouped)
        .onChange(of: settings.config) { controller?.refreshConfig() }
    }
}

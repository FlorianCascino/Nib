import SwiftUI

struct SystemStatsSettingsView: View {
    @Bindable var module: SystemStatsModule
    @State private var patternsText = ""

    var body: some View {
        Form {
            Section("Menu bar") {
                Toggle("Show memory pressure dot next to Nib", isOn: $module.showDot)
                Text("Green: normal. Amber: elevated. Red: critical. Nib only sweats while it's amber or red.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Processes to watch") {
                TextField("Names", text: $patternsText, prompt: Text("llama-server, llama-cli, llama-*"))
                    .onSubmit(savePatterns)
                Text("Comma-separated process names. End with * to match a prefix.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Reset to llama.cpp defaults") {
                    patternsText = ProcessMatcher.defaultPatterns.joined(separator: ", ")
                    savePatterns()
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            patternsText = (module.sampler?.processPatterns ?? ProcessMatcher.defaultPatterns).joined(separator: ", ")
        }
        .onDisappear(perform: savePatterns)
    }

    private func savePatterns() {
        let patterns = patternsText
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        module.sampler?.processPatterns = patterns
    }
}

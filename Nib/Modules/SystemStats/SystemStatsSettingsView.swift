import SwiftUI

struct SystemStatsSettingsView: View {
    @Bindable var module: SystemStatsModule
    @State private var patternsText = ""

    var body: some View {
        Form {
            Section("Notch") {
                Toggle("Show a memory pressure dot beside the notch", isOn: $module.showDot)
Text("Amber when memory pressure is elevated, red when critical; no dot while it's normal. Nib sweats while it's amber or red.")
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

import SwiftUI

struct SystemStatsSettingsView: View {
    @Bindable var module: SystemStatsModule
    @State private var patternsText = ""

    var body: some View {
        Form {
            Section("Notch") {
                Toggle("Show a dot beside the notch", isOn: $module.showDot)
                Text("While a watched model process runs, a dot shows it's loaded: green when memory is fine, amber when pressure is elevated, red when critical. Without a model, the dot only appears when pressure is amber or red. Nib sweats while it's amber or red.")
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

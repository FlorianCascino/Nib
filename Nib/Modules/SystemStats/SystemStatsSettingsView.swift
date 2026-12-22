import SwiftUI

struct SystemStatsSettingsView: View {
    @Bindable var module: SystemStatsModule

    var body: some View {
        Form {
            Section("Notch") {
                Toggle("Show a memory pressure dot beside the notch", isOn: $module.showDot)
Text("Amber when memory pressure is elevated, red when critical; no dot while it's normal. Nib sweats while it's amber or red.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Local models") {
                Text("Load and unload models in the Llama app. The Server room shows what runs: llama.cpp models from the Llama app and the speech model Murmur uses.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

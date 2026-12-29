import SwiftUI

/// Settings → Pilot: working in documents, with what each app needs for that once.
struct PilotWorkSection: View {
    let module: PilotModule
    @State private var problem: String?
    @State private var states: [WorkApp: String] = [:]
    @State private var checking: WorkApp?

    private var office: [WorkApp] { WorkApp.allCases.filter { $0.isOffice && WorkPlaces.isInstalled($0) } }

    var body: some View {
        Section("Word, PowerPoint, Excel and Figma") {
            Text("In these apps Pilot works in the document itself instead of through buttons: “make five slides about …”, “put comments where it is unclear”, “sort by revenue”, “ten ideas on stickies”.")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(office, id: \.self) { app in
                LabeledContent(app.name) {
                    if checking == app { ProgressView().controlSize(.small) }
                    else if let state = states[app] { Text(state).foregroundStyle(state == Self.allowed ? Color.secondary : Color.orange) }
                    else { Button("Allow…") { allow(app) }.help("macOS asks once whether Nib may work in \(app.name)") }
                }
            }
            if !office.isEmpty {
                Text("macOS asks once for each app whether Nib may control it. You can change that in System Settings → Privacy & Security → Automation. The app has to be open.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            LabeledContent("Plugin for Figma and FigJam") {
                if module.runner?.places.figma.isConnected == true { Text("Connected").foregroundStyle(.secondary) }
                Button("Show in Finder") { show() }
            }
            Text("Needed once, in the Figma app for Mac: open a file, choose Plugins → Development → Import plugin from manifest…, and pick the file manifest.json that this button shows. From then on Nib starts the plugin itself. It speaks only with Nib on this Mac.")
                .font(.caption).foregroundStyle(.secondary)
            if let problem { Text(problem).font(.caption).foregroundStyle(.orange) }
        }
    }

    private static let allowed = "Allowed"

    private func allow(_ app: WorkApp) {
        guard WorkPlaces.running(app) != nil else {
            problem = "Open \(app.name) first, and try again."
            return
        }
        problem = nil
        checking = app
        Task {
            states[app] = await OfficeScript.isAllowed(app) ? Self.allowed : "Not allowed"
            checking = nil
        }
    }

    private func show() {
        do {
            let file = try module.runner?.places.figma.install() ?? FigmaBridge().install()
            NSWorkspace.shared.activateFileViewerSelecting([file])
            problem = nil
        } catch { problem = error.localizedDescription }
    }
}

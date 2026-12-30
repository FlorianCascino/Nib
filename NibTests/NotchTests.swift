import Foundation
import Testing
@testable import Nib

@Suite struct NotchGeometryTests {
    let geometry = NotchGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                                 notchSize: CGSize(width: 200, height: 32), hasNotch: true)

    @Test func closedShapeIsNotchPlusWings() {
        let size = geometry.closedSize(wing: 30)
        #expect(size == CGSize(width: 260, height: 32))
        // Nothing to show: just the notch.
        #expect(geometry.closedSize(wing: 0).width == 200)
    }

    @Test func shapesHangFromTheTopCentre() {
        let rect = geometry.screenRect(for: CGSize(width: 260, height: 32))
        #expect(rect.midX == 756)
        #expect(rect.maxY == 982)
    }

    @Test func windowHoldsTheOpenPanel() {
        #expect(geometry.windowSize.width >= geometry.openSize.width)
        #expect(geometry.windowSize.height >= geometry.openSize.height)
        #expect(geometry.windowFrame.maxY == 982)
    }

    @Test func wingGrowsForTimerText() {
        let dot = NotchStatus(id: "a", tone: .good, label: "a", moduleID: "x")
        let timer = NotchStatus(id: "b", tone: .busy, label: "b", text: "24:59", moduleID: "x")
        #expect(NotchGeometry.wing(forStatuses: []) == 0)
        #expect(NotchGeometry.wing(forStatuses: [dot]) == NotchGeometry.minimumWing)
        #expect(NotchGeometry.wing(forStatuses: [dot, timer]) > NotchGeometry.minimumWing)
    }
}

@Suite struct CommandLineTests {
    @Test func plainTextBecomesTheTitle() {
        let info = NibCommandLine.message(from: ["Nib", "--notify", "Export finished"], stdinJSON: nil)
        #expect(info["title"] == "Export finished")
        #expect(info["event"] == "done")
        #expect(info["detail"] == nil)
    }

    @Test func namesTheAppToOpen() {
        let info = NibCommandLine.message(from: ["Nib", "--notify", "Done", "--app", "com.example.app"], stdinJSON: nil)
        #expect(info["app"] == "com.example.app")
        #expect(info["title"] == "Done")
    }

    @Test func helpersBelongToTheOutermostApp() {
        #expect(ProcessList.outermostApp(in: "/Applications/Figma.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper")
            == "/Applications/Figma.app")
        #expect(ProcessList.outermostApp(in: "/usr/bin/login") == nil)
    }

    @Test func claudeNotificationNeedsAttention() {
        let payload: [String: Any] = ["hook_event_name": "Notification",
                                      "message": "Claude needs your permission to use Bash",
                                      "cwd": "/Users/me/code/nib"]
        let info = NibCommandLine.message(from: ["Nib", "--notify", "--source", "claude", "--event", "done", "--stdin"],
                                          stdinJSON: payload)
        #expect(info["event"] == "attention")
        #expect(info["title"] == "Claude Code needs you")
        #expect(info["detail"] == "Claude needs your permission to use Bash · nib")
    }

    @Test func claudeStopIsDone() {
        let info = NibCommandLine.message(from: ["Nib", "--notify", "--source", "claude", "--event", "done", "--stdin"],
                                          stdinJSON: ["hook_event_name": "Stop", "cwd": "/tmp/site"])
        #expect(info["title"] == "Claude Code is done")
        #expect(info["detail"] == "site")
    }

    @Test func codexPayloadIsTheLastArgument() {
        let json = #"{"type":"agent-turn-complete","cwd":"/Users/me/app","last-assistant-message":"Fixed the build"}"#
        let info = NibCommandLine.message(from: ["Nib", "--notify", "--source", "codex", json], stdinJSON: nil)
        #expect(info["title"] == "Codex is done")
        #expect(info["detail"] == "app · Fixed the build")
    }
}

@Suite struct HookInstallerTests {
    @Test func codexLineGoesAboveTables() {
        let original = "model = \"o4\"\n\n[profiles.fast]\nmodel = \"mini\"\n"
        let added = HookInstaller.addingCodexLine(to: original)
        #expect(HookInstaller.codexState(of: added) == .connected)
        #expect(added.range(of: "notify")!.lowerBound < added.range(of: "[profiles")!.lowerBound)
        #expect(HookInstaller.removingCodexLine(from: added) == original)
    }

    @Test func otherNotifyIsAConflict() {
        if case .conflict = HookInstaller.codexState(of: "notify = [\"terminal-notifier\"]\n") {} else {
            Issue.record("expected a conflict")
        }
        // A notify key inside a table isn't the top-level one.
        #expect(HookInstaller.codexState(of: "[tui]\nnotify = true\n") == .notInstalled)
    }
}

@Suite struct NotchLeadTests {
    let recording = NotchStatus(id: "murmur.recording", tone: .live, label: "Recording", moduleID: "murmur", activity: .recording)
    let model = NotchStatus(id: "llama.loaded", tone: .good, label: "Model loaded", moduleID: "llama", activity: .serving)
    let pressure = NotchStatus(id: "systemStats.pressure", tone: .attention, label: "Pressure", moduleID: "systemStats")

    @Test func pilotingLeadsAfterARecording() {
        let pilot = NotchStatus(id: "pilot.listening", tone: .live, label: "Listening to you", moduleID: "pilot", activity: .piloting)
        #expect(NotchController.lead(of: [model, pilot])?.id == pilot.id)
        #expect(NotchController.lead(of: [model, pilot, recording])?.id == recording.id)
        #expect(NotchController.remaining([model, pilot], lead: pilot).isEmpty)
    }

    @Test func recordingLeadsAndFoldsInAHealthyModel() {
        let all = [model, recording, pressure]
        #expect(NotchController.lead(of: all)?.id == recording.id)
        #expect(NotchController.remaining(all, lead: recording).map(\.id) == [pressure.id])
    }

    @Test func modelComesBackGreenWhenRecordingStops() {
        let all = [model, pressure]
        #expect(NotchController.lead(of: all)?.id == model.id)
        #expect(NotchController.remaining(all, lead: model).map(\.id) == [pressure.id])
    }

    @Test func aStrainedModelStaysVisibleWhileRecording() {
        var strained = model
        strained.tone = .attention
        #expect(NotchController.remaining([strained, recording], lead: recording).map(\.id) == [strained.id])
    }

    @Test func sameColourDotsShowOnce() {
        let awake = NotchStatus(id: "keepAwake.on", tone: .good, label: "Awake", moduleID: "keepAwake")
        let busyA = NotchStatus(id: "a.busy", tone: .busy, label: "A", moduleID: "alerts")
        let busyB = NotchStatus(id: "b.busy", tone: .busy, label: "B", moduleID: "alerts")
        let usage = NotchStatus(id: "usage", tone: .busy, label: "Usage", text: "40%", moduleID: "claudeUsage")
        let shown = NotchController.remaining([model, awake, busyA, busyB, usage], lead: model).map(\.id)
        #expect(shown == [busyA.id, usage.id])
    }

}

@MainActor
@Suite struct AlertActionTests {
    @Test func removesOneAlertAndKeepsTheRest() {
        let module = AlertsModule()
        module.post(NibAlert(source: "script", kind: .done, title: "First"))
        module.post(NibAlert(source: "script", kind: .done, title: "Second"))
        module.remove(module.alerts[0].id)
        #expect(module.alerts.map(\.title) == ["First"])
    }

    @Test func openingWithoutAnAppOnlyMarksItSeen() {
        let module = AlertsModule()
        module.post(NibAlert(source: "script", kind: .attention, title: "Question"))
        module.open(module.alerts[0].id)
        #expect(module.unseenCount == 0)
        #expect(module.alerts.count == 1)
    }

    /// Settings → Alerts: a name field lets go of the keyboard after its row was removed.
    @Test func aFieldOfARemovedWebAppIsHarmless() {
        let module = AlertsModule()
        let before = module.webApps
        defer { module.webApps = before }
        let app = WatchedWebApp(name: "New app", match: "")
        module.webApps.append(app)
        let row = module.binding(for: app)
        row.wrappedValue.name = "Gamma"
        #expect(module.webApps.last?.name == "Gamma")
        module.remove(webApp: app.id)
        #expect(module.webApps == before)
        row.wrappedValue.name = "Too late"
        #expect(row.wrappedValue.id == app.id)
        #expect(module.webApps == before)
    }

    @Test func comingByClearsWhatWasWaiting() throws {
        let module = AlertsModule()
        let context = try ModuleContext.testing()
        module.start(context: context)
        defer { module.stop() }
        module.post(NibAlert(source: "script", kind: .done, title: "Waiting"))
        #expect(module.notchStatus.map(\.id) == ["alerts.done"])
        context.events.post(.panelShown(true))
        #expect(module.alerts.count == 1)
        module.post(NibAlert(source: "script", kind: .done, title: "During the visit"))
        context.events.post(.panelShown(false))
        #expect(module.alerts.map(\.title) == ["During the visit"])
        // Seen in the Alerts section: gone too.
        context.events.post(.panelShown(true))
        module.post(NibAlert(source: "script", kind: .done, title: "Read at once"))
        module.markAllSeen()
        context.events.post(.panelShown(false))
        #expect(module.alerts.isEmpty)
        #expect(module.notchStatus.isEmpty)
    }

    @Test func removingAtTheNotchReachesTheList() throws {
        let module = AlertsModule()
        let context = try ModuleContext.testing()
        module.start(context: context)
        defer { module.stop() }
        module.post(NibAlert(source: "script", kind: .done, title: "Done"))
        context.events.post(.noticeRemoved(id: module.alerts[0].id))
        #expect(module.alerts.isEmpty)
    }
}

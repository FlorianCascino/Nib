import Foundation
import Testing
@testable import Nib

@Suite struct NotchGeometryTests {
    let geometry = NotchGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                                 notchSize: CGSize(width: 200, height: 32), hasNotch: true)

    @Test func closedShapeIsNotchPlusWings() {
        let size = geometry.closedSize(wing: 30)
        #expect(size == CGSize(width: 260, height: 32))
        // Never narrower than the minimum wing.
        #expect(geometry.closedSize(wing: 5).width == 260)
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
        #expect(NotchGeometry.wing(forStatuses: []) == NotchGeometry.minimumWing)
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

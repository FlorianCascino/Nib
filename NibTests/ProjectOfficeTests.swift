import Foundation
import Testing
@testable import Nib

private let fixture = #"""
{"version":"0.3.0","url":"http://127.0.0.1:2612","mcpUrl":"http://127.0.0.1:2612/mcp",
"waiting":[{"project":"landing-page","projectName":"Landing page","run":"7756a495","step":"approve-brief","title":"Approve the direction","note":"Calm and typographic.","since":"2026-12-22T09:59:04.601Z","url":"http://127.0.0.1:2612/#/p/landing-page/workflow"}],
"projects":[{"id":"landing-page","name":"Landing page","folder":"","url":"http://127.0.0.1:2612/#/p/landing-page/workflow","mcpUrl":"http://127.0.0.1:2612/mcp/landing-page","runCommand":null,"run":{"id":"7756a495","task":"Landing page for the studio","startedAt":"2026-12-22T09:59:04.570Z","updatedAt":"2026-12-22T09:59:04.601Z","done":1,"total":5,"current":[],"failed":[]},"lastRun":{"id":"7756a495","status":"active","task":"Landing page for the studio","updatedAt":"2026-12-22T09:59:04.601Z"}}],
"favorites":[{"id":"agent/code-reviewer","type":"agent","name":"Code reviewer","description":"Expert code review specialist.","descriptionNl":"Kijkt nieuwe code na.","department":"Quality","color":"#73ce95","symbol":"checkmark.seal","textUrl":"/api/v1/text/agent/code-reviewer"}]}
"""#

private func overview(_ json: String) throws -> ProjectOfficeOverview {
    try #require(ProjectOfficeOverview.parse(Data(json.utf8)))
}

@Suite struct ProjectOfficeParsingTests {
    @Test func readsTheFixture() throws {
        let parsed = try overview(fixture)
        #expect(parsed.version == "0.3.0")
        #expect(parsed.mcpUrl == "http://127.0.0.1:2612/mcp")
        let waiting = try #require(parsed.waiting.first)
        #expect(waiting.title == "Approve the direction")
        #expect(waiting.since != nil)
        let project = try #require(parsed.projects.first)
        #expect(project.runCommand == nil)
        #expect(project.run?.done == 1 && project.run?.total == 5)
        #expect(project.run?.updatedAt != nil)
        #expect(project.lastRun?.status == "active")
        let favorite = try #require(parsed.favorites.first)
        #expect(favorite.id == "agent/code-reviewer")
        #expect(favorite.rgb != nil)
    }

    @Test func toleratesNullAndMissingFields() throws {
        let parsed = try overview(#"{"projects":[{"id":"a","run":null,"lastRun":null},{"name":"no id"}],"extra":{"x":1}}"#)
        #expect(parsed.projects.count == 1)
        #expect(parsed.projects[0].name == "a")
        #expect(parsed.projects[0].run == nil && parsed.projects[0].lastRun == nil)
        #expect(parsed.waiting.isEmpty && parsed.favorites.isEmpty)
        #expect(ProjectOfficeOverview.parse(Data("not json".utf8)) == nil)
    }

    @Test func serviceFileMissingOrDamaged() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "nib-po-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "service.json")
        #expect(ProjectOfficeService.read(from: file) == .missing)
        try Data("{broken".utf8).write(to: file)
        #expect(ProjectOfficeService.read(from: file) == .damaged)
        try Data(#"{"app":"project-office","version":"0.3.0","node":"/opt/homebrew/bin/node","cli":"/a b/bin/project-office.js","port":2612,"url":"http://127.0.0.1:2612","log":"/tmp/po.log"}"#.utf8).write(to: file)
        guard case .found(let service) = ProjectOfficeService.read(from: file) else {
            Issue.record("expected the service")
            return
        }
        #expect(service.cli == "/a b/bin/project-office.js")
        #expect(service.url.port == 2612)
    }

    @Test func commandOutput() {
        let ok = ProjectOfficeCommandResult.parse(output: "Starting…\n{\"running\":true,\"version\":\"0.3.0\",\"pid\":42,\"url\":\"http://127.0.0.1:2612\"}\n", exitCode: 0)
        #expect(ok.running && ok.pid == 42 && ok.error == nil)
        let off = ProjectOfficeCommandResult.parse(output: "{\"running\":false,\"url\":\"http://127.0.0.1:2612\"}", exitCode: 0)
        #expect(!off.running && off.error == nil)
        let failed = ProjectOfficeCommandResult.parse(output: "{\"running\":false,\"error\":\"Port 2612 is in use\"}", exitCode: 1)
        #expect(failed.error == "Port 2612 is in use")
        let garbage = ProjectOfficeCommandResult.parse(output: "", exitCode: 1)
        #expect(!garbage.running && garbage.error != nil)
    }

    @Test func favoritePathKeepsItsSlash() throws {
        let base = try #require(URL(string: "http://127.0.0.1:2612"))
        #expect(ProjectOfficeClient.url(base, path: "api/v1/favorites/agent/code-reviewer").absoluteString
                == "http://127.0.0.1:2612/api/v1/favorites/agent/code-reviewer")
        #expect(ProjectOfficeClient.url(base, path: "/api/v1/text/agent/x").absoluteString
                == "http://127.0.0.1:2612/api/v1/text/agent/x")
    }
}

@Suite struct ProjectOfficeNoticeTests {
    @Test func nothingAtFirstPollAndEachWaitOnce() throws {
        var tracker = ProjectOfficeTracker()
        let first = try overview(fixture)
        #expect(tracker.update(with: first).isEmpty)
        #expect(tracker.update(with: first).isEmpty)
        var next = first
        next.waiting[0].step = "approve-copy"
        next.waiting[0].sinceText = "2026-12-22T10:30:00.000Z"
        #expect(tracker.update(with: next).count == 1)
        #expect(tracker.update(with: next).isEmpty)
    }

    @Test func finishedOnceWhenAKnownRunEnds() throws {
        var tracker = ProjectOfficeTracker()
        var state = try overview(fixture)
        _ = tracker.update(with: state)
        state.projects[0].run = nil
        state.projects[0].lastRun?.status = "finished"
        let notices = tracker.update(with: state)
        #expect(notices == [.finished(title: "Landing page is done", detail: "Landing page for the studio")])
        #expect(tracker.update(with: state).isEmpty)
    }

    @Test func aRunThatWasAlreadyFinishedIsQuiet() throws {
        var tracker = ProjectOfficeTracker()
        var state = try overview(fixture)
        state.projects[0].lastRun?.status = "finished"
        #expect(tracker.update(with: state).isEmpty)
        #expect(tracker.update(with: state).isEmpty)
    }
}

@Suite struct ProjectOfficeNotchTests {
    @Test func priorities() throws {
        var state = try overview(fixture)
        let now = try #require(ProjectOfficeDates.parse("2026-12-22T10:05:00.000Z"))
        #expect(ProjectOfficeNotch.status(for: state, now: now)?.tone == .attention)

        state.projects[0].run?.failed = ["build"]
        #expect(ProjectOfficeNotch.status(for: state, now: now)?.tone == .critical)

        state.projects[0].run?.failed = []
        state.waiting = []
        #expect(ProjectOfficeNotch.status(for: state, now: now) == nil)   // running, nothing in progress

        state.projects[0].run?.current = ["write-copy"]
        let working = ProjectOfficeNotch.status(for: state, now: now)
        #expect(working?.tone == .busy && working?.activity == .working)

        let later = now.addingTimeInterval(31 * 60)
        #expect(ProjectOfficeNotch.status(for: state, now: later) == nil)  // stale for 30 minutes
        #expect(ProjectOfficeNotch.status(for: nil) == nil)
    }
}

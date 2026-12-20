import Foundation
import Testing
@testable import Nib

@Suite struct ClaudeUsageTests {
    let line = #"{"type":"assistant","cwd":"/Users/me/nib","requestId":"req_1","timestamp":"2026-12-20T09:15:00.123Z","message":{"id":"msg_1","model":"claude-opus-5-5-20261101","usage":{"input_tokens":10,"output_tokens":200,"cache_creation_input_tokens":1000,"cache_read_input_tokens":5000}}}"#

    @Test func parsesAnAssistantLine() throws {
        let parsed = try #require(UsageScanner.parse(line: Data(line.utf8)))
        #expect(parsed.entry.tokens == 1210)
        #expect(parsed.entry.cacheRead == 5000)
        #expect(parsed.entry.project == "nib")
        #expect(parsed.key == "msg_1:req_1")
    }

    @Test func skipsLinesWithoutUsage() {
        #expect(UsageScanner.parse(line: Data(#"{"type":"user","message":{"content":"hi"}}"#.utf8)) == nil)
    }

    @Test func modelNames() {
        #expect(UsageScanner.displayName(model: "claude-opus-5-5-20261101") == "Opus 5.5")
        #expect(UsageScanner.displayName(model: "claude-sonnet-5-5") == "Sonnet 5.5")
    }

    @Test func fiveHourBlocksStartOnTheHour() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        func entry(_ stamp: String) throws -> UsageEntry {
            UsageEntry(date: try #require(UsageScanner.parseDate(stamp)), model: "m", input: 1, output: 1,
                       cacheCreation: 0, cacheRead: 0, project: "p")
        }
        let entries = [try entry("2026-12-20T09:15:00Z"), try entry("2026-12-20T13:59:00Z"),
                       try entry("2026-12-20T14:01:00Z")]
        let blocks = UsageScanner.blocks(entries, calendar: calendar)
        #expect(blocks.count == 2)
        #expect(blocks[0].start == UsageScanner.parseDate("2026-12-20T09:00:00Z"))
        #expect(blocks[0].messages == 2)
        #expect(blocks[1].start == UsageScanner.parseDate("2026-12-20T14:00:00Z"))
    }

    @Test func scannerReadsOnlyNewLines() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "nib-usage-\(UUID().uuidString)")
        let project = root.appending(path: "proj")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let file = project.appending(path: "s.jsonl")
        let now = try #require(UsageScanner.parseDate("2026-12-20T10:00:00Z"))
        try (line + "\n").write(to: file, atomically: true, encoding: .utf8)
        let scanner = UsageScanner(roots: [root])
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let first = await scanner.scan(now: now, calendar: calendar)
        #expect(first.todayTokens == 1210)
        // The same reply streamed twice counts once; a new one adds up.
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((line + "\n" + line.replacingOccurrences(of: "msg_1", with: "msg_2") + "\n").utf8))
        try handle.close()
        let second = await scanner.scan(now: now, calendar: calendar)
        #expect(second.todayTokens == 2420)
        #expect(second.todayMessages == 2)
    }
}

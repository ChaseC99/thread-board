import Foundation
import Testing

@testable import ThreadBoard

@Suite(.enabled(if: ProcessInfo.processInfo.environment["THREAD_BOARD_LIVE_TESTS"] == "1"))
struct CodexIntegrationTests {
    @Test func localHistory() throws {
        let feed = Feed()
        defer { feed.close() }
        let (entries, _) = try feed.load(30, true)
        let first = try #require(entries.first, "Expected at least one local thread")
        #expect(entries.contains { $0.lastPromptAt != nil }, "history includes prompt times")
        let (targeted, _) = try feed.load(30, true, ids: [first.id])
        try #require(targeted.count == 1 && targeted.first?.id == first.id, "targeted discovery")
        let backfill = feed.promptTimes(for: [first.id])
        #expect(
            backfill.count == 1 && backfill[first.id] == targeted.first?.lastPromptAt, "saved thread timestamp lookup")
    }

    @Test func usage() throws {
        let feed = Feed()
        defer { feed.close() }
        _ = try feed.readUsage()
    }
}

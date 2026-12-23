import Foundation
import Testing

@testable import ThreadBoard

@Suite(.enabled(if: ProcessInfo.processInfo.environment["THREAD_BOARD_LIVE_TESTS"] == "1"))
struct CodexIntegrationTests {
    @Test func localHistory() throws {
        let feed = Feed()
        defer { feed.close() }
        let entries = try feed.load(1)
        let first = try #require(entries.first, "Expected at least one local thread")
        #expect(entries.contains { $0.lastPromptAt != nil }, "history includes prompt times")
        let targeted = try feed.load(1, ids: [first.id])
        try #require(targeted.count == 1 && targeted.first?.id == first.id, "targeted discovery")
        let backfill = feed.promptTimes(for: [first.id])
        #expect(
            backfill.count == 1 && backfill[first.id] == targeted.first?.lastPromptAt, "saved thread timestamp lookup")
    }
}

import Foundation
import Testing

@testable import ThreadBoard

struct UsageTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func coloredTipKeepsWeeklyScaleAndPace() throws {
        let week = UsageWindow(remaining: 68, reset: now.addingTimeInterval(3 * 86400), minutes: 10080)
        let session = UsageWindow(remaining: 18, reset: now.addingTimeInterval(300), minutes: 300)
        let progress = UsageProgress(window: week, fiveHour: session, date: now)
        #expect(progress.remaining == 0.68)
        #expect(abs(progress.tipStart - 0.5576) < 0.00001)
        let pace = try #require(progress.pace)
        #expect(abs(3.0 / 7 - pace) < 0.00001)
        let codex = UsageProgress(window: week, fiveHour: nil, date: now)
        #expect(codex.tipStart == codex.remaining && codex.pace == pace)
        let expired = UsageProgress(window: week, fiveHour: session, date: now.addingTimeInterval(300))
        #expect(expired.tip == 0 && expired.remaining == progress.remaining)
        let full = UsageWindow(remaining: 100, reset: nil, minutes: 300)
        #expect(UsageProgress(window: week, fiveHour: full, date: now).tipStart == 0)
        let nextWeek = UsageProgress(window: week, fiveHour: full, date: now.addingTimeInterval(4 * 86400))
        #expect(nextWeek.remaining == 0 && nextWeek.pace == nil)
    }

    @Test func claudeLocalUsage() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let cache = root.appending(path: "Cache/Cache_Data")
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let history = root.appending(path: "plan-usage-history.json")
        let org = UUID().uuidString.lowercased()
        func sample(_ date: Date, weekly: Int, session: Int) throws {
            let object: Dict = ["samples": [["org": org, "t": date.timeIntervalSince1970 * 1000,
                                            "u": ["sd": weekly, "fh": session]] as Dict]]
            try JSONSerialization.data(withJSONObject: object).write(to: history)
        }
        #expect(ClaudeUsage.read(in: root, at: now) == nil)
        try sample(now.addingTimeInterval(-20), weekly: 11, session: 35)
        let initial = try #require(ClaudeUsage.read(in: root, at: now))
        #expect(initial.weekly?.remaining == 89 && initial.fiveHour?.remaining == 65)
        #expect(initial.weekly?.reset == nil)
        #expect(ClaudeUsage.read(in: root, at: now.addingTimeInterval(18000))?.fiveHour == nil)
        #expect(ClaudeUsage.read(in: root, at: now.addingTimeInterval(604800)) == nil)

        let key = Data("1/0/https://claude.ai/api/organizations/\(org)/usage?via=plan&pace=1".utf8)
        let file = cache.appending(path: ClaudeUsage.cacheName(key))
        let weeklyReset = now.addingTimeInterval(245000)
        let shortReset = now.addingTimeInterval(1200)
        let response = Data("""
            {"seven_day":{"utilization":32.0,"resets_at":"\(weeklyReset.ISO8601Format())"},
             "five_hour":{"utilization":82,"resets_at":"\(shortReset.ISO8601Format(Date.ISO8601FormatStyle(includingFractionalSeconds: true)))"}}
            """.utf8)
        var header = Data(count: 24)
        header[12] = UInt8(key.count)
        let footer = Data([0xd8, 0x41, 0x0d, 0x97, 0x45, 0x6f, 0xfa, 0xf4]) + Data(count: 16)
        // A single raw block in a Zstandard frame, followed by the two
        // Chromium stream footers and an optional key digest.
        let block = (response.count << 3) | 1
        var data = header + key
        data += Data([0x28, 0xb5, 0x2f, 0xfd, 0x20, UInt8(response.count),
                      UInt8(truncatingIfNeeded: block), UInt8(block >> 8), 0])
        data += response + footer
        var last = footer
        last[8] = 3
        data += Data(count: 32) + last
        func writeCache(_ bytes: Data) throws {
            try bytes.write(to: file)
            try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-10)], ofItemAtPath: file.path)
        }
        try writeCache(data)
        let reading = try #require(ClaudeUsage.read(in: root, at: now))
        #expect(reading.weekly == UsageWindow(remaining: 68, reset: weeklyReset, minutes: 10080))
        #expect(reading.fiveHour == UsageWindow(remaining: 18, reset: shortReset, minutes: 300))
        try writeCache(header + key + response + footer + footer)
        #expect(ClaudeUsage.read(in: root, at: now) == reading)
        let after = try #require(ClaudeUsage.read(in: root, at: shortReset))
        #expect(after.weekly == reading.weekly && after.fiveHour == nil)
        try sample(now, weekly: 33, session: 88)
        let newer = try #require(ClaudeUsage.read(in: root, at: now))
        #expect(newer.weekly?.remaining == 67 && newer.weekly?.reset == weeklyReset)
        #expect(newer.fiveHour?.remaining == 12 && newer.fiveHour?.reset == shortReset)
        try sample(shortReset, weekly: 34, session: 0)
        let restarted = try #require(ClaudeUsage.read(in: root, at: shortReset))
        #expect(restarted.fiveHour?.remaining == 100 && restarted.fiveHour?.reset == nil)
        try writeCache(data.prefix(18))
        #expect(ClaudeUsage.read(in: root, at: shortReset)?.weekly?.reset == nil)
        try sample(now.addingTimeInterval(-20), weekly: 11, session: 35)
        var other = data
        other[25] = 0
        try writeCache(other)
        #expect(ClaudeUsage.read(in: root, at: now) == initial)
        try sample(now, weekly: 101, session: -1)
        #expect(ClaudeUsage.read(in: root, at: now) == nil)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["THREAD_BOARD_CLAUDE_USAGE_LIVE_TESTS"] == "1"))
    func desktopCache() throws {
        let now = Date.now
        let week = try #require(ClaudeUsage.read(at: now)?.weekly)
        #expect((0...100).contains(week.remaining))
        #expect(week.elapsed(now) != nil)
    }
}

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
        #expect(abs(progress.tipStart - 0.662) < 0.00001)
        let pace = try #require(progress.pace)
        #expect(abs(3.0 / 7 - pace) < 0.00001)
        let codex = UsageProgress(window: week, fiveHour: nil, date: now)
        #expect(codex.tipStart == codex.remaining && codex.pace == pace)
        let expired = UsageProgress(window: week, fiveHour: session, date: now.addingTimeInterval(300))
        #expect(expired.tip == 0 && expired.remaining == progress.remaining)
        let full = UsageWindow(remaining: 100, reset: nil, minutes: 300)
        let fallback = UsageProgress(window: .init(remaining: 95), fiveHour: full, date: now)
        #expect(fallback.tip == 0.10 && fallback.tipStart == 0.85)
        let half = UsageWindow(remaining: 50, reset: nil, minutes: 300)
        let learned = UsageProgress(window: week, fiveHour: half, weeklyShare: 0.08, date: now)
        #expect(learned.tip == 0.04 && learned.remaining == 0.68 && learned.pace == pace)
        let limited = UsageProgress(window: .init(remaining: 3), fiveHour: full, date: now)
        #expect(limited.tip == limited.remaining && limited.tipStart == 0)
        let nextWeek = UsageProgress(window: week, fiveHour: full, date: now.addingTimeInterval(4 * 86400))
        #expect(nextWeek.remaining == 0 && nextWeek.tip == 0 && nextWeek.pace == nil)
    }

    @Test func learnsFromDistinctSessionsAndRejectsOutliers() throws {
        var calibration = ClaudeUsageCalibration()
        let week = now.addingTimeInterval(7 * 86400)
        func sample(_ session: Int, _ minutes: Double, _ used: Double, _ weekly: Double) {
            let start = now.addingTimeInterval(Double(session) * 18000)
            calibration.observe(.init(
                date: start.addingTimeInterval(minutes * 60),
                sessionReset: used == 0 ? nil : start.addingTimeInterval(18000),
                weeklyReset: week, sessionUsed: used, weeklyUsed: weekly, precise: true))
        }
        sample(0, 0, 0, 1)
        sample(0, 20, 10, 2)
        sample(0, 30, 20, 3)
        sample(0, 40, 50, 5)
        sample(0, 40, 50, 5)
        sample(1, 10, 30, 8)
        sample(1, 60, 55, 10)
        #expect(calibration.weeklyShare == nil)
        sample(2, 0, 0, 10)
        sample(2, 60, 20, 20) // unrelated weekly usage
        #expect(calibration.weeklyShare == nil)
        sample(3, 10, 10, 21)
        sample(3, 20, 12, 21.2) // too little movement
        #expect(calibration.weeklyShare == nil)
        sample(3, 60, 35, 22.5)
        let share = try #require(calibration.weeklyShare)
        #expect(abs(share - 0.075) < 0.00001) // (4 + 2 + 1.5) / (50 + 25 + 25)
    }

    @Test func ignoresResetsStaleReadingsAndSmallRoundedChanges() {
        var calibration = ClaudeUsageCalibration()
        for session in 0..<4 {
            let start = now.addingTimeInterval(Double(session) * 18000)
            let reset = start.addingTimeInterval(18000)
            func read(_ time: Double, _ used: Double, _ weekly: Double, _ week: Double) {
                calibration.observe(.init(
                    date: start.addingTimeInterval(time), sessionReset: reset,
                    weeklyReset: now.addingTimeInterval(week), sessionUsed: used,
                    weeklyUsed: weekly, precise: false))
            }
            read(0, 5, 2, 300000)
            read(100, 35, 5, 400000) // weekly reset changed
            read(200, 10, 2, 400000) // counters fell
            read(150, 80, 9, 400000) // older response
            read(300, 19, 3, 400000) // only nine whole points
            read(18000, 60, 6, 400000) // expired
        }
        #expect(calibration.weeklyShare == nil)
    }

    @Test func preciseCalibrationSurvivesReloadsAndStaysWithItsOrganization() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let cache = root.appending(path: "Cache/Cache_Data")
        let support = root.appending(path: "support")
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let org = UUID().uuidString
        func read(_ account: String, session: Int, used: Int) throws -> ClaudeUsage {
            let start = now.addingTimeInterval(Double(session) * 18000)
            let date = start.addingTimeInterval(Double(used) * 60)
            let weekly = 1.0 + Double(session) * 0.8 + Double(used) * 0.08
            let sample: Dict = ["org": account, "t": date.timeIntervalSince1970 * 1000,
                                "u": ["fh": used, "sd": ceil(weekly)] as Dict]
            try JSONSerialization.data(withJSONObject: ["samples": [sample]])
                .write(to: root.appending(path: "plan-usage-history.json"))
            let key = Data("1/0/https://claude.ai/api/organizations/\(account)/usage".utf8)
            let file = cache.appending(path: ClaudeUsage.cacheName(key))
            let response: Dict = [
                "five_hour": ["resets_at": start.addingTimeInterval(18000).ISO8601Format(),
                              "utilization": used, "utilization_precise": used] as Dict,
                "seven_day": ["resets_at": now.addingTimeInterval(604800).ISO8601Format(),
                              "utilization": ceil(weekly), "utilization_precise": weekly] as Dict
            ]
            var header = Data(count: 24)
            header[12] = UInt8(key.count)
            let footer = Data([0xd8, 0x41, 0x0d, 0x97]) + Data(count: 20)
            let body = try JSONSerialization.data(withJSONObject: response)
            try (header + key + body + footer + footer).write(to: file)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
            return try #require(ClaudeUsage.read(in: root, at: date, calibrationDirectory: support))
        }
        for session in 0..<3 {
            #expect(try read(org, session: session, used: 0).weeklyShare == nil)
            let sample = try read(org, session: session, used: 10)
            if session < 2 { #expect(sample.weeklyShare == nil) }
            else { #expect(abs(try #require(sample.weeklyShare) - 0.08) < 0.00001) }
        }
        #expect(try read(UUID().uuidString, session: 3, used: 0).weeklyShare == nil)
        let saved = try read(org, session: 3, used: 0)
        #expect(abs(try #require(saved.weeklyShare) - 0.08) < 0.00001)
        #expect(try read(org, session: 310, used: 0).weeklyShare == nil)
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

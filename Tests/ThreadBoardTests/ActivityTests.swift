import Foundation
import Testing

@testable import ThreadBoard

struct ActivityTests {
    @Test func carouselTiming() {
        let start = Date(timeIntervalSince1970: 86400)
        var carousel = Carousel()
        #expect(
            carousel.page.shifted(-1) == .tokens && ActivityPage.tokens.shifted(1) == .today, "carousel wraps both ways"
        )
        carousel.select(.weekly, at: start)
        carousel.pause(true, at: start.addingTimeInterval(25))
        carousel.pause(false, at: start.addingTimeInterval(125))
        #expect(carousel.deadline.timeIntervalSince(start) == 3700, "hover preserves remaining hour")
        carousel.pause(true, at: start)
        carousel.select(.tokens, at: start.addingTimeInterval(10))
        carousel.pause(false, at: start.addingTimeInterval(20))
        #expect(carousel.deadline.timeIntervalSince(start) == 3620, "manual navigation restarts hour after hover")
    }

    @Test func dailyMessageCounts() throws {
        let start = Date(timeIntervalSince1970: 86400)
        let now = start.addingTimeInterval(3600)
        let fixture = #"""
            {"data":[{"startedAt":86370,"items":[
              {"type":"userMessage","id":"a","startedAtMs":86370000},
              {"type":"agentMessage","id":"b","startedAtMs":86401000},
              {"type":"userMessage","id":"c","clientId":"1","startedAtMs":86400000},
              {"type":"userMessage","id":"d","clientId":"1","startedAtMs":86400000},
              {"type":"userMessage","id":"e","startedAtMs":90000000},
              {"type":"userMessage","id":"f","startedAtMs":90001000}
            ]}],"nextCursor":"previous"}
            """#
        var chat = DailyMessages(midnight: start, recency: 90000)
        let page = try JSONDecoder().decode(MessagePage.self, from: Data(fixture.utf8))
        let next = chat.consume(page, through: now)
        #expect(next == nil && chat.times.count == 2, "count follow-ups across midnight and ignore duplicates")
        var activity = DailyActivity(midnight: start)
        activity.add(chat, project: "First")
        activity.add(chat, project: "Duplicate")
        #expect(
            activity.chats == 1 && activity.totals(through: now).first == 1 && activity.totals(through: now).last == 1,
            "shared chat and day endpoints")
        for index in 2...6 {
            let message = DailyMessages(midnight: start, recency: 90000, times: ["extra-\(index)": now])
            activity.add(message, project: String(index))
        }
        let lanes = activity.lanes(through: now)
        #expect(lanes.count == 4 && lanes.first?.count == 2 && lanes.last?.count == 3, "combine smaller projects")
        #expect(
            lanes.map(\.count).reduce(0, +) == activity.totals(through: now).reduce(0, +),
            "project and day totals agree")
    }

    @Test func heatmapCalendar() {
        let start = Date(timeIntervalSince1970: 86400)
        let now = start.addingTimeInterval(3600)
        let usage = TokenActivity(summary: nil, dailyUsageBuckets: [.init(startDate: "1970-01-02", tokens: 123)])
        let days = usage.heatmap(through: now, timeZone: TimeZone(secondsFromGMT: 0)!)
        #expect(
            days.count == 117 && days.last?.intensity == 1 && days.first?.tokens == 0,
            "heatmap runs from Monday through today")
        #expect(
            usage.heatmap(through: now, timeZone: TimeZone(secondsFromGMT: -28800)!).last?.tokens == 0,
            "heatmap matches local calendar label")
    }

    private func log(_ time: String, _ value: Int, reset: Int = 604800, limit: String = "codex") -> String {
        #"{"timestamp":"1970-01-\#(time)Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"\#(limit)","secondary":{"window_minutes":10080,"used_percent":\#(value),"resets_at":\#(reset)}}}}"#
    }

    @Test func weeklyHistory() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        var history = WeeklyHistory(reset: Date(timeIntervalSince1970: 604800), calendar: calendar)
        let rows = [
            "bad JSON", log("02T01:00:00", 13), log("02T00:40:00.015", 12), log("02T00:15:00", 10),
            log("02T01:00:01", 99, reset: 123), log("02T01:00:02", 97, limit: "other"),
            log("02T01:00:03", 101), log("02T01:01:00", 14),
        ]
        history.consume(Data(rows.joined(separator: "\n").utf8), through: Date(timeIntervalSince1970: 90003))
        let days = history.days(through: Date(timeIntervalSince1970: 172800), used: 17)
        #expect(days.map(\.used) == [nil, 3, 4, nil, nil, nil, nil])
        #expect(days[1].partial && !days[2].partial, "do not charge the missing first day to the second")
    }

    @Test func weeklyUsageByLocalDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: -8 * 3600)!
        // The window starts at 12:30 local time. Both sides of midnight share a reset-relative hour.
        let reset = 604800 + 20 * 3600 + 1800
        var history = WeeklyHistory(reset: Date(timeIntervalSince1970: Double(reset)), calendar: calendar)
        let now = Date(timeIntervalSince1970: 3 * 86400 + 12 * 3600)
        let rows = [
            log("01T20:30:00", 2, reset: reset), log("02T07:59:00", 8, reset: reset),
            log("02T08:00:00", 11, reset: reset), log("02T21:00:00", 14, reset: reset),
            log("03T14:00:00", 14, reset: reset), log("04T09:00:00", 15, reset: reset),
        ]
        history.consume(Data(rows.joined(separator: "\n").utf8), through: now)
        let days = history.days(through: now, used: 19)
        #expect(days.map(\.used) == [8, 6, 0, 5, nil, nil, nil, nil])
        #expect(days.compactMap(\.used).reduce(0, +) == 19)
        #expect(days[0].date == Date(timeIntervalSince1970: 8 * 3600))
        #expect(history.days(through: history.reset, used: 19).isEmpty)
    }

    @Test func weeklyUsageWithoutHistory() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let history = WeeklyHistory(reset: Date(timeIntervalSince1970: 604800), calendar: calendar)
        let first = history.days(through: Date(timeIntervalSince1970: 3600), used: 4)
        #expect(first.map(\.used) == [4, nil, nil, nil, nil, nil, nil])
        let later = history.days(through: Date(timeIntervalSince1970: 90000), used: 17)
        #expect(later.allSatisfy { $0.used == nil }, "a weekly total alone cannot tell us how much was used today")
    }

    @Test func usageLimits() throws {
        let epoch = Date(timeIntervalSince1970: 0)
        let week = try #require(UsageWindow.parse(["rateLimits": [
            "primary": ["usedPercent": 50, "windowDurationMins": 300],
            "secondary": ["usedPercent": 21, "windowDurationMins": 10080, "resetsAt": 604800.0] as Dict
        ]]))
        let elapsed = try #require(week.elapsed(epoch.addingTimeInterval(86400)))
        #expect(abs(elapsed - 1.0 / 7.0) < 0.00001, "one day tick")
        #expect(week.countdown(epoch.addingTimeInterval(86400)) == "79% remaining, resets in 6d 0h", "countdown")
        #expect(
            week.limitLabel == "Weekly limit"
                && week.timeUntilReset(at: epoch.addingTimeInterval(83 * 3600)) == "3d 13h", "weekly usage detail")
        let shortLimit = UsageWindow(remaining: 100, reset: epoch.addingTimeInterval(3900), minutes: 300)
        #expect(
            shortLimit.limitLabel == "5-hour limit" && shortLimit.timeUntilReset(at: epoch) == "1h 5m",
            "short usage window")
        #expect(shortLimit.timeUntilReset(at: epoch.addingTimeInterval(3600)) == "5m", "reset within an hour")
        #expect(shortLimit.timeUntilReset(at: epoch.addingTimeInterval(3899)) == "<1m", "imminent reset")
        #expect(shortLimit.countdown(epoch.addingTimeInterval(3900)) == "Refreshing usage…", "expired usage window")
        let noReset = UsageWindow(remaining: 40, reset: nil, minutes: nil)
        #expect(
            noReset.timeUntilReset(at: epoch) == nil && noReset.countdown(epoch) == "40% remaining", "no reset time")
    }
}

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

    @Test func weeklyHistory() {
        let start = Date(timeIntervalSince1970: 86400)
        let now = start.addingTimeInterval(3600)
        var history = WeeklyHistory(reset: Date(timeIntervalSince1970: 604800))
        func log(_ time: String, _ value: Int, reset: Int = 604800, limit: String = "codex") -> String {
            #"{"timestamp":"1970-01-02T\#(time)Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"\#(limit)","secondary":{"window_minutes":10080,"used_percent":\#(value),"resets_at":\#(reset)}}}}"#
        }
        let rows = [
            "bad JSON", log("00:40:00.015", 12), log("00:15:00", 10), log("00:45:00", 99, reset: 123),
            log("00:46:00", 97, limit: "other"), log("00:47:00", 101), log("01:00:00", 13), log("01:01:00", 14),
        ]
        history.consume(Data(rows.joined(separator: "\n").utf8), through: now)
        #expect(history.samples.map(\.used) == [12, 13], "latest per hour for this reset and limit only")
    }

    @Test func usageLimits() throws {
        #expect(
            UsageWindow.parse(["rateLimits": ["primary": ["usedPercent": 21, "windowDurationMins": 10080]]]).first?
                .remaining == 79, "usage")
        let epoch = Date(timeIntervalSince1970: 0)
        let week = UsageWindow(id: "Weekly", remaining: 79, reset: epoch.addingTimeInterval(604800), minutes: 10080)
        let elapsed = try #require(week.elapsed(epoch.addingTimeInterval(86400)))
        #expect(abs(elapsed - 1.0 / 7.0) < 0.00001, "one day tick")
        #expect(week.countdown(epoch.addingTimeInterval(86400)) == "79% remaining, resets in 6d 0h", "countdown")
        #expect(
            week.limitLabel == "Weekly limit"
                && week.timeUntilReset(at: epoch.addingTimeInterval(83 * 3600)) == "3d 13h", "weekly usage detail")
        let shortLimit = UsageWindow(id: "5 hours", remaining: 100, reset: epoch.addingTimeInterval(3900), minutes: 300)
        #expect(
            shortLimit.limitLabel == "5-hour limit" && shortLimit.timeUntilReset(at: epoch) == "1h 5m",
            "short usage window")
        #expect(shortLimit.timeUntilReset(at: epoch.addingTimeInterval(3600)) == "5m", "reset within an hour")
        #expect(shortLimit.timeUntilReset(at: epoch.addingTimeInterval(3899)) == "<1m", "imminent reset")
        #expect(shortLimit.countdown(epoch.addingTimeInterval(3900)) == "Refreshing usage…", "expired usage window")
        let noReset = UsageWindow(id: "Primary", remaining: 40, reset: nil, minutes: nil)
        #expect(
            noReset.timeUntilReset(at: epoch) == nil && noReset.countdown(epoch) == "40% remaining", "no reset time")
    }
}

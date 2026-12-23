import Foundation

enum ActivityPage: Int, CaseIterable, Identifiable {
    case today, projects, weekly, tokens
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .today: "Today"
        case .projects: "Messages by project"
        case .weekly: "Weekly plan"
        case .tokens: "Token activity"
        }
    }
    func shifted(_ direction: Int) -> Self {
        let count = Self.allCases.count
        return Self.allCases[(rawValue + count + direction) % count]
    }
}

struct Carousel {
    private(set) var page = ActivityPage.today
    private(set) var deadline = Date.now.addingTimeInterval(3600)
    private(set) var pausedAt: Date?

    mutating func select(_ newPage: ActivityPage, at date: Date = .now) {
        page = newPage
        deadline = date.addingTimeInterval(3600)
        if pausedAt != nil { pausedAt = date }
    }

    mutating func pause(_ paused: Bool, at date: Date = .now) {
        if paused, pausedAt == nil { pausedAt = date }
        if !paused, let start = pausedAt {
            deadline.addTimeInterval(date.timeIntervalSince(start))
            pausedAt = nil
        }
    }
}

// The summaries may contain prompts and tool results. Decode only IDs and times.
struct MessagePage: Decodable {
    struct Turn: Decodable {
        struct Item: Decodable {
            let type: String
            let id, clientId: String?
            let startedAtMs: Double?
        }
        let startedAt: Double?
        let items: [Item]
    }
    let data: [Turn]
    let nextCursor: String?
}

struct DailyMessages {
    let midnight: Date
    let recency: Double
    var times = [String: Date]()
    var partial = false

    // A follow-up sent today can belong to a turn that began yesterday.
    mutating func consume(_ page: MessagePage, through now: Date) -> String? {
        for turn in page.data {
            for item in turn.items where item.type == "userMessage" {
                guard let ms = item.startedAtMs, let id = item.clientId ?? item.id else {
                    partial = true
                    continue
                }
                let date = Date(timeIntervalSince1970: ms / 1000)
                if date >= midnight && date <= now { times[id] = date }
            }
        }
        return page.data.contains { ($0.startedAt ?? .infinity) < midnight.timeIntervalSince1970 }
            ? nil : page.nextCursor
    }
}

struct DailyActivity {
    struct Lane: Identifiable {
        let id: Int
        let name: String
        let bins: [Int]
        var count: Int { bins.reduce(0, +) }
    }
    let midnight: Date
    var chats = 0
    var partial = false
    private var messages = [String: [Date]]()
    private var seen = Set<String>()

    init(midnight: Date) { self.midnight = midnight }

    mutating func add(_ chat: DailyMessages, project: String) {
        partial = partial || chat.partial
        let fresh = chat.times.compactMap { seen.insert($0.key).inserted ? $0.value : nil }
        guard !fresh.isEmpty else { return }
        messages[project, default: []] += fresh
        chats += 1
    }

    // Both charts use the same scale, from local midnight to now.
    func bins(_ dates: [Date], through now: Date) -> [Int] {
        let duration = max(1, now.timeIntervalSince(midnight))
        var result = Array(repeating: 0, count: 48)
        for date in dates {
            let bin = Int(date.timeIntervalSince(midnight) / duration * 48)
            result[max(0, min(47, bin))] += 1
        }
        return result
    }

    func totals(through now: Date) -> [Int] {
        bins(messages.values.flatMap { $0 }, through: now)
    }

    func lanes(through now: Date) -> [Lane] {
        let sorted = messages.sorted {
            $0.value.count == $1.value.count ? $0.key < $1.key : $0.value.count > $1.value.count
        }
        var rows = sorted.prefix(4).enumerated().map { index, pair in
            Lane(id: index, name: pair.key, bins: bins(pair.value, through: now))
        }
        if sorted.count > 4 {
            rows[3] = Lane(id: 3, name: "Other projects", bins: bins(sorted.dropFirst(3).flatMap(\.value), through: now))
        }
        return rows
    }
}

extension Feed {
    func readToday(at now: Date, hidden: Set<String>, aliases: [String: String]) throws -> DailyActivity {
        let day = Calendar.current.startOfDay(for: now)
        var activity = DailyActivity(midnight: day)
        let rows = try threads(30, ids: [])
        let ids = Set(rows.compactMap { $0["id"] as? String })
        messageCache = messageCache.filter { ids.contains($0.key) && $0.value.midnight == day }
        for row in rows {
            guard let id = row["id"] as? String, let path = row["cwd"] as? String,
                  let recency = row["recencyAt"] as? Double ?? row["updatedAt"] as? Double,
                  recency >= day.timeIntervalSince1970 else { continue }
            let project = Entry(id: id, title: "", path: path, updated: recency).project
            if let project, hidden.contains(project) { continue }
            let name = project.map { aliases[$0] ?? $0 } ?? "No project"
            if let saved = messageCache[id], saved.recency == recency {
                activity.add(saved, project: name)
                continue
            }

            var chat = DailyMessages(midnight: day, recency: recency)
            var params: Dict = ["threadId": id, "sortDirection": "desc", "itemsView": "summary", "limit": 12]
            // Bound each read so a very long chat cannot monopolize the feed.
            for page in 0..<5 {
                struct Reply: Decodable { let result: MessagePage? }
                let data = try response("thread/turns/list", params)
                guard let result = try? JSONDecoder().decode(Reply.self, from: data).result else {
                    chat.partial = true
                    break
                }
                guard let cursor = chat.consume(result, through: now) else { break }
                params["cursor"] = cursor
                if page == 4 { chat.partial = true }
            }
            if !chat.partial && !chat.times.isEmpty && recency <= now.timeIntervalSince1970 {
                messageCache[id] = chat
            }
            activity.add(chat, project: name)
        }
        if activity.partial && activity.chats == 0 { throw Failure.unsupported }
        return activity
    }

    func readTokens() throws -> TokenActivity {
        struct Reply: Decodable { let result: TokenActivity? }
        let line = try response("account/usage/read", [:])
        guard let usage = try JSONDecoder().decode(Reply.self, from: line).result else { throw Failure.unsupported }
        return usage
    }

    func weeklyFiles(reset: Date) throws -> [URL] {
        let start = reset.timeIntervalSince1970 - WeeklyHistory.interval
        return try threads(30, ids: []).compactMap { row in
            guard let path = row["path"] as? String, row["forkedFromId"] as? String == nil,
                  (row["updatedAt"] as? Double ?? 0) >= start else { return nil }
            return URL(fileURLWithPath: path)
        }
    }
}

struct TokenActivity: Decodable {
    struct Summary: Decodable {
        let currentStreakDays, longestStreakDays: Int?
    }
    struct Bucket: Decodable {
        let startDate: String
        let tokens: Double
    }
    let summary: Summary?
    let dailyUsageBuckets: [Bucket]?

    struct Day {
        let date: Date
        let tokens: Double
        let intensity: Double
    }

    // Codex sends calendar dates (YYYY-MM-DD), not instants. Match them
    // directly to the labels to avoid shifting a day in western time zones.
    func heatmap(through now: Date, timeZone: TimeZone = .current) -> [Day] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let today = calendar.startOfDay(for: now)
        let offset = (calendar.component(.weekday, from: today) + 5) % 7
        var totals = [String: Double]()
        for bucket in dailyUsageBuckets ?? [] { totals[bucket.startDate, default: 0] += bucket.tokens }
        let peak = max(1, totals.values.max() ?? 0)
        return (-(16 * 7 + offset)...0).compactMap { n in
            guard let date = calendar.date(byAdding: .day, value: n, to: today) else { return nil }
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            let key = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
            let tokens = max(0, totals[key] ?? 0)
            return Day(date: date, tokens: tokens, intensity: sqrt(tokens / peak))
        }
    }
}

struct WeeklyHistory {
    static let interval: TimeInterval = 7 * 86400
    struct Sample {
        let date: Date
        let used: Double
    }
    private struct Event: Decodable {
        struct Payload: Decodable {
            struct Limits: Decodable {
                struct Window: Decodable {
                    let window_minutes: Int?
                    let resets_at, used_percent: Double?
                }
                let limit_id: String?
                let primary, secondary: Window?
            }
            let type: String
            let rate_limits: Limits?
        }
        let timestamp, type: String
        let payload: Payload
    }

    let reset: Date
    private var hourly = [Int: Sample]()
    init(reset: Date) { self.reset = reset }
    var samples: [Sample] { hourly.values.sorted { $0.date < $1.date } }

    mutating func consume(_ data: Data, through now: Date) {
        let decoder = JSONDecoder()
        let marker = Data("\"token_count\"".utf8)
        let iso = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        var index = data.startIndex
        while index < data.endIndex {
            let end = data[index...].firstIndex(of: 10) ?? data.endIndex
            let line = data[index..<end]
            index = end + 1
            guard line.count < 65536, line.prefix(256).range(of: marker) != nil,
                  let event = try? decoder.decode(Event.self, from: line),
                  event.type == "event_msg", event.payload.type == "token_count",
                  let limits = event.payload.rate_limits, (limits.limit_id ?? "codex") == "codex",
                  let date = (try? iso.parse(event.timestamp)) ?? (try? Date.ISO8601FormatStyle().parse(event.timestamp)),
                  date <= now, date < reset, reset.timeIntervalSince(date) <= Self.interval else { continue }
            let hour = Int((Self.interval - reset.timeIntervalSince(date)) / 3600)
            for case let window? in [limits.primary, limits.secondary] {
                guard window.window_minutes == 10080, window.resets_at == reset.timeIntervalSince1970,
                      let used = window.used_percent, (0...100).contains(used),
                      hourly[hour].map({ $0.date < date }) ?? true else { continue }
                hourly[hour] = Sample(date: date, used: used)
            }
        }
    }

    // Only the tails of known local Codex files. The log format is optional.
    static func read(files: [URL], reset: Date, through now: Date) -> WeeklyHistory {
        var history = WeeklyHistory(reset: reset)
        let root = home.appendingPathComponent(".codex/sessions").resolvingSymlinksInPath().path + "/"
        let limit = 4 * 1024 * 1024
        for file in files.prefix(30) {
            if Task.isCancelled { break }
            let url = file.resolvingSymlinksInPath()
            guard url.path.hasPrefix(root), url.pathExtension == "jsonl",
                  (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
                  let handle = try? FileHandle(forReadingFrom: url) else { continue }
            defer { try? handle.close() }
            do {
                let length = try handle.seekToEnd()
                try handle.seek(toOffset: length > limit ? length - UInt64(limit) : 0)
                if let data = try handle.read(upToCount: limit) { history.consume(data, through: now) }
            } catch { continue }
        }
        return history
    }
}

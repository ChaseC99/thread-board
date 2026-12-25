import CryptoKit
import Foundation
import libzstd

// Claude Desktop records percentages in its plan history. Its cached usage
// response also carries the independent reset dates needed for the pace tick.
struct ClaudeUsage: Equatable {
    let weekly: UsageWindow?
    let fiveHour: UsageWindow?
    let weeklyShare: Double?

    private struct History: Decodable {
        struct Sample: Decodable {
            struct Used: Decodable { let fh, sd: Double? }
            let t: Double
            let org: String
            let u: Used
            var date: Date { Date(timeIntervalSince1970: t / 1000) }
        }
        let samples: [Sample]
    }

    private struct Response: Decodable {
        struct Limit: Decodable {
            let utilization: Double
            let utilization_precise: Double?
            let resets_at: String?

            var reset: Date? {
                guard let stamp = resets_at else { return nil }
                return (try? Date(stamp, strategy: .iso8601))
                    ?? (try? Date(stamp, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
            }
        }
        let seven_day, five_hour: Limit?

        func reading(at date: Date) -> ClaudeUsageCalibration.Reading? {
            guard let week = seven_day, let session = five_hour, let weeklyReset = week.reset else { return nil }
            let sessionReset = session.reset
            guard session.resets_at == nil || sessionReset != nil else { return nil }
            if let short = session.utilization_precise, let long = week.utilization_precise {
                return .init(date: date, sessionReset: sessionReset, weeklyReset: weeklyReset,
                             sessionUsed: short, weeklyUsed: long, precise: true)
            }
            return .init(date: date, sessionReset: sessionReset, weeklyReset: weeklyReset,
                         sessionUsed: session.utilization, weeklyUsed: week.utilization, precise: false)
        }
    }

    static func read(in directory: URL = home.appending(path: "Library/Application Support/Claude"),
                     at now: Date = .now, calibrationDirectory: URL? = nil) -> ClaudeUsage? {
        let historyURL = directory.appending(path: "plan-usage-history.json")
        guard let history = file(historyURL, limit: 1_048_576),
              let plan = try? JSONDecoder().decode(History.self, from: history.data),
              let sample = plan.samples.filter({ $0.date <= now }).max(by: { $0.t < $1.t }),
              let organization = UUID(uuidString: sample.org) else { return nil }

        let cache = directory.appending(path: "Cache/Cache_Data")
        let queries = ["?via=plan&pace=1", "?cedar_ember=1&skip_spend=1", "?via=plan", "?pace=1", ""]
        let responses = queries.compactMap { query -> (date: Date, value: Response)? in
            let key = Data("1/0/https://claude.ai/api/organizations/\(sample.org)/usage\(query)".utf8)
            // Look up only this organization's usage entries, never scan the browser cache.
            let url = cache.appending(path: cacheName(key))
            guard let entry = file(url, limit: 131_072), entry.date <= now,
                  let body = body(of: entry.data, key: key),
                  let value = try? JSONDecoder().decode(Response.self, from: body) else { return nil }
            return (entry.date, value)
        }.sorted { $0.date < $1.date }
        let latest = responses.last

        func window(_ limit: Response.Limit?, _ historyUsed: Double?, minutes: Int) -> UsageWindow? {
            let recorded = latest?.date ?? .distantPast
            let useHistory = sample.date > recorded
            let date = useHistory ? sample.date : recorded
            let duration = TimeInterval(minutes * 60)
            guard now.timeIntervalSince(date) < duration,
                  let used = useHistory ? historyUsed : limit?.utilization,
                  (0...100).contains(used) else { return nil }
            var reset: Date?
            if let limit, limit.resets_at != nil {
                guard let end = limit.reset else { return nil }
                // A newer history sample may belong to the next window.
                if end > date {
                    guard end > now else { return nil }
                    reset = end
                } else if !useHistory { return nil }
            }
            return UsageWindow(remaining: 100 - Int(used.rounded()), reset: reset, minutes: minutes)
        }
        let weekly = window(latest?.value.seven_day, sample.u.sd, minutes: 10080)
        let fiveHour = window(latest?.value.five_hour, sample.u.fh, minutes: 300)
        guard weekly != nil || fiveHour != nil else { return nil }
        // History-only samples lack reset times and cannot prove that two
        // observations belong to the same windows.
        let weeklyShare = calibrationDirectory.flatMap { directory in
            ClaudeUsageCalibration.estimate(
                from: responses.compactMap { $0.value.reading(at: $0.date) },
                file: directory.appending(path: "claude-usage-\(organization.uuidString).json"), at: now)
        }
        return ClaudeUsage(weekly: weekly, fiveHour: fiveHour, weeklyShare: weeklyShare)
    }

    private static func file(_ url: URL, limit: Int) -> (date: Date, data: Data)? {
        guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey]),
              info.isRegularFile == true, info.isSymbolicLink != true, let date = info.contentModificationDate,
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: limit + 1), data.count <= limit else { return nil }
        return (date, data)
    }

    // Chromium Simple Cache names are the first eight SHA-1 bytes in little-endian order.
    static func cacheName(_ key: Data) -> String {
        Insecure.SHA1.hash(data: key).prefix(8).reversed().map { String(format: "%02x", $0) }.joined() + "_0"
    }

    private static func body(of data: Data, key: Data) -> Data? {
        // The 24-byte header and key precede stream 1 (the response body).
        // Two 24-byte footers surround stream 0 and its optional 32-byte key digest.
        let start = 24 + key.count
        guard data.count >= start + 48, data[24..<start] == key else { return nil }
        func word(_ offset: Int) -> Int {
            data.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self))) }
        }
        let footer = data.count - 24
        let digest = word(footer + 8) & 2 == 0 ? 0 : 32
        let end = footer - digest - word(footer + 16) - 24
        guard word(12) == key.count, end > start,
              word(footer) == 0x970d41d8, word(end) == 0x970d41d8 else { return nil }
        let bytes = data[start..<end]
        if bytes.first == 0x7b { return bytes }
        var result = Data(count: 65_536)
        let size = result.withUnsafeMutableBytes { output in
            bytes.withUnsafeBytes { ZSTD_decompress(output.baseAddress, output.count, $0.baseAddress, $0.count) }
        }
        guard ZSTD_isError(size) == 0 else { return nil }
        return result.prefix(size)
    }
}

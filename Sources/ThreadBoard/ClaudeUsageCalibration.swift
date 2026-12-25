import Foundation

// Compare changes in the two percentages while both limits stay in the same
// window. One busy session gets one observation, regardless of refresh rate.
struct ClaudeUsageCalibration: Codable, Equatable {
    struct Reading: Codable, Equatable {
        let date: Date
        let sessionReset: Date?
        let weeklyReset: Date
        let sessionUsed: Double
        let weeklyUsed: Double
        let precise: Bool
    }

    private struct Change: Codable, Equatable {
        let sessionReset: Date
        let session: Double
        let weekly: Double
        var ratio: Double { weekly / session }
    }

    private var first: Reading?
    private var last: Reading?
    private var changes: [Change] = []

    mutating func observe(_ reading: Reading) {
        guard (0...100).contains(reading.sessionUsed), (0...100).contains(reading.weeklyUsed),
              reading.date < reading.weeklyReset,
              reading.sessionReset.map({ reading.date < $0 }) ?? (reading.sessionUsed == 0),
              last.map({ reading.date > $0.date }) ?? true else { return }

        defer { last = reading }
        guard let first, let last, let reset = reading.sessionReset,
              reading.weeklyReset == last.weeklyReset, reading.precise == last.precise,
              // An idle reading with no session and zero usage can precede the first request.
              last.sessionReset == reset || last.sessionReset == nil,
              reading.date.timeIntervalSince(first.date) < 5 * 3600,
              reading.sessionUsed >= last.sessionUsed, reading.weeklyUsed >= last.weeklyUsed,
              reading.sessionUsed > last.sessionUsed || reading.weeklyUsed == last.weeklyUsed else {
            self.first = reading
            return
        }

        let session = reading.sessionUsed - first.sessionUsed
        let weekly = reading.weeklyUsed - first.weeklyUsed
        // Whole-percent readings need a longer baseline to overcome rounding.
        guard session >= (reading.precise ? 5 : 20), weekly > 0, weekly < session else { return }
        changes.removeAll { $0.sessionReset == reset }
        changes.append(Change(sessionReset: reset, session: session, weekly: weekly))
        if changes.count > 12 { changes.removeFirst() }
    }

    var weeklyShare: Double? {
        guard changes.count >= 3 else { return nil }
        // Ignore unusual sessions (e.g. usage charged only to the weekly limit).
        // Weight the rest by session usage so larger, less noisy changes count more.
        let ratios = changes.map(\.ratio).sorted()
        let median = (ratios[(ratios.count - 1) / 2] + ratios[ratios.count / 2]) / 2
        let consistent = changes.filter { abs($0.ratio - median) <= median * 0.5 }
        guard consistent.count >= 3 else { return nil }
        return consistent.reduce(0) { $0 + $1.weekly } / consistent.reduce(0) { $0 + $1.session }
    }

    static func estimate(from readings: [Reading], file: URL, at now: Date) -> Double? {
        var state = (try? JSONDecoder().decode(Self.self, from: Data(contentsOf: file))) ?? Self()
        let previous = state
        let cutoff = now.addingTimeInterval(-60 * 86400)
        state.changes.removeAll { $0.sessionReset < cutoff }
        if let last = state.last, last.date < cutoff || last.date > now {
            state.first = nil
            state.last = nil
        }
        for reading in readings where reading.date >= cutoff && reading.date <= now {
            state.observe(reading)
        }
        if state != previous {
            try? JSONEncoder().encode(state).write(to: file, options: .atomic)
        }
        return state.weeklyShare
    }
}

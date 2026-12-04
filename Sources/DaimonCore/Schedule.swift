import Foundation

/// One continuous stretch of blocking from one period (a period with breaks yields several).
public struct BlockSegment: Hashable, Sendable {
    /// Stable for a given occurrence: "<period id>@<start epoch seconds>".
    public var key: String
    public var periodName: String
    public var start: Date
    public var end: Date
    public var lists: BlockList

    public func contains(_ date: Date) -> Bool { start <= date && date < end }
}

/// Turns the repeating schedule into concrete dated segments, in the calendar's time zone.
/// Dates are built from wall-clock components, so daylight saving changes are handled by
/// Foundation: a period over a skipped hour is shorter, one over a repeated hour is longer.
public struct ScheduleEngine: Sendable {
    public var calendar: Calendar

    public init(calendar: Calendar = .autoupdatingCurrent) {
        self.calendar = calendar
    }

    /// All segments that overlap [from, to).
    public func segments(_ config: Config, from: Date, to: Date) -> [BlockSegment] {
        guard config.scheduleEnabled, from < to else { return [] }
        var result: [BlockSegment] = []
        // Start a day early so a period that began yesterday and crosses midnight is included.
        guard var day = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: from)) else { return [] }
        while day < to {
            let weekday = calendar.component(.weekday, from: day)
            for period in config.periods where period.weekdays.contains(weekday) {
                for seg in segments(of: period, on: day, config: config) where seg.end > from && seg.start < to {
                    result.append(seg)
                }
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return result.sorted { $0.start < $1.start }
    }

    /// The segments of one period occurrence starting on `day` (a start-of-day date).
    func segments(of period: Period, on day: Date, config: Config) -> [BlockSegment] {
        // Points along the period as minute offsets from its start, then mapped to dates.
        var cuts: [(Int, Int)] = []
        var cursor = 0
        for b in period.breaks {
            let s = period.offset(of: b.start), e = period.offset(of: b.end)
            if s > cursor { cuts.append((cursor, s)) }
            cursor = max(cursor, e)
        }
        if period.durationMinutes > cursor { cuts.append((cursor, period.durationMinutes)) }

        let lists = config.lists(for: period)
        return cuts.compactMap { (s, e) in
            guard let start = date(on: day, minuteOfDay: period.start + s),
                  let end = date(on: day, minuteOfDay: period.start + e),
                  start < end else { return nil }
            return BlockSegment(key: "\(period.id.uuidString)@\(Int(start.timeIntervalSince1970))",
                                periodName: period.name, start: start, end: end, lists: lists)
        }
    }

    /// Local wall-clock time `minuteOfDay` minutes after the start of `day` (may exceed 1440
    /// to mean the next day). Skipped times move forward to the first valid time.
    func date(on day: Date, minuteOfDay: Int) -> Date? {
        let dayOffset = minuteOfDay / 1440
        let m = minuteOfDay % 1440
        guard let d = calendar.date(byAdding: .day, value: dayOffset, to: day) else { return nil }
        return calendar.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: d,
                             matchingPolicy: .nextTime, repeatedTimePolicy: .first, direction: .forward)
    }

    public func activeSegments(_ config: Config, at now: Date) -> [BlockSegment] {
        segments(config, from: now, to: now.addingTimeInterval(1)).filter { $0.contains(now) }
    }

    /// Start of the next segment that begins after `now`, looking up to 8 days ahead.
    public func nextSegment(_ config: Config, after now: Date) -> BlockSegment? {
        segments(config, from: now, to: now.addingTimeInterval(8 * 86400)).first { $0.start > now }
    }

    /// End of the continuous blocked stretch that contains `now`, joining touching or
    /// overlapping segments (and any extra intervals passed in). Nil if nothing is blocking.
    public func blockedUntil(_ config: Config, at now: Date) -> Date? {
        let horizon = now.addingTimeInterval(8 * 86400)
        return Self.stretchEnd(segments(config, from: now, to: horizon).map { ($0.start, $0.end) }, containing: now)
    }

    /// End of the run of touching or overlapping intervals that contains `now`.
    public static func stretchEnd(_ intervals: [(Date, Date)], containing now: Date) -> Date? {
        guard intervals.contains(where: { $0.0 <= now && now < $0.1 }) else { return nil }
        var until = now
        var changed = true
        while changed {
            changed = false
            for (s, e) in intervals where s <= until && e > until {
                until = e
                changed = true
            }
        }
        return until
    }
}

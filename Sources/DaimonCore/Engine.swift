import Foundation

/// Five emergency unblocks a month, refilled on the 1st.
///
/// A refill needs the wall clock's progress since the last refill to be backed by real
/// elapsed time, so setting the clock to next month does not hand out fresh unblocks.
public struct EmergencyBudget: Codable, Sendable {
    public static let perMonth = 5

    public var month: String
    public var used: Int
    public var refillWall: Date
    public var realSinceRefill: TimeInterval

    public init(now: Date, calendar: Calendar) {
        month = Self.monthKey(now, calendar)
        used = 0
        refillWall = now
        realSinceRefill = 0
    }

    public var remaining: Int { max(0, Self.perMonth - used) }

    public mutating func advance(elapsed: TimeInterval, now: Date, calendar: Calendar) {
        realSinceRefill += max(0, elapsed)
        let key = Self.monthKey(now, calendar)
        let wallProgress = now.timeIntervalSince(refillWall)
        // One day of slack covers reboots and small clock corrections.
        if key != month && wallProgress <= realSinceRefill + 86400 {
            month = key
            used = 0
            refillWall = now
            realSinceRefill = 0
        }
    }

    static func monthKey(_ date: Date, _ calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0)
    }
}

/// Everything the daemon persists between ticks and across reboots (besides the config).
public struct DaemonState: Codable, Sendable {
    public var book = HoldBook()
    public var emergency: EmergencyBudget
    /// After an emergency unblock, schedule segments that began before this are skipped.
    public var suppressedUntil: Date?

    public init(now: Date, calendar: Calendar) {
        emergency = EmergencyBudget(now: now, calendar: calendar)
    }
}

/// The pure decision logic: what to block right now, and what the status line says.
/// The daemon feeds it clocks and applies the result; tests feed it fake clocks.
public struct Engine: Sendable {
    public var schedule: ScheduleEngine

    public init(calendar: Calendar = .autoupdatingCurrent) {
        schedule = ScheduleEngine(calendar: calendar)
    }

    /// Advance clocks, turn any running schedule segment into a hold, and return what to block.
    @discardableResult
    public func tick(config: Config, state: inout DaemonState, wall: Date, mono: TimeInterval, bootID: String) -> BlockList {
        let elapsed = state.book.advance(wall: wall, mono: mono, bootID: bootID)
        state.emergency.advance(elapsed: elapsed, now: wall, calendar: schedule.calendar)
        if let s = state.suppressedUntil, wall >= s { state.suppressedUntil = nil }
        for seg in activeSegments(config, state, at: wall) {
            state.book.ensure(key: seg.key, name: seg.periodName, lists: seg.lists, end: seg.end, now: wall)
        }
        return state.book.lists
    }

    func activeSegments(_ config: Config, _ state: DaemonState, at wall: Date) -> [BlockSegment] {
        schedule.activeSegments(config, at: wall).filter { seg in
            guard let s = state.suppressedUntil else { return true }
            return seg.start >= s
        }
    }

    public func isBlocking(_ state: DaemonState) -> Bool { state.book.isActive }

    /// End of the current stretch of blocking, joining holds and upcoming schedule segments.
    public func blockingUntil(config: Config, state: DaemonState, wall: Date) -> Date? {
        guard state.book.isActive else { return nil }
        let upcoming = schedule.segments(config, from: wall, to: wall.addingTimeInterval(8 * 86400))
            .filter { seg in state.suppressedUntil.map { seg.start >= $0 } ?? true }
            .map { ($0.start, $0.end) }
        let holds = state.book.intervals(now: wall).map { ($0.lowerBound, $0.upperBound) }
        return ScheduleEngine.stretchEnd(upcoming + holds, containing: wall)
    }

    public func status(config: Config, state: DaemonState, wall: Date, keys: [PairedKey]) -> Status {
        let blocking = state.book.isActive
        let next = blocking ? nil : schedule.segments(config, from: wall, to: wall.addingTimeInterval(8 * 86400))
            .first { seg in seg.start > wall && (state.suppressedUntil.map { seg.start >= $0 } ?? true) }
        var st = Status(blocking: blocking,
                      blockingUntil: blocking ? blockingUntil(config: config, state: state, wall: wall) : nil,
                      activeNames: Array(Set(state.book.holds.map(\.name))).sorted(),
                      nextStart: next?.start,
                      nextName: next?.periodName,
                      emergencyLeft: state.emergency.remaining,
                      keys: keys)
        st.progress = blocking ? state.book.progress : nil
        return st
    }

    /// Start a one-off block now using the default lists.
    public func startBlock(minutes: Int, config: Config, state: inout DaemonState, wall: Date) throws {
        guard (1...1440).contains(minutes) else { throw ConfigError.invalid("Pick between 1 minute and 24 hours.") }
        guard !config.defaultLists.isEmpty else {
            throw ConfigError.invalid("The default list is empty. Add sites or apps first.")
        }
        state.book.ensure(key: "oneoff@\(Int(wall.timeIntervalSince1970))", name: "Quick block",
                          lists: config.defaultLists, end: wall.addingTimeInterval(TimeInterval(minutes * 60)), now: wall)
    }

    /// Push the end of the current block back by `minutes`, keeping everything it blocks.
    public func extendBlock(minutes: Int, config: Config, state: inout DaemonState, wall: Date) throws {
        guard (1...1440).contains(minutes) else { throw ConfigError.invalid("Pick between 1 minute and 24 hours.") }
        guard let until = blockingUntil(config: config, state: state, wall: wall) else {
            throw ConfigError.invalid("Nothing is blocking right now.")
        }
        state.book.ensure(key: "extend@\(Int(wall.timeIntervalSince1970))", name: "Extension",
                          lists: state.book.lists, end: until.addingTimeInterval(TimeInterval(minutes * 60)), now: wall)
    }

    /// Spend one emergency unblock: end every hold and skip the rest of the current stretch.
    public func emergencyUnblock(config: Config, state: inout DaemonState, wall: Date) throws {
        guard state.book.isActive else { throw ConfigError.invalid("Nothing is blocking right now.") }
        guard state.emergency.remaining > 0 else {
            throw ConfigError.invalid("No emergency unblocks left this month. They refill on the 1st.")
        }
        state.emergency.used += 1
        endCurrentBlock(config: config, state: &state, wall: wall)
    }

    /// End every hold and skip the rest of the current stretch of scheduled blocking.
    /// The caller checks the key; this spends no emergency unblock.
    public func endBlockWithKey(config: Config, state: inout DaemonState, wall: Date) throws {
        guard state.book.isActive else { throw ConfigError.invalid("Nothing is blocking right now.") }
        endCurrentBlock(config: config, state: &state, wall: wall)
    }

    func endCurrentBlock(config: Config, state: inout DaemonState, wall: Date) {
        let until = blockingUntil(config: config, state: state, wall: wall) ?? wall
        state.book.holds.removeAll()
        state.suppressedUntil = max(until, wall.addingTimeInterval(1))
    }
}

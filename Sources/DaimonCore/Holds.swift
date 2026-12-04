import Foundation

/// A commitment to keep blocking until a deadline measured on the monotonic clock.
///
/// The schedule is evaluated on wall-clock time, which the user can change. Every block the
/// schedule (or a one-off) starts becomes a hold, and a hold only ends once enough real time
/// has passed, so moving the clock forward cannot end a block early.
public struct Hold: Codable, Hashable, Sendable {
    public var key: String
    public var name: String
    public var lists: BlockList
    /// Seconds of blocking left, as of `HoldBook.lastWall`.
    public var remaining: TimeInterval
    /// Full length in seconds, for the progress bar (absent in older state files).
    public var total: TimeInterval?
}

/// Persistent set of holds. Monotonic readings do not survive a reboot, so the book stores
/// time remaining plus the wall-clock time it was last updated.
public struct HoldBook: Codable, Sendable {
    public var holds: [Hold] = []
    public var lastWall: Date = .distantPast
    /// Monotonic reading (seconds) matching `lastWall`. Only meaningful within one boot.
    public var lastMono: TimeInterval = 0
    public var bootID: String = ""

    public init() {}

    /// Advance every hold by the real time that has passed and drop finished ones.
    ///
    /// - Within one boot, elapsed time comes from the monotonic clock (includes sleep).
    /// - After a reboot it falls back to the wall-clock gap, never less than zero.
    /// Returns the real seconds that passed.
    @discardableResult
    public mutating func advance(wall: Date, mono: TimeInterval, bootID: String) -> TimeInterval {
        let elapsed: TimeInterval
        if bootID == self.bootID && mono >= lastMono {
            elapsed = mono - lastMono
        } else {
            elapsed = lastWall == .distantPast ? 0 : max(0, wall.timeIntervalSince(lastWall))
        }
        for i in holds.indices { holds[i].remaining -= elapsed }
        holds.removeAll { $0.remaining <= 0 }
        lastWall = wall
        lastMono = mono
        self.bootID = bootID
        return elapsed
    }

    /// Make sure there is a hold lasting at least until `end` (by the current wall clock).
    /// Extending is allowed; a hold is never shortened.
    public mutating func ensure(key: String, name: String, lists: BlockList, end: Date, now: Date) {
        // `remaining` is measured from `lastWall`, and the next advance subtracts the time
        // since then, so measure from there too.
        if lastWall == .distantPast { lastWall = now }
        let ref = now < lastWall ? now : lastWall
        let left = end.timeIntervalSince(ref)
        guard left > 0 else { return }
        if let i = holds.firstIndex(where: { $0.key == key }) {
            holds[i].remaining = max(holds[i].remaining, left)
            holds[i].total = max(holds[i].total ?? 0, holds[i].remaining)
            holds[i].lists = holds[i].lists.merged(with: lists)
        } else {
            holds.append(Hold(key: key, name: name, lists: lists, remaining: left, total: left))
        }
    }

    public var isActive: Bool { !holds.isEmpty }

    /// How far through the longest-running hold we are, 0...1.
    public var progress: Double? {
        guard let h = holds.max(by: { $0.remaining < $1.remaining }), let total = h.total, total > 0 else { return nil }
        return min(1, max(0, 1 - h.remaining / total))
    }

    public var lists: BlockList {
        holds.reduce(BlockList.empty) { $0.merged(with: $1.lists) }
    }

    /// Wall-clock intervals the holds cover, for display.
    public func intervals(now: Date) -> [ClosedRange<Date>] {
        holds.map { now...now.addingTimeInterval($0.remaining) }
    }
}

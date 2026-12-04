import XCTest
@testable import DaimonCore

/// Helpers shared by the test files.
enum T {
    static func calendar(_ tz: String) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: tz)!
        return c
    }

    static func date(_ s: String, _ cal: Calendar) -> Date {
        let f = DateFormatter()
        f.calendar = cal
        f.timeZone = cal.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.date(from: s)!
    }

    static func hm(_ h: Int, _ m: Int = 0) -> Int { h * 60 + m }

    static let sites = BlockList(websites: ["youtube.com"])
}

// 2026-11-23 is a Monday. Weekdays: 1 Sun, 2 Mon, 3 Tue ... 7 Sat.
final class ScheduleTests: XCTestCase {
    let cal = T.calendar("UTC")
    var engine: ScheduleEngine { ScheduleEngine(calendar: cal) }

    func config(_ periods: [Period]) -> Config {
        Config(defaultLists: T.sites, periods: periods)
    }

    func testActiveInsidePeriodOnly() {
        let c = config([Period(name: "Morning", weekdays: [2], start: T.hm(9, 15), end: T.hm(12, 15))])
        XCTAssertTrue(engine.activeSegments(c, at: T.date("2026-11-23 09:15", cal)).count == 1)
        XCTAssertTrue(engine.activeSegments(c, at: T.date("2026-11-23 12:14", cal)).count == 1)
        XCTAssertTrue(engine.activeSegments(c, at: T.date("2026-11-23 12:15", cal)).isEmpty)
        XCTAssertTrue(engine.activeSegments(c, at: T.date("2026-11-23 09:14", cal)).isEmpty)
        // Same time on Tuesday: not scheduled.
        XCTAssertTrue(engine.activeSegments(c, at: T.date("2026-11-24 10:00", cal)).isEmpty)
    }

    func testDifferentTimesOnDifferentDays() {
        let c = config([
            Period(name: "Mon", weekdays: [2], start: T.hm(9, 15), end: T.hm(12, 15)),
            Period(name: "Tue", weekdays: [3], start: T.hm(14), end: T.hm(16)),
        ])
        XCTAssertEqual(engine.activeSegments(c, at: T.date("2026-11-23 10:00", cal)).map(\.periodName), ["Mon"])
        XCTAssertTrue(engine.activeSegments(c, at: T.date("2026-11-23 15:00", cal)).isEmpty)
        XCTAssertEqual(engine.activeSegments(c, at: T.date("2026-11-24 15:00", cal)).map(\.periodName), ["Tue"])
        XCTAssertTrue(engine.activeSegments(c, at: T.date("2026-11-24 10:00", cal)).isEmpty)
    }

    func testOvernightPeriodCrossesMidnight() {
        // Monday 23:00 to 01:00: still active early Tuesday, not early Monday.
        let c = config([Period(name: "Late", weekdays: [2], start: T.hm(23), end: T.hm(1))])
        XCTAssertFalse(engine.activeSegments(c, at: T.date("2026-11-24 00:30", cal)).isEmpty)
        XCTAssertTrue(engine.activeSegments(c, at: T.date("2026-11-23 00:30", cal)).isEmpty)
        XCTAssertTrue(engine.activeSegments(c, at: T.date("2026-11-24 01:00", cal)).isEmpty)
        XCTAssertEqual(engine.blockedUntil(c, at: T.date("2026-11-23 23:30", cal)), T.date("2026-11-24 01:00", cal))
    }

    func testBreakUnblocksAndReblocks() {
        let p = Period(name: "Work", weekdays: [2], start: T.hm(9), end: T.hm(12),
                       breaks: [BreakTime(start: T.hm(10, 30), end: T.hm(10, 45))])
        let c = config([p])
        XCTAssertFalse(engine.activeSegments(c, at: T.date("2026-11-23 10:29", cal)).isEmpty)
        XCTAssertTrue(engine.activeSegments(c, at: T.date("2026-11-23 10:30", cal)).isEmpty)
        XCTAssertTrue(engine.activeSegments(c, at: T.date("2026-11-23 10:44", cal)).isEmpty)
        XCTAssertFalse(engine.activeSegments(c, at: T.date("2026-11-23 10:45", cal)).isEmpty)
        XCTAssertEqual(engine.blockedUntil(c, at: T.date("2026-11-23 09:30", cal)), T.date("2026-11-23 10:30", cal))
    }

    func testOverlappingPeriodsJoin() {
        let c = config([
            Period(name: "A", weekdays: [2], start: T.hm(9), end: T.hm(11)),
            Period(name: "B", weekdays: [2], start: T.hm(10), end: T.hm(13)),
            Period(name: "C", weekdays: [2], start: T.hm(13), end: T.hm(14)),
        ])
        XCTAssertEqual(engine.activeSegments(c, at: T.date("2026-11-23 10:30", cal)).count, 2)
        // A and B overlap, C touches B: one stretch until 14:00.
        XCTAssertEqual(engine.blockedUntil(c, at: T.date("2026-11-23 09:30", cal)), T.date("2026-11-23 14:00", cal))
    }

    func testListsPerPeriod() {
        let own = BlockList(websites: ["reddit.com"])
        let c = config([Period(name: "Own", weekdays: [2], start: T.hm(9), end: T.hm(10), useDefaultLists: false, lists: own)])
        XCTAssertEqual(engine.activeSegments(c, at: T.date("2026-11-23 09:30", cal)).first?.lists, own)
    }

    func testDisabledScheduleBlocksNothing() {
        var c = config([Period(name: "A", weekdays: [2], start: T.hm(9), end: T.hm(11))])
        c.scheduleEnabled = false
        XCTAssertTrue(engine.activeSegments(c, at: T.date("2026-11-23 10:00", cal)).isEmpty)
    }

    func testNextSegment() {
        let c = config([Period(name: "Mon", weekdays: [2], start: T.hm(9, 15), end: T.hm(12, 15))])
        let next = engine.nextSegment(c, after: T.date("2026-11-19 12:00", cal))  // Thursday
        XCTAssertEqual(next?.start, T.date("2026-11-23 09:15", cal))
    }

    func testSpringForwardShortensPeriod() {
        // US clocks jump 02:00 -> 03:00 on Sunday 2026-03-08.
        let ny = T.calendar("America/New_York")
        let e = ScheduleEngine(calendar: ny)
        let c = config([Period(name: "Night", weekdays: [1], start: T.hm(1), end: T.hm(4))])
        let segs = e.segments(c, from: T.date("2026-03-08 00:00", ny), to: T.date("2026-03-08 06:00", ny))
        XCTAssertEqual(segs.count, 1)
        XCTAssertEqual(segs[0].end.timeIntervalSince(segs[0].start), 2 * 3600)
    }

    func testSpringForwardStartInSkippedHour() {
        let ny = T.calendar("America/New_York")
        let e = ScheduleEngine(calendar: ny)
        let c = config([Period(name: "Skipped", weekdays: [1], start: T.hm(2, 30), end: T.hm(5))])
        let segs = e.segments(c, from: T.date("2026-03-08 00:00", ny), to: T.date("2026-03-08 06:00", ny))
        XCTAssertEqual(segs.count, 1)
        XCTAssertEqual(segs[0].end, T.date("2026-03-08 05:00", ny))
        XCTAssertGreaterThanOrEqual(segs[0].start, T.date("2026-03-08 03:00", ny))
    }

    func testFallBackLengthensPeriod() {
        // US clocks repeat 01:00-02:00 on Sunday 2026-11-01.
        let ny = T.calendar("America/New_York")
        let e = ScheduleEngine(calendar: ny)
        let c = config([Period(name: "Night", weekdays: [1], start: T.hm(0), end: T.hm(3))])
        let segs = e.segments(c, from: T.date("2026-10-31 23:00", ny), to: T.date("2026-11-01 06:00", ny))
        XCTAssertEqual(segs.count, 1)
        XCTAssertEqual(segs[0].end.timeIntervalSince(segs[0].start), 4 * 3600)
    }

    func testValidation() {
        XCTAssertThrowsError(try config([Period(name: "x", weekdays: [], start: 0, end: 60)]).validated())
        XCTAssertThrowsError(try config([Period(name: "x", weekdays: [2], start: 60, end: 60)]).validated())
        XCTAssertThrowsError(try config([Period(name: "x", weekdays: [2], start: T.hm(9), end: T.hm(10),
                                                breaks: [BreakTime(start: T.hm(11), end: T.hm(11, 30))])]).validated())
        var c = config([])
        c.defaultLists.websites = ["https://www.YouTube.com/watch?v=1", "youtube.com"]
        XCTAssertEqual(try c.validated().defaultLists.websites, ["youtube.com"])
    }

    func testEscapeRouteAppsCantBeBlocked() {
        for id in ["com.apple.Terminal", "com.mitchellh.ghostty", "com.googlecode.iterm2",
                   "com.apple.systempreferences", "com.apple.ActivityMonitor", "com.apple.finder"] {
            var c = config([])
            c.defaultLists.apps = [AppRef(bundleID: id, path: "/Applications/X.app", name: id)]
            XCTAssertThrowsError(try c.validated(), id)
            var p = Period(name: "x", weekdays: [2], start: 0, end: 60, useDefaultLists: false)
            p.lists.apps = c.defaultLists.apps
            XCTAssertThrowsError(try config([p]).validated(), id)
        }
        var ok = config([])
        ok.defaultLists.apps = [AppRef(bundleID: "com.example.game", path: "/Applications/Game.app", name: "Game")]
        XCTAssertNoThrow(try ok.validated())
    }
}

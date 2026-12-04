import XCTest
@testable import DaimonCore

final class LockRulesTests: XCTestCase {
    let period = Period(name: "Work", weekdays: [2, 3], start: T.hm(9), end: T.hm(12))
    var base: Config { Config(defaultLists: BlockList(websites: ["youtube.com", "reddit.com"],
                                                      apps: [AppRef(bundleID: "com.example.game", path: "/Applications/Game.app", name: "Game")]),
                              periods: [period]) }

    func testAddingIsAllowed() {
        var c = base
        c.defaultLists.websites.append("x.com")
        c.periods[0].weekdays.insert(4)
        c.periods[0].end = T.hm(13)
        c.periods.append(Period(name: "New", weekdays: [6], start: 0, end: 60))
        XCTAssertEqual(LockRules.loosenings(from: base, to: c), [])
    }

    func testRemovingSiteOrAppIsRefused() {
        var c = base
        c.defaultLists.websites.removeFirst()
        XCTAssertFalse(LockRules.loosenings(from: base, to: c).isEmpty)
        c = base
        c.defaultLists.apps = []
        XCTAssertFalse(LockRules.loosenings(from: base, to: c).isEmpty)
    }

    func testShorteningMovingDeletingRefused() {
        var c = base
        c.periods[0].end = T.hm(11)
        XCTAssertFalse(LockRules.loosenings(from: base, to: c).isEmpty)
        c = base
        c.periods[0].start = T.hm(10); c.periods[0].end = T.hm(13)
        XCTAssertFalse(LockRules.loosenings(from: base, to: c).isEmpty)
        c = base
        c.periods[0].weekdays = [2]
        XCTAssertFalse(LockRules.loosenings(from: base, to: c).isEmpty)
        c = base
        c.periods = []
        XCTAssertFalse(LockRules.loosenings(from: base, to: c).isEmpty)
        c = base
        c.periods[0].breaks = [BreakTime(start: T.hm(10), end: T.hm(10, 15))]
        XCTAssertFalse(LockRules.loosenings(from: base, to: c).isEmpty)
    }

    func testTurningScheduleOffRefused() {
        var c = base
        c.scheduleEnabled = false
        XCTAssertFalse(LockRules.loosenings(from: base, to: c).isEmpty)
    }

    func testSwitchingToSmallerOwnListRefused() {
        var c = base
        c.periods[0].useDefaultLists = false
        c.periods[0].lists = BlockList(websites: ["youtube.com"])
        XCTAssertFalse(LockRules.loosenings(from: base, to: c).isEmpty)
    }
}

final class DomainTests: XCTestCase {
    func testNormalize() {
        XCTAssertEqual(Domains.normalize("https://www.YouTube.com/watch?v=1"), "youtube.com")
        XCTAssertEqual(Domains.normalize("m.youtube.com:443"), "m.youtube.com")
        XCTAssertEqual(Domains.normalize("*.reddit.com"), "reddit.com")
        XCTAssertEqual(Domains.normalize("mail.google.com"), "mail.google.com")
        XCTAssertNil(Domains.normalize("localhost"))
        XCTAssertNil(Domains.normalize("bad domain.com"))
        XCTAssertNil(Domains.normalize("1.2.3.4"))
        XCTAssertNil(Domains.normalize(""))
    }

    func testHostsRoundTrip() {
        let base = HostsFile.defaultContents
        let rendered = HostsFile.render(base: base, domains: ["youtube.com"])
        XCTAssertTrue(rendered.contains("0.0.0.0 youtube.com\n"))
        XCTAssertTrue(rendered.contains(":: youtube.com\n"))
        XCTAssertTrue(rendered.contains("0.0.0.0 www.youtube.com\n"))
        XCTAssertTrue(rendered.contains("0.0.0.0 m.youtube.com\n"))
        XCTAssertTrue(rendered.hasPrefix(base.trimmingCharacters(in: .newlines)))
        // Rendering again over the result doesn't duplicate the section.
        XCTAssertEqual(HostsFile.render(base: rendered, domains: ["youtube.com"]), rendered)
        // Stripping gives back the user's lines.
        XCTAssertEqual(HostsFile.stripped(rendered), HostsFile.stripped(base))
        XCTAssertEqual(HostsFile.render(base: rendered, domains: []), HostsFile.stripped(base))
        XCTAssertTrue(HostsFile.looksSane(rendered))
        XCTAssertFalse(HostsFile.looksSane(""))
    }

    func testUserLinesKept() {
        let base = HostsFile.defaultContents + "10.0.0.5 nas.local\n"
        let rendered = HostsFile.render(base: base, domains: ["x.com"])
        XCTAssertTrue(rendered.contains("10.0.0.5 nas.local"))
    }
}

final class EngineTests: XCTestCase {
    let cal = T.calendar("UTC")
    var engine: Engine { Engine(calendar: cal) }
    var config: Config {
        Config(defaultLists: T.sites, periods: [Period(name: "Work", weekdays: [2], start: T.hm(9), end: T.hm(10))])
    }

    func testClockForwardDoesNotEndBlockEarly() {
        var s = DaemonState(now: T.date("2026-11-23 09:00", cal), calendar: cal)
        var mono: TimeInterval = 1000
        let start = T.date("2026-11-23 09:30", cal)
        XCTAssertEqual(engine.tick(config: config, state: &s, wall: start, mono: mono, bootID: "b"), T.sites)
        // One real second later, the clock is moved to 11:00.
        mono += 1
        let jumped = T.date("2026-11-23 11:00", cal)
        XCTAssertEqual(engine.tick(config: config, state: &s, wall: jumped, mono: mono, bootID: "b"), T.sites)
        XCTAssertTrue(engine.isBlocking(s))
        // After the real remaining 30 minutes, it ends.
        mono += 30 * 60
        XCTAssertEqual(engine.tick(config: config, state: &s, wall: jumped.addingTimeInterval(1801), mono: mono, bootID: "b"), .empty)
    }

    func testSleepPastEndUnblocks() {
        var s = DaemonState(now: T.date("2026-11-23 09:00", cal), calendar: cal)
        engine.tick(config: config, state: &s, wall: T.date("2026-11-23 09:30", cal), mono: 0, bootID: "b")
        // Asleep for 2 hours: the monotonic clock counts sleep.
        let lists = engine.tick(config: config, state: &s, wall: T.date("2026-11-23 11:30", cal), mono: 7200, bootID: "b")
        XCTAssertEqual(lists, .empty)
    }

    func testSleepThroughStartBlocksOnWake() {
        var s = DaemonState(now: T.date("2026-11-23 08:00", cal), calendar: cal)
        engine.tick(config: config, state: &s, wall: T.date("2026-11-23 08:50", cal), mono: 0, bootID: "b")
        let lists = engine.tick(config: config, state: &s, wall: T.date("2026-11-23 09:20", cal), mono: 1800, bootID: "b")
        XCTAssertEqual(lists, T.sites)
    }

    func testRebootKeepsBlock() throws {
        var s = DaemonState(now: T.date("2026-11-23 09:00", cal), calendar: cal)
        // A one-off block, so the schedule can't be what keeps it alive.
        var c = config
        c.periods = []
        try engine.startBlock(minutes: 60, config: c, state: &s, wall: T.date("2026-11-23 09:00", cal))
        engine.tick(config: c, state: &s, wall: T.date("2026-11-23 09:10", cal), mono: 600, bootID: "b")
        // Round-trip through JSON as the daemon does, then boot: new boot ID, monotonic clock reset.
        let data = try Wire.encoder().encode(s)
        var restored = try Wire.decoder().decode(DaemonState.self, from: data)
        let lists = engine.tick(config: c, state: &restored, wall: T.date("2026-11-23 09:12", cal), mono: 5, bootID: "b2")
        XCTAssertEqual(lists, T.sites)
        let later = engine.tick(config: c, state: &restored, wall: T.date("2026-11-23 10:01", cal), mono: 5 + 49 * 60, bootID: "b2")
        XCTAssertEqual(later, .empty)
    }

    func testBlockingUntilJoinsHoldAndSchedule() throws {
        var s = DaemonState(now: T.date("2026-11-23 08:00", cal), calendar: cal)
        try engine.startBlock(minutes: 60, config: config, state: &s, wall: T.date("2026-11-23 08:30", cal))
        engine.tick(config: config, state: &s, wall: T.date("2026-11-23 08:30", cal), mono: 0, bootID: "b")
        XCTAssertEqual(engine.blockingUntil(config: config, state: s, wall: T.date("2026-11-23 08:30", cal)),
                       T.date("2026-11-23 10:00", cal))
    }

    func testExtend() throws {
        var s = DaemonState(now: T.date("2026-11-23 09:00", cal), calendar: cal)
        let now = T.date("2026-11-23 09:30", cal)
        engine.tick(config: config, state: &s, wall: now, mono: 0, bootID: "b")
        try engine.extendBlock(minutes: 15, config: config, state: &s, wall: now)
        XCTAssertEqual(engine.blockingUntil(config: config, state: s, wall: now), T.date("2026-11-23 10:15", cal))
    }

    func testEmergencyUnblockEndsBlockAndCounts() throws {
        var s = DaemonState(now: T.date("2026-11-23 09:00", cal), calendar: cal)
        let now = T.date("2026-11-23 09:30", cal)
        engine.tick(config: config, state: &s, wall: now, mono: 0, bootID: "b")
        try engine.emergencyUnblock(config: config, state: &s, wall: now)
        XCTAssertEqual(s.emergency.remaining, 4)
        // The rest of this period stays unblocked.
        XCTAssertEqual(engine.tick(config: config, state: &s, wall: now.addingTimeInterval(60), mono: 60, bootID: "b"), .empty)
        // Next week's period blocks as normal.
        let nextWeek = T.date("2026-11-30 09:30", cal)
        XCTAssertEqual(engine.tick(config: config, state: &s, wall: nextWeek, mono: 7 * 86400, bootID: "b"), T.sites)
    }

    func testEmergencyRunsOutAndRefillsNextMonth() throws {
        var s = DaemonState(now: T.date("2026-11-23 09:00", cal), calendar: cal)
        var c = config
        c.periods = []
        var mono: TimeInterval = 0
        for i in 0..<5 {
            let t = T.date("2026-11-23 12:00", cal).addingTimeInterval(TimeInterval(i * 3600))
            mono = TimeInterval(3 * 3600 + i * 3600)
            try engine.startBlock(minutes: 30, config: c, state: &s, wall: t)
            engine.tick(config: c, state: &s, wall: t, mono: mono, bootID: "b")
            try engine.emergencyUnblock(config: c, state: &s, wall: t)
        }
        XCTAssertEqual(s.emergency.remaining, 0)
        let t = T.date("2026-11-24 12:00", cal)
        try engine.startBlock(minutes: 30, config: c, state: &s, wall: t)
        XCTAssertThrowsError(try engine.emergencyUnblock(config: c, state: &s, wall: t))

        // Setting the clock to December without real time passing doesn't refill.
        engine.tick(config: c, state: &s, wall: T.date("2026-12-01 09:00", cal), mono: mono + 60, bootID: "b")
        XCTAssertEqual(s.emergency.remaining, 0)
        // Real time reaching December does.
        let real = T.date("2026-12-01 09:00", cal).timeIntervalSince(T.date("2026-11-23 09:00", cal))
        engine.tick(config: c, state: &s, wall: T.date("2026-12-01 09:01", cal), mono: real, bootID: "b")
        XCTAssertEqual(s.emergency.remaining, 5)
    }

    func testEndBlockWithKeyIsFreeAndSkipsTheRestOfThePeriod() throws {
        var s = DaemonState(now: T.date("2026-11-23 09:00", cal), calendar: cal)
        let now = T.date("2026-11-23 09:30", cal)
        engine.tick(config: config, state: &s, wall: now, mono: 0, bootID: "b")
        try engine.endBlockWithKey(config: config, state: &s, wall: now)
        XCTAssertEqual(s.emergency.remaining, EmergencyBudget.perMonth)
        XCTAssertEqual(engine.tick(config: config, state: &s, wall: now.addingTimeInterval(60), mono: 60, bootID: "b"), .empty)
        XCTAssertThrowsError(try engine.endBlockWithKey(config: config, state: &s, wall: now.addingTimeInterval(60)))
    }

    func testOldSingleKeyFileStillLoads() throws {
        let old = #"{"key":{"vendorID":1,"productID":2,"serial":"S1","name":"Stick"},"salt":"x","recoveryHash":"y"}"#
        let p = try Wire.decoder().decode(KeyPairing.self, from: Data(old.utf8))
        XCTAssertEqual(p.keys.map(\.serial), ["S1"])
        // Saved again in the new format, it round-trips.
        let again = try Wire.decoder().decode(KeyPairing.self, from: try Wire.encoder().encode(p))
        XCTAssertEqual(again.keys.map(\.serial), ["S1"])
        XCTAssertEqual(again.recoveryHash, "y")
    }

    func testAnyPairedKeyMatchesAndNewCodeKeepsKeys() {
        let a = USBKey(vendorID: 1, productID: 2, serial: "A", name: "A")
        let b = USBKey(vendorID: 1, productID: 2, serial: "B", name: "B")
        var (p, code) = KeyPairing.make(key: a)
        p.keys.append(b)
        XCTAssertTrue(p.isPaired(b))
        XCTAssertFalse(p.isPaired(USBKey(vendorID: 1, productID: 2, serial: "C", name: "C")))
        let (fresh, newCode) = p.withNewCode()
        XCTAssertEqual(fresh.keys.count, 2)
        XCTAssertTrue(fresh.checkRecovery(newCode))
        XCTAssertFalse(fresh.checkRecovery(code))
    }

    func testRecoveryCode() {
        let (pairing, code) = KeyPairing.make(key: USBKey(vendorID: 1, productID: 2, serial: "S", name: "Stick"))
        XCTAssertTrue(pairing.checkRecovery(code))
        XCTAssertTrue(pairing.checkRecovery(code.lowercased()))
        XCTAssertFalse(pairing.checkRecovery("AAAA-BBBB-CCCC-DDDD"))
    }
}

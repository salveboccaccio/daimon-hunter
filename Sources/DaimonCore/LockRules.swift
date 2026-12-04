import Foundation

/// While a block is running, a new config may only be at least as strict as the old one.
/// Strictness is checked on the weekly pattern: every minute of the week a period blocked
/// before must still be blocked by that same period, with at least the same sites and apps.
public enum LockRules {
    static let minutesPerWeek = 7 * 1440

    /// Human-readable reasons the change loosens anything. Empty means it is allowed.
    public static func loosenings(from old: Config, to new: Config) -> [String] {
        var reasons: [String] = []

        if old.scheduleEnabled && !new.scheduleEnabled {
            reasons.append("the schedule can't be turned off")
        }
        reasons += listLoosenings(old.defaultLists, new.defaultLists, label: "the default list")

        // With the schedule off, periods block nothing, so editing them loosens nothing.
        guard old.scheduleEnabled else { return reasons }

        for oldPeriod in old.periods {
            let name = oldPeriod.name.isEmpty ? "a period" : "\"\(oldPeriod.name)\""
            guard let newPeriod = new.periods.first(where: { $0.id == oldPeriod.id }) else {
                reasons.append("\(name) can't be deleted")
                continue
            }
            if !weeklyMinutes(oldPeriod).isSubset(of: weeklyMinutes(newPeriod)) {
                reasons.append("\(name) can't be shortened, moved, given breaks or lose days")
            }
            reasons += listLoosenings(old.lists(for: oldPeriod), new.lists(for: newPeriod), label: name)
        }
        return reasons
    }

    static func listLoosenings(_ old: BlockList, _ new: BlockList, label: String) -> [String] {
        var reasons: [String] = []
        let removedSites = old.websites.filter { !new.websites.contains($0) }
        if !removedSites.isEmpty {
            reasons.append("sites can't be removed from \(label) (\(removedSites.joined(separator: ", ")))")
        }
        let newIDs = Set(new.apps.map(\.bundleID))
        let removedApps = old.apps.filter { !newIDs.contains($0.bundleID) }
        if !removedApps.isEmpty {
            reasons.append("apps can't be removed from \(label) (\(removedApps.map(\.name).joined(separator: ", ")))")
        }
        return reasons
    }

    /// Minutes of the week (0 = Sunday 00:00) the period blocks, breaks excluded.
    public static func weeklyMinutes(_ p: Period) -> Set<Int> {
        var breakOffsets = Set<Int>()
        for b in p.breaks {
            let s = p.offset(of: b.start), e = p.offset(of: b.end)
            if e > s { breakOffsets.formUnion(s..<e) }
        }
        var result = Set<Int>()
        for day in p.weekdays where (1...7).contains(day) {
            let base = (day - 1) * 1440 + p.start
            for off in 0..<p.durationMinutes where !breakOffsets.contains(off) {
                result.insert((base + off) % minutesPerWeek)
            }
        }
        return result
    }
}

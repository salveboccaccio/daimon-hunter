import Foundation

/// An app the user picked to block. Matched by bundle ID first, path second.
public struct AppRef: Codable, Hashable, Identifiable, Sendable {
    public var bundleID: String
    public var path: String
    public var name: String
    public var id: String { bundleID }

    public init(bundleID: String, path: String, name: String) {
        self.bundleID = bundleID
        self.path = path
        self.name = name
    }
}

/// A set of websites and apps to block.
public struct BlockList: Codable, Hashable, Sendable {
    /// Domains, blocked system-wide through /etc/hosts (common subdomains included).
    public var websites: [String]
    public var apps: [AppRef]

    public init(websites: [String] = [], apps: [AppRef] = []) {
        self.websites = websites
        self.apps = apps
    }

    public static let empty = BlockList()

    public var isEmpty: Bool { websites.isEmpty && apps.isEmpty }

    /// Union of two lists, keeping order and dropping duplicates.
    public func merged(with other: BlockList) -> BlockList {
        var sites = websites
        for s in other.websites where !sites.contains(s) { sites.append(s) }
        var apps = self.apps
        for a in other.apps where !apps.contains(where: { $0.bundleID == a.bundleID }) { apps.append(a) }
        return BlockList(websites: sites, apps: apps)
    }
}

/// An unblocked gap inside a period. Times are minutes after midnight (0..<1440).
public struct BreakTime: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var start: Int
    public var end: Int

    public init(id: UUID = UUID(), start: Int, end: Int) {
        self.id = id
        self.start = start
        self.end = end
    }
}

/// A repeating block period. Times are minutes after midnight in local time.
/// If `end <= start` the period runs past midnight into the next day.
public struct Period: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    /// Calendar weekdays: 1 = Sunday ... 7 = Saturday.
    public var weekdays: Set<Int>
    public var start: Int
    public var end: Int
    public var breaks: [BreakTime]
    public var useDefaultLists: Bool
    public var lists: BlockList

    public init(id: UUID = UUID(), name: String, weekdays: Set<Int>, start: Int, end: Int,
                breaks: [BreakTime] = [], useDefaultLists: Bool = true, lists: BlockList = .empty) {
        self.id = id
        self.name = name
        self.weekdays = weekdays
        self.start = start
        self.end = end
        self.breaks = breaks
        self.useDefaultLists = useDefaultLists
        self.lists = lists
    }

    /// Length in minutes, allowing for periods that cross midnight.
    public var durationMinutes: Int {
        end > start ? end - start : end + 1440 - start
    }

    /// Offset of a time of day from the period start, in minutes (0..<1440).
    public func offset(of minute: Int) -> Int {
        (minute - start + 1440) % 1440
    }
}

public struct Config: Codable, Hashable, Sendable {
    public var version: Int
    public var scheduleEnabled: Bool
    public var defaultLists: BlockList
    public var periods: [Period]

    public init(version: Int = 1, scheduleEnabled: Bool = true, defaultLists: BlockList = .empty, periods: [Period] = []) {
        self.version = version
        self.scheduleEnabled = scheduleEnabled
        self.defaultLists = defaultLists
        self.periods = periods
    }

    public func lists(for period: Period) -> BlockList {
        period.useDefaultLists ? defaultLists : period.lists
    }
}

/// Apps that can never be blocked, so the Mac stays usable and the admin escape hatch
/// (Terminal + sudo, System Settings, Activity Monitor) is always reachable.
public enum ProtectedApps {
    public static let bundleIDs: Set<String> = [
        "com.daimonhunter.app",
        // The Mac itself
        "com.apple.finder", "com.apple.dock", "com.apple.loginwindow", "com.apple.systemuiserver",
        "com.apple.controlcenter",
        // Ways back in
        "com.apple.Terminal", "com.mitchellh.ghostty", "com.googlecode.iterm2",
        "com.apple.systempreferences", "com.apple.ActivityMonitor",
    ]

    public static func contains(_ bundleID: String) -> Bool {
        bundleIDs.contains(bundleID)
    }
}

public enum ConfigError: Error, CustomStringConvertible, Equatable {
    case invalid(String)
    case locked([String])

    public var description: String {
        switch self {
        case .invalid(let msg): return msg
        case .locked(let reasons): return "A block is running, so this can't be loosened: " + reasons.joined(separator: "; ")
        }
    }
}

extension Config {
    /// Checks ranges and returns a copy with domains normalised and duplicates removed.
    public func validated() throws -> Config {
        var c = self
        c.defaultLists = try Self.cleaned(defaultLists)
        for i in c.periods.indices {
            var p = c.periods[i]
            let label = p.name.isEmpty ? "A period" : "\"\(p.name)\""
            guard !p.weekdays.isEmpty, p.weekdays.allSatisfy({ (1...7).contains($0) }) else {
                throw ConfigError.invalid("\(label) needs at least one day.")
            }
            guard (0..<1440).contains(p.start), (0..<1440).contains(p.end) else {
                throw ConfigError.invalid("\(label) has a time out of range.")
            }
            guard p.start != p.end else {
                throw ConfigError.invalid("\(label) starts and ends at the same time.")
            }
            for b in p.breaks {
                guard (0..<1440).contains(b.start), (0..<1440).contains(b.end) else {
                    throw ConfigError.invalid("\(label) has a break time out of range.")
                }
                let s = p.offset(of: b.start), e = p.offset(of: b.end)
                guard s > 0, e > s, e < p.durationMinutes else {
                    throw ConfigError.invalid("\(label) has a break that isn't inside the period.")
                }
            }
            let periodStart = p.start
            p.breaks.sort { ($0.start - periodStart + 1440) % 1440 < ($1.start - periodStart + 1440) % 1440 }
            p.lists = try Self.cleaned(p.lists)
            c.periods[i] = p
        }
        return c
    }

    static func cleaned(_ list: BlockList) throws -> BlockList {
        var sites: [String] = []
        for raw in list.websites {
            guard let d = Domains.normalize(raw) else {
                throw ConfigError.invalid("\"\(raw)\" isn't a valid domain.")
            }
            if !sites.contains(d) { sites.append(d) }
        }
        var apps: [AppRef] = []
        for a in list.apps where !a.bundleID.isEmpty && !apps.contains(where: { $0.bundleID == a.bundleID }) {
            guard !ProtectedApps.contains(a.bundleID) else {
                throw ConfigError.invalid("\(a.name) can't be blocked. It's kept open so there's always a way back in.")
            }
            apps.append(a)
        }
        return BlockList(websites: sites, apps: apps)
    }
}

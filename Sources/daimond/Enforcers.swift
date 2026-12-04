import Foundation
import DaimonCore

/// Keeps the DaimonHunter section of the hosts file matching the blocked domains.
final class HostsEnforcer {
    let paths: Paths
    private var applied: [String]? = nil
    private var lastCheck: TimeInterval = 0

    init(paths: Paths) { self.paths = paths }

    /// Called every tick. Rewrites the file when the list changes, and re-checks the file
    /// every 5 seconds so hand edits are reverted quickly.
    func enforce(domains: [String], mono: TimeInterval) {
        let wanted = domains.sorted()
        let due = mono - lastCheck >= 5
        guard wanted != applied || due else { return }
        lastCheck = mono

        let current = (try? String(contentsOf: paths.hosts, encoding: .utf8)) ?? ""
        let base = saneBase(current)
        let desired = HostsFile.render(base: base, domains: wanted)
        if current != desired {
            // Look up newly blocked sites while they still resolve, so we can tell which
            // browsers have them open.
            let added = Set(wanted).subtracting(applied ?? [])
            let targets = added.isEmpty || paths.testMode ? [] : BrowserReset.addresses(of: Array(added))
            do {
                try writeAtomically(Data(desired.utf8), to: paths.hosts)
                flushDNS(testMode: paths.testMode)
                // Browsers connected to a newly blocked site drop those connections.
                if !added.isEmpty { BrowserReset.run(testMode: paths.testMode, targets: targets) }
                if applied != nil && wanted == applied { log("hosts file was edited by hand; restored") }
                log("hosts section now blocks \(wanted.count) domain(s)")
            } catch {
                log("could not write hosts file: \(error)")
                return
            }
        }
        applied = wanted
    }

    /// The user's own part of the hosts file. If the file is damaged, fall back to the last
    /// good copy, and failing that to macOS's default contents.
    private func saneBase(_ current: String) -> String {
        let stripped = HostsFile.stripped(current)
        if HostsFile.looksSane(stripped) {
            let backup = try? String(contentsOf: paths.hostsBackup, encoding: .utf8)
            if backup != stripped { try? writeAtomically(Data(stripped.utf8), to: paths.hostsBackup) }
            return stripped
        }
        if let backup = try? String(contentsOf: paths.hostsBackup, encoding: .utf8), HostsFile.looksSane(backup) {
            log("hosts file looked damaged; using backup")
            return backup
        }
        log("hosts file looked damaged and no backup; using macOS default")
        return HostsFile.defaultContents
    }

    /// Removes our section entirely (used when nothing is blocked and by uninstall).
    static func removeSection(paths: Paths) {
        guard let current = try? String(contentsOf: paths.hosts, encoding: .utf8) else { return }
        let clean = HostsFile.stripped(current)
        guard clean != current else { return }
        try? writeAtomically(Data(clean.utf8), to: paths.hosts)
        flushDNS(testMode: paths.testMode)
    }
}

/// Quits blocked apps: any process whose executable lives inside a blocked app bundle.
final class AppEnforcer {
    /// Never quit these, whatever the list says (a second line of defence after validation).
    static let protected = ProtectedApps.bundleIDs

    let testMode: Bool
    /// Called with a message for the user, e.g. "Chess is blocked until 12:15."
    var onNotice: (String) -> Void = { _ in }
    private var bundleIDCache: [String: String] = [:]
    private var termSent: [pid_t: TimeInterval] = [:]
    private var lastNotice: [String: TimeInterval] = [:]
    private var blockStartedAt: TimeInterval? = nil

    init(testMode: Bool) { self.testMode = testMode }

    func enforce(apps: [AppRef], until: Date?, mono: TimeInterval) {
        guard !apps.isEmpty else {
            blockStartedAt = nil
            termSent.removeAll()
            return
        }
        if blockStartedAt == nil { blockStartedAt = mono }
        let ids = Set(apps.map(\.bundleID)).subtracting(Self.protected)
        let paths = Set(apps.map { $0.path.hasSuffix("/") ? $0.path : $0.path + "/" })
        let me = getpid()
        var stillRunning: [pid_t: TimeInterval] = [:]

        for pid in Self.allPIDs() where pid > 1 && pid != me {
            guard let exe = Self.path(of: pid), let bundle = Self.outermostBundle(exe) else { continue }
            let id = bundleID(of: bundle)
            let matches = (id.map { ids.contains($0) } ?? false) || paths.contains(bundle + "/")
            guard matches, !(id.map { Self.protected.contains($0) } ?? false) else { continue }

            if let sent = termSent[pid], mono - sent >= 2 {
                kill(pid, SIGKILL)
                stillRunning[pid] = sent
            } else {
                if termSent[pid] == nil { kill(pid, SIGTERM) }
                stillRunning[pid] = termSent[pid] ?? mono
            }
            // Tell the user, unless this is the clean-up right as the block started.
            let name = (bundle as NSString).lastPathComponent.replacingOccurrences(of: ".app", with: "")
            if let started = blockStartedAt, mono - started > 3, mono - (lastNotice[name] ?? -100) > 10 {
                lastNotice[name] = mono
                let when = until.map { " until " + Self.timeFormatter.string(from: $0) } ?? ""
                onNotice("\(name) is blocked\(when).")
            }
        }
        termSent = stillRunning
    }

    private func bundleID(of bundle: String) -> String? {
        if let cached = bundleIDCache[bundle] { return cached.isEmpty ? nil : cached }
        let plist = URL(fileURLWithPath: bundle + "/Contents/Info.plist")
        let id = (NSDictionary(contentsOf: plist)?["CFBundleIdentifier"] as? String) ?? ""
        bundleIDCache[bundle] = id
        return id.isEmpty ? nil : id
    }

    static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.timeStyle = .short
        f.dateStyle = .none
        return f
    }()

    /// True if the Daimon Hunter menu bar app is running (it shows notices itself).
    static func menuBarAppRunning() -> Bool {
        allPIDs().contains { pid in path(of: pid)?.hasSuffix(".app/Contents/MacOS/DaimonHunterApp") == true }
    }

    static func allPIDs() -> [pid_t] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let n = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        return n > 0 ? Array(pids.prefix(Int(n))) : []
    }

    static func path(of pid: pid_t) -> String? {
        var buf = [CChar](repeating: 0, count: 4096)
        let n = proc_pidpath(pid, &buf, UInt32(buf.count))
        return n > 0 ? String(cString: buf) : nil
    }

    /// "/Applications/A.app/Contents/Frameworks/B.app/Contents/MacOS/B" -> "/Applications/A.app"
    static func outermostBundle(_ path: String) -> String? {
        guard let r = path.range(of: ".app/") else { return nil }
        return String(path[..<r.lowerBound]) + ".app"
    }
}

/// Browsers keep open connections and their own short DNS cache, so a site loaded before a
/// block can keep working for minutes. When a block starts (or gains sites), restart the
/// network process of each browser that has a connection to a newly blocked site: its tabs
/// stay open, but its connections and cached lookups are dropped, so the next request goes
/// through the hosts file. Browsers with no such connection are left alone, so nothing else
/// they are loading is interrupted.
enum BrowserReset {
    /// Chromium-based browsers. Other Chromium/Electron apps (chat apps, editors, VPN
    /// clients) are left alone.
    static let chromiumBrowsers: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.canary", "org.chromium.Chromium",
        "company.thebrowser.Browser", "company.thebrowser.dia", "net.imput.helium", "com.brave.Browser",
        "com.microsoft.edgemac", "com.vivaldi.Vivaldi", "com.operasoftware.Opera", "app.zen-browser.zen",
    ]

    /// Returns the browsers that were (or, with dryRun, would be) reset. With `targets`,
    /// only browsers connected to one of those addresses; with nil, every open browser.
    @discardableResult
    static func run(testMode: Bool, dryRun: Bool = false, targets: Set<String>? = nil) -> [String] {
        guard !testMode else { log("browser connections would be reset"); return [] }
        if let targets, targets.isEmpty { return [] }
        func connected(_ pid: pid_t) -> Bool {
            guard let targets else { return true }
            return !remoteAddresses(of: pid).isDisjoint(with: targets)
        }
        var cache: [String: String] = [:]
        func bundleID(_ bundle: String) -> String {
            if let id = cache[bundle] { return id }
            let id = (NSDictionary(contentsOf: URL(fileURLWithPath: bundle + "/Contents/Info.plist"))?["CFBundleIdentifier"] as? String) ?? ""
            cache[bundle] = id
            return id
        }
        let pids = AppEnforcer.allPIDs()
        let safariRunning = pids.contains { AppEnforcer.path(of: $0)?.hasSuffix("/Safari.app/Contents/MacOS/Safari") == true }
        var reset: [String] = []
        for pid in pids {
            guard let exe = AppEnforcer.path(of: pid) else { continue }
            if exe.hasSuffix("/com.apple.WebKit.Networking") {
                // Shared by every WebKit app; only reset it when Safari is open. Apps relaunch it on demand.
                if safariRunning && connected(pid) { if !dryRun { kill(pid, SIGKILL) }; reset.append("Safari") }
                continue
            }
            guard let bundle = AppEnforcer.outermostBundle(exe), chromiumBrowsers.contains(bundleID(bundle)),
                  arguments(of: pid).contains("--utility-sub-type=network.mojom.NetworkService"),
                  connected(pid) else { continue }
            if !dryRun { kill(pid, SIGKILL) }
            reset.append((bundle as NSString).lastPathComponent.replacingOccurrences(of: ".app", with: ""))
        }
        let names = Array(Set(reset)).sorted()
        if !names.isEmpty && !dryRun { log("reset browser connections: \(names.joined(separator: ", "))") }
        return names
    }

    /// Current IP addresses of these domains (and their www. names), as text.
    static func addresses(of domains: [String]) -> Set<String> {
        var out = Set<String>()
        for d in domains {
            for name in [d, "www." + d] {
                var hints = addrinfo()
                hints.ai_family = AF_UNSPEC
                hints.ai_socktype = SOCK_STREAM
                var res: UnsafeMutablePointer<addrinfo>?
                guard getaddrinfo(name, nil, &hints, &res) == 0 else { continue }
                var p = res
                while let ai = p {
                    var buf = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
                    if ai.pointee.ai_family == AF_INET {
                        var a = ai.pointee.ai_addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
                        inet_ntop(AF_INET, &a, &buf, socklen_t(buf.count))
                    } else if ai.pointee.ai_family == AF_INET6 {
                        var a = ai.pointee.ai_addr.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee.sin6_addr }
                        inet_ntop(AF_INET6, &a, &buf, socklen_t(buf.count))
                    }
                    let text = String(cString: buf)
                    // A site already blocked resolves to 0.0.0.0 / ::; those match nothing real.
                    if !text.isEmpty, text != "0.0.0.0", text != "::" { out.insert(text) }
                    p = ai.pointee.ai_next
                }
                freeaddrinfo(res)
            }
        }
        return out
    }

    /// Remote addresses of a process's open internet connections (TCP and connected UDP).
    static func remoteAddresses(of pid: pid_t) -> Set<String> {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        p.arguments = ["-a", "-p", String(pid), "-i", "-n", "-P", "-F", "n"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        var out = Set<String>()
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") where line.hasPrefix("n") {
            guard let arrow = line.range(of: "->") else { continue }
            out.insert(remoteHost(String(line[arrow.upperBound...])))
        }
        return out
    }

    /// "[2a04::1]:443" -> "2a04::1", "151.101.1.140:443" -> "151.101.1.140".
    static func remoteHost(_ endpoint: String) -> String {
        if endpoint.hasPrefix("["), let close = endpoint.firstIndex(of: "]") {
            return String(endpoint[endpoint.index(after: endpoint.startIndex)..<close])
        }
        if let colon = endpoint.lastIndex(of: ":") { return String(endpoint[..<colon]) }
        return endpoint
    }

    /// A process's command-line arguments (needs root for other users' processes).
    static func arguments(of pid: pid_t) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0 else { return [] }
        let argc = buf.withUnsafeBytes { $0.load(as: Int32.self) }
        var i = 4
        while i < size && buf[i] != 0 { i += 1 }  // executable path
        while i < size && buf[i] == 0 { i += 1 }  // padding
        var args: [String] = []
        while args.count < Int(argc) && i < size {
            let start = i
            while i < size && buf[i] != 0 { i += 1 }
            args.append(String(decoding: buf[start..<i], as: UTF8.self))
            i += 1
        }
        return args
    }
}

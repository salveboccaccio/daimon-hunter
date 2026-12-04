import Foundation
import DaimonCore

/// The root daemon. All state lives on one serial queue; a 1-second timer drives it.
final class Daemon {
    let paths: Paths
    let queue = DispatchQueue(label: "daimond")
    let engine = Engine()
    let bootID = bootSessionID()

    var config: Config
    var state: DaemonState
    var pairing: KeyPairing?

    let hosts: HostsEnforcer
    let apps: AppEnforcer
    var timer: DispatchSourceTimer?
    var lastSave: TimeInterval = 0
    var lastTZReset: TimeInterval = 0
    var current: BlockList = .empty
    var lastNotice: Notice?

    init(paths: Paths) {
        self.paths = paths
        try? FileManager.default.createDirectory(at: paths.supportDir, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o755])
        config = loadJSON(Config.self, from: paths.config) ?? Config()
        let now = Date()
        state = loadJSON(DaemonState.self, from: paths.state) ?? DaemonState(now: now, calendar: .autoupdatingCurrent)
        pairing = loadJSON(KeyPairing.self, from: paths.key)
        hosts = HostsEnforcer(paths: paths)
        apps = AppEnforcer(testMode: paths.testMode)
        if !FileManager.default.fileExists(atPath: paths.config.path) { saveJSON(config, to: paths.config) }
    }

    /// Hands a message to the menu bar app, which shows it with its own icon. If the app
    /// isn't running, falls back to an AppleScript notification.
    func post(_ text: String) {
        lastNotice = Notice(id: (lastNotice?.id ?? 0) + 1, text: text)
        log("notice: \(text)")
        if paths.testMode { return }  // tests shouldn't reach the real menu bar app
        postDarwinNotification(Notice.darwinName)
        if !AppEnforcer.menuBarAppRunning() { notifyViaScript(text, testMode: false) }
    }

    // MARK: clocks

    /// Wall clock. In test mode a file can shift it, to simulate the user changing the clock.
    func wallNow() -> Date {
        guard paths.testMode, let s = try? String(contentsOf: paths.wallOffset, encoding: .utf8),
              let offset = TimeInterval(s.trimmingCharacters(in: .whitespacesAndNewlines)) else { return Date() }
        return Date().addingTimeInterval(offset)
    }

    /// True if any paired key is plugged in.
    func keyConnected() -> Bool {
        guard let p = pairing else { return false }
        return connectedDevices().contains(where: p.isPaired)
    }

    /// "Blue stick" or "Blue stick or Spare stick", for messages.
    var keyLabel: String {
        (pairing?.keys ?? []).map { $0.name.trimmingCharacters(in: .whitespaces) }.joined(separator: " or ")
    }

    /// In test mode, a fake_usb.json file (if present) stands in for the real USB bus.
    func connectedDevices() -> [USBKey] {
        let fake = paths.supportDir.appendingPathComponent("fake_usb.json")
        if paths.testMode, FileManager.default.fileExists(atPath: paths.supportDir.path + "/.fake_usb_mode") {
            return loadJSON([USBKey].self, from: fake) ?? []
        }
        return USBDevices.connected()
    }

    // MARK: loop

    func start() {
        apps.onNotice = { [weak self] text in self?.post(text) }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: 1.0, leeway: .milliseconds(200))
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
        log("daimond started (\(paths.testMode ? "test mode" : "system")); \(config.periods.count) period(s)")
    }

    func tick() {
        let mono = monotonicSeconds()
        if mono - lastTZReset > 60 {
            NSTimeZone.resetSystemTimeZone()
            lastTZReset = mono
        }
        let wall = wallNow()
        let wasBlocking = engine.isBlocking(state)
        current = engine.tick(config: config, state: &state, wall: wall, mono: mono, bootID: bootID)
        let blocking = engine.isBlocking(state)
        if wasBlocking != blocking { log(blocking ? "block started" : "block ended") }

        hosts.enforce(domains: current.websites, mono: mono)
        let until = blocking ? engine.blockingUntil(config: config, state: state, wall: wall) : nil
        apps.enforce(apps: current.apps, until: until, mono: mono)

        if wasBlocking != blocking || mono - lastSave >= 10 {
            saveJSON(state, to: paths.state)
            lastSave = mono
        }
    }

    // MARK: requests

    func handle(_ request: Request) -> Response {
        let wall = wallNow()
        switch request {
        case .status:
            return Response(status: status(wall))

        case .getConfig:
            return Response(status: status(wall), config: config)

        case .setConfig(let proposed):
            let new: Config
            do { new = try proposed.validated() } catch { return .failure("\(error)") }
            let loosenings = LockRules.loosenings(from: config, to: new)
            if !loosenings.isEmpty {
                if engine.isBlocking(state) {
                    if pairing != nil && keyConnected() {
                        return .failure("A block is running. End it with your key first (End block), then make this change.")
                    }
                    return .failure(ConfigError.locked(loosenings).description)
                }
                if pairing != nil, !keyConnected() {
                    return .failure("Plug in your key (\(keyLabel)) to make this change: " + loosenings.joined(separator: "; "))
                }
            }
            config = new
            saveJSON(config, to: paths.config)
            tick()
            return Response(status: status(wallNow()), config: config)

        case .startBlock(let minutes):
            return mutate { try engine.startBlock(minutes: minutes, config: config, state: &state, wall: wall) }

        case .extendBlock(let minutes):
            return mutate { try engine.extendBlock(minutes: minutes, config: config, state: &state, wall: wall) }

        case .emergencyUnblock:
            let r = mutate { try engine.emergencyUnblock(config: config, state: &state, wall: wall) }
            if r.ok { log("emergency unblock used; \(state.emergency.remaining) left this month") }
            return r

        case .endBlockWithKey:
            guard pairing != nil else { return .failure("No key is paired. Pair one in Settings > Key.") }
            guard keyConnected() else { return .failure("Plug in your key (\(keyLabel)) to end the block.") }
            let r = mutate { try engine.endBlockWithKey(config: config, state: &state, wall: wall) }
            if r.ok { log("block ended with key") }
            return r

        case .listUSBDevices:
            return Response(devices: connectedDevices())

        case .pairKey(let key):
            guard connectedDevices().contains(where: { $0.matches(key) }) else {
                return .failure("That device isn't plugged in.")
            }
            guard var p = pairing else {
                let (fresh, code) = KeyPairing.make(key: key)
                pairing = fresh
                saveJSON(fresh, to: paths.key)
                log("key paired: \(key.name)")
                return Response(status: status(wall), recoveryCode: code)
            }
            // Adding another key: an already-paired one must be plugged in too.
            guard !p.isPaired(key) else { return .failure("That device is already paired.") }
            guard keyConnected() else {
                return .failure("To add another key, plug in one you've already paired (\(keyLabel)) as well.")
            }
            p.keys.append(key)
            pairing = p
            saveJSON(p, to: paths.key)
            log("another key paired: \(key.name)")
            return Response(status: status(wall))

        case .unpairKey(let id, let code):
            guard var p = pairing else { return Response(status: status(wall)) }
            guard keyConnected() || (code.map(p.checkRecovery) ?? false) else {
                return .failure("Plug in one of your keys, or enter the recovery code.")
            }
            if let id { p.keys.removeAll { $0.id == id } } else { p.keys.removeAll() }
            if p.keys.isEmpty {
                pairing = nil
                try? FileManager.default.removeItem(at: paths.key)
                log("all keys unpaired")
            } else {
                pairing = p
                saveJSON(p, to: paths.key)
                log("a key was unpaired; \(p.keys.count) left")
            }
            return Response(status: status(wall))

        case .newRecoveryCode:
            guard let p = pairing else { return .failure("No key is paired.") }
            guard keyConnected() else {
                return .failure("Plug in your key (\(keyLabel)) to make a new recovery code.")
            }
            let (fresh, code) = p.withNewCode()
            pairing = fresh
            saveJSON(fresh, to: paths.key)
            log("recovery code replaced")
            return Response(status: status(wall), recoveryCode: code)

        case .canUninstall(let code):
            if engine.isBlocking(state) {
                return .failure("A block is running. Uninstall is allowed once it ends.")
            }
            if let p = pairing, !keyConnected(), !(code.map(p.checkRecovery) ?? false) {
                return .failure("Plug in your key (\(keyLabel)), or pass the recovery code.")
            }
            return Response()
        }
    }

    private func mutate(_ body: () throws -> Void) -> Response {
        do { try body() } catch { return .failure("\(error)") }
        tick()
        saveJSON(state, to: paths.state)
        return Response(status: status(wallNow()))
    }

    func status(_ wall: Date) -> Status {
        let plugged = pairing == nil ? [] : connectedDevices()
        let keys = (pairing?.keys ?? []).map { k in
            PairedKey(id: k.id, name: k.name.trimmingCharacters(in: .whitespaces),
                      present: plugged.contains { $0.matches(k) })
        }
        var st = engine.status(config: config, state: state, wall: wall, keys: keys)
        st.notice = lastNotice
        return st
    }
}

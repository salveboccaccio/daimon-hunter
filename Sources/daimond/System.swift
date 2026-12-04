import Foundation
import DaimonCore

func log(_ message: String) {
    let stamp = ISO8601DateFormatter().string(from: Date())
    FileHandle.standardError.write(Data("\(stamp) \(message)\n".utf8))
}

/// Seconds on a clock that never jumps and keeps counting during sleep.
func monotonicSeconds() -> TimeInterval {
    TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1_000_000_000
}

/// Changes on every boot, so the daemon knows when monotonic readings have reset.
func bootSessionID() -> String {
    var size = 0
    guard sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0, size > 0 else { return "" }
    var buf = [CChar](repeating: 0, count: size)
    guard sysctlbyname("kern.bootsessionuuid", &buf, &size, nil, 0) == 0 else { return "" }
    return String(cString: buf)
}

/// Writes a file so that readers only ever see the old or the new contents: temp file in
/// the same folder, fsync, then rename over the original.
func writeAtomically(_ data: Data, to url: URL, mode: mode_t = 0o644) throws {
    let dir = url.deletingLastPathComponent().path
    let tmp = dir + "/." + url.lastPathComponent + ".daimonhunter.tmp"
    let fd = open(tmp, O_CREAT | O_TRUNC | O_WRONLY, mode)
    guard fd >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
    let ok = data.withUnsafeBytes { raw -> Bool in
        var off = 0
        while off < raw.count {
            let n = write(fd, raw.baseAddress! + off, raw.count - off)
            if n <= 0 { return false }
            off += n
        }
        return true
    }
    fchmod(fd, mode)
    fsync(fd)
    close(fd)
    guard ok, rename(tmp, url.path) == 0 else {
        unlink(tmp)
        throw POSIXError(.EIO)
    }
}

func loadJSON<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
    guard let data = try? Data(contentsOf: url) else { return nil }
    return try? Wire.decoder().decode(type, from: data)
}

func saveJSON<T: Encodable>(_ value: T, to url: URL) {
    do {
        let enc = Wire.encoder()
        enc.outputFormatting = [.sortedKeys, .prettyPrinted]
        try writeAtomically(try enc.encode(value), to: url)
    } catch {
        log("could not save \(url.lastPathComponent): \(error)")
    }
}

@discardableResult
func run(_ path: String, _ args: [String], wait: Bool = true) -> Int32 {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return -1 }
    guard wait else { return 0 }
    p.waitUntilExit()
    return p.terminationStatus
}

/// Fallback for when the menu bar app isn't running: shows a notification through
/// AppleScript (macOS labels it with Script Editor's icon).
func notifyViaScript(_ text: String, testMode: Bool) {
    let script = "display notification \"\(text.replacingOccurrences(of: "\"", with: "'"))\" with title \"Daimon Hunter\""
    if testMode { return }
    var st = stat()
    guard stat("/dev/console", &st) == 0, st.st_uid != 0, let pw = getpwuid(st.st_uid) else { return }
    let user = String(cString: pw.pointee.pw_name)
    run("/bin/launchctl", ["asuser", String(st.st_uid), "/usr/bin/sudo", "-u", user, "/usr/bin/osascript", "-e", script], wait: false)
}

func flushDNS(testMode: Bool) {
    guard !testMode else { return }
    run("/usr/bin/dscacheutil", ["-flushcache"])
    run("/usr/bin/killall", ["-HUP", "mDNSResponder"])
}

/// Tells the menu bar app (any user) that there is a new notice to fetch and show.
func postDarwinNotification(_ name: String) {
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         CFNotificationName(name as CFString), nil, nil, true)
}

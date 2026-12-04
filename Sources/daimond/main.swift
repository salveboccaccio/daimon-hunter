import Foundation
import DaimonCore

/// Serves requests from the menu bar app (and the command line) over a Unix socket.
/// Every request is checked by the daemon itself, so it doesn't matter who sends it.
func serve(_ daemon: Daemon) {
    let path = daemon.paths.socket
    unlink(path)
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0, var addr = UnixSocket.address(path) else { log("socket failed"); exit(1) }
    let bound = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    guard bound == 0, listen(fd, 8) == 0 else { log("bind/listen failed: \(errno)"); exit(1) }
    // The app runs as the user, so anyone may connect; the daemon enforces the rules.
    chmod(path, 0o666)

    Thread.detachNewThread {
        while true {
            let client = accept(fd, nil, nil)
            if client < 0 { continue }
            var tv = timeval(tv_sec: 3, tv_usec: 0)
            setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
            setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
            var on: Int32 = 1
            setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))

            let response: Response
            if let line = UnixSocket.readLine(client), let request = try? Wire.decoder().decode(Request.self, from: line) {
                response = daemon.queue.sync { daemon.handle(request) }
            } else {
                response = .failure("Bad request.")
            }
            if let data = try? Wire.encoder().encode(response) { _ = UnixSocket.writeAll(client, data) }
            close(client)
        }
    }
}

// MARK: command line

let usage = """
usage: daimond <command> [--prefix DIR]

  run                    run the daemon (launchd does this)
  status                 show what is blocking
  block MINUTES          start a one-off block now with the default list
  extend MINUTES         push the current block's end back
  emergency              use one emergency unblock
  end-block              end the running block (needs the paired key plugged in)
  devices                list USB devices that can be paired as a key
  pair SERIAL            pair the plugged-in device with that serial (more keys: a paired one must be in)
  unpair [SERIAL] [CODE] unpair one key, or all keys (needs a key plugged in, or the recovery code)
  new-recovery-code      replace the recovery code (needs the key plugged in)
  get-config             print the config as JSON
  set-config FILE        replace the config (refused if it loosens a running block)
  can-uninstall [CODE]   exit 0 if uninstalling is allowed right now
  browsers [DOMAIN…]     list open browsers covered, or those connected to these sites
  remove-hosts-section   strip DaimonHunter's lines from the hosts file

--prefix DIR keeps every file under DIR instead of the system locations (for testing).
"""

var args = Array(CommandLine.arguments.dropFirst())
var paths = Paths.system
if let i = args.firstIndex(of: "--prefix"), i + 1 < args.count {
    paths = Paths.prefix(args[i + 1])
    args.removeSubrange(i...(i + 1))
}
guard let command = args.first else { print(usage); exit(2) }
let rest = Array(args.dropFirst())

func send(_ request: Request) -> Response {
    DaemonClient(socketPath: paths.socket).send(request)
}

func printStatus(_ s: Status?) {
    guard let s else { return }
    let f = DateFormatter()
    f.dateStyle = .short
    f.timeStyle = .short
    if s.blocking {
        print("Blocking until \(s.blockingUntil.map(f.string) ?? "?") (\(s.activeNames.joined(separator: ", ")))")
    } else if let next = s.nextStart {
        print("Not blocking. Next block: \(s.nextName ?? "") at \(f.string(from: next))")
    } else {
        print("Not blocking. Nothing scheduled.")
    }
    print("Emergency unblocks left this month: \(s.emergencyLeft)")
    for k in s.keys { print("Key: \(k.name) (\(k.present ? "plugged in" : "not plugged in"))") }
}

func finish(_ r: Response) -> Never {
    if !r.ok {
        FileHandle.standardError.write(Data(("error: " + (r.error ?? "unknown") + "\n").utf8))
        exit(1)
    }
    printStatus(r.status)
    exit(0)
}

switch command {
case "run":
    signal(SIGPIPE, SIG_IGN)
    let daemon = Daemon(paths: paths)
    daemon.start()
    serve(daemon)
    dispatchMain()
case "status":
    finish(send(.status))
case "block", "extend":
    guard let m = rest.first.flatMap(Int.init) else { print(usage); exit(2) }
    finish(send(command == "block" ? .startBlock(minutes: m) : .extendBlock(minutes: m)))
case "emergency":
    finish(send(.emergencyUnblock))
case "end-block":
    finish(send(.endBlockWithKey))
case "devices":
    let r = send(.listUSBDevices)
    guard r.ok else { finish(r) }
    for d in r.devices ?? [] { print(String(format: "%@  vendor %04x product %04x serial %@", d.name, d.vendorID, d.productID, d.serial)) }
    exit(0)
case "get-config":
    let r = send(.getConfig)
    guard r.ok, let c = r.config else { finish(r) }
    let enc = Wire.encoder()
    enc.outputFormatting = [.prettyPrinted, .sortedKeys]
    print(String(decoding: try! enc.encode(c), as: UTF8.self))
    exit(0)
case "set-config":
    guard let file = rest.first, let data = FileManager.default.contents(atPath: file),
          let c = try? Wire.decoder().decode(Config.self, from: data) else { print("set-config needs a valid JSON file"); exit(2) }
    finish(send(.setConfig(c)))
case "pair":
    // pair SERIAL: the serial number exactly as `devices` prints it
    let devices = send(.listUSBDevices).devices ?? []
    guard let serial = rest.first, let key = devices.first(where: { $0.serial == serial }) else {
        print("pair SERIAL: no connected device with that serial"); exit(2)
    }
    let r = send(.pairKey(key))
    if r.ok { print(r.recoveryCode.map { "Paired \(key.name). Recovery code: \($0)" } ?? "Added \(key.name) as another key.") }
    finish(r)
case "new-recovery-code":
    let r = send(.newRecoveryCode)
    if r.ok, let code = r.recoveryCode { print("New recovery code: \(code)  (the old one no longer works)") }
    finish(r)
case "unpair":
    // unpair [SERIAL] [CODE]: one key by serial, or all keys when no serial is given.
    let paired = send(.status).status?.keys ?? []
    let serial = rest.first.flatMap { s in paired.first { $0.id.hasSuffix(":" + s) } }?.id
    let code = serial == nil ? rest.first : rest.dropFirst().first
    finish(send(.unpairKey(id: serial, recoveryCode: code)))
case "can-uninstall":
    finish(send(.canUninstall(recoveryCode: rest.first)))
case "browsers":
    // Lists the open browsers whose connections are reset when a block starts.
    // browsers [DOMAIN…]: which open browsers are connected to these sites (all browsers if none given).
    let targets: Set<String>? = rest.isEmpty ? nil : BrowserReset.addresses(of: rest)
    let names = BrowserReset.run(testMode: false, dryRun: true, targets: targets)
    if rest.isEmpty {
        print(names.isEmpty ? "No supported browser is open." : "Browsers covered: " + names.joined(separator: ", "))
    } else {
        print(names.isEmpty ? "No open browser is connected to \(rest.joined(separator: ", "))." : "Connected (would be reset): " + names.joined(separator: ", "))
    }
    exit(0)
case "remove-hosts-section":
    HostsEnforcer.removeSection(paths: paths)
    exit(0)
default:
    print(usage)
    exit(2)
}

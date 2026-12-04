import Foundation

/// Minimal newline-delimited JSON over a Unix domain socket.
public enum UnixSocket {
    public static func address(_ path: String) -> sockaddr_un? {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            for (i, b) in bytes.enumerated() { buf[i] = b }
        }
        return addr
    }

    /// Reads bytes until a newline or EOF. Caps the size so a bad client can't exhaust memory.
    public static func readLine(_ fd: Int32, limit: Int = 4 << 20) -> Data? {
        var data = Data()
        var buf = [UInt8](repeating: 0, count: 8192)
        while data.count < limit {
            let n = read(fd, &buf, buf.count)
            if n <= 0 { break }
            if let nl = buf[0..<n].firstIndex(of: 10) {
                data.append(contentsOf: buf[0..<nl])
                return data
            }
            data.append(contentsOf: buf[0..<n])
        }
        return data.isEmpty ? nil : data
    }

    public static func writeAll(_ fd: Int32, _ data: Data) -> Bool {
        var payload = data
        payload.append(10)
        return payload.withUnsafeBytes { raw -> Bool in
            var off = 0
            while off < raw.count {
                let n = write(fd, raw.baseAddress! + off, raw.count - off)
                if n <= 0 { return false }
                off += n
            }
            return true
        }
    }
}

/// Talks to the daemon. Each request opens a fresh connection; requests are rare.
public struct DaemonClient: Sendable {
    public var socketPath: String

    public init(socketPath: String = Paths.system.socket) {
        self.socketPath = socketPath
    }

    public func send(_ request: Request, timeout: Int = 5) -> Response {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return .failure("Couldn't open a socket.") }
        defer { close(fd) }
        var tv = timeval(tv_sec: timeout, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))

        guard var addr = UnixSocket.address(socketPath) else { return .failure("Socket path too long.") }
        let connected = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else {
            return .failure("The blocker service isn't running. Run install.sh to install it.")
        }
        guard let body = try? Wire.encoder().encode(request), UnixSocket.writeAll(fd, body) else {
            return .failure("Couldn't send the request.")
        }
        guard let reply = UnixSocket.readLine(fd),
              let response = try? Wire.decoder().decode(Response.self, from: reply) else {
            return .failure("No reply from the blocker service.")
        }
        return response
    }
}

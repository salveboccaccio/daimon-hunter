import Foundation
import CryptoKit

/// A USB device paired as the physical key, identified by its USB descriptors.
public struct USBKey: Codable, Hashable, Identifiable, Sendable {
    public var vendorID: Int
    public var productID: Int
    public var serial: String
    public var name: String
    public var id: String { "\(vendorID):\(productID):\(serial)" }

    public init(vendorID: Int, productID: Int, serial: String, name: String) {
        self.vendorID = vendorID
        self.productID = productID
        self.serial = serial
        self.name = name
    }

    public func matches(_ other: USBKey) -> Bool {
        vendorID == other.vendorID && productID == other.productID && serial == other.serial
    }
}

/// The paired key plus a salted hash of its one-time recovery code.
/// The paired keys (any one of them unlocks) plus a salted hash of the shared recovery code.
public struct KeyPairing: Codable, Sendable {
    public var keys: [USBKey]
    public var salt: String
    public var recoveryHash: String

    public init(keys: [USBKey], salt: String, recoveryHash: String) {
        self.keys = keys
        self.salt = salt
        self.recoveryHash = recoveryHash
    }

    enum CodingKeys: String, CodingKey { case keys, key, salt, recoveryHash }

    /// Also reads the older single-key format ({"key": …}).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let many = try c.decodeIfPresent([USBKey].self, forKey: .keys) {
            keys = many
        } else {
            keys = [try c.decode(USBKey.self, forKey: .key)]
        }
        salt = try c.decode(String.self, forKey: .salt)
        recoveryHash = try c.decode(String.self, forKey: .recoveryHash)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(keys, forKey: .keys)
        try c.encode(salt, forKey: .salt)
        try c.encode(recoveryHash, forKey: .recoveryHash)
    }

    public func isPaired(_ device: USBKey) -> Bool { keys.contains { $0.matches(device) } }

    public static func make(key: USBKey) -> (KeyPairing, code: String) {
        let (salt, hash, code) = freshCode()
        return (KeyPairing(keys: [key], salt: salt, recoveryHash: hash), code)
    }

    /// Same keys, new recovery code; the old code stops working.
    public func withNewCode() -> (KeyPairing, code: String) {
        let (salt, hash, code) = Self.freshCode()
        return (KeyPairing(keys: keys, salt: salt, recoveryHash: hash), code)
    }

    static func freshCode() -> (salt: String, hash: String, code: String) {
        let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        var rng = SystemRandomNumberGenerator()
        let raw = (0..<16).map { _ in alphabet[Int.random(in: 0..<alphabet.count, using: &rng)] }
        let code = stride(from: 0, to: 16, by: 4).map { String(raw[$0..<$0 + 4]) }.joined(separator: "-")
        let salt = UUID().uuidString
        return (salt, hash(code, salt: salt), code)
    }

    public func checkRecovery(_ code: String) -> Bool {
        let cleaned = code.uppercased().filter { !$0.isWhitespace }
        return Self.hash(cleaned, salt: salt) == recoveryHash
    }

    static func hash(_ code: String, salt: String) -> String {
        let digest = SHA256.hash(data: Data((salt + code.uppercased()).utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

public struct PairedKey: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var present: Bool

    public init(id: String, name: String, present: Bool) {
        self.id = id
        self.name = name
        self.present = present
    }
}

/// A message for the user (e.g. "Chess is blocked until 12:15"). The menu bar app shows it
/// as a notification with its own icon; `id` increases so each one is shown once.
public struct Notice: Codable, Hashable, Sendable {
    public var id: Int
    public var text: String

    public init(id: Int, text: String) {
        self.id = id
        self.text = text
    }

    /// Darwin notification the daemon posts when there is a new notice.
    public static let darwinName = "com.daimonhunter.notice"
}

public struct Status: Codable, Sendable {
    public var notice: Notice?
    /// 0...1 through the current block, when known.
    public var progress: Double?
    public var blocking: Bool
    public var blockingUntil: Date?
    public var activeNames: [String]
    public var nextStart: Date?
    public var nextName: String?
    public var emergencyLeft: Int
    public var keys: [PairedKey]

    /// A key is paired.
    public var hasKey: Bool { !keys.isEmpty }
    /// At least one paired key is plugged in.
    public var keyPresent: Bool { keys.contains { $0.present } }
    /// Names for one-line display, e.g. "Blue stick, Spare stick".
    public var keyNames: String { keys.map(\.name).joined(separator: ", ") }

    public init(blocking: Bool, blockingUntil: Date?, activeNames: [String], nextStart: Date?,
                nextName: String?, emergencyLeft: Int, keys: [PairedKey]) {
        self.blocking = blocking
        self.blockingUntil = blockingUntil
        self.activeNames = activeNames
        self.nextStart = nextStart
        self.nextName = nextName
        self.emergencyLeft = emergencyLeft
        self.keys = keys
    }
}

public enum Request: Codable, Sendable {
    case status
    case getConfig
    case setConfig(Config)
    case startBlock(minutes: Int)
    case extendBlock(minutes: Int)
    case emergencyUnblock
    /// End the running block. Needs the paired key plugged in; unlimited.
    case endBlockWithKey
    case listUSBDevices
    /// Pair a plugged-in device. The first key returns a recovery code; adding another
    /// needs an already-paired key plugged in.
    case pairKey(USBKey)
    /// Remove one key by id, or all keys when id is nil. Needs a paired key plugged in,
    /// or the recovery code.
    case unpairKey(id: String?, recoveryCode: String?)
    /// Replace the recovery code. Needs the key plugged in; the old code stops working.
    case newRecoveryCode
    /// Asked by uninstall.sh: ok only outside a block, with the key (or recovery code).
    case canUninstall(recoveryCode: String?)
}

public struct Response: Codable, Sendable {
    public var ok: Bool
    public var error: String?
    public var status: Status?
    public var config: Config?
    public var devices: [USBKey]?
    public var recoveryCode: String?

    public init(ok: Bool = true, error: String? = nil, status: Status? = nil, config: Config? = nil,
                devices: [USBKey]? = nil, recoveryCode: String? = nil) {
        self.ok = ok
        self.error = error
        self.status = status
        self.config = config
        self.devices = devices
        self.recoveryCode = recoveryCode
    }

    public static func failure(_ message: String) -> Response { Response(ok: false, error: message) }
}

public enum Wire {
    public static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        e.outputFormatting = [.sortedKeys]
        return e
    }

    public static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return d
    }
}

/// Where everything lives. `prefix` puts every path under one folder for testing without root.
public struct Paths: Sendable {
    public var supportDir: URL
    public var hosts: URL
    public var socket: String
    public var testMode: Bool

    public static let system = Paths(
        supportDir: URL(fileURLWithPath: "/Library/Application Support/DaimonHunter"),
        hosts: URL(fileURLWithPath: "/etc/hosts"),
        socket: "/var/run/com.daimonhunter.sock",
        testMode: false)

    public static func prefix(_ dir: String) -> Paths {
        let base = URL(fileURLWithPath: dir)
        return Paths(supportDir: base.appendingPathComponent("support"),
                     hosts: base.appendingPathComponent("hosts"),
                     socket: base.appendingPathComponent("daimond.sock").path,
                     testMode: true)
    }

    public var config: URL { supportDir.appendingPathComponent("config.json") }
    public var state: URL { supportDir.appendingPathComponent("state.json") }
    public var hostsBackup: URL { supportDir.appendingPathComponent("hosts.backup") }
    public var key: URL { supportDir.appendingPathComponent("key.json") }
    /// Test mode only: seconds added to the wall clock, to simulate changing the clock.
    public var wallOffset: URL { supportDir.appendingPathComponent("wall_offset") }
}

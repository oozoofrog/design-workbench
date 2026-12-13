#if os(macOS)
import CryptoKit
import Foundation
import LocalAuthentication
import Security
import UserNotifications

// MARK: - Secret storage port (Keychain in the app, memory in tests)

protocol RemotePairSecretStore: Sendable {
    func read(_ account: String) -> Data?
    @discardableResult func write(_ account: String, _ data: Data) -> Bool
    @discardableResult func delete(_ account: String) -> Bool
}

/// Generic-password items under one service, this device only, readable after first unlock.
struct KeychainRemotePairSecretStore: RemotePairSecretStore {
    var service = "dev.oozoofrog.DesignWorkbenchStudio.remote-pair"

    private func query(_ account: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
    }

    func read(_ account: String) -> Data? {
        var q = query(account)
        q[kSecReturnData] = true
        q[kSecMatchLimit] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess else { return nil }
        return item as? Data
    }

    /// Replaces the item in one call where it exists, so a reader sees the old or the new value, never none.
    func write(_ account: String, _ data: Data) -> Bool {
        let update = SecItemUpdate(query(account) as CFDictionary, [kSecValueData: data] as CFDictionary)
        if update == errSecSuccess { return true }
        guard update == errSecItemNotFound else { return false }
        var attrs = query(account)
        attrs[kSecValueData] = data
        attrs[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(attrs as CFDictionary, nil) == errSecSuccess
    }

    func delete(_ account: String) -> Bool {
        let status = SecItemDelete(query(account) as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}

final class InMemoryRemotePairSecretStore: RemotePairSecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String: Data] = [:]
    var failWrites = false
    var failDeletes = false

    func read(_ account: String) -> Data? { lock.withLock { items[account] } }
    func write(_ account: String, _ data: Data) -> Bool {
        lock.withLock {
            guard !failWrites else { return false }
            items[account] = data
            return true
        }
    }
    func delete(_ account: String) -> Bool {
        lock.withLock {
            guard !failDeletes else { return false }
            items[account] = nil
            return true
        }
    }
    func put(_ account: String, _ data: Data) { lock.withLock { items[account] = data } }
}

// MARK: - Settings (default off, integrity-tagged)

struct RemotePairPinnedApprover: Codable, Sendable, Equatable {
    var deviceID: String
    var deviceName: String
    var keySHA256: String
    var pinnedAt: Date

    var device: RemotePairApproverDevice {
        RemotePairApproverDevice(deviceID: deviceID, deviceName: deviceName, keySHA256: keySHA256)
    }
}

struct RemotePairSettings: Codable, Sendable, Equatable {
    static let currentVersion = 1
    var version = RemotePairSettings.currentVersion
    var remoteApprovalEnabled = false
    var approver: RemotePairPinnedApprover?

    static let off = RemotePairSettings()

    /// Remote approval is on only with a pinned approver; an empty approver list is never "anyone may approve".
    var isRemoteApprovalUsable: Bool { remoteApprovalEnabled && approver != nil }
}

/// `remote-pair/settings.json` (0600) plus an HMAC tag keyed by a Keychain secret. A missing, unreadable,
/// unknown-version or tampered file reads as `.off` (N8, N19). Root or same-user code with Keychain access is
/// out of scope (design §12).
struct RemotePairSettingsStore: Sendable {
    let fileURL: URL
    let secrets: any RemotePairSecretStore
    static let tagKeyAccount = "settings-integrity-key"

    private struct Envelope: Codable {
        var settings: RemotePairSettings
        var tag: String
    }

    func load() -> RemotePairSettings {
        guard let data = try? Data(contentsOf: fileURL),
              let envelope = try? Self.decoder.decode(Envelope.self, from: data),
              envelope.settings.version == RemotePairSettings.currentVersion,
              let key = secrets.read(Self.tagKeyAccount),
              let body = try? Self.encoder.encode(envelope.settings),
              RemotePairCrypto.constantTimeEqual(Self.tag(body, key: key), Data(hex: envelope.tag) ?? Data()) else {
            return .off
        }
        if envelope.settings.remoteApprovalEnabled, envelope.settings.approver == nil { return .off }
        return envelope.settings
    }

    @discardableResult
    func save(_ settings: RemotePairSettings) -> Bool {
        var key = secrets.read(Self.tagKeyAccount)
        if key == nil {
            let fresh = RemotePairCrypto.randomBytes(32)
            guard secrets.write(Self.tagKeyAccount, fresh) else { return false }
            key = fresh
        }
        guard let key, let body = try? Self.encoder.encode(settings),
              let data = try? Self.encoder.encode(Envelope(settings: settings, tag: RemotePairCrypto.hex(Self.tag(body, key: key)))) else {
            return false
        }
        return RemotePairFiles.writeAtomically(data, to: fileURL)
    }

    private static func tag(_ body: Data, key: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: body, using: SymmetricKey(data: key)))
    }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        e.dateEncodingStrategy = .secondsSince1970
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return d
    }()
}

// MARK: - Recovery kit (verifiers only, in the Keychain)

struct RecoveryKitRecord: Codable, Sendable, Equatable {
    var kitID: String
    var host: String
    var salt: Data
    var verifiers: [Data]
    var createdAt: Date
    var validUntil: Date
    var hostStableID: String?

    func isUsable(at now: Date) -> Bool { now < validUntil && !verifiers.isEmpty }
}

struct RecoveryKitStore: Sendable {
    let secrets: any RemotePairSecretStore
    static let account = "recovery-kit"

    func load() -> RecoveryKitRecord? {
        guard let data = secrets.read(Self.account) else { return nil }
        return try? RemotePairSettingsStore.decoder.decode(RecoveryKitRecord.self, from: data)
    }

    /// Replaces any earlier kit in one Keychain write: earlier codes stop working at once.
    @discardableResult
    func replace(_ record: RecoveryKitRecord) -> Bool {
        guard let data = try? RemotePairSettingsStore.encoder.encode(record) else { return false }
        return secrets.write(Self.account, data)
    }

    /// Invalidates every code in one delete.
    @discardableResult
    func invalidateAll() -> Bool { secrets.delete(Self.account) }

    /// Builds a kit; the plain codes are returned once for display and never stored.
    static func makeKit(host: String, hostStableID: String? = nil, validFor days: Int, now: Date) -> (record: RecoveryKitRecord, codes: [String]) {
        let salt = RemotePairCrypto.randomBytes(16)
        let codes = (0 ..< 2).map { _ in RecoveryCodeFormat.generate() }
        let record = RecoveryKitRecord(
            kitID: UUID().uuidString.lowercased(),
            host: host,
            salt: salt,
            verifiers: codes.map { RemotePairCrypto.recoveryVerifier(code: $0, salt: salt) },
            createdAt: now,
            validUntil: now.addingTimeInterval(TimeInterval(max(1, min(days, 90))) * 86_400),
            hostStableID: hostStableID
        )
        return (record, codes)
    }
}

// MARK: - Recovery attempt limits (Keychain, survive restart)

struct RecoveryAttemptState: Codable, Sendable, Equatable {
    var failures: [Date] = []
    var failuresByPeer: [String: [Date]] = [:]
    var lockedUntil: Date?
}

/// Failed recovery attempts and the lock, kept across app restarts. An entry that exists but cannot be read is
/// treated as locked (fail closed); a missing entry means no attempts yet.
struct RecoveryAttemptStore: Sendable {
    enum Loaded: Equatable { case missing, state(RecoveryAttemptState), unreadable }
    let secrets: any RemotePairSecretStore
    static let account = "recovery-attempts"

    func load() -> Loaded {
        guard let data = secrets.read(Self.account) else { return .missing }
        guard let state = try? RemotePairSettingsStore.decoder.decode(RecoveryAttemptState.self, from: data) else { return .unreadable }
        return .state(state)
    }

    @discardableResult
    func save(_ state: RecoveryAttemptState) -> Bool {
        guard let data = try? RemotePairSettingsStore.encoder.encode(state) else { return false }
        return secrets.write(Self.account, data)
    }
}

// MARK: - Audit log (0600, one JSON line per event, no secrets)

struct RemotePairAuditEvent: Codable, Sendable, Equatable {
    var at: Date
    var event: String
    var requestID: String?
    var outcome: String?
    var requesterStableID: String?
    var requesterDeviceName: String?
    var approverName: String?
    var authMethod: String?
    var leaseID: String?
    var detail: String?
}

final class RemotePairAuditLog: @unchecked Sendable {
    let fileURL: URL
    private let lock = NSLock()

    init(fileURL: URL) { self.fileURL = fileURL }

    func record(_ event: RemotePairAuditEvent) {
        guard var line = try? RemotePairSettingsStore.encoder.encode(event) else { return }
        line.append(0x0A)
        lock.withLock {
            let fm = FileManager.default
            if !fm.fileExists(atPath: fileURL.path) {
                _ = fm.createFile(atPath: fileURL.path, contents: nil, attributes: [.posixPermissions: 0o600])
            }
            guard let handle = try? FileHandle(forWritingTo: fileURL) else { return }
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: line)
        }
    }

    func readAll() -> [RemotePairAuditEvent] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        return data.split(separator: 0x0A).compactMap { try? RemotePairSettingsStore.decoder.decode(RemotePairAuditEvent.self, from: Data($0)) }
    }
}

// MARK: - Files

enum RemotePairFiles {
    static func ensurePrivateDirectory(_ url: URL) {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    }

    /// Writes a sibling temp file (0600) and renames it over the target.
    @discardableResult
    static func writeAtomically(_ data: Data, to url: URL) -> Bool {
        ensurePrivateDirectory(url.deletingLastPathComponent())
        let temp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString)")
        guard FileManager.default.createFile(atPath: temp.path, contents: data, attributes: [.posixPermissions: 0o600]) else { return false }
        if rename(temp.path, url.path) != 0 {
            try? FileManager.default.removeItem(at: temp)
            return false
        }
        return true
    }
}

extension Data {
    init?(hex: String) {
        guard hex.count % 2 == 0 else { return nil }
        var out = Data(capacity: hex.count / 2)
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index ..< next], radix: 16) else { return nil }
            out.append(byte)
            index = next
        }
        self = out
    }
}

// MARK: - People at the Mac

/// Touch ID, Apple Watch or the login password on this Mac. UI automation cannot pass it.
protocol RemotePairOwnerAuthenticator: Sendable {
    func authenticate(reason: String) async -> Bool
}

struct LocalOwnerAuthenticator: RemotePairOwnerAuthenticator {
    func authenticate(reason: String) async -> Bool {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { return false }
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch {
            return false
        }
    }
}

/// Mac notifications. Titles and bodies are fixed text plus device names; never codes, links or lease IDs.
protocol RemotePairNotifier: Sendable {
    func notify(title: String, body: String)
}

struct SystemRemotePairNotifier: RemotePairNotifier {
    func notify(title: String, body: String) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }
}

final class RecordingRemotePairNotifier: RemotePairNotifier, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var items: [(String, String)] = []
    func notify(title: String, body: String) { lock.withLock { items.append((title, body)) } }
    var all: [(String, String)] { lock.withLock { items } }
}
#endif

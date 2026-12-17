import Foundation

/// The `design-workbench pairing` command. It talks to Design Studio.app through files in
/// `~/Library/Application Support/design-workbench/remote-pair/`.
///
/// There is deliberately no approve, revoke or settings verb: approving needs the owner's RemoteSudo iPhone,
/// including the separate opt-in prompted by request-setup. Replacing a pin or removing devices is local.
/// `remote-open` only opens a 10-minute request window; `cancel` closes it and stops any request in flight.
public enum RemotePairCLI {
    public static let rootOverrideKey = "DESIGN_WORKBENCH_REMOTE_PAIR_DIR"
    /// When set (any non-empty value), the command refuses to touch the live Application Support folder.
    public static let requireTempStorageKey = "DESIGN_WORKBENCH_REQUIRE_TEMP_STORAGE"

    public struct Failure: Error, LocalizedError, CustomStringConvertible, Equatable {
        public let message: String
        public init(_ message: String) { self.message = message }
        public var description: String { message }
        public var errorDescription: String? { message }
    }

    /// The folder Design Studio.app reads. The app never honours the override.
    public static func liveRoot(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent("Library/Application Support/design-workbench/remote-pair", isDirectory: true)
    }

    /// Tests (XCTest or swift-testing) and callers that set `DESIGN_WORKBENCH_REQUIRE_TEMP_STORAGE` must use a
    /// temporary folder: the live folder is refused, so a test can never queue a real command for the app.
    public static func mustUseTempStorage(_ environment: [String: String]) -> Bool {
        if let value = environment[requireTempStorageKey], !value.isEmpty { return true }
        return environment["XCTestConfigurationFilePath"] != nil
            || environment["XCTestBundlePath"] != nil
            || environment["XCTestSessionIdentifier"] != nil
            || environment["SWIFT_TESTING_ENABLED"] != nil
    }

    public static func resolveRoot(environment: [String: String], home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> URL {
        let live = liveRoot(home: home)
        let root = environment[rootOverrideKey].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) } ?? live
        try checkStorage(root, environment: environment, home: home)
        return root
    }

    static func checkStorage(_ root: URL, environment: [String: String], home: URL) throws {
        guard mustUseTempStorage(environment) else { return }
        let live = liveRoot(home: home).standardizedFileURL.resolvingSymlinksInPath().path
        let candidate = root.standardizedFileURL.resolvingSymlinksInPath().path
        let appSupport = home.appendingPathComponent("Library/Application Support", isDirectory: true)
            .standardizedFileURL.resolvingSymlinksInPath().path
        if candidate == live || candidate.hasPrefix(live + "/") || candidate == appSupport || candidate.hasPrefix(appSupport + "/") {
            throw Failure("Temporary storage is required here; refusing to use the live Application Support folder. Set \(rootOverrideKey) to a temporary folder.")
        }
    }

    /// Runs one subcommand and returns the lines to print.
    public static func run(
        _ args: [String],
        root: URL,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        now: Date = Date()
    ) throws -> [String] {
        try checkStorage(root, environment: environment, home: home)
        let sub = args.first(where: { !$0.hasPrefix("--") }) ?? "status"
        switch sub {
        case "status":
            return try status(root: root, json: args.contains("--json"))
        case "request-setup":
            try writeCommand(sub, root: root, now: now)
            return ["Asked Design Studio to request owner consent through RemoteSudo. Check pairing status for the result."]
        case "remote-open", "cancel":
            try writeCommand(sub, root: root, now: now)
            return [sub == "cancel"
                ? "Asked Design Studio to close the request window and cancel any remote request."
                : "Asked Design Studio to open a remote request window. Run `design-workbench pairing status` for the request link. Approval happens only on the owner's RemoteSudo iPhone."]
        case "approve", "allow", "accept", "approve-session", "revoke", "remove", "enable", "disable", "recover", "settings":
            throw Failure("\"\(sub)\" is not available from the command line. Approvals happen only on the owner's RemoteSudo iPhone; settings and device removal need the owner at the Mac.")
        default:
            throw Failure("Unknown pairing subcommand \"\(sub)\" (expected status, request-setup, remote-open, or cancel).")
        }
    }

    static func status(root: URL, json: Bool) throws -> [String] {
        let statusURL = root.appendingPathComponent("status.json")
        guard let data = try? Data(contentsOf: statusURL), let text = String(data: data, encoding: .utf8) else {
            throw Failure("Design Studio has not written a remote pairing status yet. Open Design Studio on this Mac.")
        }
        if json { return [text] }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let remote = object["remotePairing"] as? [String: Any] else {
            return [text]
        }
        var lines: [String] = []
        let enabled = remote["remoteApprovalEnabled"] as? Bool ?? false
        lines.append("Node: \(object["nodeState"] as? String ?? "unknown")")
        lines.append("Remote approval: \(enabled ? "on" : "off")\(remote["approverName"].map { " (approver: \($0))" } ?? "")")
        lines.append("Listening on 4749: \(remote["listening"] as? Bool ?? false)")
        if let window = remote["window"] as? [String: Any] {
            lines.append("Request window open until \(window["expiresAt"] ?? "?"), requests: \(window["requestCount"] ?? 0)")
            if let link = window["requestLink"] as? String { lines.append("Request link: \(link)") }
        } else {
            lines.append("Request window: closed")
        }
        if let request = remote["request"] as? [String: Any] {
            lines.append("Request: \(request["deviceName"] ?? "?") — \(request["state"] ?? "?")")
        }
        if let recovery = remote["recovery"] as? [String: Any] {
            lines.append("Recovery kit: \((recovery["present"] as? Bool ?? false) ? "present" : "none")")
        }
        if let event = remote["lastEvent"] as? String { lines.append("Last event: \(event)") }
        return lines
    }

    static func writeCommand(_ command: String, root: URL, now: Date) throws {
        let commands = root.appendingPathComponent("commands", isDirectory: true)
        try FileManager.default.createDirectory(at: commands, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var object: [String: Any] = ["command": command]
        if command == "request-setup" { object["issuedAt"] = now.timeIntervalSinceReferenceDate }
        let body = try JSONSerialization.data(withJSONObject: object)
        let url = commands.appendingPathComponent("\(Int(now.timeIntervalSince1970 * 1000))-\(UUID().uuidString).json")
        guard FileManager.default.createFile(atPath: url.path, contents: body, attributes: [.posixPermissions: 0o600]) else {
            throw Failure("Could not write the command for Design Studio.")
        }
    }
}

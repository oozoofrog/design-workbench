#if os(macOS)
import Foundation

public enum HostGateAction: String, Sendable, CaseIterable {
    case xcodeMcpApprove = "xcode-mcp-approve"
    case xcodeMcpAllowFolder = "xcode-mcp-allow-folder"
}

public struct KcSecretGateError: Error, Sendable, LocalizedError, CustomStringConvertible {
    public let message: String
    public let exitCode: Int32?
    public let payload: JSONValue?

    public var errorDescription: String? { message }
    public var description: String { message }
}

/// `kc-secret gate` bridge (`src/kc-secret-gate.ts`).
public enum KcSecretHostGate {
    static let protectedExactRoots: Set<String> = [
        "/", "/System", "/Library", "/usr", "/bin", "/sbin", "/etc", "/private/etc", "/var", "/private/var",
        "/dev", "/Applications", "/cores", "/Users", "/Volumes",
    ]
    static let protectedSubtreePrefixes = [
        "/System", "/Library", "/usr", "/bin", "/sbin", "/etc", "/private/etc", "/dev", "/cores",
    ]
    static let controlChars = JSRegex("[\\x00-\\x1f\\x7f]")

    /// Validates and canonicalizes a folder for `xcode-mcp-allow-folder`; fails closed.
    public static func validateHostGateFolder(_ rawPath: String) throws -> String {
        let trimmed = jsTrim(rawPath)
        guard !trimmed.isEmpty else {
            throw DesignWorkbenchError("Host gate folder path cannot be empty.")
        }
        if controlChars.test(trimmed) || trimmed.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) {
            throw DesignWorkbenchError("Host gate folder path contains invalid control characters.")
        }
        guard trimmed.hasPrefix("/") else {
            throw DesignWorkbenchError("Host gate folder path must be absolute: \"\(trimmed)\".")
        }
        guard let canonical = DWPath.realpath(trimmed) else {
            throw DesignWorkbenchError("Host gate folder path does not exist: \"\(trimmed)\".")
        }
        guard DWPath.exists(canonical) else {
            throw DesignWorkbenchError("Unable to stat host gate folder path: \"\(canonical)\".")
        }
        guard DWPath.isDirectory(canonical) else {
            throw DesignWorkbenchError("Host gate folder path must be a directory: \"\(canonical)\".")
        }
        let normalized = canonical.count > 1 && canonical.hasSuffix("/") ? String(canonical.dropLast()) : canonical
        if protectedExactRoots.contains(normalized) {
            throw DesignWorkbenchError("Refusing protected root path for host gate: \"\(normalized)\".")
        }
        for prefix in protectedSubtreePrefixes where normalized == prefix || normalized.hasPrefix("\(prefix)/") {
            throw DesignWorkbenchError("Refusing protected OS path for host gate: \"\(normalized)\".")
        }
        return normalized
    }

    public static func resolveKcSecretBin(_ explicitBin: String? = nil) -> String {
        if let explicit = explicitBin.map(jsTrim), !explicit.isEmpty { return explicit }
        if let fromEnv = ProcessInfo.processInfo.environment["KC_SECRET_BIN"].map(jsTrim), !fromEnv.isEmpty {
            return fromEnv
        }
        let localDefault = DWPath.join(DWPath.homeDirectory(), ".local", "bin", "kc-secret")
        if DWPath.exists(localDefault) { return localDefault }
        return "kc-secret"
    }

    public struct ExecResult: Sendable {
        public var exitCode: Int32
        public var stdout: String
        public var stderr: String
        public var parsed: JSONValue?
    }

    static func execJson(_ bin: String, _ args: [String], timeout: TimeInterval) async throws -> ExecResult {
        let run = try await ProcessRunner.run(bin, args, timeout: timeout)
        if run.timedOut {
            throw KcSecretGateError(
                message: "kc-secret command timed out after \(Int(timeout * 1000))ms", exitCode: nil, payload: nil)
        }
        let out = jsTrim(run.stdout)
        var parsed: JSONValue?
        if out.hasPrefix("{"), let raw = try? DWJSON.parse(out), RawJSON.record(raw) != nil {
            parsed = JSONValue(raw: raw)
        }
        return ExecResult(exitCode: run.exitCode, stdout: out, stderr: jsTrim(run.stderr), parsed: parsed)
    }

    static func interpretFailure(_ r: ExecResult) -> String {
        let combined = "\(r.stdout)\n\(r.stderr)".lowercased()
        if combined.contains("unknown command") || combined.contains("unknown argument")
            || combined.contains("unrecognized") || (combined.contains("help") && combined.contains("usage:")) {
            return "Installed kc-secret binary does not yet include the 'gate' subcommand. "
                + "Build/deploy kc-secret from /Volumes/eyedisk/develop/tools/kc-secret and store "
                + "KC_SECRET_HOST_ADMIN_PASSWORD via `kc-secret request KC_SECRET_HOST_ADMIN_PASSWORD --gui`."
        }
        if let message = r.parsed?["message"]?.stringValue {
            let next = r.parsed?["next_action"]?.stringValue.map { " Next action: \($0)" } ?? ""
            return message + next
        }
        if !r.stderr.isEmpty { return r.stderr }
        if !r.stdout.isEmpty { return r.stdout }
        return "kc-secret exited with status \(r.exitCode)"
    }

    /// `kc-secret gate list --json`.
    public static func listHostGates(kcSecretBin: String? = nil, timeout: TimeInterval = 15) async throws -> JSONValue {
        let r = try await execJson(resolveKcSecretBin(kcSecretBin), ["gate", "list", "--json"], timeout: timeout)
        guard r.exitCode == 0, let parsed = r.parsed else {
            throw KcSecretGateError(message: interpretFailure(r), exitCode: r.exitCode, payload: r.parsed)
        }
        return parsed
    }

    /// `kc-secret gate request --action <action> [--path] [--reason] [--remote] [--timeout] --json`.
    public static func requestHostGate(
        action: HostGateAction, folderPath: String? = nil, reason: String? = nil, remote: Bool = false,
        timeoutSeconds: Double? = nil, kcSecretBin: String? = nil
    ) async throws -> JSONValue {
        var args = ["gate", "request", "--action", action.rawValue]
        if action == .xcodeMcpAllowFolder {
            guard let folderPath else {
                throw DesignWorkbenchError("--path is required when action is xcode-mcp-allow-folder.")
            }
            args += ["--path", try validateHostGateFolder(folderPath)]
        } else if folderPath != nil {
            throw DesignWorkbenchError("--path is only valid with xcode-mcp-allow-folder.")
        }
        if let reason = reason.map(jsTrim), !reason.isEmpty {
            args += ["--reason", reason]
        }
        if remote { args.append("--remote") }
        if let timeoutSeconds {
            guard timeoutSeconds.isFinite, timeoutSeconds > 0 else {
                throw DesignWorkbenchError("--timeout must be a positive number of seconds.")
            }
            args += ["--timeout", String(Int(timeoutSeconds.rounded(.down)))]
        }
        args.append("--json")

        let r = try await execJson(resolveKcSecretBin(kcSecretBin), args, timeout: (timeoutSeconds ?? 95) + 15)
        guard r.exitCode == 0, let parsed = r.parsed else {
            throw KcSecretGateError(message: interpretFailure(r), exitCode: r.exitCode, payload: r.parsed)
        }
        return parsed
    }
}
#endif

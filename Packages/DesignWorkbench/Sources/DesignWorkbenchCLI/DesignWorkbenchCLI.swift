import DesignWorkbenchCore
import Dispatch
import Foundation

#if canImport(Darwin)
import Darwin
#endif

let designWorkbenchVersion = "0.1.0"

struct CLIError: Error, CustomStringConvertible {
    let message: String
    init(_ message: String) { self.message = message }
    var description: String { message }
}

func writeStdout(_ text: String) {
    FileHandle.standardOutput.write(Data((text + "\n").utf8))
}

func writeStderr(_ text: String) {
    FileHandle.standardError.write(Data((text + "\n").utf8))
}

func printHelp() {
    writeStdout("""
    design-workbench \(designWorkbenchVersion) — Co-design skill, native review server, compiler & deterministic linter

    Usage:
      design-workbench init [--project <dir>] [--example] [--no-hub]
      design-workbench review [--project <dir>] [--draft <paths...>] [--port <n>] [--ttl <minutes>] [--token <token>] [--transport hub|local|auto] [--no-hub] [--remotedebug] [--rd-project <name|path>] [--wait] [--json]
      design-workbench studio [--project <dir>] [--draft <paths...>] [--port <n>] [--ttl <minutes>] [--token <token>] [--transport hub|local|auto] [--no-hub] [--remotedebug] [--rd-project <name|path>] [--wait] [--json]
      design-workbench hub [register|wake|list|status] [--project <dir>] [--draft <paths...>] [--wake] [--ttl <minutes>] [--json]
      design-workbench compile [--project <dir>]
      design-workbench sync-check [--project <dir>]
      design-workbench lint [--project <dir>] [--target <paths...>] [--json] [--strict-advisory]
      design-workbench host-gate [--list] [--action xcode-mcp-approve|xcode-mcp-allow-folder] [--path <dir>] [--reason <text>] [--remote] [--timeout <sec>] [--json]
      design-workbench --version
      design-workbench --help

    Remote review uses the Design Studio Mac Hub (1-time Swiftail pairing) as the sole transport.
    The review server binds 127.0.0.1 only and is reached through the Hub deep link
    design-workbench://session?project=<projectId>.
    """)
}

// MARK: - Flag parsing (src/cli.ts parity)

func parseFlag(_ args: [String], _ flag: String) -> String? {
    guard let idx = args.firstIndex(of: flag), idx + 1 < args.count else { return nil }
    return args[idx + 1]
}

func parseMultiFlag(_ args: [String], _ flag: String) -> [String] {
    var values: [String] = []
    var i = 0
    while i < args.count {
        if args[i] == flag {
            var j = i + 1
            while j < args.count && !args[j].hasPrefix("--") {
                values.append(args[j])
                j += 1
            }
            i = j
        } else {
            i += 1
        }
    }
    return values
}

/// `Number.parseInt(value, 10)` parity (leading whitespace, optional sign, leading digits).
func jsParseInt(_ raw: String) -> Int? {
    let trimmed = raw.drop { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" }
    var chars = Substring(trimmed)
    var sign = 1
    if chars.first == "-" || chars.first == "+" {
        if chars.first == "-" { sign = -1 }
        chars = chars.dropFirst()
    }
    let digits = chars.prefix { $0.isASCII && $0.isNumber }
    guard !digits.isEmpty, let value = Int(digits) else { return nil }
    return sign * value
}

func parsePortFlag(_ args: [String]) throws -> UInt16 {
    guard let portArg = parseFlag(args, "--port") else { return 0 }
    guard let port = jsParseInt(portArg), port >= 0, port <= 65535 else {
        throw CLIError("Invalid --port value: \(portArg)")
    }
    return UInt16(port)
}

func parseTtlFlag(_ args: [String], default defaultValue: Double = 120) throws -> Double {
    guard let ttlArg = parseFlag(args, "--ttl") else { return defaultValue }
    let trimmed = ttlArg.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let ttl = Double(trimmed), ttl.isFinite, ttl > 0 else {
        throw CLIError("Invalid --ttl value (expected positive minutes): \(ttlArg)")
    }
    return ttl
}

/// Legacy transports/flags removed in the native core. Each exits 1 with an actionable message.
func rejectRemovedFlags(_ args: [String]) throws {
    let pairing =
        "Mac Studio Hub 1-time pairing is the sole remote transport: launch Design Studio.app on this Mac, pair your iPhone/iPad once, then run `design-workbench review --project <dir>` and open design-workbench://session?project=<projectId> (the Hub forwards to the loopback-only review server)."
    let removed: [(String, String)] = [
        ("--remote", "--remote (public tunnel / LAN review URL) was removed."),
        ("--push-app-link", "--push-app-link was removed; the Hub catalog delivers the Studio deep link to paired devices."),
        ("--app-review-url", "--app-review-url was removed; RemoteDebug review cards always carry the Hub deep link."),
        ("--swiftail-hostname", "--swiftail-hostname was removed; Swiftail runs inside the Mac Studio Hub."),
        ("--swiftail-timeout", "--swiftail-timeout was removed; Swiftail runs inside the Mac Studio Hub."),
    ]
    for (flag, message) in removed where args.contains(flag) {
        throw CLIError("\(message) \(pairing)")
    }
    if let raw = parseFlag(args, "--transport") {
        switch raw {
        case "hub", "local", "auto":
            break
        case "cloudflared", "lan", "swiftail":
            throw CLIError("--transport \(raw) was removed (no tunnels, LAN listeners, or standalone Swiftail bridge). \(pairing)")
        default:
            throw CLIError("Invalid --transport \"\(raw)\" (expected hub|local|auto). \(pairing)")
        }
    } else if args.contains("--transport") {
        throw CLIError("Missing --transport value (expected hub|local|auto).")
    }
}

func prettyJSON(_ value: JSONValue) -> String {
    (try? DWJSON.prettyString(value)).map { $0.hasSuffix("\n") ? String($0.dropLast()) : $0 } ?? "{}"
}

func prettyJSON<T: Encodable>(_ value: T) -> String {
    prettyJSON((try? JSONValue(encoding: value)) ?? .null)
}

// MARK: - Signal handling

final class SignalTrap: @unchecked Sendable {
    private var sources: [DispatchSourceSignal] = []
    private let queue = DispatchQueue(label: "design-workbench.signals")

    /// Ignores default disposition for SIGINT/SIGTERM and runs `handler` once on the first signal.
    func install(_ handler: @escaping @Sendable (Int32) -> Void) {
        let fired = Atomic()
        for sig in [SIGINT, SIGTERM] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: queue)
            source.setEventHandler {
                if fired.claim() { handler(sig) }
            }
            source.resume()
            sources.append(source)
        }
    }

    final class Atomic: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        func claim() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if done { return false }
            done = true
            return true
        }
    }
}

let signalTrap = SignalTrap()

// MARK: - Commands

func runInit(_ args: [String], projectDir: String) async throws {
    let envDir = DWPath.join(projectDir, ".design-env")
    let sessionPath = DWPath.join(envDir, "session.json")
    try DWFile.mkdirp(envDir)
    if args.contains("--example") {
        try DWFile.writeText(sessionPath, ExampleSessionFixture.audioSynthSessionJSON)
        writeStdout("Initialized multi-platform example session at \(sessionPath)")
    } else {
        let starter = ExampleSessionFixture.buildStarterSession(projectDir: projectDir)
        try DWFile.writeText(sessionPath, DWJSON.prettyString(starter))
        writeStdout("Initialized starter session at \(sessionPath)")
    }
    if !args.contains("--no-hub") && ProcessInfo.processInfo.environment["DESIGN_WORKBENCH_NO_HUB"] != "1" {
        _ = try? HubClient.upsertPersistedHubProject(projectDir: projectDir)
        if let conn = await HubClient.probeMacHub() {
            _ = await HubClient.reloadMacHubProjects(conn)
        }
    }
}

func runReview(_ args: [String], projectDir: String) async throws -> Never {
    try rejectRemovedFlags(args)
    let port = try parsePortFlag(args)
    let ttlMinutes = try parseTtlFlag(args)
    let drafts = parseMultiFlag(args, "--draft")
    let token = parseFlag(args, "--token")
    let waitMode = args.contains("--wait")
    let asJson = args.contains("--json")
    let transportFlag = parseFlag(args, "--transport")
    let noHub = args.contains("--no-hub")

    let runner = try await ReviewSessionRunner.start(ReviewSessionOptions(
        projectDir: projectDir, drafts: drafts, port: port, ttlMinutes: ttlMinutes, token: token, noHub: noHub,
        remotedebug: args.contains("--remotedebug"), rdProject: parseFlag(args, "--rd-project"),
        rdBin: parseFlag(args, "--rd-bin"), requireHub: transportFlag == "hub",
        onWarning: { writeStderr($0) }))

    signalTrap.install { _ in
        Task {
            await runner.close()
            exit(0)
        }
    }

    if waitMode {
        writeStderr(await runner.summary())
        let outcome = await runner.waitForDecision()
        try? await Task.sleep(for: .milliseconds(150))
        await runner.close()
        var payload = await runner.jsonPayload().objectValue ?? [:]
        payload["ok"] = .bool(outcome.status != .expired)
        payload["status"] = .string(outcome.status.rawValue)
        payload["outcome"] = (try? JSONValue(encoding: outcome)) ?? .null
        writeStdout(prettyJSON(JSONValue.object(payload)))
        exit(outcome.status == .expired ? 1 : 0)
    }

    if asJson {
        writeStdout(prettyJSON(await runner.jsonPayload()))
    } else {
        writeStdout(await runner.summary())
    }
    await runner.waitUntilClosed()
    exit(0)
}

func runHub(_ args: [String], projectDir: String) async throws {
    let asJson = args.contains("--json")
    let subArg = args.count > 1 && !args[1].hasPrefix("-") ? args[1] : nil
    let sub = subArg ?? (args.contains("--list") ? "list" : "register")

    switch sub {
    case "list", "status":
        let projects = HubClient.readPersistedHubProjects()
        let conn = await HubClient.probeMacHub()
        if asJson {
            writeStdout(prettyJSON(JSONValue.object([
                "ok": .bool(true),
                "hub": conn.flatMap { try? JSONValue(encoding: $0.status) } ?? .null,
                "projects": (try? JSONValue(encoding: projects)) ?? .array([]),
            ])))
            return
        }
        if let conn {
            writeStdout(
                "Mac Studio Hub: \(conn.status.hostName) (port \(conn.status.port), node: \(conn.status.nodeState), peers: \(conn.status.pairedPeerCount))")
        } else {
            writeStdout("Mac Studio Hub: not running")
        }
        if projects.isEmpty {
            writeStdout("Persisted projects: none")
        } else {
            writeStdout("Persisted projects (\(projects.count)):")
            for p in projects {
                writeStdout(
                    "  - \(p.projectName) [\(p.projectId)] (\(p.status.rawValue), R\(p.round), drafts: \(p.draftCount)) -> \(p.projectDir)")
            }
        }

    case "register", "wake":
        let drafts = parseMultiFlag(args, "--draft")
        let shouldWake = sub == "wake" || args.contains("--wake")
        let ttlMinutes = args.contains("--ttl") ? try parseTtlFlag(args) : 1440
        guard let entry = try HubClient.upsertPersistedHubProject(
            projectDir: projectDir, draftPaths: drafts, cliBinPath: HubClient.resolveSelfCliPath(), strict: true)
        else {
            throw CLIError("Could not register \(projectDir) in the Mac Hub catalog.")
        }
        let conn = await HubClient.ensureMacHubRunning()
        let reloaded = conn != nil ? await HubClient.reloadMacHubProjects(conn!) : false
        var wake: WakeMacHubProjectResult?
        if shouldWake, let conn {
            wake = await HubClient.wakeMacHubProject(
                conn, projectId: entry.projectId, projectDir: projectDir, cliBinPath: entry.cliBinPath,
                draftPaths: drafts, ttlMinutes: ttlMinutes)
        }
        if shouldWake && wake == nil {
            throw CLIError(
                conn != nil
                    ? "Mac Studio Hub could not wake project \"\(entry.projectName)\" (\(entry.projectId))."
                    : "Mac Studio Hub is not running, so --wake could not start the project server.")
        }
        if asJson {
            var hub: JSONValue = .null
            if let conn {
                hub = .object([
                    "hostName": .string(conn.status.hostName),
                    "port": .number(Double(conn.status.port)),
                    "nodeState": .string(conn.status.nodeState),
                    "pairedPeerCount": .number(Double(conn.status.pairedPeerCount)),
                ])
            }
            writeStdout(prettyJSON(JSONValue.object([
                "ok": .bool(true),
                "reloaded": .bool(reloaded),
                "wokePort": wake.map { .number(Double($0.port)) } ?? .null,
                "wokePid": wake?.pid.map { .number(Double($0)) } ?? .null,
                "alreadyLive": .bool(wake?.alreadyLive ?? false),
                "project": (try? JSONValue(encoding: entry)) ?? .null,
                "hub": hub,
            ])))
            return
        }
        writeStdout(
            "Registered project in Mac Hub catalog: \(entry.projectName) (\(entry.projectId), drafts: \(entry.draftCount))")
        if let conn {
            let wakeInfo = wake.map { ", wokePort=\($0.port), alreadyLive=\($0.alreadyLive)" } ?? ""
            writeStdout(
                "Mac Studio Hub: \(conn.status.hostName) (reloaded=\(reloaded), node=\(conn.status.nodeState), peers=\(conn.status.pairedPeerCount)\(wakeInfo))")
        } else {
            writeStdout("Mac Studio Hub is not currently running; project saved to projects.json for next launch.")
        }

    default:
        throw CLIError("Unknown hub subcommand \"\(sub)\" (expected register, wake, list, or status).")
    }
}

func runLint(_ args: [String], projectDir: String) -> Never {
    let targets = parseMultiFlag(args, "--target")
    let report = DesignLinter.lintProject(LintOptions(
        projectDir: projectDir, targets: targets.isEmpty ? nil : targets,
        strictAdvisory: args.contains("--strict-advisory")))
    if args.contains("--json") {
        writeStdout(prettyJSON(report))
        exit(report.exitCode)
    }
    writeStdout(
        "design-workbench lint: scanned \(report.scannedFiles) file(s) — \(report.errors.count) error(s), \(report.advisories.count) advisory warning(s), \(report.suppressed.count) allowlisted")
    if !report.errors.isEmpty {
        writeStderr("\n[HARD BLOCKING INVARIANTS]")
        for e in report.errors {
            writeStderr("  ERROR \(e.ruleId)  \(e.file):\(e.line)  \(e.message)")
        }
    }
    if !report.advisories.isEmpty {
        writeStdout("\n[SOFT ADVISORY SLOP WARNINGS]")
        for a in report.advisories {
            writeStdout("  WARN  \(a.ruleId)  \(a.file):\(a.line)  \(a.message)")
        }
    }
    if !report.unusedAllowlist.isEmpty {
        writeStdout("\n[UNUSED ALLOWLIST ENTRIES]")
        for u in report.unusedAllowlist {
            writeStdout("  STALE \(u.ruleId)  \(u.path)  (reason: \(u.reason))")
        }
    }
    exit(report.exitCode)
}

func runHostGate(_ args: [String], projectDir: String) async throws {
    let asJson = args.contains("--json")
    let kcSecretBin = parseFlag(args, "--kc-secret-bin")
    if !args.contains("--action") {
        let result = try await KcSecretHostGate.listHostGates(kcSecretBin: kcSecretBin)
        writeStdout(prettyJSON(result))
        return
    }
    guard let actionRaw = parseFlag(args, "--action"), let action = HostGateAction(rawValue: actionRaw) else {
        throw CLIError("Invalid or missing --action. Expected \"xcode-mcp-approve\" or \"xcode-mcp-allow-folder\".")
    }
    let folderPath = parseFlag(args, "--path") ?? (action == .xcodeMcpAllowFolder ? projectDir : nil)
    let timeoutSeconds = parseFlag(args, "--timeout").flatMap(jsParseInt).map(Double.init)
    let result = try await KcSecretHostGate.requestHostGate(
        action: action, folderPath: folderPath, reason: parseFlag(args, "--reason"), remote: args.contains("--remote"),
        timeoutSeconds: timeoutSeconds, kcSecretBin: kcSecretBin)
    if asJson {
        writeStdout(prettyJSON(result))
        return
    }
    let verified = result["verified"]?.boolValue ?? false
    let executed = result["executed"]?.boolValue ?? false
    writeStdout("Host gate \(action.rawValue) verified=\(verified) executed=\(executed)")
}

// MARK: - Entry point

@main
struct DesignWorkbenchCLI {
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        guard let command = args.first, command != "--help", command != "-h", command != "help" else {
            printHelp()
            exit(0)
        }
        if command == "--version" || command == "-v" || command == "version" {
            writeStdout("design-workbench \(designWorkbenchVersion)")
            exit(0)
        }
        do {
            let projectDir = DWPath.resolve(parseFlag(args, "--project") ?? FileManager.default.currentDirectoryPath)
            switch command {
            case "init":
                try await runInit(args, projectDir: projectDir)
            case "review", "studio":
                try await runReview(args, projectDir: projectDir)
            case "hub":
                try await runHub(args, projectDir: projectDir)
            case "compile":
                let res = try DesignCompiler.compileDesignEnvironment(projectDir: projectDir)
                writeStdout("Compiled Design Environment (\(res.writtenFiles.count) files):")
                for f in res.writtenFiles { writeStdout("  - \(f)") }
            case "sync-check":
                let res = SyncChecker.checkDesignSync(projectDir: projectDir)
                if res.ok {
                    writeStdout("OK: \(res.message)")
                    exit(0)
                }
                writeStderr("DRIFT: \(res.message)")
                for d in res.details ?? [] { writeStderr("  \(d)") }
                exit(1)
            case "lint":
                runLint(args, projectDir: projectDir)
            case "host-gate":
                try await runHostGate(args, projectDir: projectDir)
            default:
                writeStderr("Unknown command: \(command)")
                printHelp()
                exit(1)
            }
            exit(0)
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
            writeStderr(message)
            exit(1)
        }
    }
}

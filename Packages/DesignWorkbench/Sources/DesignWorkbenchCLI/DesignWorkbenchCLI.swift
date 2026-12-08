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
    design-workbench \(designWorkbenchVersion) — Native Design Studio CLI, compiler & deterministic linter

    Usage:
      design-workbench init [--project <dir>] [--example] [--no-hub]
      design-workbench open [--project <dir>] [--draft <paths...>] [--wait] [--timeout <sec>] [--no-open] [--no-hub] [--json]
      design-workbench studio [--project <dir>] [--draft <paths...>] [--wait] [--timeout <sec>] [--no-open] [--no-hub] [--json]
      design-workbench review [--project <dir>] [--draft <paths...>] [--wait] [--timeout <sec>] [--no-open] [--no-hub] [--json]
      design-workbench hub [register|list|status] [--project <dir>] [--draft <paths...>] [--json]
      design-workbench compile [--project <dir>]
      design-workbench sync-check [--project <dir>]
      design-workbench lint [--project <dir>] [--target <paths...>] [--json] [--strict-advisory]
      design-workbench host-gate [--list] [--action xcode-mcp-approve|xcode-mcp-allow-folder] [--path <dir>] [--reason <text>] [--remote] [--timeout <sec>] [--json]
      design-workbench --version
      design-workbench --help

    Design Studio operates directly on project files with zero localhost HTTP servers.
    Paired iPhone/iPad devices sync directly with Mac Design Studio via 1-time Swiftail pairing.
    """)
}

// MARK: - Flag parsing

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

/// `Number.parseInt(value, 10)` parity.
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

func rejectRemovedFlags(_ args: [String]) throws {
    let explanation =
        "Internal HTTP servers and tunnels were removed; Design Studio reads project files directly and syncs to paired iPhone/iPad devices via 1-time Swiftail pairing. Use `design-workbench open --project <dir>` (aliases: `studio`, `review`)."
    let removed: [(String, String)] = [
        ("--port", "--port was removed (Design Studio no longer runs a localhost HTTP server)."),
        ("--token", "--token was removed (no per-session HTTP capability tokens needed)."),
        ("--ttl", "--ttl was removed (projects persist cleanly in the Mac catalog without expiring)."),
        ("--remote", "--remote (public tunnel / LAN review URL) was removed."),
        ("--transport", "--transport was removed (Design Studio reads local files directly and syncs via Swiftail)."),
        ("--push-app-link", "--push-app-link was removed; the Design Studio catalog exposes projects directly."),
        ("--app-review-url", "--app-review-url was removed."),
        ("--swiftail-hostname", "--swiftail-hostname was removed; Swiftail runs inside Design Studio.app."),
        ("--swiftail-timeout", "--swiftail-timeout was removed; Swiftail runs inside Design Studio.app."),
        ("--wake", "--wake was removed; projects open directly without spawning background HTTP servers."),
    ]
    for (flag, message) in removed where args.contains(flag) {
        throw CLIError("\(message) \(explanation)")
    }
}

func prettyJSON(_ value: JSONValue) -> String {
    (try? DWJSON.prettyString(value)).map { $0.hasSuffix("\n") ? String($0.dropLast()) : $0 } ?? "{}"
}

func prettyJSON<T: Encodable>(_ value: T) -> String {
    prettyJSON((try? JSONValue(encoding: value)) ?? .null)
}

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
        _ = try? ProjectCatalogStore.registerProject(projectDir: projectDir)
    }
}

func runOpen(_ args: [String], projectDir: String) async throws -> Never {
    try rejectRemovedFlags(args)
    let drafts = parseMultiFlag(args, "--draft")
    let waitMode = args.contains("--wait")
    let noOpen = args.contains("--no-open") || ProcessInfo.processInfo.environment["DESIGN_WORKBENCH_NO_OPEN"] == "1"
    let noHub = args.contains("--no-hub") || ProcessInfo.processInfo.environment["DESIGN_WORKBENCH_NO_HUB"] == "1"
    let asJson = args.contains("--json")
    let timeoutSec = parseFlag(args, "--timeout").flatMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) }

    let absProject = DWPath.resolve(projectDir)
    let sessionPath = DWPath.join(absProject, ".design-env", "session.json")
    let session: SessionSpec
    switch try SchemaValidator.load(sessionPath, validator: SchemaValidator.validateSessionSpec) {
    case .success(let spec):
        session = spec
    case .failure(let failure):
        throw CLIError("Invalid \(sessionPath):\n\(failure.description)")
    }

    let mounted = try DraftMounting.resolveMountedDrafts(
        projectDir: absProject,
        sessionDrafts: session.drafts,
        cliDraftArgs: drafts.isEmpty ? nil : drafts
    )

    let entry: PersistedHubProjectEntry? = if !noHub {
        try ProjectCatalogStore.registerProject(
            projectDir: absProject,
            draftPaths: drafts,
            cliBinPath: ProjectCatalogStore.resolveSelfCliPath(),
            strict: true
        )
    } else {
        nil
    }

    let projectId = entry?.projectId ?? ProjectCatalogStore.computeProjectId(absProject)
    let appUrl = ProjectCatalogStore.sessionDeepLink(projectId: projectId)

    if !noOpen {
        _ = try? await ProcessRunner.run("/usr/bin/open", ["-a", "Design Studio", appUrl], timeout: 5)
    }

    let summary = """
    Design Workbench Studio Project Ready
      Project:    \(session.project.name) (\(projectId))
      Path:       \(absProject)
      Round:      \(session.round)
      Drafts:     \(mounted.count) mounted
      App Link:   \(appUrl)
    """

    if waitMode {
        if !asJson {
            writeStderr(summary)
        }
        let duration: Duration? = timeoutSec.map { .seconds($0) }
        let outcome = try await ProjectDecisionWatcher.waitForDecision(
            projectDir: absProject,
            timeout: duration,
            onArmed: { writeStderr("Waiting for decision in \(absProject)/.design-env/...") }
        )
        switch outcome {
        case let .decided(status, decision, filePath):
            if !noHub {
                _ = try? ProjectCatalogStore.registerProject(
                    projectDir: absProject,
                    draftPaths: drafts,
                    statusOverride: status
                )
            }
            if asJson {
                let payload = JSONValue.object([
                    "ok": .bool(true),
                    "projectId": .string(projectId),
                    "appUrl": .string(appUrl),
                    "status": .string(status.rawValue),
                    "decision": .string(decision),
                    "savedPath": .string(filePath),
                ])
                writeStdout(prettyJSON(payload))
            } else {
                writeStdout("Decision recorded: \(decision) (\(status.rawValue)) -> \(filePath)")
            }
            exit(0)
        case .timedOut:
            if asJson {
                let payload = JSONValue.object([
                    "ok": .bool(false),
                    "projectId": .string(projectId),
                    "appUrl": .string(appUrl),
                    "status": .string("timed_out"),
                ])
                writeStdout(prettyJSON(payload))
            } else {
                writeStderr("Timed out waiting for decision in \(absProject)/.design-env/")
            }
            exit(1)
        }
    }

    if asJson {
        let payload = JSONValue.object([
            "ok": .bool(true),
            "projectId": .string(projectId),
            "projectDir": .string(absProject),
            "round": .number(Double(session.round)),
            "draftCount": .number(Double(mounted.count)),
            "appUrl": .string(appUrl),
        ])
        writeStdout(prettyJSON(payload))
    } else {
        writeStdout(summary)
    }
    exit(0)
}

func runHub(_ args: [String], projectDir: String) async throws {
    let asJson = args.contains("--json")
    let subArg = args.count > 1 && !args[1].hasPrefix("-") ? args[1] : nil
    let sub = subArg ?? (args.contains("--list") ? "list" : "register")

    switch sub {
    case "list", "status":
        let projects = ProjectCatalogStore.readCatalog()
        if asJson {
            writeStdout(prettyJSON(JSONValue.object([
                "ok": .bool(true),
                "projects": (try? JSONValue(encoding: projects)) ?? .array([]),
            ])))
            return
        }
        if projects.isEmpty {
            writeStdout("Registered projects: none")
        } else {
            writeStdout("Registered projects (\(projects.count)):")
            for p in projects {
                writeStdout(
                    "  - \(p.projectName) [\(p.projectId)] (\(p.status.rawValue), R\(p.round), drafts: \(p.draftCount)) -> \(p.projectDir)")
            }
        }

    case "register":
        let drafts = parseMultiFlag(args, "--draft")
        guard let entry = try ProjectCatalogStore.registerProject(
            projectDir: projectDir,
            draftPaths: drafts,
            cliBinPath: ProjectCatalogStore.resolveSelfCliPath(),
            strict: true
        ) else {
            throw CLIError("Could not register \(projectDir) in the Design Studio catalog.")
        }
        if asJson {
            writeStdout(prettyJSON(JSONValue.object([
                "ok": .bool(true),
                "project": (try? JSONValue(encoding: entry)) ?? .null,
                "appUrl": .string(ProjectCatalogStore.sessionDeepLink(projectId: entry.projectId)),
            ])))
            return
        }
        writeStdout(
            "Registered project: \(entry.projectName) (\(entry.projectId), drafts: \(entry.draftCount)) -> \(ProjectCatalogStore.sessionDeepLink(projectId: entry.projectId))")

    default:
        throw CLIError("Unknown hub subcommand \"\(sub)\" (expected register, list, or status).")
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
            case "open", "review", "studio":
                try await runOpen(args, projectDir: projectDir)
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

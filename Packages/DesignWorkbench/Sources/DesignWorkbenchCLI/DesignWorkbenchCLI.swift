import DesignWorkbenchCore
import Dispatch
import Foundation

#if canImport(Darwin)
import Darwin
#endif

let designWorkbenchVersion = "0.3.0"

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
      design-workbench canvas [init|validate|inspect|export] [--project <dir>] [--file <path>] [--format svg|swiftui|css] [--out <path>] [--force] [--json]
      design-workbench compile [--project <dir>]
      design-workbench sync-check [--project <dir>]
      design-workbench lint [--project <dir>] [--target <paths...>] [--json] [--strict-advisory]
      design-workbench pairing [status|request-setup|remote-open|cancel] [--json]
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
    let sessionSpec: SessionSpec?
    if args.contains("--example") {
        try DWFile.writeText(sessionPath, ExampleSessionFixture.audioSynthSessionJSON)
        sessionSpec = try? JSONDecoder().decode(SessionSpec.self, from: Data(ExampleSessionFixture.audioSynthSessionJSON.utf8))
        writeStdout("Initialized multi-platform example session at \(sessionPath)")
    } else {
        let starter = ExampleSessionFixture.buildStarterSession(projectDir: projectDir)
        try DWFile.writeText(sessionPath, DWJSON.prettyString(starter))
        sessionSpec = starter
        writeStdout("Initialized starter session at \(sessionPath)")
    }
    let canvasPath = DWPath.join(envDir, "canvas.json")
    if !DWPath.exists(canvasPath) {
        let starterCanvas = CanvasStarterBuilder.fromSession(sessionSpec)
        try DWFile.writeText(canvasPath, DWJSON.prettyString(starterCanvas))
        writeStdout("Initialized starter vector canvas at \(canvasPath)")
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
    let rawSession = try? DWJSON.parse(try DWFile.readText(sessionPath))
    let session: SessionSpec
    switch try SchemaValidator.load(sessionPath, validator: SchemaValidator.validateSessionSpec) {
    case .success(let spec):
        session = spec
    case .failure(let failure):
        throw CLIError("Invalid \(sessionPath):\n\(failure.description)")
    }
    let advisories = rawSession.map { SchemaValidator.sessionAdvisories($0, projectDir: absProject) } ?? []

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
            for advisory in advisories {
                writeStderr("[advisory] \(advisory)")
            }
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
        var obj: [String: JSONValue] = [
            "ok": .bool(true),
            "projectId": .string(projectId),
            "projectDir": .string(absProject),
            "round": .number(Double(session.round)),
            "draftCount": .number(Double(mounted.count)),
            "appUrl": .string(appUrl),
        ]
        if !advisories.isEmpty {
            obj["advisories"] = .array(advisories.map(JSONValue.string))
        }
        let payload = JSONValue.object(obj)
        writeStdout(prettyJSON(payload))
    } else {
        writeStdout(summary)
        for advisory in advisories {
            writeStderr("[advisory] \(advisory)")
        }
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

func runCanvas(_ args: [String], projectDir: String) throws {
    let asJson = args.contains("--json")
    let subArg = args.count > 1 && !args[1].hasPrefix("-") ? args[1] : "inspect"
    let absProject = DWPath.resolve(projectDir)
    let targetPath = parseFlag(args, "--file").map { DWPath.resolve($0) }
        ?? DWPath.join(absProject, ".design-env", "canvas.json")

    switch subArg {
    case "init":
        let force = args.contains("--force")
        if DWPath.exists(targetPath) && !force {
            throw CLIError("Canvas already exists at \(targetPath). Pass --force to overwrite.")
        }
        let sessionPath = DWPath.join(absProject, ".design-env", "session.json")
        let session: SessionSpec? = DWPath.exists(sessionPath)
            ? (try? JSONDecoder().decode(SessionSpec.self, from: Data(contentsOf: URL(fileURLWithPath: sessionPath))))
            : nil
        let doc = CanvasStarterBuilder.fromSession(session)
        try DWFile.mkdirp(URL(fileURLWithPath: targetPath).deletingLastPathComponent().path)
        try DWFile.writeText(targetPath, DWJSON.prettyString(doc))
        if asJson {
            writeStdout(prettyJSON(JSONValue.object([
                "ok": .bool(true),
                "path": .string(targetPath),
                "pages": .number(Double(doc.pages.count)),
                "nodes": .number(Double(doc.activePage.nodes.count)),
            ])))
        } else {
            writeStdout("Initialized canvas at \(targetPath) (\(doc.activePage.nodes.count) nodes)")
        }

    case "validate":
        guard DWPath.exists(targetPath) else {
            throw CLIError("Missing canvas file at \(targetPath). Run `design-workbench canvas init` first.")
        }
        switch try CanvasValidator.loadAndValidate(at: targetPath) {
        case .success(let doc):
            if asJson {
                writeStdout(prettyJSON(JSONValue.object([
                    "ok": .bool(true),
                    "schemaVersion": .number(Double(doc.schemaVersion)),
                    "revision": .number(Double(doc.revision)),
                    "pages": .number(Double(doc.pages.count)),
                    "activePageNodes": .number(Double(doc.activePage.nodes.count)),
                ])))
            } else {
                writeStdout("OK: \(targetPath) (schema v\(doc.schemaVersion), \(doc.pages.count) page(s), \(doc.activePage.nodes.count) node(s))")
            }
        case .failure(let failure):
            if asJson {
                writeStdout(prettyJSON(JSONValue.object([
                    "ok": .bool(false),
                    "errors": .array(failure.errors.map { .string($0) }),
                ])))
                exit(1)
            }
            throw CLIError("Invalid canvas file \(targetPath):\n\(failure.description)")
        }

    case "inspect":
        guard DWPath.exists(targetPath) else {
            throw CLIError("Missing canvas file at \(targetPath).")
        }
        guard case let .success(doc) = try CanvasValidator.loadAndValidate(at: targetPath) else {
            throw CLIError("Invalid canvas schema at \(targetPath). Run `design-workbench canvas validate` for details.")
        }
        let page = doc.activePage
        if asJson {
            let rootsJSON: [JSONValue] = page.rootNodeIds.compactMap { rid in
                guard let node = page.nodes[rid] else { return nil }
                return .object([
                    "id": .string(node.id.uuidString),
                    "name": .string(node.name),
                    "width": .number(node.frame.width),
                    "height": .number(node.frame.height),
                    "children": .number(Double(node.childIds.count)),
                ])
            }
            writeStdout(prettyJSON(JSONValue.object([
                "ok": .bool(true),
                "name": .string(doc.name),
                "revision": .number(Double(doc.revision)),
                "pages": .number(Double(doc.pages.count)),
                "activePage": .string(page.name),
                "totalNodes": .number(Double(page.nodes.count)),
                "roots": .array(rootsJSON),
            ])))
        } else {
            writeStdout("Canvas: \(doc.name) (rev \(doc.revision), \(doc.pages.count) page(s))")
            writeStdout("Active Page: \(page.name) — \(page.nodes.count) node(s), \(page.rootNodeIds.count) root(s)")
            for rid in page.rootNodeIds {
                if let n = page.nodes[rid] {
                    writeStdout("  • \(n.name) (\(Int(n.frame.width))×\(Int(n.frame.height)), children: \(n.childIds.count))")
                }
            }
        }

    case "export":
        guard DWPath.exists(targetPath) else {
            throw CLIError("Missing canvas file at \(targetPath).")
        }
        let doc: CanvasDocumentModel
        switch try CanvasValidator.loadAndValidate(at: targetPath) {
        case .success(let valid): doc = valid
        case .failure(let fail): throw CLIError("Invalid canvas file:\n\(fail.description)")
        }
        let format = (parseFlag(args, "--format") ?? "svg").lowercased()
        let tokensPath = DWPath.join(absProject, ".design-env", "tokens.json")
        let tokens: DtcgTokens? = DWPath.exists(tokensPath)
            ? (try? JSONDecoder().decode(DtcgTokens.self, from: Data(contentsOf: URL(fileURLWithPath: tokensPath))))
            : nil

        let outputText: String
        switch format {
        case "svg":
            outputText = CanvasCodegen.exportSVG(doc, tokens: tokens)
        case "swiftui":
            outputText = CanvasCodegen.exportSwiftUI(doc, tokens: tokens)
        case "css":
            let css = CanvasCodegen.exportCSS(doc, tokens: tokens)
            outputText = "/* HTML */\n\(css.html)\n/* CSS */\n\(css.css)"
        default:
            throw CLIError("Unsupported --format \"\(format)\" (expected svg, swiftui, or css).")
        }

        if let outPath = parseFlag(args, "--out") {
            let resolvedOut = DWPath.resolve(outPath)
            try DWFile.mkdirp(URL(fileURLWithPath: resolvedOut).deletingLastPathComponent().path)
            try DWFile.writeText(resolvedOut, outputText)
            if asJson {
                writeStdout(prettyJSON(JSONValue.object([
                    "ok": .bool(true),
                    "format": .string(format),
                    "out": .string(resolvedOut),
                ])))
            } else {
                writeStdout("Exported \(format) -> \(resolvedOut)")
            }
        } else {
            writeStdout(outputText)
        }

    default:
        throw CLIError("Unknown canvas subcommand \"\(subArg)\" (expected init, validate, inspect, or export).")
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

// MARK: - Remote pairing (narrowing actions only)

/// See `RemotePairCLI`: status, request-setup, remote-open and cancel only. There is no approve, revoke or settings verb.
func runPairing(_ args: [String]) throws {
    let environment = ProcessInfo.processInfo.environment
    // The override only moves the CLI's own files (tests); the app always uses its Application Support folder.
    let root = try RemotePairCLI.resolveRoot(environment: environment)
    for line in try RemotePairCLI.run(Array(args.dropFirst()), root: root, environment: environment) {
        writeStdout(line)
    }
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
            case "canvas":
                try runCanvas(args, projectDir: projectDir)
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
            case "pairing":
                try runPairing(args)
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

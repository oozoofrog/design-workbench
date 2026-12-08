import Foundation
import Testing
@testable import DesignWorkbenchCore

@Suite("Project catalog, file decision watcher, kc-secret gate, and CLI")
struct IntegrationTests {
    @Test("ProjectCatalogStore: deterministic projectId, 0600 atomic upsert, foreign entry preservation")
    func catalogStoreBasics() throws {
        let dir = try Fixtures.initProject("dw-catalog-")
        let stateRoot = try TempDir("dw-catalog-state-")

        let entry = try #require(try ProjectCatalogStore.registerProject(
            projectDir: dir.path,
            stateDir: stateRoot.path,
            cliBinPath: "/opt/dw/design-workbench",
            statusOverride: .held,
            strict: true
        ))
        #expect(entry.projectId == ProjectCatalogStore.computeProjectId(dir.path))
        #expect(entry.projectId.hasPrefix("p_") && entry.projectId.count == 14)
        #expect(entry.cliBinPath == "/opt/dw/design-workbench")
        #expect(entry.status == .held)
        #expect(ProjectCatalogStore.sessionDeepLink(projectId: entry.projectId) == "design-workbench://session?project=\(entry.projectId)")

        let catalogPath = stateRoot.file("projects.json")
        #expect(try posixMode(catalogPath) == 0o600)
        let freshState = DWPath.join(try TempDir("dw-fresh-catalog-").path, "state")
        _ = try ProjectCatalogStore.registerProject(projectDir: dir.path, stateDir: freshState)
        #expect(try posixMode(freshState) & 0o777 == 0o700)
        #expect(try posixMode(DWPath.join(freshState, "projects.json")) == 0o600)

        var raw = try #require(try DWJSON.parse(DWFile.readText(catalogPath)) as? [[String: Any]])
        raw.append(["projectId": "p_foreign", "projectDir": "/elsewhere", "projectName": "Foreign", "extra": true])
        try DWFile.writeText(catalogPath, String(decoding: try JSONSerialization.data(withJSONObject: raw), as: UTF8.self))

        _ = try ProjectCatalogStore.registerProject(projectDir: dir.path, stateDir: stateRoot.path)
        let reread = try #require(try DWJSON.parse(DWFile.readText(catalogPath)) as? [[String: Any]])
        #expect(reread.count == 2)
        #expect(reread.contains { $0["projectId"] as? String == "p_foreign" && $0["extra"] as? Bool == true })
        #expect(try posixMode(catalogPath) == 0o600)
        #expect(ProjectCatalogStore.readCatalog(stateDir: stateRoot.path).contains { $0.projectId == entry.projectId })
    }

    @Test("ProjectDecisionWatcher resolves on decisions.json, ignores hold, resolves on reject/revise")
    func decisionWatcherFlows() async throws {
        let dir = try Fixtures.initProject("dw-watcher-")
        let session = try Fixtures.exampleSession()

        // 1. Atomic write of decisions.json resolves with .finalized.
        let decisionsTask = Task {
            try await ProjectDecisionWatcher.waitForDecision(
                projectDir: dir.path,
                timeout: .seconds(5),
                pollInterval: .milliseconds(80)
            )
        }
        try await Task.sleep(for: .milliseconds(120))
        try dir.write(".design-env/decisions.json", DWJSON.prettyString(Fixtures.decisions(session)))
        let res1 = try await decisionsTask.value
        #expect(res1 == .decided(status: .finalized, decision: "approve", filePath: dir.file(".design-env/decisions.json")))

        // 2. Hold does not resolve; subsequent revise resolves.
        let fbTask = Task {
            try await ProjectDecisionWatcher.waitForDecision(
                projectDir: dir.path,
                timeout: .seconds(5),
                pollInterval: .milliseconds(80)
            )
        }
        try await Task.sleep(for: .milliseconds(120))
        let cand = session.candidates[0]
        let holdFb = FeedbackSpec(
            round: 1, timestamp: isoTimestamp(), selectedCandidateId: cand.id,
            dials: cand.defaultDials, rejectedPatterns: [], notes: "holding", decision: .hold)
        try dir.write(".design-env/feedback.json", DWJSON.prettyString(holdFb))
        try await Task.sleep(for: .milliseconds(200))

        var reviseFb = holdFb
        reviseFb.decision = .revise
        reviseFb.timestamp = isoTimestamp(Date().addingTimeInterval(1))
        reviseFb.notes = "tighten spacing"
        try dir.write(".design-env/feedback.json", DWJSON.prettyString(reviseFb))
        let res2 = try await fbTask.value
        #expect(res2 == .decided(status: .feedbackReceived, decision: "revise", filePath: dir.file(".design-env/feedback.json")))
    }

    @Test("kc-secret host-gate: list + request argv, folder validation, failure interpretation")
    func kcSecretGate() async throws {
        let bin = try TempDir("dw-mock-kc-")
        let argsLog = bin.file("args.txt")
        let kc = bin.file("kc-secret")
        try writeExecutable(kc, """
        #!/bin/sh
        echo "$@" > "\(argsLog)"
        if [ "$1 $2" = "gate list" ]; then
          echo '{"ok":true,"gates":[{"action":"xcode-mcp-approve"}]}'
          exit 0
        fi
        if [ "$1 $2" = "gate request" ]; then
          echo '{"ok":true,"verified":true,"executed":true}'
          exit 0
        fi
        echo "unknown command: $1" >&2
        exit 64

        """)
        let list = try await KcSecretHostGate.listHostGates(kcSecretBin: kc)
        #expect(list["ok"] == .bool(true))
        #expect(try DWFile.readText(argsLog).contains("gate list --json"))

        let folder = try TempDir("dw-gate-folder-")
        let res = try await KcSecretHostGate.requestHostGate(
            action: .xcodeMcpAllowFolder, folderPath: folder.path, reason: "  build  ", remote: true, timeoutSeconds: 30.9,
            kcSecretBin: kc)
        #expect(res["verified"] == .bool(true))
        let argv = try DWFile.readText(argsLog)
        #expect(argv.contains("gate request --action xcode-mcp-allow-folder --path \(folder.path) --reason build --remote --timeout 30 --json"))

        #expect(throws: (any Error).self) { try KcSecretHostGate.validateHostGateFolder("relative/path") }
        #expect(throws: (any Error).self) { try KcSecretHostGate.validateHostGateFolder("/System") }
        #expect(throws: (any Error).self) { try KcSecretHostGate.validateHostGateFolder("/usr/local") }
        #expect(throws: (any Error).self) { try KcSecretHostGate.validateHostGateFolder("/Users") }
        #expect(throws: (any Error).self) { try KcSecretHostGate.validateHostGateFolder("/tmp/a\u{07}b") }
        await #expect(throws: (any Error).self) {
            _ = try await KcSecretHostGate.requestHostGate(action: .xcodeMcpApprove, folderPath: folder.path, kcSecretBin: kc)
        }

        let old = bin.file("old-kc")
        try writeExecutable(old, "#!/bin/sh\necho 'unknown command: gate' >&2\nexit 2\n")
        await #expect {
            _ = try await KcSecretHostGate.listHostGates(kcSecretBin: old)
        } throws: { "\($0)".contains("does not yet include the 'gate' subcommand") }
    }

    @Test("CLI: init/compile/sync-check/lint/open/hub/removed flags")
    func cliBasics() async throws {
        let dir = try TempDir("dw-cli-basic-")
        let hubDir = try TempDir("dw-cli-basic-hub-")
        let env = ["DESIGN_WORKBENCH_HUB_DIR": hubDir.path]

        let version = try await runCLI(["--version"], env: env)
        #expect(version.exitCode == 0)
        #expect(version.stdout.hasPrefix("design-workbench "))
        let help = try await runCLI(["--help"], env: env)
        #expect(help.stdout.contains("zero localhost HTTP servers"))

        let initRun = try await runCLI(["init", "--project", dir.path, "--example"], env: env)
        #expect(initRun.exitCode == 0, "\(initRun.stderr)")
        #expect(try dir.read(".design-env/session.json") == ExampleSessionFixture.audioSynthSessionJSON)
        #expect(hubDir.exists("projects.json"))

        let session = try Fixtures.exampleSession()
        try dir.write(".design-env/decisions.json", DWJSON.prettyString(Fixtures.decisions(session)))
        let compile = try await runCLI(["compile", "--project", dir.path], env: env)
        #expect(compile.exitCode == 0, "\(compile.stderr)")
        #expect(compile.stdout.contains("Compiled Design Environment ("))

        let sync = try await runCLI(["sync-check", "--project", dir.path], env: env)
        #expect(sync.exitCode == 0)
        #expect(sync.stdout.hasPrefix("OK: "))

        let lint = try await runCLI(["lint", "--project", dir.path, "--json"], env: env)
        #expect(lint.exitCode == 0, "\(lint.stderr)")
        let report = try jsonObject(lint.stdout)
        #expect((report["errors"] as? [Any])?.isEmpty == true)

        try dir.write("src/bad.css", ".x { color: #FF00AA; }\n")
        let lintBad = try await runCLI(["lint", "--project", dir.path], env: env)
        #expect(lintBad.exitCode == 1)
        #expect(lintBad.stderr.contains("ERROR web-raw-hex  src/bad.css:1"))

        try dir.write("DESIGN.md", try dir.read("DESIGN.md").replacingOccurrences(of: "#C84B11", with: "#DEAD00"))
        let drift = try await runCLI(["sync-check", "--project", dir.path], env: env)
        #expect(drift.exitCode == 1)
        #expect(drift.stderr.hasPrefix("DRIFT: "))

        for args in [["--port", "4000"], ["--token", "abc"], ["--ttl", "10"], ["--remote"], ["--transport", "hub"], ["--wake"]] {
            for command in ["open", "review", "studio"] {
                let r = try await runCLI([command, "--project", dir.path] + args, env: env)
                #expect(r.exitCode == 1, "\(command) \(args) must exit 1")
                #expect(r.stderr.contains("Swiftail pairing"), "\(r.stderr)")
            }
        }

        let openRun = try await runCLI(["open", "--project", dir.path, "--no-open", "--json"], env: env)
        #expect(openRun.exitCode == 0, "\(openRun.stderr)")
        let openBody = try jsonObject(openRun.stdout)
        #expect(openBody["ok"] as? Bool == true)
        #expect(openBody["projectId"] as? String == ProjectCatalogStore.computeProjectId(dir.path))

        let list = try await runCLI(["hub", "list", "--json"], env: env)
        #expect(list.exitCode == 0)
        let listed = try jsonObject(list.stdout)
        #expect((listed["projects"] as? [Any])?.count == 1)
    }

    @Test("CLI open --wait --json resolves when feedback.json is written")
    func cliOpenWait() async throws {
        let dir = try Fixtures.initProject("dw-cli-open-wait-")
        let hubDir = try TempDir("dw-cli-open-wait-hub-")
        let bin = try RepoPaths.cliBinary()
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: bin)
        proc.arguments = ["open", "--project", dir.path, "--wait", "--json", "--no-open", "--timeout", "10"]
        var env = ProcessInfo.processInfo.environment
        env["DESIGN_WORKBENCH_HUB_DIR"] = hubDir.path
        env["DESIGN_WORKBENCH_NO_OPEN"] = "1"
        proc.environment = env
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        proc.standardInput = FileHandle.nullDevice
        let waiter = ExitWaiter(proc)
        try proc.run()
        async let stdoutData = readToEOF(outPipe.fileHandleForReading)

        // Wait until the watcher prints its armed readiness line before writing feedback.json.
        let armedText = await withCheckedContinuation { (cont: CheckedContinuation<String, Never>) in
            DispatchQueue.global().async {
                var buf = Data()
                while true {
                    let chunk = errPipe.fileHandleForReading.availableData
                    if chunk.isEmpty { break }
                    buf.append(chunk)
                    if String(decoding: buf, as: UTF8.self).contains("Waiting for decision") { break }
                }
                cont.resume(returning: String(decoding: buf, as: UTF8.self))
            }
        }
        #expect(armedText.contains("Waiting for decision"))

        let cand = try Fixtures.exampleSession().candidates[0]
        let fb = FeedbackSpec(
            round: 1, timestamp: isoTimestamp(), selectedCandidateId: cand.id,
            dials: cand.defaultDials, rejectedPatterns: [], notes: "from file watcher", decision: .reject)
        try dir.write(".design-env/feedback.json", DWJSON.prettyString(fb))

        let outText = String(decoding: await stdoutData, as: UTF8.self)
        await waiter.wait()
        #expect(proc.terminationStatus == 0)
        let body = try jsonObject(outText)
        #expect(body["ok"] as? Bool == true)
        #expect(body["status"] as? String == "rejected")
        #expect(body["decision"] as? String == "reject")
    }
}

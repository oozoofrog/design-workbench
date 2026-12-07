import Foundation
import Testing
@testable import DesignWorkbenchCore

@Suite("RemoteDebug + kc-secret bridges (mocked shell scripts)")
struct BridgeTests {
    @Test("rd review: submits Hub deep-link payload, records meta, and the callback token drives decisions")
    func remoteDebugSubmission() async throws {
        let dir = try Fixtures.initProject("dw-rd-")
        let bin = try TempDir("dw-mock-rd-")
        try dir.write("docs/design/ipad-design-draft.html", "<!doctype html><h1>Draft</h1>")
        try FileManager.default.createDirectory(atPath: dir.file("HarmonicField.xcodeproj"), withIntermediateDirectories: true)
        let captured = bin.file("captured-review.json")
        let rd = bin.file("rd")
        try writeExecutable(rd, """
        #!/bin/sh
        if [ "$1" = "status" ]; then
          printf '%s\\n' '{"ok":true,"projects":[{"name":"HarmonicField","container":"\(dir.file("HarmonicField.xcodeproj"))"}]}'
          exit 0
        fi
        if [ "$1" = "review" ]; then
          cp "$2" "\(captured)"
          printf '%s\\n' '{"ok":true,"review":{"id":"rv_test_123","itemId":"harmonic-field-round-1","revision":1},"deliveryGuidance":"auto-paseo"}'
          exit 0
        fi
        echo '{"ok":false,"error":"unknown cmd"}'
        exit 1

        """)

        #expect(RemoteDebugBridge.truncateUtf8Bytes(String(repeating: "가", count: 90), 190).utf8.count <= 190)

        let runner = try await ReviewSessionRunner.start(ReviewSessionOptions(
            projectDir: dir.path, drafts: ["docs/design/ipad-design-draft.html"], noHub: true, autoLaunchHub: false,
            remotedebug: true, rdBin: rd))
        let projectId = HubClient.computeHubProjectId(dir.path)
        do {
            let submission = try #require(await runner.remotedebug)
            #expect(submission.reviewId == "rv_test_123")
            #expect(submission.deliveryGuidance == "auto-paseo")
            let payload = try jsonObject(try DWFile.readText(captured))
            #expect(payload["review_url"] as? String == "design-workbench://session?project=\(projectId)")
            #expect(payload["project"] as? String == dir.file("HarmonicField.xcodeproj"))
            #expect((payload["title"] as? String).map { $0.utf8.count <= 200 } == true)
            #expect((payload["media"] as? [Any])?.count == 1)
            #expect((payload["summary"] as? String)?.contains("design-workbench://session?project=") == true)
            let callbackURL = try #require(payload["callback_url"] as? String)
            #expect(callbackURL == "http://127.0.0.1:\(runner.port)/api/remotedebug-callback")
            let callbackToken = try #require(payload["callback_token"] as? String)
            #expect(callbackToken != runner.authToken)

            let status = await runner.server.statusSnapshot()
            #expect(status.remotedebug?.reviewId == "rv_test_123")
            let json = await runner.jsonPayload()
            #expect(json["reviewId"]?.stringValue == "rv_test_123")
            #expect(json["appUrl"]?.stringValue == "design-workbench://session?project=\(projectId)")
            #expect(json["authToken"] == nil)

            let c = TestClient(port: runner.port, token: callbackToken)
            let revise = try await c.post("/api/remotedebug-callback", ["decision": "revise", "note": "tighten spacing"])
            #expect(revise.statusCode == 200, "\(revise.bodyText)")
            let outcome = await runner.waitForDecision()
            #expect(outcome.status == .feedbackReceived)
            #expect(outcome.source == .remotedebug)
        }
        await runner.close()
        #expect(await runner.isClosed)
    }

    @Test("rd failures surface as errors and close the server")
    func remoteDebugFailure() async throws {
        let dir = try Fixtures.initProject("dw-rd-fail-")
        let bin = try TempDir("dw-mock-rd-fail-")
        try writeExecutable(bin.file("rd"), "#!/bin/sh\necho '{\"ok\":false,\"error\":\"not paired\"}'\nexit 2\n")
        await #expect {
            _ = try await ReviewSessionRunner.start(ReviewSessionOptions(
                projectDir: dir.path, noHub: true, autoLaunchHub: false, remotedebug: true, rdBin: bin.file("rd")))
        } throws: { "\($0)".contains("not paired") }
        let persisted = try jsonObject(try dir.read(".design-env/review-session.json"))
        #expect(persisted["closedAt"] is String)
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
}

@Suite("Mac Studio Hub client + CLI (in-process mock NWListener Hub)", .serialized)
struct HubAndCLITests {
    @Test("HubClient: probe, catalog upsert (0600), register/heartbeat re-register, list, reload, wake fallback")
    func hubClientDirect() async throws {
        let hub = try MockMacHub(pairedPeerCount: 2)
        try await hub.start()
        defer { Task { await hub.stop() } }
        let dir = try Fixtures.initProject("dw-hubclient-")
        let stateDir = hub.stateDir.path

        let conn = try #require(await HubClient.probeMacHub(stateDir: stateDir))
        #expect(conn.status.hostName == "Mock Studio Mac")
        #expect(conn.status.pairedPeerCount == 2)
        #expect(conn.status.hubToken.isEmpty)
        #expect(conn.discovery.hubToken == hub.hubToken)
        #expect(await HubClient.probeMacHub(stateDir: try TempDir("dw-nohub-").path) == nil)

        let entry = try #require(try HubClient.upsertPersistedHubProject(
            projectDir: dir.path, stateDir: stateDir, status: .held, cliBinPath: "/opt/dw/design-workbench"))
        #expect(entry.projectId == HubClient.computeHubProjectId(dir.path))
        #expect(entry.projectId.hasPrefix("p_") && entry.projectId.count == 14)
        #expect(entry.cliBinPath == "/opt/dw/design-workbench")
        let catalog = hub.stateDir.file("projects.json")
        #expect(try posixMode(catalog) == 0o600)
        let freshState = DWPath.join(try TempDir("dw-fresh-state-").path, "state")
        _ = try HubClient.upsertPersistedHubProject(projectDir: dir.path, stateDir: freshState)
        #expect(try posixMode(freshState) & 0o777 == 0o700)
        #expect(try posixMode(DWPath.join(freshState, "projects.json")) == 0o600)
        // Upsert again: idempotent single entry; unknown raw entries preserved.
        var raw = try #require(try DWJSON.parse(DWFile.readText(catalog)) as? [Any])
        raw.append(["projectId": "p_foreign", "projectDir": "/elsewhere", "projectName": "Foreign", "extra": true])
        try DWFile.writeText(catalog, String(decoding: try JSONSerialization.data(withJSONObject: raw), as: UTF8.self))
        _ = try HubClient.upsertPersistedHubProject(projectDir: dir.path, stateDir: stateDir)
        let reread = try #require(try DWJSON.parse(DWFile.readText(catalog)) as? [[String: Any]])
        #expect(reread.count == 2)
        #expect(reread.contains { $0["projectId"] as? String == "p_foreign" && $0["extra"] as? Bool == true })
        #expect(try posixMode(catalog) == 0o600)
        #expect(HubClient.readPersistedHubProjects(stateDir: stateDir).contains { $0.projectId == entry.projectId })

        #expect(await HubClient.reloadMacHubProjects(conn))
        #expect(await hub.reloadCount == 1)

        let reg = try #require(await HubClient.registerWithMacHub(
            conn,
            HubLocalRegistrationRequest(
                projectId: entry.projectId, projectName: "Harmonic", projectSlug: "harmonic-field", projectDir: dir.path,
                port: 45678, authToken: "tok", transport: .hub, status: .pending, round: 1, draftCount: 0,
                expiresAt: nil, pid: ProcessInfo.processInfo.processIdentifier),
            heartbeatInterval: .milliseconds(100),
            heartbeatState: { HubHeartbeatState(status: .held, round: 3, draftCount: 1) }))
        #expect(await hub.registrations.count == 1)
        let listed = try #require(await HubClient.listMacHubProjects(conn))
        #expect(listed.first { $0.projectId == entry.projectId }?.livePort == 45678)

        #expect(await waitUntil { await hub.heartbeats.count >= 1 })
        #expect(await hub.heartbeats.first?["status"]?.stringValue == "held")
        await hub.forget(entry.projectId)
        #expect(await waitUntil { await hub.registrations.count >= 2 }, "heartbeat 404 must re-register")
        #expect(await hub.registrations.last?["round"]?.numberValue == 3)

        let wakeLive = await HubClient.wakeMacHubProject(conn, projectId: entry.projectId, projectDir: dir.path)
        #expect(wakeLive == WakeMacHubProjectResult(port: 45678, pid: nil, alreadyLive: true))

        await reg.unregister(finalStatus: .finalized, lastSessionSnapshot: nil)
        await reg.unregister(finalStatus: .finalized, lastSessionSnapshot: nil)
        #expect(await hub.unregistrations.count == 1)
        #expect(await hub.unregistrations.first?["finalStatus"]?.stringValue == "finalized")

        // No executable CLI -> falls back to Hub /v1/local/projects/wake.
        let fallback = await HubClient.wakeMacHubProject(
            conn, projectId: entry.projectId, projectDir: dir.path, cliBinPath: "/nonexistent/design-workbench", timeout: 2)
        #expect(fallback == WakeMacHubProjectResult(port: 49999, pid: nil, alreadyLive: false))
        #expect(await hub.wakeRequests == [entry.projectId])
        #expect(await hub.unauthorizedCount == 0)
    }

    @Test("ReviewSessionRunner selects hub transport with paired peers and hands off the final snapshot on close")
    func runnerHubHandoff() async throws {
        let hub = try MockMacHub(pairedPeerCount: 1)
        try await hub.start()
        defer { Task { await hub.stop() } }
        let dir = try Fixtures.initProject("dw-runner-hub-")
        let runner = try await ReviewSessionRunner.start(ReviewSessionOptions(
            projectDir: dir.path, hubStateDir: hub.stateDir.path, autoLaunchHub: false, requireHub: true))
        #expect(runner.transport == .hub)
        #expect(runner.appUrl == "design-workbench://session?project=\(runner.projectId)")
        #expect(await runner.hubMeta?.hostName == "Mock Studio Mac")
        let reg = try #require(await hub.registrations.first)
        #expect(reg["port"]?.numberValue == Double(runner.port))
        #expect(reg["transport"]?.stringValue == "hub")
        #expect(reg["authToken"]?.stringValue == runner.authToken)
        #expect(HubClient.readPersistedHubProjects(stateDir: hub.stateDir.path).contains { $0.projectId == runner.projectId })
        #expect(await runner.summary().contains("Mac Studio Hub: Mock Studio Mac"))

        await runner.close()
        let unreg = try #require(await hub.unregistrations.first)
        #expect(unreg["projectId"]?.stringValue == runner.projectId)
        #expect(unreg["finalStatus"]?.stringValue == "pending")
        let snapshot = try #require(unreg["lastSessionSnapshot"]?.objectValue)
        #expect(snapshot["session"]?["project"]?["slug"]?.stringValue == "harmonic-field")
        #expect(snapshot["reviewStatus"]?["closedAt"] != nil)

        // Unpaired Hub: still registers, but transport stays local.
        let unpaired = try MockMacHub(pairedPeerCount: 0)
        try await unpaired.start()
        defer { Task { await unpaired.stop() } }
        let r2 = try await ReviewSessionRunner.start(ReviewSessionOptions(
            projectDir: dir.path, hubStateDir: unpaired.stateDir.path, autoLaunchHub: false))
        #expect(r2.transport == .local)
        #expect(await unpaired.registrations.count == 1)
        await r2.close()

        // --transport hub without a Hub fails fast.
        await #expect {
            _ = try await ReviewSessionRunner.start(ReviewSessionOptions(
                projectDir: dir.path, hubStateDir: try TempDir("dw-nohub2-").path, autoLaunchHub: false, requireHub: true))
        } throws: { "\($0)".contains("Mac Hub is not running") }
    }

    @Test("runner TTL expiry unregisters and resolves waitUntilClosed")
    func runnerTTL() async throws {
        let dir = try Fixtures.initProject("dw-runner-ttl-")
        let runner = try await ReviewSessionRunner.start(ReviewSessionOptions(
            projectDir: dir.path, ttlMinutes: 0.005, noHub: true, autoLaunchHub: false))
        await runner.waitUntilClosed()
        #expect(await runner.server.statusSnapshot().status == .expired)
        let outcome = await runner.waitForDecision()
        #expect(outcome.status == .expired)
        await #expect(throws: (any Error).self) {
            _ = try await ReviewSessionRunner.start(ReviewSessionOptions(projectDir: dir.path, ttlMinutes: 0, noHub: true))
        }
    }

    @Test("CLI: init/compile/sync-check/lint/--version/removed flags/hub list")
    func cliBasics() async throws {
        let dir = try TempDir("dw-cli-basic-")
        let hubDir = try TempDir("dw-cli-basic-hub-")
        let env = ["DESIGN_WORKBENCH_HUB_DIR": hubDir.path]

        let version = try await runCLI(["--version"], env: env)
        #expect(version.exitCode == 0)
        #expect(version.stdout.hasPrefix("design-workbench "))
        let help = try await runCLI(["--help"], env: env)
        #expect(help.stdout.contains("Mac Hub") || help.stdout.contains("Mac Studio Hub") || help.stdout.contains("hub"))

        let initRun = try await runCLI(["init", "--project", dir.path, "--example"], env: env)
        #expect(initRun.exitCode == 0, "\(initRun.stderr)")
        #expect(try dir.read(".design-env/session.json") == ExampleSessionFixture.audioSynthSessionJSON)
        #expect(hubDir.exists("projects.json"), "init should persist the project into the Hub catalog")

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
        #expect(lintBad.stdout.contains("design-workbench lint: scanned"))
        #expect(lintBad.stderr.contains("[HARD BLOCKING INVARIANTS]"))
        #expect(lintBad.stderr.contains("ERROR web-raw-hex  src/bad.css:1"))

        try dir.write("DESIGN.md", try dir.read("DESIGN.md").replacingOccurrences(of: "#C84B11", with: "#DEAD00"))
        let drift = try await runCLI(["sync-check", "--project", dir.path], env: env)
        #expect(drift.exitCode == 1)
        #expect(drift.stderr.hasPrefix("DRIFT: "))

        for args in [["--remote"], ["--push-app-link"], ["--app-review-url"], ["--transport", "cloudflared"],
                     ["--transport", "lan"], ["--transport", "swiftail"]] {
            for command in ["review", "studio"] {
                let r = try await runCLI([command, "--project", dir.path] + args, env: env)
                #expect(r.exitCode == 1, "\(command) \(args) must exit 1")
                #expect(r.stderr.contains("Mac Studio Hub 1-time pairing is the sole remote transport"), "\(r.stderr)")
            }
        }

        let starterDir = try TempDir("dw-cli-starter-")
        let starter = try await runCLI(["init", "--project", starterDir.path, "--no-hub"], env: env)
        #expect(starter.exitCode == 0)
        let starterSession = try jsonObject(try starterDir.read(".design-env/session.json"))
        #expect((starterSession["candidates"] as? [Any])?.count == 2)

        let list = try await runCLI(["hub", "list", "--json"], env: env)
        #expect(list.exitCode == 0)
        let listed = try jsonObject(list.stdout)
        #expect(listed["hub"] is NSNull)
        #expect((listed["projects"] as? [Any])?.count == 1)

        let unknown = try await runCLI(["bogus"], env: env)
        #expect(unknown.exitCode == 1)
        let missing = try await runCLI(["review", "--project", starterDir.path + "/nope", "--no-hub"], env: env)
        #expect(missing.exitCode == 1)
    }

    @Test("CLI review --wait --json exits 0 with the decision payload; SIGTERM shuts down cleanly")
    func cliReviewWaitAndSignal() async throws {
        let dir = try Fixtures.initProject("dw-cli-wait-")
        let hubDir = try TempDir("dw-cli-wait-hub-")
        let token = "cli-wait-token-0123456789"
        let env = ["DESIGN_WORKBENCH_HUB_DIR": hubDir.path, "DESIGN_WORKBENCH_NO_HUB": "1"]
        let chosen = try Fixtures.exampleSession().candidates[0]
        let dials = try rawDict(chosen.defaultDials)

        let bin = try RepoPaths.cliBinary()
        let waitProc = Process()
        waitProc.executableURL = URL(fileURLWithPath: bin)
        waitProc.arguments = ["review", "--project", dir.path, "--wait", "--json", "--token", token, "--ttl", "5"]
        var wenv = ProcessInfo.processInfo.environment
        for (k, v) in env { wenv[k] = v }
        wenv["DESIGN_WORKBENCH_NO_AUTO_HUB"] = "1"
        waitProc.environment = wenv
        let wOut = Pipe()
        let wErr = Pipe()
        waitProc.standardOutput = wOut
        waitProc.standardError = wErr
        let waitExit = ExitWaiter(waitProc)
        try waitProc.run()
        async let stdoutData = readToEOF(wOut.fileHandleForReading)
        let summary = await readUntil(wErr.fileHandleForReading, marker: "Expires At:")
        #expect(summary.contains("Design Workbench Review Service (local)"))
        let portText = try #require(summary.components(separatedBy: "Local URL:  http://127.0.0.1:").dropFirst().first?
            .prefix { $0.isNumber })
        let p = try #require(Int(portText))
        let fb = try await TestClient(port: p, token: token).post("/api/feedback", [
            "selectedCandidateId": chosen.id, "dials": dials, "notes": "from cli test",
        ])
        #expect(fb.statusCode == 200, "\(fb.bodyText)")
        let stdoutText = String(decoding: await stdoutData, as: UTF8.self)
        await waitExit.wait()
        #expect(waitProc.terminationStatus == 0)
        let payload = try jsonObject(stdoutText)
        #expect(payload["status"] as? String == "feedback_received")
        #expect(payload["ok"] as? Bool == true)
        #expect((payload["outcome"] as? [String: Any])?["source"] as? String == "studio")
        #expect(payload["appUrl"] as? String == "design-workbench://session?project=\(HubClient.computeHubProjectId(dir.path))")

        // SIGTERM: long-running `studio` exits 0 and stamps closedAt.
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: bin)
        proc.arguments = ["studio", "--project", dir.path, "--json", "--token", token]
        var penv = ProcessInfo.processInfo.environment
        for (k, v) in env { penv[k] = v }
        proc.environment = penv
        let out = Pipe()
        proc.standardOutput = out
        proc.standardError = FileHandle.nullDevice
        let procExit = ExitWaiter(proc)
        try proc.run()
        let first = await readToEOFOrLine(out.fileHandleForReading)
        #expect(first.contains("\"appUrl\""))
        proc.terminate()
        await procExit.wait()
        #expect(proc.terminationReason == .exit)
        #expect(proc.terminationStatus == 0)
        let persisted = try jsonObject(try dir.read(".design-env/review-session.json"))
        #expect(persisted["closedAt"] is String)
    }

    @Test("CLI hub register --wake --json: pipe capture returns promptly, 0600 catalog, idempotent second wake, SIGTERM child")
    func cliHubRegisterWake() async throws {
        let hub = try MockMacHub(pairedPeerCount: 1)
        try await hub.start()
        defer { Task { await hub.stop() } }
        let dir = try Fixtures.initProject("dw-cli-wake-")
        let env = ["DESIGN_WORKBENCH_HUB_DIR": hub.stateDir.path]

        let first = try await runCLI(["hub", "register", "--project", dir.path, "--wake", "--json"], env: env, timeout: 30)
        #expect(first.exitCode == 0, "\(first.stderr)")
        #expect(first.elapsed < .seconds(12), "pipe capture must see EOF as soon as the CLI exits")
        let body = try jsonObject(first.stdout)
        #expect(body["ok"] as? Bool == true)
        #expect(body["reloaded"] as? Bool == true)
        #expect(body["alreadyLive"] as? Bool == false)
        let wokePort = try #require((body["wokePort"] as? NSNumber)?.intValue)
        let wokePid = try #require((body["wokePid"] as? NSNumber)?.int32Value)
        #expect(wokePort > 0)
        let project = try #require(body["project"] as? [String: Any])
        let projectId = try #require(project["projectId"] as? String)
        #expect(project["cliBinPath"] as? String == DWPath.realpath(try RepoPaths.cliBinary()))
        #expect((body["hub"] as? [String: Any])?["hostName"] as? String == "Mock Studio Mac")
        #expect(try posixMode(hub.stateDir.file("projects.json")) == 0o600)
        #expect(isPidAlive(wokePid))

        // The woken child really serves the project on loopback and is registered with the Hub.
        let reg = try #require(await hub.registrations.first { $0["projectId"]?.stringValue == projectId })
        #expect(reg["port"]?.numberValue == Double(wokePort))
        let childToken = try #require(reg["authToken"]?.stringValue)
        let health = try await TestClient(port: wokePort, token: childToken).get("/api/health")
        #expect(health.statusCode == 200)

        let second = try await runCLI(["hub", "wake", "--project", dir.path, "--json"], env: env)
        #expect(second.exitCode == 0, "\(second.stderr)")
        let body2 = try jsonObject(second.stdout)
        #expect(body2["alreadyLive"] as? Bool == true)
        #expect((body2["wokePort"] as? NSNumber)?.intValue == wokePort)
        #expect(body2["wokePid"] is NSNull)
        #expect(await hub.registrations.filter { $0["projectId"]?.stringValue == projectId }.count == 1)

        let human = try await runCLI(["hub", "list"], env: env)
        #expect(human.stdout.contains("Mac Studio Hub: Mock Studio Mac"))
        #expect(human.stdout.contains(projectId))

        kill(wokePid, SIGTERM)
        #expect(await waitUntil(timeout: .seconds(10)) { !isPidAlive(wokePid) }, "woken child must exit on SIGTERM")
        #expect(await waitUntil { await hub.unregistrations.contains { $0["projectId"]?.stringValue == projectId } })
        let unreg = try #require(await hub.unregistrations.first { $0["projectId"]?.stringValue == projectId })
        #expect(unreg["lastSessionSnapshot"]?.objectValue?["session"] != nil)
        #expect(await hub.wakeRequests.isEmpty, "direct CLI spawn must win over the Hub wake fallback")
    }
}

/// Reads from `handle` until `marker` appears (or EOF) and returns everything read so far.
func readUntil(_ handle: FileHandle, marker: String) async -> String {
    await withCheckedContinuation { cont in
        DispatchQueue.global().async {
            var collected = Data()
            while true {
                let chunk = handle.availableData
                if chunk.isEmpty { break }
                collected.append(chunk)
                if String(decoding: collected, as: UTF8.self).contains(marker) { break }
            }
            cont.resume(returning: String(decoding: collected, as: UTF8.self))
        }
    }
}

func readToEOFOrLine(_ handle: FileHandle) async -> String {
    await withCheckedContinuation { cont in
        DispatchQueue.global().async {
            var collected = Data()
            while true {
                let chunk = handle.availableData
                if chunk.isEmpty { break }
                collected.append(chunk)
                if let text = String(data: collected, encoding: .utf8), text.contains("}\n") { break }
            }
            cont.resume(returning: String(decoding: collected, as: UTF8.self))
        }
    }
}

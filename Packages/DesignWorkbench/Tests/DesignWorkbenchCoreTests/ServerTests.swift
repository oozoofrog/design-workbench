import Foundation
import Testing
@testable import DesignWorkbenchCore

/// Live loopback `ProjectSessionServer` tests (real NWListener on 127.0.0.1).
@Suite("ProjectSessionServer (live loopback)")
struct ServerTests {
    struct Live {
        let dir: TempDir
        let server: ProjectSessionServer
        let client: TestClient
        let callbackToken: String
    }

    func startServer(
        _ prefix: String, drafts: [String] = [], keepalive: Duration = .seconds(15), ttl: Duration? = nil,
        setup: (TempDir) throws -> Void = { _ in }
    ) async throws -> Live {
        let dir = try Fixtures.initProject(prefix)
        try setup(dir)
        let token = generateSecureToken()
        let callbackToken = generateSecureToken()
        let server = try ProjectSessionServer(options: ProjectSessionServerOptions(
            projectDir: dir.path, drafts: drafts, authToken: token, callbackToken: callbackToken,
            expiresAt: "2099-01-01T00:00:00.000Z", ttl: ttl, transport: .local,
            watchInterval: .milliseconds(100), keepaliveInterval: keepalive))
        let port = try await server.start()
        return Live(dir: dir, server: server, client: TestClient(port: port, token: token), callbackToken: callbackToken)
    }

    @Test("binds 127.0.0.1 only; 401 without/with wrong token; 403 on non-loopback Host; security headers")
    func authAndHostGuard() async throws {
        let live = try await startServer("dw-srv-auth-")
        defer { Task { await live.server.close() } }
        let c = live.client

        #expect(try await c.get("/api/health", headers: []).statusCode == 401)
        #expect(try await c.get("/api/health", headers: [("Authorization", "Bearer wrong")]).statusCode == 401)
        #expect(try await c.get("/api/health", headers: [("X-Review-Token", "wrong")]).statusCode == 401)
        #expect(try await c.get("/api/health", headers: [("X-Review-Token", c.token)]).statusCode == 200)

        let badHost = try await c.get("/api/health", headers: c.auth + [("Host", "evil.example.com")])
        #expect(badHost.statusCode == 403)
        #expect(try jsonObject(badHost)["error"] as? String == "Forbidden Host header on loopback listener")
        #expect(try await c.get("/api/health", headers: c.auth + [("Host", "localhost:1234")]).statusCode == 200)
        #expect(try await c.get("/api/health", headers: c.auth + [("Host", "[::1]:1")]).statusCode == 200)
        #expect(!ProjectSessionServer.isAllowedLoopbackHost("127.0.0.1.nip.io"))
        #expect(!ProjectSessionServer.isAllowedLoopbackHost(nil))

        let health = try await c.get("/api/health")
        #expect(health.statusCode == 200)
        #expect(health.header("Cache-Control") == "no-store")
        #expect(health.header("Referrer-Policy") == "no-referrer")
        #expect(health.header("X-Content-Type-Options") == "nosniff")
        #expect(health.header("X-Frame-Options") == "SAMEORIGIN")
        #expect(health.header("X-Robots-Tag") != nil)
        #expect(health.header("Set-Cookie") == nil)
        let body = try jsonObject(health)
        #expect(body["ok"] as? Bool == true)
        #expect(body["authEnabled"] as? Bool == true)

        // No browser HTML UI.
        let root = try await c.get("/")
        #expect(root.statusCode == 404)
        #expect(!root.bodyText.contains("<html"))
        #expect(try await c.get("/api/nope").statusCode == 404)

        // Constant-time compare sanity.
        #expect(constantTimeEqual("abc", "abc"))
        #expect(!constantTimeEqual("abc", "abd"))
        #expect(generateSecureToken().count >= 43)
    }

    @Test("review status, session snapshot, live-state GET/POST and persisted review-session.json")
    func statusSessionLiveState() async throws {
        let live = try await startServer("dw-srv-state-")
        defer { Task { await live.server.close() } }
        let c = live.client
        let session = try Fixtures.exampleSession()

        let status = try jsonObject(try await c.get("/api/review/status"))
        #expect(status["ok"] as? Bool == true)
        #expect(status["status"] as? String == "pending")
        #expect(status["transport"] as? String == "local")
        #expect(status["projectSlug"] as? String == "harmonic-field")
        #expect(status["closedAt"] is NSNull)

        let snap = try jsonObject(try await c.get("/api/session"))
        #expect(snap["feedback"] is NSNull)
        #expect(((snap["session"] as? [String: Any])?["project"] as? [String: Any])?["slug"] as? String == "harmonic-field")
        #expect(snap["liveState"] != nil)
        #expect(snap["reviewStatus"] != nil)

        let ls0 = try #require(try jsonObject(try await c.get("/api/live-state"))["liveState"] as? [String: Any])
        #expect(ls0["selectedCandidateId"] as? String == session.candidates[0].id)
        let rev0 = try #require((ls0["revision"] as? NSNumber)?.intValue)

        let chosen = session.candidates[1]
        let post = try await c.post("/api/live-state", [
            "selectedCandidateId": chosen.id, "dials": try rawDict(chosen.defaultDials),
            "rejectedPatterns": ["nested-cards"], "notes": "live tweak", "activeDraftId": "d1", "clientId": "ipad-1",
        ])
        #expect(post.statusCode == 200, "\(post.bodyText)")
        let ls1 = try #require(try jsonObject(post)["liveState"] as? [String: Any])
        #expect(ls1["selectedCandidateId"] as? String == chosen.id)
        #expect((ls1["revision"] as? NSNumber)?.intValue == rev0 + 1)
        #expect(ls1["clientId"] as? String == "ipad-1")
        #expect(!live.dir.exists(".design-env/feedback.json"), "live-state must not persist feedback")

        let unknown = try await c.post("/api/live-state", [
            "selectedCandidateId": "nope", "dials": try rawDict(chosen.defaultDials),
        ])
        #expect(unknown.statusCode == 400)
        let invalidJSON = try await LoopbackHTTPClient.send(
            port: c.port, method: "POST", path: "/api/live-state", headers: c.auth, body: Data("{oops".utf8))
        #expect(invalidJSON.statusCode == 400)

        let persisted = try jsonObject(try live.dir.read(".design-env/review-session.json"))
        #expect(persisted["status"] as? String == "pending")
        await live.server.close()
        let closed = try jsonObject(try live.dir.read(".design-env/review-session.json"))
        #expect(closed["closedAt"] is String)
    }

    @Test("SSE: initial snapshot, live_state broadcast, session_updated + draft_updated watcher, keepalive")
    func serverSentEvents() async throws {
        let live = try await startServer("dw-srv-sse-", drafts: ["docs/draft.html"], keepalive: .milliseconds(300)) {
            try $0.write("docs/draft.html", "<h1>v1</h1>")
        }
        defer { Task { await live.server.close() } }
        let c = live.client
        let sse = SSECollector()
        await sse.start(port: c.port, token: c.token)

        let snapshots = await sse.waitFor("snapshot")
        #expect(snapshots.count == 1)
        let snapshotData = try jsonObject(try #require(snapshots.first?.data))
        #expect(snapshotData["session"] != nil)
        #expect(await waitUntil { await live.server.sseClientCount == 1 })

        let chosen = try Fixtures.exampleSession().candidates[1]
        _ = try await c.post("/api/live-state", [
            "selectedCandidateId": chosen.id, "dials": try rawDict(chosen.defaultDials), "notes": "from test",
        ])
        let liveEvents = await sse.waitFor("live_state")
        let liveData = try jsonObject(try #require(liveEvents.first?.data))
        #expect((liveData["liveState"] as? [String: Any])?["notes"] as? String == "from test")

        try live.dir.write("docs/draft.html", "<h1>v2 with more bytes</h1>")
        #expect(!(await sse.waitFor("draft_updated")).isEmpty)

        var raw = try Fixtures.exampleRaw()
        raw["round"] = 2
        try live.dir.write(".design-env/session.json", String(decoding: try JSONSerialization.data(withJSONObject: raw), as: UTF8.self))
        let updates = await sse.waitFor("session_updated")
        let upd = try jsonObject(try #require(updates.first?.data))
        #expect((upd["reviewStatus"] as? [String: Any])?["round"] as? NSNumber == 2)

        #expect(!(await sse.waitFor("keepalive")).isEmpty)
        await sse.stop()
        #expect(await waitUntil { await live.server.sseClientCount == 0 })
    }

    @Test("hold keeps waitForDecision open; reject resolves; feedback resolves with feedback_received")
    func decisionEndpoints() async throws {
        let session = try Fixtures.exampleSession()
        let chosen = session.candidates[1]

        // hold -> reject
        do {
            let live = try await startServer("dw-srv-hold-")
            let c = live.client
            let sse = SSECollector()
            await sse.start(port: c.port, token: c.token)
            _ = await sse.waitFor("snapshot")
            let waiter = Task { await live.server.waitForDecision() }

            let hold = try await c.post("/api/hold", [
                "selectedCandidateId": chosen.id, "dials": try rawDict(chosen.defaultDials), "notes": "thinking",
            ])
            #expect(hold.statusCode == 200, "\(hold.bodyText)")
            #expect(try jsonObject(hold)["status"] as? String == "held")
            #expect(await live.server.statusSnapshot().status == .held)
            #expect(!(await sse.waitFor("decision")).isEmpty)
            try await Task.sleep(for: .milliseconds(200))
            #expect(await live.server.statusSnapshot().lastEvent?.decision == .hold)

            let reject = try await c.post("/api/reject", [
                "selectedCandidateId": chosen.id, "dials": try rawDict(chosen.defaultDials),
                "rejectedPatterns": ["purple-gradients"], "notes": "not this",
            ])
            #expect(reject.statusCode == 200, "\(reject.bodyText)")
            let outcome = await waiter.value
            #expect(outcome.status == .rejected)
            #expect(outcome.decision == .reject)
            #expect(outcome.source == .studio)
            let fb = try jsonObject(try live.dir.read(".design-env/feedback.json"))
            #expect(fb["decision"] as? String == "reject")
            await sse.stop()
            await live.server.close()
        }

        // feedback (revise) resolves
        do {
            let live = try await startServer("dw-srv-feedback-")
            let waiter = Task { await live.server.waitForDecision() }
            let res = try await live.client.post("/api/feedback", [
                "selectedCandidateId": chosen.id, "dials": try rawDict(chosen.defaultDials),
                "dials3D": try rawDict(try #require(chosen.default3D)),
                "rejectedPatterns": ["purple-gradients", "nested-cards"], "notes": "Make primary CTA higher contrast.",
            ])
            #expect(res.statusCode == 200, "\(res.bodyText)")
            let body = try jsonObject(res)
            #expect(body["savedPath"] as? String == ".design-env/feedback.json")
            #expect(body["decision"] as? String == "revise")
            let outcome = await waiter.value
            #expect(outcome.status == .feedbackReceived)
            #expect(outcome.savedPath == ".design-env/feedback.json")

            let bad = try await live.client.post("/api/feedback", [
                "decision": "explode", "selectedCandidateId": chosen.id, "dials": try rawDict(chosen.defaultDials),
            ])
            #expect(bad.statusCode == 400)
            await live.server.close()
        }
    }

    @Test("finalize writes decisions.json and compiles the full design environment")
    func finalizeCompiles() async throws {
        let live = try await startServer("dw-srv-finalize-")
        defer { Task { await live.server.close() } }
        let chosen = try Fixtures.exampleSession().candidates[1]
        let waiter = Task { await live.server.waitForDecision() }
        let res = try await live.client.post("/api/finalize", [
            "selectedCandidateId": chosen.id, "dials": try rawDict(chosen.defaultDials),
            "dials3D": try rawDict(try #require(chosen.default3D)),
            "rejectedPatterns": ["purple-gradients", "excessive-3d-neon-bloom"], "notes": "Locked.",
        ])
        #expect(res.statusCode == 200, "\(res.bodyText)")
        let written = try #require(try jsonObject(res)["writtenFiles"] as? [String])
        for rel in [".design-env/decisions.json", "DESIGN.md", ".design-env/tokens.json", ".design-env/tokens.3d.json",
                    ".design-env/generated/3d/scene-tokens.ts", ".design-env/generated/3d/RealitySceneTokens.swift"] {
            #expect(written.contains(rel), "missing \(rel)")
            #expect(live.dir.exists(rel))
        }
        let outcome = await waiter.value
        #expect(outcome.status == .finalized)
        #expect(outcome.decision == .approve)
        #expect(SyncChecker.checkDesignSync(projectDir: live.dir.path).ok)
        let decisions = try #require(SchemaValidator.validateDecisionsSpec(try DWJSON.parse(live.dir.read(".design-env/decisions.json"))).value)
        #expect(decisions.selectedCandidate.id == chosen.id)

        let unknown = try await live.client.post("/api/finalize", ["selectedCandidateId": "nope"])
        #expect(unknown.statusCode == 400)
    }

    @Test("drafts over HTTP: 302 bundle redirect, GET/HEAD file, 403 symlink escape, 401 without token")
    func draftsOverHTTP() async throws {
        let outside = try TempDir("dw-srv-outside-")
        try outside.write("secret.txt", "TOP SECRET")
        let live = try await startServer("dw-srv-drafts-", drafts: ["Bundle=docs/bundle"]) { dir in
            try dir.write("docs/bundle/index.html", "<h1>Bundle</h1>")
            try dir.write("docs/bundle/app.js", "console.log(1);")
            try FileManager.default.createSymbolicLink(
                atPath: dir.file("docs/bundle/leak.txt"), withDestinationPath: outside.file("secret.txt"))
        }
        defer { Task { await live.server.close() } }
        let c = live.client
        let id = try #require(await live.server.mountedDrafts.first?.id)

        let redirect = try await c.get("/drafts/\(id)")
        #expect(redirect.statusCode == 302)
        #expect(redirect.header("Location") == "/drafts/\(id)/")

        let index = try await c.get("/drafts/\(id)/")
        #expect(index.statusCode == 200)
        #expect(index.bodyText == "<h1>Bundle</h1>")
        #expect(index.header("Content-Type") == "text/html; charset=utf-8")

        let head = try await c.head("/drafts/\(id)/app.js")
        #expect(head.statusCode == 200)
        #expect(head.body.isEmpty)
        #expect(head.header("Content-Length") == "15")

        let leak = try await c.get("/drafts/\(id)/leak.txt")
        #expect(leak.statusCode == 403)
        #expect(!leak.bodyText.contains("TOP SECRET"))
        #expect(try await c.get("/drafts/\(id)/%2e%2e/%2e%2e/.design-env/session.json").statusCode == 403)
        #expect(try await c.get("/drafts/\(id)/app.js", headers: []).statusCode == 401)
    }

    @Test("RemoteDebug callback: Origin / cross-site 403, bad token 401, decision mapping incl. hold and request_changes")
    func remoteDebugCallback() async throws {
        let session = try Fixtures.exampleSession()
        let live = try await startServer("dw-srv-callback-")
        defer { Task { await live.server.close() } }
        let c = live.client
        let cb = [("Authorization", "Bearer \(live.callbackToken)")]
        let second = session.candidates[1].id

        #expect(try await c.post("/api/remotedebug-callback", ["decision": "approve"], headers: cb + [("Origin", "https://evil.example")]).statusCode == 403)
        #expect(try await c.post("/api/remotedebug-callback", ["decision": "approve"], headers: cb + [("Sec-Fetch-Site", "cross-site")]).statusCode == 403)
        #expect(try await c.post("/api/remotedebug-callback", ["decision": "approve"], headers: cb + [("X-Forwarded-For", "1.2.3.4")]).statusCode == 403)
        #expect(try await c.post("/api/remotedebug-callback", ["decision": "approve"], headers: [("Authorization", "Bearer nope")]).statusCode == 401)
        // Review token is not a callback token.
        #expect(try await c.post("/api/remotedebug-callback", ["decision": "approve"], headers: c.auth).statusCode == 401)
        #expect(try await c.post("/api/remotedebug-callback", ["decision": "approve"], headers: cb + [("Host", "evil.com")]).statusCode == 403)

        let waiter = Task { await live.server.waitForDecision() }

        let hold = try await c.post("/api/remotedebug-callback", [
            "decision": "hold", "selections": ["candidate": [second]], "note": "later",
        ], headers: cb)
        #expect(hold.statusCode == 200, "\(hold.bodyText)")
        #expect(try jsonObject(hold)["action"] as? String == "held")
        #expect(await live.server.statusSnapshot().status == .held)

        let bad = try await c.post("/api/remotedebug-callback", ["decision": "explode"], headers: cb)
        #expect(bad.statusCode == 400)
        let unknownCandidate = try await c.post("/api/remotedebug-callback", [
            "decision": "revise", "selections": ["candidate": ["does-not-exist"]],
        ], headers: cb)
        #expect(unknownCandidate.statusCode == 400)

        let revise = try await c.post("/api/remotedebug-callback", [
            "decision": "request_changes", "selections": ["candidate": [second]], "note": "Accent too hot",
            "annotations": [["text": "knob label clipped"], "meter too small"],
        ], headers: cb)
        #expect(revise.statusCode == 200, "\(revise.bodyText)")
        let rb = try jsonObject(revise)
        #expect(rb["action"] as? String == "feedback_saved")
        #expect(rb["status"] as? String == "feedback_received")
        #expect(rb["selectedCandidateId"] as? String == second)
        let outcome = await waiter.value
        #expect(outcome.status == .feedbackReceived)
        #expect(outcome.source == .remotedebug)
        #expect(outcome.note == "Accent too hot\nknob label clipped\nmeter too small")
        let fb = try jsonObject(try live.dir.read(".design-env/feedback.json"))
        #expect(fb["selectedCandidateId"] as? String == second)

        let reject = try await c.post("/api/remotedebug-callback", ["decision": ["decision": "reject"]], headers: cb)
        #expect(try jsonObject(reject)["action"] as? String == "rejected")
        #expect(await live.server.statusSnapshot().status == .rejected)

        let approve = try await c.post("/api/remotedebug-callback", [
            "decision": "APPROVE", "selectedOptionId": second, "comment": "ship it",
        ], headers: cb)
        #expect(approve.statusCode == 200, "\(approve.bodyText)")
        let ab = try jsonObject(approve)
        #expect(ab["action"] as? String == "finalized")
        #expect((ab["writtenFiles"] as? [String])?.contains(".design-env/decisions.json") == true)
        #expect(live.dir.exists("DESIGN.md"))
        #expect(await live.server.statusSnapshot().status == .finalized)
        #expect(await live.server.statusSnapshot().lastEvent?.source == .remotedebug)
    }

    @Test("callback route is 404 when no callback token is configured")
    func callbackDisabled() async throws {
        let dir = try Fixtures.initProject("dw-srv-nocb-")
        let server = try ProjectSessionServer(options: ProjectSessionServerOptions(projectDir: dir.path, authToken: "t0k"))
        let port = try await server.start()
        defer { Task { await server.close() } }
        let res = try await TestClient(port: port, token: "t0k").post("/api/remotedebug-callback", ["decision": "approve"])
        #expect(res.statusCode == 404)
    }

    @Test("TTL expiry marks expired and resolves waitForDecision")
    func ttlExpiry() async throws {
        let live = try await startServer("dw-srv-ttl-", ttl: .milliseconds(300))
        defer { Task { await live.server.close() } }
        let outcome = await live.server.waitForDecision()
        #expect(outcome.status == .expired)
        #expect(outcome.source == .ttl)
        #expect(await live.server.statusSnapshot().status == .expired)
    }

    @Test("missing session.json fails with an actionable init hint")
    func missingSession() throws {
        let dir = try TempDir("dw-srv-missing-")
        #expect {
            _ = try ProjectSessionServer(options: ProjectSessionServerOptions(projectDir: dir.path, authToken: "x"))
        } throws: { "\($0)".contains("design-workbench init") }
    }
}

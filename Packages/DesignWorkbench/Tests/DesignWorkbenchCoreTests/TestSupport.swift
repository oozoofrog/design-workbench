import Foundation
import Network
import Testing
@testable import DesignWorkbenchCore

// MARK: - Paths

enum RepoPaths {
    /// `<repo>/Packages/DesignWorkbench/Tests/DesignWorkbenchCoreTests/TestSupport.swift` → `<repo>`.
    static let repoRoot: String = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return url.path
    }()

    static let exampleSessionPath = DWPath.join(repoRoot, "examples", "audio-synth-session.json")

    /// Directory holding the built `design-workbench` executable (sibling of the `.xctest` bundle).
    static func cliBinary() throws -> String {
        var candidates: [String] = []
        // The test image (…/Products/Debug/<Pkg>PackageTests.xctest/Contents/MacOS/<Pkg>PackageTests).
        var info = Dl_info()
        if dladdr(#dsohandle, &info) != 0, let fname = info.dli_fname {
            var dir = DWPath.dirname(String(cString: fname))
            for _ in 0..<5 {
                candidates.append(DWPath.join(dir, "design-workbench"))
                dir = DWPath.dirname(dir)
            }
        }
        for bundle in Bundle.allBundles where bundle.bundlePath.hasSuffix(".xctest") {
            candidates.append(DWPath.join(DWPath.dirname(bundle.bundlePath), "design-workbench"))
        }
        for c in candidates where DWPath.isExecutableFile(c) && !DWPath.isDirectory(c) { return c }
        throw DesignWorkbenchError("design-workbench executable not found next to the test bundle (checked \(candidates))")
    }
}

// MARK: - Temp projects

final class TempDir: @unchecked Sendable {
    let path: String

    init(_ prefix: String) throws {
        let base = DWPath.realpath(NSTemporaryDirectory()) ?? NSTemporaryDirectory()
        let p = DWPath.join(base, "\(prefix)\(UUID().uuidString.prefix(8).lowercased())")
        try FileManager.default.createDirectory(atPath: p, withIntermediateDirectories: true)
        path = DWPath.realpath(p) ?? p
    }

    func file(_ rel: String) -> String { DWPath.join(path, rel) }

    func write(_ rel: String, _ text: String) throws {
        try DWFile.writeText(file(rel), text)
    }

    func read(_ rel: String) throws -> String { try DWFile.readText(file(rel)) }

    func exists(_ rel: String) -> Bool { DWPath.exists(file(rel)) }

    deinit { try? FileManager.default.removeItem(atPath: path) }
}

enum Fixtures {
    static func exampleSession() throws -> SessionSpec {
        try ExampleSessionFixture.audioSynthSession
    }

    static func exampleRaw() throws -> [String: Any] {
        try #require(RawJSON.record(try DWJSON.parse(ExampleSessionFixture.audioSynthSessionJSON)))
    }

    /// Project with `.design-env/session.json` from the bundled example.
    static func initProject(_ prefix: String) throws -> TempDir {
        let dir = try TempDir(prefix)
        try dir.write(".design-env/session.json", ExampleSessionFixture.audioSynthSessionJSON)
        return dir
    }

    static func decisions(
        _ session: SessionSpec, lockedAt: String = "2026-12-07T03:00:00.000Z", dials: DialSettings? = nil,
        rejected: [String] = ["purple-gradients"], notes: String = ""
    ) -> DecisionsSpec {
        let c = session.candidates[0]
        return DecisionsSpec(
            lockedAt: lockedAt, project: session.project, selectedCandidate: c, dials: dials ?? c.defaultDials,
            dials3D: c.default3D, rejectedPatterns: rejected, notes: notes, realContent: session.realContent)
    }

    /// Compiled project (`linter.test.ts` `setupCompiledProject` parity).
    static func compiledProject(_ prefix: String = "dw-lint-") throws -> TempDir {
        let dir = try TempDir(prefix)
        let session = try exampleSession()
        try dir.write(".design-env/decisions.json", DWJSON.prettyString(decisions(session)))
        _ = try DesignCompiler.compileDesignEnvironment(projectDir: dir.path)
        return dir
    }
}

// MARK: - JSON helpers

func jsonObject(_ response: HTTPResponse) throws -> [String: Any] {
    try #require(RawJSON.record(try DWJSON.parse(response.body)), "Expected JSON object, got: \(response.bodyText)")
}

func jsonObject(_ text: String) throws -> [String: Any] {
    try #require(RawJSON.record(try DWJSON.parse(text)), "Expected JSON object, got: \(text)")
}

func rawDict<T: Encodable>(_ value: T) throws -> [String: Any] {
    try #require(RawJSON.record(try DWJSON.rawObject(value)))
}

// MARK: - HTTP helpers

struct TestClient {
    let port: Int
    let token: String

    var auth: [(String, String)] { [("Authorization", "Bearer \(token)")] }

    func get(_ path: String, headers: [(String, String)]? = nil) async throws -> HTTPResponse {
        try await LoopbackHTTPClient.send(port: port, method: "GET", path: path, headers: headers ?? auth)
    }

    func head(_ path: String) async throws -> HTTPResponse {
        try await LoopbackHTTPClient.send(port: port, method: "HEAD", path: path, headers: auth)
    }

    func post(_ path: String, _ body: Any, headers: [(String, String)]? = nil) async throws -> HTTPResponse {
        let data = try JSONSerialization.data(withJSONObject: body)
        return try await LoopbackHTTPClient.send(
            port: port, method: "POST", path: path,
            headers: (headers ?? auth) + [("Content-Type", "application/json")], body: data, timeout: 20)
    }
}

/// Collects SSE frames from `/api/events`.
actor SSECollector {
    private var buffer = ""
    private(set) var events: [(event: String, data: String)] = []
    private var task: Task<Void, Never>?

    func start(port: Int, token: String) {
        let stream = LoopbackHTTPClient.stream(port: port, path: "/api/events", headers: [("Authorization", "Bearer \(token)")])
        task = Task {
            do {
                for try await chunk in stream {
                    self.ingest(String(decoding: chunk, as: UTF8.self))
                }
            } catch {}
        }
    }

    private func ingest(_ text: String) {
        // "\r\n" is a single Swift Character; normalize so "\n" splitting works on the HTTP head too.
        buffer += text.replacingOccurrences(of: "\r\n", with: "\n")
        while let range = buffer.range(of: "\n\n") {
            let frame = String(buffer[..<range.lowerBound])
            buffer = String(buffer[range.upperBound...])
            var event = ""
            var data = ""
            for line in frame.split(separator: "\n", omittingEmptySubsequences: false) {
                if line.hasPrefix("event: ") { event = String(line.dropFirst(7)) }
                if line.hasPrefix("data: ") { data = String(line.dropFirst(6)) }
                if line.hasPrefix(": keepalive") { event = "keepalive" }
            }
            if !event.isEmpty { events.append((event, data)) }
        }
    }

    var rawBuffer: String { buffer }

    func stop() {
        task?.cancel()
        task = nil
    }

    func waitFor(_ event: String, count: Int = 1, timeout: Duration = .seconds(5)) async -> [(event: String, data: String)] {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while clock.now < deadline {
            let matches = events.filter { $0.event == event }
            if matches.count >= count { return matches }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return events.filter { $0.event == event }
    }
}

func waitUntil(timeout: Duration = .seconds(5), _ condition: @Sendable () async -> Bool) async -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now + timeout
    while clock.now < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(25))
    }
    return await condition()
}

// MARK: - Process helpers

struct CLIResult {
    var exitCode: Int32
    var stdout: String
    var stderr: String
    var elapsed: Duration
}

/// Runs the CLI with piped stdout/stderr and reads both to EOF (fails if EOF does not arrive in time).
func runCLI(_ args: [String], env extra: [String: String] = [:], timeout: TimeInterval = 30) async throws -> CLIResult {
    let bin = try RepoPaths.cliBinary()
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: bin)
    proc.arguments = args
    var env = ProcessInfo.processInfo.environment
    env["DESIGN_WORKBENCH_NO_AUTO_HUB"] = "1"
    for (k, v) in extra { env[k] = v }
    proc.environment = env
    let outPipe = Pipe()
    let errPipe = Pipe()
    proc.standardOutput = outPipe
    proc.standardError = errPipe
    proc.standardInput = FileHandle.nullDevice
    let clock = ContinuousClock()
    let start = clock.now
    let exit = ExitWaiter(proc)
    try proc.run()
    let procBox = UncheckedBox(proc)

    async let outData: Data = readToEOF(outPipe.fileHandleForReading)
    async let errData: Data = readToEOF(errPipe.fileHandleForReading)
    let watchdog = Task.detached {
        try? await Task.sleep(for: .seconds(timeout))
        if !Task.isCancelled && procBox.value.isRunning { procBox.value.terminate() }
    }
    let (o, e) = await (outData, errData)
    await exit.wait()
    watchdog.cancel()
    return CLIResult(
        exitCode: proc.terminationStatus, stdout: String(decoding: o, as: UTF8.self),
        stderr: String(decoding: e, as: UTF8.self), elapsed: clock.now - start)
}

/// Exit waiter that never blocks a cooperative thread (`waitUntilExit()` can starve the pool).
/// MUST be created before `run()` so the termination handler is installed first.
final class ExitWaiter: @unchecked Sendable {
    private let exited = DispatchSemaphore(value: 0)

    init(_ process: Process) {
        process.terminationHandler = { [exited] _ in exited.signal() }
    }

    func wait() async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async {
                self.exited.wait()
                self.exited.signal()
                cont.resume()
            }
        }
    }
}

func readToEOF(_ handle: FileHandle) async -> Data {
    await withCheckedContinuation { cont in
        DispatchQueue.global().async {
            cont.resume(returning: handle.readDataToEndOfFile())
        }
    }
}

func writeExecutable(_ path: String, _ script: String) throws {
    try DWFile.writeText(path, script)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
}

func isPidAlive(_ pid: Int32) -> Bool {
    kill(pid, 0) == 0 || errno == EPERM
}

func posixMode(_ path: String) throws -> Int {
    let attrs = try FileManager.default.attributesOfItem(atPath: path)
    return (attrs[.posixPermissions] as? NSNumber)?.intValue ?? -1
}

// MARK: - Mock Mac Studio Hub (in-process NWListener)

actor MockMacHub {
    nonisolated let stateDir: TempDir
    nonisolated let hubToken = "mock-hub-secret-token"
    private var listener: NWListener?
    private(set) var port: Int = 0
    private(set) var registrations: [JSONValue] = []
    private(set) var unregistrations: [JSONValue] = []
    private(set) var heartbeats: [JSONValue] = []
    private(set) var reloadCount = 0
    private(set) var wakeRequests: [String] = []
    private(set) var unauthorizedCount = 0
    private var active: [String: JSONValue] = [:]
    let pairedPeerCount: Int
    let nodeState: String

    init(pairedPeerCount: Int = 1, nodeState: String = "running") throws {
        stateDir = try TempDir("dw-mock-hub-")
        self.pairedPeerCount = pairedPeerCount
        self.nodeState = nodeState
    }

    var statusPayload: [String: Any] {
        [
            "version": 1, "pid": Int(ProcessInfo.processInfo.processIdentifier), "port": port, "hubToken": "",
            "hostId": "host_mock_mac", "hostName": "Mock Studio Mac", "fqdn": "mock-mac.example.ts.net",
            "nodeState": nodeState, "pairedPeerCount": pairedPeerCount, "updatedAt": isoTimestamp(),
        ]
    }

    func start() async throws {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: params)
        self.listener = listener
        let queue = DispatchQueue(label: "mock-hub")
        listener.newConnectionHandler = { [weak self] conn in
            conn.start(queue: queue)
            guard let self else { return }
            Task { await self.handle(conn) }
        }
        let p: Int = try await withCheckedThrowingContinuation { cont in
            let once = OnceFlag()
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: if once.claim() { cont.resume(returning: Int(listener.port?.rawValue ?? 0)) }
                case .failed(let e): if once.claim() { cont.resume(throwing: e) }
                default: break
                }
            }
            listener.start(queue: queue)
        }
        port = p
        var discovery = statusPayload
        discovery["hubToken"] = hubToken
        let data = try JSONSerialization.data(withJSONObject: discovery)
        FileManager.default.createFile(
            atPath: stateDir.file("hub.json"), contents: data, attributes: [.posixPermissions: 0o600])
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    var activeProjectIds: [String] { Array(active.keys) }

    private func reply(_ conn: NWConnection, _ status: Int, _ body: Any) async {
        let data = (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
        await HTTPCodec.respond(
            conn, HTTPResponse(statusCode: status, headers: [("Content-Type", "application/json")], body: data))
    }

    private func handle(_ conn: NWConnection) async {
        guard let req = try? await HTTPCodec.readRequest(from: conn) else {
            conn.cancel()
            return
        }
        guard req.header("Authorization") == "Bearer \(hubToken)", req.header("Origin") == nil else {
            unauthorizedCount += 1
            await reply(conn, 401, ["error": "unauthorized"])
            return
        }
        let rawBody: [String: Any] = (try? DWJSON.parse(req.body)).flatMap { RawJSON.record($0) } ?? [:]
        let body = JSONValue(raw: rawBody)
        let projectId = body["projectId"]?.stringValue
        switch (req.method, req.path) {
        case ("GET", "/v1/local/status"):
            await reply(conn, 200, statusPayload)
        case ("GET", "/v1/local/projects"):
            let projects = active.values.map { r -> [String: Any] in
                ["projectId": r["projectId"]?.stringValue ?? "", "activity": "live",
                 "localPort": Int(r["port"]?.numberValue ?? 0)]
            }
            await reply(conn, 200, ["ok": true, "projects": projects])
        case ("POST", "/v1/local/sessions"):
            registrations.append(body)
            if let projectId { active[projectId] = body }
            await reply(conn, 200, ["ok": true, "projectId": projectId ?? ""])
        case ("POST", "/v1/local/sessions/heartbeat"):
            heartbeats.append(body)
            let known = projectId.map { active[$0] != nil } ?? false
            await reply(conn, known ? 200 : 404, ["ok": known])
        case ("POST", "/v1/local/sessions/unregister"):
            unregistrations.append(body)
            if let projectId { active.removeValue(forKey: projectId) }
            await reply(conn, 200, ["ok": true])
        case ("POST", "/v1/local/projects/reload"):
            reloadCount += 1
            await reply(conn, 200, ["ok": true])
        case ("POST", "/v1/local/projects/wake"):
            let id = projectId ?? ""
            wakeRequests.append(id)
            await reply(conn, 200, ["ok": true, "projectId": id, "port": 49999])
        default:
            await reply(conn, 404, ["error": "not found"])
        }
    }

    /// Drops a live registration without unregistering (simulates a Hub restart → heartbeat 404).
    func forget(_ projectId: String) {
        active.removeValue(forKey: projectId)
    }
}

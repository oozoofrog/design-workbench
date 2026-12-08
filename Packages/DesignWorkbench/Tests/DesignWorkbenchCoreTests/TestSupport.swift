import Foundation
import Testing
@testable import DesignWorkbenchCore

// MARK: - Paths

enum RepoPaths {
    static let repoRoot: String = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return url.path
    }()

    static let exampleSessionPath = DWPath.join(repoRoot, "examples", "audio-synth-session.json")

    static func cliBinary() throws -> String {
        var candidates: [String] = []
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

    static func compiledProject(_ prefix: String = "dw-lint-") throws -> TempDir {
        let dir = try TempDir(prefix)
        let session = try exampleSession()
        try dir.write(".design-env/decisions.json", DWJSON.prettyString(decisions(session)))
        _ = try DesignCompiler.compileDesignEnvironment(projectDir: dir.path)
        return dir
    }
}

// MARK: - JSON & Async helpers

func jsonObject(_ text: String) throws -> [String: Any] {
    try #require(RawJSON.record(try DWJSON.parse(text)), "Expected JSON object, got: \(text)")
}

func rawDict<T: Encodable>(_ value: T) throws -> [String: Any] {
    try #require(RawJSON.record(try DWJSON.rawObject(value)))
}

// MARK: - Process helpers

struct CLIResult {
    var exitCode: Int32
    var stdout: String
    var stderr: String
    var elapsed: Duration
}

func runCLI(_ args: [String], env extra: [String: String] = [:], timeout: TimeInterval = 30) async throws -> CLIResult {
    let bin = try RepoPaths.cliBinary()
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: bin)
    proc.arguments = args
    var env = ProcessInfo.processInfo.environment
    env["DESIGN_WORKBENCH_NO_OPEN"] = "1"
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

func posixMode(_ path: String) throws -> Int {
    let attrs = try FileManager.default.attributesOfItem(atPath: path)
    return (attrs[.posixPermissions] as? NSNumber)?.intValue ?? -1
}

#if os(macOS)
import DesignWorkbenchSwiftailKit
import Foundation
import Observation

// Opt-in hand-off of the Mac node's Tailscale sign-in to a person through BrowserHub.
//
// The owner starts it from the pairing sheet. Studio opens the login page in a fresh, temporary BrowserHub
// session (no copied Chrome profile or cookies), asks for a person with `request-human`, and waits. The owner
// takes control themselves (`browserctl tui --takeover`, for example over SSH from an iPhone), signs in and hands
// back. Studio never takes over, never opens a headed window, never types or clicks in the page, and never
// treats the hand-back as proof: it waits until its own Tailscale node reports `running` with an address.
//
// The login link reaches browserctl only through standard input (`open --url-stdin`), never through process
// arguments, and Studio does not log, print or store it. Output of browserctl is parsed for nothing and dropped.

/// Result of one `browserctl` call. Output is kept only to detect capabilities; it is never logged.
struct BrowserHubCommandResult: Sendable, Equatable {
    var exitCode: Int32
    var standardOutput: Data

    static func exit(_ code: Int32, _ output: String = "") -> BrowserHubCommandResult {
        BrowserHubCommandResult(exitCode: code, standardOutput: Data(output.utf8))
    }
}

/// Runs `browserctl`. Standard input carries anything secret; arguments never do.
protocol BrowserHubCommandRunning: Sendable {
    /// False when no browserctl executable is installed.
    var executableAvailable: Bool { get }
    /// The browserctl the owner must run too, so both talk to a daemon of the same build.
    var executableDisplayPath: String { get }
    func run(_ arguments: [String], standardInput: Data?, timeout: Duration) async throws -> BrowserHubCommandResult
}

/// Exit codes of the automated Chrome commands of browserctl (BrowserHub `ExitCode`, a public contract).
enum BrowserHubExit {
    static let success: Int32 = 0
    static let usage: Int32 = 2
    static let timeout: Int32 = 3
    static let humanRequired: Int32 = 7
    static let session: Int32 = 8
}

enum BrowserHubLoginPhase: Equatable, Sendable {
    case idle
    /// browserctl is missing or too old for a safe hand-off. Nothing was opened.
    case unavailable(String)
    case opening
    /// The login page is open and a person was asked for. Studio waits until `expiresAt`.
    case awaitingOwner(expiresAt: Date)
    /// The person handed back; Studio waits for its own node to report `running` with an address.
    case verifying
    /// The node is running with an address. Pairing may continue.
    case ready
    /// No hand-back before the deadline, or the node issued a new login link. Retry opens a fresh session.
    case expired
    case cancelled
    case failed(String)

    var isActive: Bool {
        switch self {
        case .opening, .awaitingOwner, .verifying: return true
        default: return false
        }
    }
}

@MainActor
@Observable
final class BrowserHubLoginHandoff {
    /// The BrowserHub session name. Fixed, so the owner's terminal command never changes.
    static let sessionName = "design-studio-tailscale"
    /// Shown to the person by BrowserHub. Holds no secret.
    static let humanReason = "Design Studio Mac: Tailscale sign-in by the owner, then hand back"
    /// The command the owner runs to take control, with the same browserctl Studio uses. It holds no secret.
    /// When Studio runs with its own `BROWSERHUB_HOME`, the command names it too, so both reach the same daemon.
    var ownerTakeoverCommand: String {
        var prefix = ""
        if let home = browserHubHome, !home.isEmpty {
            prefix = "BROWSERHUB_HOME=\(Self.shellQuoted(home)) "
        }
        return prefix + "\(Self.shellQuoted(runner.executableDisplayPath)) tui --session \(Self.sessionName) --takeover"
    }

    private static func shellQuoted(_ text: String) -> String {
        let plain = text.unicodeScalars.allSatisfy {
            CharacterSet.alphanumerics.contains($0) || "/._-+:=".unicodeScalars.contains($0)
        }
        return plain ? text : "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private(set) var phase: BrowserHubLoginPhase = .idle

    private let runner: any BrowserHubCommandRunning
    private let ownerWindow: Duration
    private let verifyWindow: Duration
    private let now: @Sendable () -> Date
    private let acceptsLoginURL: @Sendable (URL) -> Bool
    private let browserHubHome: String?

    private var latestSnapshot = StudioTailnetSnapshot(state: .stopped)
    /// The login link the open session shows. Compared, never logged.
    private var openedLoginURL: URL?
    private var flow: Task<Void, Never>?
    private var verifyDeadline: Task<Void, Never>?
    /// The last `session close`; a new attempt waits for it so a late close never hits the fresh session.
    private var pendingClose: Task<Void, Never>?
    private var generation = 0

    init(
        runner: any BrowserHubCommandRunning = ProcessBrowserHubRunner(),
        ownerWindow: Duration = .seconds(600),
        verifyWindow: Duration = .seconds(90),
        now: @escaping @Sendable () -> Date = { Date() },
        acceptsLoginURL: @escaping @Sendable (URL) -> Bool = BrowserHubLoginHandoff.isAcceptableLoginURL,
        browserHubHome: String? = ProcessInfo.processInfo.environment["BROWSERHUB_HOME"]
    ) {
        self.browserHubHome = browserHubHome
        self.acceptsLoginURL = acceptsLoginURL
        self.runner = runner
        self.ownerWindow = ownerWindow
        self.verifyWindow = verifyWindow
        self.now = now
    }

    /// True when the owner can start (or retry) a hand-off for the current node state.
    var canStart: Bool {
        guard !phase.isActive, case .needsLogin(let url) = latestSnapshot.state else { return false }
        return acceptsLoginURL(url)
    }

    /// Owner pressed the opt-in button. Starts only while the node needs a login.
    func start() {
        guard canStart, case .needsLogin(let url) = latestSnapshot.state else { return }
        guard runner.executableAvailable else {
            phase = .unavailable("browserctl(BrowserHub)가 설치되어 있지 않습니다.")
            return
        }
        generation += 1
        let current = generation
        openedLoginURL = url
        phase = .opening
        flow = Task { [weak self] in
            await self?.runFlow(loginURL: url, generation: current)
        }
    }

    /// Owner cancelled. Closes the BrowserHub session, which also drops any held control lease.
    func cancel() {
        guard phase.isActive else { return }
        finish(.cancelled, closeSession: true)
    }

    /// Clears a finished state so the sheet shows the start button again.
    func reset() {
        guard !phase.isActive else { return }
        phase = .idle
    }

    /// Every node snapshot of the Mac hub passes through here.
    func noteSnapshot(_ snapshot: StudioTailnetSnapshot) {
        latestSnapshot = snapshot
        switch phase {
        case .opening, .awaitingOwner:
            if Self.isVerifiedRunning(snapshot) {
                // Signed in without a hand-back (or before it arrived): the node is the proof, not the browser.
                finish(.ready, closeSession: true)
            } else if case .needsLogin(let url) = snapshot.state, let opened = openedLoginURL, url != opened {
                // The node replaced its login link; the page in BrowserHub is stale.
                finish(.expired, closeSession: true)
            }
        case .verifying:
            if Self.isVerifiedRunning(snapshot) {
                finish(.ready, closeSession: true)
            } else if case .needsMachineAuth = snapshot.state {
                finish(.failed("로그인은 되었지만 Tailscale 관리자 승인이 필요합니다."), closeSession: true)
            }
        default:
            break
        }
    }

    static func isVerifiedRunning(_ snapshot: StudioTailnetSnapshot) -> Bool {
        guard snapshot.state.isRunning, let fqdn = snapshot.fqdn else { return false }
        return !fqdn.isEmpty
    }

    nonisolated static func isAcceptableLoginURL(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && !(url.host ?? "").isEmpty && url.user == nil && url.password == nil
    }

    // MARK: Flow

    private func runFlow(loginURL: URL, generation current: Int) async {
        let session = Self.sessionName
        await pendingClose?.value
        guard isCurrent(current) else { return }
        do {
            // A safe hand-off needs `open --url-stdin`; never fall back to a URL in process arguments.
            let help = try await runner.run(["open", "--help"], standardInput: nil, timeout: .seconds(15))
            guard isCurrent(current) else { return }
            guard help.exitCode == BrowserHubExit.success,
                  String(decoding: help.standardOutput, as: UTF8.self).contains("--url-stdin") else {
                finish(.unavailable("설치된 BrowserHub가 `open --url-stdin`을 지원하지 않습니다. 업데이트가 필요합니다."),
                       closeSession: false)
                return
            }

            // A fresh session every time: no earlier page, cookies or lease carry over.
            _ = try await runner.run(["session", "close", "--session", session, "--json"],
                                     standardInput: nil, timeout: .seconds(30))
            guard isCurrent(current) else { return }

            let opened = try await runner.run(
                ["open", "--session", session, "--url-stdin", "--json"],
                standardInput: Data((loginURL.absoluteString + "\n").utf8),
                timeout: .seconds(90)
            )
            guard isCurrent(current) else { return }
            // 7: the page opened but BrowserHub found a human check and already asked for a person. Continue.
            guard opened.exitCode == BrowserHubExit.success || opened.exitCode == BrowserHubExit.humanRequired else {
                finish(.failed("BrowserHub에서 로그인 페이지를 열지 못했습니다 (exit \(opened.exitCode))."), closeSession: true)
                return
            }

            let asked = try await runner.run(
                ["request-human", "--session", session, "--reason", Self.humanReason, "--json"],
                standardInput: nil, timeout: .seconds(30)
            )
            guard isCurrent(current) else { return }
            guard asked.exitCode == BrowserHubExit.success else {
                finish(.failed("BrowserHub에 소유자 인계를 요청하지 못했습니다 (exit \(asked.exitCode))."), closeSession: true)
                return
            }

            phase = .awaitingOwner(expiresAt: now().addingTimeInterval(Self.seconds(ownerWindow)))
            let waitMs = Int(Self.seconds(ownerWindow) * 1000)
            let waited = try await runner.run(
                ["wait", "--session", session, "--for", "human-done", "--timeout-ms", String(waitMs), "--json"],
                standardInput: nil, timeout: ownerWindow + .seconds(30)
            )
            guard isCurrent(current) else { return }
            switch waited.exitCode {
            case BrowserHubExit.success:
                beginVerifying(generation: current)
            case BrowserHubExit.timeout, BrowserHubExit.humanRequired:
                // No hand-back within the window. browserctl 0.2.x reports it as human_required (7).
                finish(.expired, closeSession: true)
            default:
                finish(.failed("BrowserHub 인계 대기가 실패했습니다 (exit \(waited.exitCode))."), closeSession: true)
            }
        } catch is CancellationError {
            return
        } catch {
            guard isCurrent(current) else { return }
            finish(.failed("browserctl을 실행하지 못했습니다."), closeSession: true)
        }
    }

    private func beginVerifying(generation current: Int) {
        if Self.isVerifiedRunning(latestSnapshot) {
            finish(.ready, closeSession: true)
            return
        }
        phase = .verifying
        let window = verifyWindow
        verifyDeadline = Task { [weak self] in
            try? await Task.sleep(for: window)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, self.isCurrent(current), self.phase == .verifying else { return }
                self.finish(.failed("인계는 끝났지만 Mac Tailscale 노드가 연결되지 않았습니다. 다시 시도하세요."), closeSession: true)
            }
        }
    }

    private func isCurrent(_ value: Int) -> Bool { value == generation && phase.isActive }

    private func finish(_ outcome: BrowserHubLoginPhase, closeSession: Bool) {
        generation += 1
        flow?.cancel()
        flow = nil
        verifyDeadline?.cancel()
        verifyDeadline = nil
        openedLoginURL = nil
        phase = outcome
        guard closeSession else { return }
        let runner = self.runner
        let previous = pendingClose
        pendingClose = Task.detached {
            await previous?.value
            _ = try? await runner.run(["session", "close", "--session", Self.sessionName, "--json"],
                                      standardInput: nil, timeout: .seconds(30))
        }
    }

    private static func seconds(_ duration: Duration) -> TimeInterval {
        let parts = duration.components
        return TimeInterval(parts.seconds) + TimeInterval(parts.attoseconds) / 1e18
    }
}

/// Runs the installed `browserctl` with a deadline. Standard error is discarded, standard output is returned
/// to the caller only; neither is logged.
struct ProcessBrowserHubRunner: BrowserHubCommandRunning {
    let executableURL: URL?

    init(executableURL: URL? = ProcessBrowserHubRunner.locate()) {
        self.executableURL = executableURL
    }

    var executableAvailable: Bool { executableURL != nil }
    var executableDisplayPath: String { executableURL?.path ?? "browserctl" }

    /// Debug builds only: a user default naming a local BrowserHub build to use instead of the installed one.
    /// The executable receives the login link, so it must be a regular file owned by this user and writable by
    /// no one else. Release builds ignore the default.
    static let overrideDefaultsKey = "BrowserHubCtlPath"

    static func locate(defaults: UserDefaults = .standard) -> URL? {
        #if DEBUG
        if let override = defaults.string(forKey: overrideDefaultsKey) {
            return isTrustedOverride(override) ? URL(fileURLWithPath: override) : nil
        }
        #endif
        let home = FileManager.default.homeDirectoryForCurrentUser
        let candidates = [
            home.appendingPathComponent(".local/bin/browserctl"),
            URL(fileURLWithPath: "/opt/homebrew/bin/browserctl"),
            URL(fileURLWithPath: "/usr/local/bin/browserctl"),
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    static func isTrustedOverride(_ path: String) -> Bool {
        guard path.hasPrefix("/"), FileManager.default.isExecutableFile(atPath: path) else { return false }
        var info = stat()
        guard lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return false }
        return info.st_uid == getuid() && (info.st_mode & (S_IWGRP | S_IWOTH)) == 0
    }

    func run(_ arguments: [String], standardInput: Data?, timeout: Duration) async throws -> BrowserHubCommandResult {
        guard let executableURL else { throw CocoaError(.fileNoSuchFile) }
        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        environment.removeValue(forKey: "BROWSERHUB_SESSION")
        process.environment = environment
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let input = Pipe()
        process.standardInput = standardInput == nil ? FileHandle.nullDevice : input

        // The call ends when browserctl exits rather than at end of file, so a helper that kept the pipe open
        // could never stall Studio. Output is collected as it arrives.
        let collected = OutputBuffer()
        let reader = output.fileHandleForReading
        reader.readabilityHandler = { handle in collected.append(handle.availableData) }
        let exited = AsyncStream<Void>.makeStream()
        process.terminationHandler = { _ in
            exited.continuation.yield()
            exited.continuation.finish()
        }

        let box = ProcessBox(process)
        return try await withTaskCancellationHandler {
            try process.run()
            if let standardInput {
                try input.fileHandleForWriting.write(contentsOf: standardInput)
                try input.fileHandleForWriting.close()
            }
            let watchdog = Task.detached {
                try? await Task.sleep(for: timeout)
                if !Task.isCancelled { box.terminate() }
            }
            for await _ in exited.stream {}
            watchdog.cancel()
            reader.readabilityHandler = nil
            collected.append(Self.drainWithoutBlocking(reader.fileDescriptor))
            try? reader.close()
            try Task.checkCancellation()
            return BrowserHubCommandResult(exitCode: process.terminationStatus, standardOutput: collected.data)
        } onCancel: {
            box.terminate()
        }
    }

    /// Reads what is already in the pipe without waiting for more.
    private static func drainWithoutBlocking(_ descriptor: Int32) -> Data {
        let flags = fcntl(descriptor, F_GETFL)
        _ = fcntl(descriptor, F_SETFL, flags | O_NONBLOCK)
        var result = Data()
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while true {
            let count = buffer.withUnsafeMutableBytes { read(descriptor, $0.baseAddress, $0.count) }
            guard count > 0 else { break }
            result.append(contentsOf: buffer[0..<count])
        }
        return result
    }
}

private final class OutputBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = Data()
    func append(_ chunk: Data) {
        guard !chunk.isEmpty else { return }
        lock.withLock { storage.append(chunk) }
    }
    var data: Data { lock.withLock { storage } }
}

private final class ProcessBox: @unchecked Sendable {
    private let process: Process
    private let lock = NSLock()
    init(_ process: Process) { self.process = process }
    func terminate() {
        lock.lock()
        defer { lock.unlock() }
        if process.isRunning { process.terminate() }
    }
}
#endif

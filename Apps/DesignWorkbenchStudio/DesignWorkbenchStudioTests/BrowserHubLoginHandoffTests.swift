#if os(macOS)
import DesignWorkbenchSwiftailKit
import Foundation
import Testing
@testable import DesignWorkbenchStudio

/// A scripted browserctl. Records every call; `wait --for human-done` blocks until released or cancelled.
private final class FakeBrowserHub: BrowserHubCommandRunning, @unchecked Sendable {
    struct Call: Equatable {
        var arguments: [String]
        var standardInput: String?
    }

    private let lock = NSLock()
    private var recorded: [Call] = []
    private var waitContinuation: CheckedContinuation<Int32, Never>?
    private var pendingWaitExit: Int32?

    let executableAvailable: Bool
    let executableDisplayPath = "/fixture/bin/browserctl"
    var helpText = "USAGE: browserctl open [--session <session>] [--json] [<url>] [--url-stdin]"
    var openExit: Int32 = 0
    var requestExit: Int32 = 0

    init(executableAvailable: Bool = true) {
        self.executableAvailable = executableAvailable
    }

    var calls: [Call] { lock.withLock { recorded } }
    var subcommands: [String] { calls.map { $0.arguments.prefix(2).joined(separator: " ") } }
    var isWaiting: Bool { lock.withLock { waitContinuation != nil } }

    /// Ends the pending `wait --for human-done` with an exit code.
    func finishWait(_ exitCode: Int32) {
        lock.withLock {
            if let waitContinuation {
                waitContinuation.resume(returning: exitCode)
                self.waitContinuation = nil
            } else {
                pendingWaitExit = exitCode
            }
        }
    }

    func run(_ arguments: [String], standardInput: Data?, timeout: Duration) async throws -> BrowserHubCommandResult {
        lock.withLock {
            recorded.append(Call(arguments: arguments, standardInput: standardInput.map { String(decoding: $0, as: UTF8.self) }))
        }
        switch arguments.first {
        case "open" where arguments.contains("--help"):
            return .exit(0, helpText)
        case "open":
            return .exit(openExit, "{\"url\":\"redacted-by-test\"}")
        case "request-human":
            return .exit(requestExit)
        case "wait":
            let code: Int32 = await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    lock.withLock {
                        if let pending = pendingWaitExit {
                            pendingWaitExit = nil
                            continuation.resume(returning: pending)
                        } else {
                            waitContinuation = continuation
                        }
                    }
                }
            } onCancel: {
                self.finishWait(130)
            }
            try Task.checkCancellation()
            return .exit(code)
        default:
            return .exit(0)
        }
    }
}

@MainActor
private func eventually(_ condition: @MainActor () -> Bool, timeout: Duration = .seconds(3)) async -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now + timeout
    while clock.now < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

private let loginLink = URL(string: "https://login.example.test/a/fixture0123456789")!
private let replacedLink = URL(string: "https://login.example.test/a/fixtureREPLACED99")!

private func needsLogin(_ url: URL = loginLink) -> StudioTailnetSnapshot {
    StudioTailnetSnapshot(state: .needsLogin(url))
}

private let runningWithAddress = StudioTailnetSnapshot(state: .running, fqdn: "design-studio-mac.example.ts.net", peerCount: 1)

@Suite(.serialized) @MainActor
struct BrowserHubLoginHandoffTests {
    @Test func startsOnlyWhileTheNodeNeedsAnHTTPSLogin() {
        let handoff = BrowserHubLoginHandoff(runner: FakeBrowserHub())
        #expect(!handoff.canStart)
        handoff.noteSnapshot(runningWithAddress)
        #expect(!handoff.canStart)
        handoff.noteSnapshot(needsLogin(URL(string: "http://login.example.test/a/x")!))
        #expect(!handoff.canStart)
        handoff.noteSnapshot(needsLogin())
        #expect(handoff.canStart)
    }

    @Test func linkTravelsOnlyOnStandardInputAndHandBackThenNodeProofMakesItReady() async {
        let hub = FakeBrowserHub()
        let handoff = BrowserHubLoginHandoff(runner: hub)
        handoff.noteSnapshot(needsLogin())
        handoff.start()

        #expect(await eventually { hub.isWaiting })
        guard case .awaitingOwner = handoff.phase else {
            Issue.record("expected awaitingOwner, got \(handoff.phase)")
            return
        }
        #expect(hub.subcommands == ["open --help", "session close", "open --session", "request-human --session", "wait --session"])

        // The link is never an argument, and only `open --url-stdin` receives it.
        for call in hub.calls {
            #expect(!call.arguments.joined(separator: " ").contains("fixture0123456789"))
            #expect(!call.arguments.contains("takeover"))
            #expect(!call.arguments.contains("--headed"))
        }
        let open = hub.calls.first { $0.arguments.contains("--url-stdin") }
        #expect(open?.standardInput == loginLink.absoluteString + "\n")
        #expect(hub.calls.filter { $0.standardInput != nil }.count == 1)
        #expect(hub.calls.contains { $0.arguments == ["request-human", "--session", BrowserHubLoginHandoff.sessionName,
                                                       "--reason", BrowserHubLoginHandoff.humanReason, "--json"] })

        // The hand-back alone proves nothing: Studio waits for its own node.
        hub.finishWait(0)
        #expect(await eventually { handoff.phase == .verifying })
        handoff.noteSnapshot(StudioTailnetSnapshot(state: .running, fqdn: nil))
        #expect(handoff.phase == .verifying)
        handoff.noteSnapshot(runningWithAddress)
        #expect(handoff.phase == .ready)
        #expect(await eventually { hub.subcommands.last == "session close" })
    }

    @Test func nodeRunningBeforeTheHandBackEndsTheWaitAndClosesTheSession() async {
        let hub = FakeBrowserHub()
        let handoff = BrowserHubLoginHandoff(runner: hub)
        handoff.noteSnapshot(needsLogin())
        handoff.start()
        #expect(await eventually { hub.isWaiting })

        handoff.noteSnapshot(runningWithAddress)
        #expect(handoff.phase == .ready)
        #expect(await eventually { !hub.isWaiting && hub.subcommands.last == "session close" })
    }

    /// A real browserctl run showed that `wait --for human-done` ends a window without hand-back with exit 7.
    @Test(arguments: [BrowserHubExit.timeout, BrowserHubExit.humanRequired])
    func waitWithoutHandBackExpiresAndRetryOpensAFreshSession(exitCode: Int32) async {
        let hub = FakeBrowserHub()
        let handoff = BrowserHubLoginHandoff(runner: hub)
        handoff.noteSnapshot(needsLogin())
        handoff.start()
        #expect(await eventually { hub.isWaiting })
        hub.finishWait(exitCode)
        #expect(await eventually { handoff.phase == .expired })
        #expect(await eventually { hub.subcommands.last == "session close" })

        let before = hub.calls.count
        #expect(handoff.canStart)
        handoff.start()
        #expect(await eventually { hub.isWaiting })
        let retry = Array(hub.calls.dropFirst(before)).map { $0.arguments.prefix(2).joined(separator: " ") }
        #expect(retry == ["open --help", "session close", "open --session", "request-human --session", "wait --session"])
        handoff.cancel()
    }

    @Test func replacedLoginLinkExpiresTheStalePage() async {
        let hub = FakeBrowserHub()
        let handoff = BrowserHubLoginHandoff(runner: hub)
        handoff.noteSnapshot(needsLogin())
        handoff.start()
        #expect(await eventually { hub.isWaiting })
        handoff.noteSnapshot(needsLogin(replacedLink))
        #expect(handoff.phase == .expired)
        #expect(await eventually { !hub.isWaiting && hub.subcommands.last == "session close" })
    }

    @Test func cancelStopsTheWaitAndClosesTheSession() async {
        let hub = FakeBrowserHub()
        let handoff = BrowserHubLoginHandoff(runner: hub)
        handoff.noteSnapshot(needsLogin())
        handoff.start()
        #expect(await eventually { hub.isWaiting })
        handoff.cancel()
        #expect(handoff.phase == .cancelled)
        #expect(await eventually { !hub.isWaiting && hub.subcommands.last == "session close" })
        // A late node change does not revive a cancelled hand-off.
        handoff.noteSnapshot(runningWithAddress)
        #expect(handoff.phase == .cancelled)
    }

    @Test func browserctlWithoutURLStdinIsRefusedWithoutOpeningAnything() async {
        let hub = FakeBrowserHub()
        hub.helpText = "USAGE: browserctl open [--session <session>] [--json] <url>"
        let handoff = BrowserHubLoginHandoff(runner: hub)
        handoff.noteSnapshot(needsLogin())
        handoff.start()
        #expect(await eventually {
            if case .unavailable = handoff.phase { return true }
            return false
        })
        #expect(hub.subcommands == ["open --help"])
        #expect(hub.calls.allSatisfy { $0.standardInput == nil })
    }

    @Test func missingBrowserctlIsUnavailable() {
        let hub = FakeBrowserHub(executableAvailable: false)
        let handoff = BrowserHubLoginHandoff(runner: hub)
        handoff.noteSnapshot(needsLogin())
        handoff.start()
        guard case .unavailable = handoff.phase else {
            Issue.record("expected unavailable, got \(handoff.phase)")
            return
        }
        #expect(hub.calls.isEmpty)
    }

    @Test func handBackWithoutARunningNodeFailsAfterTheVerifyWindow() async {
        let hub = FakeBrowserHub()
        let handoff = BrowserHubLoginHandoff(runner: hub, verifyWindow: .milliseconds(100))
        handoff.noteSnapshot(needsLogin())
        handoff.start()
        #expect(await eventually { hub.isWaiting })
        hub.finishWait(0)
        #expect(await eventually {
            if case .failed = handoff.phase { return true }
            return false
        })
    }

    @Test func machineAuthAfterHandBackIsNotReady() async {
        let hub = FakeBrowserHub()
        let handoff = BrowserHubLoginHandoff(runner: hub)
        handoff.noteSnapshot(needsLogin())
        handoff.start()
        #expect(await eventually { hub.isWaiting })
        hub.finishWait(0)
        #expect(await eventually { handoff.phase == .verifying })
        handoff.noteSnapshot(StudioTailnetSnapshot(state: .needsMachineAuth))
        guard case .failed = handoff.phase else {
            Issue.record("expected failed, got \(handoff.phase)")
            return
        }
    }

    /// BrowserHub exits 7 from `open` when it found a human check on the page and already asked for a person.
    @Test func openThatFoundAHumanCheckStillWaitsForTheOwner() async {
        let hub = FakeBrowserHub()
        hub.openExit = BrowserHubExit.humanRequired
        let handoff = BrowserHubLoginHandoff(runner: hub, browserHubHome: nil)
        handoff.noteSnapshot(needsLogin())
        handoff.start()
        #expect(await eventually { hub.isWaiting })
        #expect(hub.subcommands.contains("request-human --session"))
        #expect(handoff.ownerTakeoverCommand == "/fixture/bin/browserctl tui --session design-studio-tailscale --takeover")
        let isolated = BrowserHubLoginHandoff(runner: hub, browserHubHome: "/Users/me/.bh studio")
        #expect(isolated.ownerTakeoverCommand
            == "BROWSERHUB_HOME='/Users/me/.bh studio' /fixture/bin/browserctl tui --session design-studio-tailscale --takeover")
        handoff.cancel()
    }

    @Test func overrideMustBeAnOwnedRegularFileNotWritableByOthers() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let tool = dir.appendingPathComponent("browserctl")
        try Data("#!/bin/sh\n".utf8).write(to: tool)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        #expect(ProcessBrowserHubRunner.isTrustedOverride(tool.path))
        try FileManager.default.setAttributes([.posixPermissions: 0o777], ofItemAtPath: tool.path)
        #expect(!ProcessBrowserHubRunner.isTrustedOverride(tool.path))
        #expect(!ProcessBrowserHubRunner.isTrustedOverride("relative/browserctl"))
        let link = dir.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: tool)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        #expect(!ProcessBrowserHubRunner.isTrustedOverride(link.path))
    }

    @Test func cancelThenRetryWaitsForTheEarlierClose() async {
        let hub = FakeBrowserHub()
        let handoff = BrowserHubLoginHandoff(runner: hub)
        handoff.noteSnapshot(needsLogin())
        handoff.start()
        #expect(await eventually { hub.isWaiting })
        handoff.cancel()
        handoff.start()
        #expect(await eventually { hub.isWaiting })
        let names = hub.subcommands
        let lastOpen = names.lastIndex(of: "open --session") ?? 0
        let closes = names.indices.filter { names[$0] == "session close" }
        // Every close was sent before the fresh session opened.
        #expect(closes.allSatisfy { $0 < lastOpen })
        handoff.cancel()
    }

    @Test func failedOpenClosesTheSessionAndNeverAsksForAPerson() async {
        let hub = FakeBrowserHub()
        hub.openExit = 5
        let handoff = BrowserHubLoginHandoff(runner: hub)
        handoff.noteSnapshot(needsLogin())
        handoff.start()
        #expect(await eventually {
            if case .failed = handoff.phase { return true }
            return false
        })
        #expect(!hub.subcommands.contains("request-human --session"))
        #expect(await eventually { hub.subcommands.last == "session close" })
    }
}
#endif

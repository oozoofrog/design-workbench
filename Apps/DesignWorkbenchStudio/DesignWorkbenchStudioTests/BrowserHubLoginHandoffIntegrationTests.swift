#if os(macOS)
import DesignWorkbenchSwiftailKit
import Foundation
import Testing
@testable import DesignWorkbenchStudio

/// Opt-in: drives the real `ProcessBrowserHubRunner` against a real browserctl and a local fixture page.
/// Set DW_BROWSERHUB_E2E_CTL (browserctl path), DW_BROWSERHUB_E2E_URL (local fixture URL) and BROWSERHUB_HOME
/// (an isolated, short path). Skipped otherwise. The person is simulated with takeover and handback on the
/// fixture page only.
private let integrationEnvironment = ProcessInfo.processInfo.environment
private let integrationEnabled = integrationEnvironment["DW_BROWSERHUB_E2E_CTL"] != nil
    && integrationEnvironment["DW_BROWSERHUB_E2E_URL"] != nil && integrationEnvironment["BROWSERHUB_HOME"] != nil

@Suite(.serialized) @MainActor
struct BrowserHubLoginHandoffIntegrationTests {
    @Test(.enabled(if: integrationEnabled))
    func realBrowserctlExpiresThenHandBackAndNodeProofMakeItReady() async throws {
        let ctlPath = try #require(integrationEnvironment["DW_BROWSERHUB_E2E_CTL"])
        let linkText = try #require(integrationEnvironment["DW_BROWSERHUB_E2E_URL"])
        let ctl = URL(fileURLWithPath: ctlPath)
        let link = try #require(URL(string: linkText))
        let runner = ProcessBrowserHubRunner(executableURL: ctl)
        // The fixture is plain HTTP on loopback; production accepts HTTPS only.
        let loopbackOnly: @Sendable (URL) -> Bool = { $0.scheme == "http" && $0.host == "127.0.0.1" }
        let handoff = BrowserHubLoginHandoff(runner: runner, ownerWindow: .seconds(3), verifyWindow: .seconds(20),
                                             acceptsLoginURL: loopbackOnly)
        handoff.noteSnapshot(StudioTailnetSnapshot(state: .needsLogin(link)))

        // Nobody comes: the wait ends and the hand-off expires.
        handoff.start()
        #expect(await poll(.seconds(90)) { handoff.phase == .expired }, "phase: \(handoff.phase)")

        // Retry, then a simulated owner takes over and hands back on the fixture page.
        let long = BrowserHubLoginHandoff(runner: runner, ownerWindow: .seconds(60), verifyWindow: .seconds(20),
                                          acceptsLoginURL: loopbackOnly)
        long.noteSnapshot(StudioTailnetSnapshot(state: .needsLogin(link)))
        long.start()
        #expect(await poll(.seconds(90)) {
            if case .awaitingOwner = long.phase { return true }
            return false
        }, "phase: \(long.phase)")
        try await Task.sleep(for: .seconds(1))
        let session = BrowserHubLoginHandoff.sessionName
        let took = try await runner.run(["takeover", "--session", session, "--owner", "fixtureowner"],
                                        standardInput: nil, timeout: .seconds(30))
        #expect(took.exitCode == 0)
        let back = try await runner.run(["handback", "--session", session, "--owner", "fixtureowner"],
                                        standardInput: nil, timeout: .seconds(30))
        #expect(back.exitCode == 0)
        #expect(await poll(.seconds(30)) { long.phase == .verifying }, "phase: \(long.phase)")
        long.noteSnapshot(StudioTailnetSnapshot(state: .running, fqdn: "fixture-mac.example.ts.net"))
        #expect(long.phase == .ready)

        // The session is closed after ready.
        var closed = false
        for _ in 0..<50 {
            let list = try await runner.run(["session", "list", "--json"], standardInput: nil, timeout: .seconds(30))
            if !String(decoding: list.standardOutput, as: UTF8.self).contains(session) { closed = true; break }
            try await Task.sleep(for: .milliseconds(200))
        }
        #expect(closed)
    }

    private func poll(_ timeout: Duration, _ condition: @MainActor () -> Bool) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while clock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }
}
#endif

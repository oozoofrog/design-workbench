import Foundation
import Testing
@testable import DesignWorkbenchCore

/// Every test uses a fake home and a temporary root, and passes an environment that demands temporary storage,
/// so nothing here can reach the live `~/Library/Application Support`.
@Suite("pairing CLI (temporary storage only)")
struct RemotePairCLITests {
    let home: URL
    let root: URL
    let env: [String: String]

    init() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("dw-pair-cli-\(UUID().uuidString)", isDirectory: true)
        home = base.appendingPathComponent("home", isDirectory: true)
        root = base.appendingPathComponent("pair", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        env = [RemotePairCLI.requireTempStorageKey: "1", RemotePairCLI.rootOverrideKey: root.path]
        #expect(!root.path.hasPrefix(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support").path))
    }

    private func run(_ args: [String]) throws -> [String] {
        try RemotePairCLI.run(args, root: root, environment: env, home: home)
    }

    @Test func liveFolderIsRefusedWhenTempStorageIsRequired() throws {
        // No override: the live folder (under the fake home) would be used, and is refused.
        #expect(throws: RemotePairCLI.Failure.self) {
            _ = try RemotePairCLI.resolveRoot(environment: [RemotePairCLI.requireTempStorageKey: "1"], home: home)
        }
        // XCTest's own variables count as "under test".
        #expect(throws: RemotePairCLI.Failure.self) {
            _ = try RemotePairCLI.resolveRoot(environment: ["XCTestConfigurationFilePath": "/x"], home: home)
        }
        // An override that points back into Application Support is refused too.
        let sneaky = home.appendingPathComponent("Library/Application Support/elsewhere").path
        #expect(throws: RemotePairCLI.Failure.self) {
            _ = try RemotePairCLI.resolveRoot(environment: [RemotePairCLI.requireTempStorageKey: "1", RemotePairCLI.rootOverrideKey: sneaky], home: home)
        }
        #expect(throws: RemotePairCLI.Failure.self) {
            _ = try RemotePairCLI.run(["remote-open"], root: RemotePairCLI.liveRoot(home: home), environment: env, home: home)
        }
        #expect(!FileManager.default.fileExists(atPath: home.appendingPathComponent("Library").path))
        // The real user's live folder is never what a guarded run resolves to.
        #expect(throws: RemotePairCLI.Failure.self) {
            _ = try RemotePairCLI.resolveRoot(environment: [RemotePairCLI.requireTempStorageKey: "1"])
        }
        #expect(try RemotePairCLI.resolveRoot(environment: env, home: home) == root)
        // Outside tests, without the flag, the default is the app's folder.
        #expect(try RemotePairCLI.resolveRoot(environment: [:], home: home) == RemotePairCLI.liveRoot(home: home))
    }

    @Test func narrowingCommandsWritePrivateFilesInTheTempRoot() throws {
        let realCommands = RemotePairCLI.liveRoot().appendingPathComponent("commands")
        let before = (try? FileManager.default.contentsOfDirectory(atPath: realCommands.path)) ?? []

        _ = try run(["remote-open"])
        _ = try run(["cancel"])
        let commands = root.appendingPathComponent("commands")
        let files = try FileManager.default.contentsOfDirectory(atPath: commands.path).sorted()
        #expect(files.count == 2)
        let dirMode = try FileManager.default.attributesOfItem(atPath: commands.path)[.posixPermissions] as? Int
        #expect(dirMode == 0o700)
        var seen: [String] = []
        for file in files {
            let url = commands.appendingPathComponent(file)
            #expect(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int == 0o600)
            let object = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: String])
            #expect(object.keys.sorted() == ["command"])
            seen.append(object["command"] ?? "")
        }
        #expect(Set(seen) == ["remote-open", "cancel"])

        let after = (try? FileManager.default.contentsOfDirectory(atPath: realCommands.path)) ?? []
        #expect(after == before)
    }

    @Test func setupAsksTheOwnerWithoutAcceptingAnApproverFromTheCLI() throws {
        _ = try run(["request-setup"])
        let directory = root.appendingPathComponent("commands")
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        #expect(files.count == 1)
        let object = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: files[0])) as? [String: Any])
        #expect(object.keys.sorted() == ["command", "issuedAt"])
        #expect(object["command"] as? String == "request-setup")
        #expect(object["issuedAt"] is Double)
    }

    @Test func approvingRevokingAndSettingsAreNotAvailable() throws {
        for verb in ["approve", "allow", "accept", "approve-session", "revoke", "remove", "enable", "disable", "recover", "settings", "bogus"] {
            #expect(throws: RemotePairCLI.Failure.self) { _ = try run([verb]) }
        }
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("commands").path))
    }

    @Test func statusReadsOnlyTheTempRoot() throws {
        #expect(throws: RemotePairCLI.Failure.self) { _ = try run(["status"]) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let status: [String: Any] = [
            "nodeState": "running",
            "remotePairing": [
                "remoteApprovalEnabled": true, "approverName": "Phone", "listening": true,
                "window": ["expiresAt": "soon", "requestCount": 1],
                "recovery": ["present": true],
            ],
        ]
        try JSONSerialization.data(withJSONObject: status).write(to: root.appendingPathComponent("status.json"))
        let lines = try run([])
        #expect(lines.contains("Remote approval: on (approver: Phone)"))
        #expect(lines.contains("Recovery kit: present"))
        #expect(try run(["status", "--json"]).count == 1)
    }
}

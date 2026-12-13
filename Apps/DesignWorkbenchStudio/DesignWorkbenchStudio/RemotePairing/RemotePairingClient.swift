import CryptoKit
import DesignWorkbenchSwiftailKit
import Foundation
import Security

// MARK: - App key (proves that the claimant is the device that asked)

protocol RemotePairAppKey: Sendable {
    var publicKeyX963: Data { get }
    func sign(_ message: Data) throws -> Data
}

struct SoftwareRemotePairAppKey: RemotePairAppKey {
    let key: P256.Signing.PrivateKey
    init(_ key: P256.Signing.PrivateKey = P256.Signing.PrivateKey()) { self.key = key }
    var publicKeyX963: Data { key.publicKey.x963Representation }
    func sign(_ message: Data) throws -> Data { try key.signature(for: message).derRepresentation }
}

struct SecureEnclaveRemotePairAppKey: RemotePairAppKey {
    let key: SecureEnclave.P256.Signing.PrivateKey
    var publicKeyX963: Data { key.publicKey.x963Representation }
    func sign(_ message: Data) throws -> Data { try key.signature(for: message).derRepresentation }
}

/// One P-256 key per install, in the Secure Enclave where available. The Keychain keeps only the enclave's
/// wrapped handle (or, on a simulator, the software key), this device only.
enum RemotePairAppKeyStore {
    static let service = "dev.oozoofrog.DesignWorkbenchStudio.remote-pair-app-key"

    static func loadOrCreate() -> (any RemotePairAppKey)? {
        if let data = read() {
            if SecureEnclave.isAvailable, let key = try? SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: data) {
                return SecureEnclaveRemotePairAppKey(key: key)
            }
            if let key = try? P256.Signing.PrivateKey(rawRepresentation: data) {
                return SoftwareRemotePairAppKey(key)
            }
        }
        if SecureEnclave.isAvailable, let key = try? SecureEnclave.P256.Signing.PrivateKey() {
            guard write(key.dataRepresentation) else { return nil }
            return SecureEnclaveRemotePairAppKey(key: key)
        }
        let key = P256.Signing.PrivateKey()
        guard write(key.rawRepresentation) else { return nil }
        return SoftwareRemotePairAppKey(key)
    }

    private static var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "default"]
    }

    private static func read() -> Data? {
        var q = query
        q[kSecReturnData] = true
        q[kSecMatchLimit] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess else { return nil }
        return item as? Data
    }

    private static func write(_ data: Data) -> Bool {
        SecItemDelete(query as CFDictionary)
        var attrs = query
        attrs[kSecValueData] = data
        attrs[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(attrs as CFDictionary, nil) == errSecSuccess
    }
}

// MARK: - Requester side of the protocol

enum RemotePairClientError: Error, Equatable {
    case status(RemotePairStatus)
    case hostProofInvalid
    case wire(String)

    var userMessage: String {
        switch self {
        case .status(let status): RemotePairText.outcome(status)
        case .hostProofInvalid: "이 Mac이 복구 키트를 만든 Mac인지 확인하지 못했습니다. 연결하지 않았습니다."
        case .wire: "Mac과 연결이 끊겼습니다. 승인된 것이 아닙니다. 다시 시도하세요."
        }
    }
}

struct RemotePairRequestOutcome: Sendable, Equatable {
    var requestID: String
    var confirmationCode: String
    var expiresAt: Date
    var macName: String
    var hostStableID: String
}

/// The requesting device's half. `peer` describes the Mac on this connection, from this node's netmap.
enum RemotePairClientProtocol {
    static func request(
        io: RemotePairFrameIO, peer: StudioRemotePeerIdentity, windowID: String,
        appKey: any RemotePairAppKey, deviceName: String, expectedHostStableID: String? = nil
    ) async throws(RemotePairClientError) -> RemotePairRequestOutcome {
        // The link names the Mac's node; anything else at that address gets nothing from this device.
        if let expectedHostStableID, peer.stableID != expectedHostStableID { throw .status(.identityMismatch) }
        let nonceJ = RemotePairCrypto.randomBytes()
        let commitJ = RemotePairCrypto.commit(label: RemotePairConstants.labelCommitRequester, nonce: nonceJ)
        var hello = RemotePairMessage(type: "hello")
        hello.op = .request
        hello.windowID = windowID
        hello.commit = commitJ
        hello.appPublicKey = appKey.publicKeyX963
        hello.deviceName = deviceName
        do {
            try await io.send(hello)
            let challenge = try await receive(io, "challenge")
            guard let commitH = challenge.commit, commitH.count == 32, let hostID = challenge.hostID, !hostID.isEmpty else {
                throw RemotePairClientError.status(.protocolError)
            }
            var reveal = RemotePairMessage(type: "reveal")
            reveal.nonce = nonceJ
            reveal.signature = try appKey.sign(RemotePairCrypto.keyProofMessage(
                commitRequester: commitJ, commitHost: commitH, nonceRequester: nonceJ,
                requesterStableID: peer.localStableID, hostStableID: peer.stableID, windowID: windowID
            ))
            try await io.send(reveal)
            let hostReveal = try await receive(io, "reveal")
            guard let nonceH = hostReveal.nonce, nonceH.count == 32,
                  RemotePairCrypto.constantTimeEqual(RemotePairCrypto.commit(label: RemotePairConstants.labelCommitHost, nonce: nonceH), commitH),
                  let requestID = hostReveal.requestID, let expiresAt = hostReveal.expiresAt else {
                throw RemotePairClientError.status(.protocolError)
            }
            let transcript = RemotePairCrypto.Transcript(
                commitRequester: commitJ, commitHost: commitH, nonceRequester: nonceJ, nonceHost: nonceH,
                appPublicKey: appKey.publicKeyX963, requesterStableID: peer.localStableID, hostStableID: peer.stableID,
                hostID: hostID,
                windowID: windowID
            )
            return RemotePairRequestOutcome(
                requestID: requestID, confirmationCode: transcript.confirmationCode, expiresAt: expiresAt,
                macName: PairingDeviceNameSanitizer.sanitize(hostReveal.macName ?? "", fallback: "Mac"),
                hostStableID: peer.stableID
            )
        } catch let error as RemotePairClientError {
            throw error
        } catch {
            throw map(error)
        }
    }

    /// Claims (or cancels) a request. Returns the status and, only for `.approved`, the offer link.
    static func claim(
        io: RemotePairFrameIO, peer: StudioRemotePeerIdentity, requestID: String, expectedHostStableID: String,
        appKey: any RemotePairAppKey, op: RemotePairOp = .claim
    ) async throws(RemotePairClientError) -> (status: RemotePairStatus, offerLink: String?) {
        guard peer.stableID == expectedHostStableID else { throw .status(.identityMismatch) }
        var hello = RemotePairMessage(type: "hello")
        hello.op = op
        hello.requestID = requestID
        hello.appPublicKey = appKey.publicKeyX963
        do {
            try await io.send(hello)
            let challenge = try await receive(io, "challenge")
            guard let nonce = challenge.nonce, nonce.count == 32 else { throw RemotePairClientError.status(.protocolError) }
            var proof = RemotePairMessage(type: "proof")
            proof.signature = try appKey.sign(RemotePairCrypto.claimMessage(
                requestID: requestID, nonce: nonce, requesterStableID: peer.localStableID, hostStableID: peer.stableID, op: op
            ))
            try await io.send(proof)
            let result = try await receive(io, "result")
            guard let status = result.status else { throw RemotePairClientError.status(.protocolError) }
            if status == .approved {
                guard let link = result.offerLink, !link.isEmpty else { throw RemotePairClientError.status(.protocolError) }
                return (status, link)
            }
            return (status, nil)
        } catch let error as RemotePairClientError {
            throw error
        } catch {
            throw map(error)
        }
    }

    /// Proves a recovery code without sending it, checks that the Mac knows the same code, returns the offer link.
    static func recover(
        io: RemotePairFrameIO, peer: StudioRemotePeerIdentity, code: String, appKey: any RemotePairAppKey, deviceName: String,
        expectedHostStableID: String? = nil
    ) async throws(RemotePairClientError) -> String {
        // A kit QR pins the Mac's node: check this node's netmap answer before proving anything.
        if let expectedHostStableID, peer.stableID != expectedHostStableID { throw .status(.identityMismatch) }
        let nonceJ = RemotePairCrypto.randomBytes()
        let commitJ = RemotePairCrypto.commit(label: RemotePairConstants.labelCommitRequester, nonce: nonceJ)
        var hello = RemotePairMessage(type: "hello")
        hello.op = .recover
        hello.commit = commitJ
        hello.appPublicKey = appKey.publicKeyX963
        hello.deviceName = deviceName
        do {
            try await io.send(hello)
            let challenge = try await receive(io, "challenge")
            guard let commitH = challenge.commit, commitH.count == 32, let salt = challenge.kitSalt, !salt.isEmpty,
                  let hostID = challenge.hostID, !hostID.isEmpty else {
                throw RemotePairClientError.status(.protocolError)
            }
            var reveal = RemotePairMessage(type: "reveal")
            reveal.nonce = nonceJ
            try await io.send(reveal)
            let hostReveal = try await receive(io, "reveal")
            guard let nonceH = hostReveal.nonce, nonceH.count == 32,
                  RemotePairCrypto.constantTimeEqual(RemotePairCrypto.commit(label: RemotePairConstants.labelCommitHost, nonce: nonceH), commitH) else {
                throw RemotePairClientError.status(.protocolError)
            }
            let transcript = RemotePairCrypto.Transcript(
                commitRequester: commitJ, commitHost: commitH, nonceRequester: nonceJ, nonceHost: nonceH,
                appPublicKey: appKey.publicKeyX963, requesterStableID: peer.localStableID, hostStableID: peer.stableID,
                hostID: hostID,
                windowID: RemotePairConstants.recoverWindowID
            ).bytes
            // Typed codes may carry dashes, spaces or lower case; the verifier is over the canonical form.
            guard let canonical = RecoveryCodeFormat.normalize(code) else { throw RemotePairClientError.status(.recoveryRejected) }
            let verifier = RemotePairCrypto.recoveryVerifier(code: canonical, salt: salt)
            var proof = RemotePairMessage(type: "proof")
            proof.proof = RemotePairCrypto.recoveryProof(verifier: verifier, label: RemotePairConstants.labelRecoveryClient, transcript: transcript)
            try await io.send(proof)
            let result = try await receive(io, "result")
            guard result.status == .approved, let hostProof = result.proof, let link = result.offerLink else {
                throw RemotePairClientError.status(result.status ?? .protocolError)
            }
            let expected = RemotePairCrypto.recoveryProof(verifier: verifier, label: RemotePairConstants.labelRecoveryHost, transcript: transcript)
            guard RemotePairCrypto.constantTimeEqual(expected, hostProof) else { throw RemotePairClientError.hostProofInvalid }
            return link
        } catch let error as RemotePairClientError {
            throw error
        } catch {
            throw map(error)
        }
    }

    private static func receive(_ io: RemotePairFrameIO, _ type: String) async throws -> RemotePairMessage {
        do {
            return try await io.receive(expecting: type)
        } catch RemotePairWireError.unexpected(let code) {
            throw RemotePairClientError.status(RemotePairStatus(rawValue: code) ?? .protocolError)
        }
    }

    private static func map(_ error: any Error) -> RemotePairClientError {
        if let wire = error as? RemotePairWireError {
            return .wire(String(describing: wire))
        }
        return .wire(error.localizedDescription)
    }
}

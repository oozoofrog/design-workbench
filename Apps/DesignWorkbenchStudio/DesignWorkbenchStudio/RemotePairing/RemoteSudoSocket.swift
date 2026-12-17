#if os(macOS)
import Foundation
import Darwin
import Security

enum RemotePairConsentError: Error, Equatable, Sendable {
    /// RemoteSudo is not running, refused the caller, or the channel failed: never an approval.
    case unavailable(String)
    case untrustedServer(String)
    case timedOut
    case denied(code: String)
    case invalidResponse(String)
    case cancelled
}

/// Caller-scoped local IPC. Only the verified RemoteSudo process may return an approval.
struct RemoteSudoSocket: Sendable {
    static let serverRequirement =
        #"identifier "dev.oozoofrog.RemoteSudoMac" and anchor apple generic"#
        + #" and certificate leaf[subject.OU] = "HY47J4787Q""#
    static let maxPayload = 2_097_152

    var socketPath: String
    var verifiesServer: Bool
    var timeoutSeconds: Int

    func exchange<Request: Encodable, Response: Decodable>(_ request: Request) async throws(RemotePairConsentError) -> Response {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let payload = try? encoder.encode(request) else { throw .invalidResponse("cannot encode the request") }
        let path = socketPath
        let verifies = verifiesServer
        let timeout = timeoutSeconds
        let holder = SocketHolder()
        let result: Result<Data, RemotePairConsentError> = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                // The answer waits for a person, so the blocking socket runs off the cooperative pool.
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(returning: Self.roundTrip(payload, path: path, verifies: verifies, timeout: timeout, holder: holder))
                }
            }
        } onCancel: {
            // Closing the socket makes RemoteSudo cancel the pending approval (client disconnect).
            holder.shutdown()
        }
        if Task.isCancelled { throw .cancelled }
        let data = try result.get()
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let response = try? decoder.decode(Response.self, from: data) else {
            throw .invalidResponse("RemoteSudo sent JSON this version cannot read")
        }
        return response
    }

    final class SocketHolder: @unchecked Sendable {
        private let lock = NSLock()
        private var descriptor: Int32 = -1
        private var cancelled = false

        func set(_ fd: Int32) -> Bool {
            lock.withLock {
                guard !cancelled else { return false }
                descriptor = fd
                return true
            }
        }

        func shutdown() {
            lock.withLock {
                cancelled = true
                if descriptor >= 0 { Darwin.shutdown(descriptor, SHUT_RDWR) }
            }
        }

        func clear() { lock.withLock { descriptor = -1 } }
    }

    private static func roundTrip(_ payload: Data, path: String, verifies: Bool, timeout: Int, holder: SocketHolder) -> Result<Data, RemotePairConsentError> {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return .failure(.unavailable("socket path too long")) }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return .failure(.unavailable("cannot create a socket")) }
        defer {
            holder.clear()
            close(fd)
        }
        guard holder.set(fd) else { return .failure(.cancelled) }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: timeout, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else { return .failure(.unavailable("RemoteSudo is not running")) }
        if verifies, let problem = verifyServer(fd) { return .failure(.untrustedServer(problem)) }
        var framed = withUnsafeBytes(of: UInt32(payload.count).bigEndian) { Data($0) }
        framed.append(payload)
        guard writeAll(fd, framed) else { return .failure(.unavailable("lost the connection to RemoteSudo")) }
        switch readExactly(fd, 4) {
        case .failure(let error): return .failure(error)
        case .success(let header):
            let length = header.reduce(0) { $0 << 8 | Int($1) }
            guard length > 0, length <= maxPayload else { return .failure(.invalidResponse("response too large")) }
            return readExactly(fd, length)
        }
    }

    /// Nil when the peer is this user's RemoteSudo app signed by the owner's team; otherwise the reason.
    static func verifyServer(_ fd: Int32) -> String? {
        var credentials = xucred()
        var length = socklen_t(MemoryLayout<xucred>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERCRED, &credentials, &length) == 0, credentials.cr_uid == getuid() else {
            return "the socket's server runs as another user"
        }
        var token = audit_token_t()
        length = socklen_t(MemoryLayout<audit_token_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &length) == 0 else {
            return "cannot read the server's audit token"
        }
        let attributes = [kSecGuestAttributeAudit as String: withUnsafeBytes(of: &token) { Data($0) }]
        var code: SecCode?
        var requirement: SecRequirement?
        guard SecCodeCopyGuestWithAttributes(nil, attributes as CFDictionary, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(serverRequirement as CFString, [], &requirement) == errSecSuccess, let requirement,
              SecCodeCheckValidity(code, [], requirement) == errSecSuccess else {
            return "the socket's server is not the signed RemoteSudo app"
        }
        return nil
    }

    private static func writeAll(_ fd: Int32, _ data: Data) -> Bool {
        var offset = 0
        while offset < data.count {
            let n = data.withUnsafeBytes { buffer in
                buffer.baseAddress.map { Darwin.write(fd, $0 + offset, buffer.count - offset) } ?? -1
            }
            if n < 0, errno == EINTR { continue }
            guard n > 0 else { return false }
            offset += n
        }
        return true
    }

    private static func readExactly(_ fd: Int32, _ count: Int) -> Result<Data, RemotePairConsentError> {
        var data = Data(count: count)
        var offset = 0
        while offset < count {
            let n = data.withUnsafeMutableBytes { buffer in
                buffer.baseAddress.map { read(fd, $0 + offset, count - offset) } ?? -1
            }
            if n < 0, errno == EINTR { continue }
            if n < 0, errno == EAGAIN { return .failure(.timedOut) }
            guard n > 0 else { return .failure(.unavailable("RemoteSudo closed the connection")) }
            offset += n
        }
        return .success(data)
    }
}
#endif

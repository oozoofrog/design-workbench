#if os(macOS)
import CryptoKit
import Dispatch
import Foundation
import Network
import Security
import Swiftail
import SwiftailBase
import SwiftailCertificates
import SwiftailLoopback

private struct BridgeCLIOptions: Sendable {
    let upstreamHost: String
    let upstreamPort: UInt16
    let hostname: String
    let authKey: String?
}

private enum CLIParseResult: Sendable {
    case help
    case run(BridgeCLIOptions)
}

private enum BridgeError: LocalizedError {
    case invalidArguments(String)
    case stateDirectory(String)

    var errorDescription: String? {
        switch self {
        case .invalidArguments(let msg): return msg
        case .stateDirectory(let msg): return msg
        }
    }
}

private func emitJSONLine(_ object: [String: String]) {
    guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else {
        return
    }
    var line = data
    line.append(0x0A)
    FileHandle.standardOutput.write(line)
}

private func printHelp() {
    let help = """
    design-workbench-swiftail — Tailnet HTTPS loopback reverse-proxy bridge for design-workbench

    Usage:
      design-workbench-swiftail --upstream http://127.0.0.1:<port> [--hostname <name>] [--auth-key <key>]

    Options:
      --upstream <url>     Required local loopback HTTP origin (http://127.0.0.1:<port>)
      --hostname <name>    Tailnet machine hostname (default: design-workbench-mac)
      --auth-key <key>     Optional Tailscale auth key (falls back to TS_AUTHKEY env)
      --help, -h           Show this help message
    """
    print(help)
}

private func parseArguments(_ args: [String]) throws -> CLIParseResult {
    var upstreamRaw: String?
    var hostname = "design-workbench-mac"
    var authKey = ProcessInfo.processInfo.environment["TS_AUTHKEY"]

    var idx = 1
    while idx < args.count {
        let arg = args[idx]
        switch arg {
        case "--help", "-h":
            return .help
        case "--upstream":
            guard idx + 1 < args.count else {
                throw BridgeError.invalidArguments("Missing value for --upstream")
            }
            upstreamRaw = args[idx + 1]
            idx += 2
        case "--hostname":
            guard idx + 1 < args.count else {
                throw BridgeError.invalidArguments("Missing value for --hostname")
            }
            hostname = args[idx + 1].trimmingCharacters(in: .whitespacesAndNewlines)
            idx += 2
        case "--auth-key":
            guard idx + 1 < args.count else {
                throw BridgeError.invalidArguments("Missing value for --auth-key")
            }
            authKey = args[idx + 1]
            idx += 2
        default:
            throw BridgeError.invalidArguments("Unknown argument: \(arg)")
        }
    }

    guard let upstreamRaw, let upstreamURL = URL(string: upstreamRaw),
          upstreamURL.scheme?.lowercased() == "http",
          let host = upstreamURL.host?.lowercased(),
          host == "127.0.0.1" || host == "localhost",
          let portInt = upstreamURL.port,
          let port = UInt16(exactly: portInt), port > 0
    else {
        throw BridgeError.invalidArguments("Expected --upstream http://127.0.0.1:<port>")
    }

    guard !hostname.isEmpty else {
        throw BridgeError.invalidArguments("--hostname cannot be empty")
    }

    let cleanedAuthKey = authKey?.trimmingCharacters(in: .whitespacesAndNewlines)
    return .run(BridgeCLIOptions(
        upstreamHost: host,
        upstreamPort: port,
        hostname: hostname,
        authKey: (cleanedAuthKey?.isEmpty == false) ? cleanedAuthKey : nil
    ))
}

/// Persists Tailnet node keys and ACME certs in the Login Keychain and materializes them with 0700/0600 permissions while running.
private enum SwiftailKeychainStore {
    private static let service = "dev.oozoofrog.design-workbench.swiftail"

    static func directory(for hostname: String) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("design-workbench", isDirectory: true)
            .appendingPathComponent("swiftail", isDirectory: true)
            .appendingPathComponent(hostname, isDirectory: true)
    }

    private static func query(for hostname: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: hostname,
        ]
    }

    private static func collectFiles(in directory: URL) -> [String: Data] {
        var result: [String: Data] = [:]
        let root = directory.resolvingSymlinksInPath().path
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey]
        ) else {
            return result
        }
        for case let url as URL in enumerator {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                  let data = try? Data(contentsOf: url)
            else { continue }
            let resolved = url.resolvingSymlinksInPath().path
            if resolved.hasPrefix(root + "/") {
                result[String(resolved.dropFirst(root.count + 1))] = data
            }
        }
        return result
    }

    static func restore(hostname: String) throws -> URL {
        let dir = directory(for: hostname)
        try FileManager.default.createDirectory(
            at: dir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)

        guard collectFiles(in: dir).isEmpty else { return dir }

        var req = query(for: hostname)
        req[kSecReturnData as String] = true
        req[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(req as CFDictionary, &item) == errSecSuccess,
              let raw = item as? Data,
              let stored = try? JSONDecoder().decode([String: Data].self, from: raw)
        else {
            return dir
        }

        for (relPath, bytes) in stored where !relPath.isEmpty && !relPath.hasPrefix("/") && !relPath.split(separator: "/").contains("..") {
            let fileURL = dir.appendingPathComponent(relPath)
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            guard FileManager.default.createFile(
                atPath: fileURL.path,
                contents: bytes,
                attributes: [.posixPermissions: 0o600]
            ) else {
                throw BridgeError.stateDirectory("Failed to restore Swiftail state file: \(relPath)")
            }
        }
        return dir
    }

    static func persist(hostname: String, removeFiles: Bool) {
        let dir = directory(for: hostname)
        let files = collectFiles(in: dir)
        guard !files.isEmpty, let encoded = try? JSONEncoder().encode(files) else {
            if removeFiles {
                try? FileManager.default.removeItem(at: dir)
            }
            return
        }
        let q = query(for: hostname)
        var status = SecItemUpdate(q as CFDictionary, [kSecValueData as String: encoded] as CFDictionary)
        if status == errSecItemNotFound {
            var newItem = q
            newItem[kSecValueData as String] = encoded
            newItem[kSecAttrLabel as String] = "design-workbench Swiftail (\(hostname))"
            status = SecItemAdd(newItem as CFDictionary, nil)
        }
        if status == errSecSuccess && removeFiles {
            try? FileManager.default.removeItem(at: dir)
        }
    }
}

private enum SwiftailPathFollower {
    private static let tunnelPrefixes = ["utun", "ipsec", "ppp", "tun", "tap", "gif", "stf", "awdl", "llw", "anpi", "ap"]

    static func follow(node: TailnetNode) async {
        let monitor = NWPathMonitor()
        let (paths, sink) = AsyncStream.makeStream(of: NWPath.self, bufferingPolicy: .bufferingNewest(1))
        monitor.pathUpdateHandler = { sink.yield($0) }
        monitor.start(queue: DispatchQueue(label: "dev.oozoofrog.design-workbench.swiftail.path"))
        defer { monitor.cancel() }

        await withTaskCancellationHandler {
            for await path in paths where path.status == .satisfied {
                let chosen = path.availableInterfaces.first { interface in
                    guard [.wifi, .wiredEthernet, .cellular].contains(interface.type) else { return false }
                    return !tunnelPrefixes.contains { prefix in
                        interface.name.hasPrefix(prefix) && interface.name.dropFirst(prefix.count).allSatisfy(\.isNumber)
                    }
                }
                if let chosen {
                    await node.setDefaultInterface(chosen)
                }
            }
        } onCancel: {
            sink.finish()
        }
    }
}

private enum HTTPReverseProxy {
    private static let strippedHeaderPrefixes = ["tailscale-", "x-forwarded-", "cf-"]
    private static let strippedHeaders: Set<String> = ["forwarded", "connection"]

    static func handle(
        clientConnection: NWConnection,
        peer: PeerIdentity,
        ownerLogin: String,
        upstreamHost: String,
        upstreamPort: UInt16,
        queue: DispatchQueue
    ) {
        guard !ownerLogin.isEmpty, ownerLogin.contains("@"), peer.loginName == ownerLogin else {
            let body = Data(#"{"error":"Tailscale owner verification failed (403)"}"#.utf8)
            let reply = "HTTP/1.1 403 Forbidden\r\nContent-Type: application/json; charset=utf-8\r\nCache-Control: no-store\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
            var payload = Data(reply.utf8)
            payload.append(body)
            clientConnection.send(content: payload, completion: .contentProcessed { _ in
                clientConnection.cancel()
            })
            return
        }

        readRequestHeader(on: clientConnection, accumulated: Data()) { result in
            switch result {
            case .failure:
                clientConnection.cancel()
            case .success(let (headData, remainder)):
                guard let rewrittenHead = rewriteRequestHead(headData, peerLogin: peer.loginName) else {
                    let bad = Data("HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8)
                    clientConnection.send(content: bad, completion: .contentProcessed { _ in
                        clientConnection.cancel()
                    })
                    return
                }

                guard let port = NWEndpoint.Port(rawValue: upstreamPort) else {
                    clientConnection.cancel()
                    return
                }
                let upstream = NWConnection(
                    host: NWEndpoint.Host(upstreamHost),
                    port: port,
                    using: .tcp
                )
                upstream.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        var initialPayload = rewrittenHead
                        if !remainder.isEmpty {
                            initialPayload.append(remainder)
                        }
                        upstream.send(content: initialPayload, completion: .contentProcessed { sendErr in
                            if sendErr != nil {
                                upstream.cancel()
                                clientConnection.cancel()
                                return
                            }
                            relayBidirectional(client: clientConnection, upstream: upstream)
                        })
                    case .failed, .cancelled:
                        clientConnection.cancel()
                    default:
                        break
                    }
                }
                upstream.start(queue: queue)
            }
        }
    }

    private static func readRequestHeader(
        on connection: NWConnection,
        accumulated: Data,
        completion: @escaping @Sendable (Result<(Data, Data), Error>) -> Void
    ) {
        let delimiter = Data([0x0D, 0x0A, 0x0D, 0x0A]) // \r\n\r\n
        if let range = accumulated.range(of: delimiter) {
            let head = accumulated.subdata(in: 0..<range.upperBound)
            let rest = accumulated.subdata(in: range.upperBound..<accumulated.endIndex)
            completion(.success((head, rest)))
            return
        }
        if accumulated.count > 65_536 {
            completion(.failure(BridgeError.invalidArguments("HTTP header exceeds 64KB")))
            return
        }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { chunk, _, isComplete, error in
            if let error {
                completion(.failure(error))
                return
            }
            var next = accumulated
            if let chunk {
                next.append(chunk)
            }
            if let range = next.range(of: delimiter) {
                let head = next.subdata(in: 0..<range.upperBound)
                let rest = next.subdata(in: range.upperBound..<next.endIndex)
                completion(.success((head, rest)))
                return
            }
            if isComplete {
                completion(.failure(BridgeError.invalidArguments("EOF before HTTP header terminator")))
                return
            }
            readRequestHeader(on: connection, accumulated: next, completion: completion)
        }
    }

    private static func rewriteRequestHead(_ headData: Data, peerLogin: String) -> Data? {
        guard let headString = String(data: headData, encoding: .utf8) else { return nil }
        let lines = headString.components(separatedBy: "\r\n")
        guard let requestLine = lines.first, !requestLine.isEmpty else { return nil }

        var filtered: [String] = [requestLine]
        for line in lines.dropFirst() where !line.isEmpty {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            if strippedHeaders.contains(name) || strippedHeaderPrefixes.contains(where: { name.hasPrefix($0) }) {
                continue
            }
            filtered.append(line)
        }

        filtered.append("X-Forwarded-Proto: https")
        filtered.append("Tailscale-User-Login: \(peerLogin)")
        filtered.append("Connection: close")

        let rebuilt = filtered.joined(separator: "\r\n") + "\r\n\r\n"
        return Data(rebuilt.utf8)
    }

    private static func relayBidirectional(client: NWConnection, upstream: NWConnection) {
        pipe(from: client, to: upstream, onFinish: {
            upstream.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in })
        }, onError: {
            client.cancel()
            upstream.cancel()
        })

        pipe(from: upstream, to: client, onFinish: {
            client.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
                client.cancel()
                upstream.cancel()
            })
        }, onError: {
            client.cancel()
            upstream.cancel()
        })
    }

    private static func pipe(
        from source: NWConnection,
        to destination: NWConnection,
        onFinish: @escaping @Sendable () -> Void,
        onError: @escaping @Sendable () -> Void
    ) {
        source.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, isComplete, error in
            if error != nil {
                onError()
                return
            }
            if let data, !data.isEmpty {
                destination.send(content: data, isComplete: false, completion: .contentProcessed { sendErr in
                    if sendErr != nil {
                        onError()
                        return
                    }
                    if isComplete {
                        onFinish()
                    } else {
                        pipe(from: source, to: destination, onFinish: onFinish, onError: onError)
                    }
                })
            } else if isComplete {
                onFinish()
            } else {
                pipe(from: source, to: destination, onFinish: onFinish, onError: onError)
            }
        }
    }
}

private actor SwiftailProxySlot {
    struct Target: Sendable {
        let bridge: LoopbackBridge
        let port: UInt16
    }

    private let node: TailnetNode
    private let queue = DispatchQueue(label: "dev.oozoofrog.design-workbench.swiftail.proxy")
    private let upstreamHost: String
    private let upstreamPort: UInt16
    private var current: (listener: NWListener, bridge: LoopbackBridge, port: UInt16)?

    init(node: TailnetNode, upstreamHost: String, upstreamPort: UInt16) {
        self.node = node
        self.upstreamHost = upstreamHost
        self.upstreamPort = upstreamPort
    }

    var target: Target? {
        current.map { Target(bridge: $0.bridge, port: $0.port) }
    }

    private static func makeIdentity(from certificate: TailnetCertificate) -> sec_identity_t? {
        let attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeyClass: kSecAttrKeyClassPrivate,
        ]
        guard let key = SecKeyCreateWithData(certificate.privateKey.x963Representation as CFData, attributes as CFDictionary, nil) else {
            return nil
        }
        let chain = certificate.chain.compactMap { SecCertificateCreateWithData(nil, Data($0) as CFData) }
        guard chain.count == certificate.chain.count,
              let leaf = chain.first,
              let identity = SecIdentityCreate(nil, leaf, key)
        else {
            return nil
        }
        return sec_identity_create_with_certificates(identity, Array(chain.dropFirst()) as CFArray)
    }

    func restart(with certificate: TailnetCertificate) async -> Bool {
        guard let identity = Self.makeIdentity(from: certificate) else { return false }

        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, identity)
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        sec_protocol_options_add_tls_application_protocol(tls.securityProtocolOptions, "http/1.1")

        let parameters = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        parameters.allowLocalEndpointReuse = false

        let bridge = LoopbackBridge(node: node)
        parameters.defaultProtocolStack.applicationProtocols.append(bridge.makeListenerProtocolOptions())

        guard let listener = try? NWListener(using: parameters) else { return false }

        let node = self.node
        let queue = self.queue
        let upstreamHost = self.upstreamHost
        let upstreamPort = self.upstreamPort

        listener.newConnectionHandler = { connection in
            final class Once: @unchecked Sendable { var done = false }
            let once = Once()
            queue.asyncAfter(deadline: .now() + 15) {
                if !once.done {
                    once.done = true
                    connection.cancel()
                }
            }
            connection.stateUpdateHandler = { state in
                guard !once.done else { return }
                switch state {
                case .ready:
                    once.done = true
                    guard let origin = bridge.origin(of: connection) else {
                        connection.cancel()
                        return
                    }
                    let peer = origin.peer
                    Task {
                        let status = await node.status
                        var ownerLogin = ""
                        if let firstAddr = status.addresses.first,
                           let me = await node.whoIs(firstAddr)
                        {
                            ownerLogin = me.loginName
                        }
                        HTTPReverseProxy.handle(
                            clientConnection: connection,
                            peer: peer,
                            ownerLogin: ownerLogin,
                            upstreamHost: upstreamHost,
                            upstreamPort: upstreamPort,
                            queue: queue
                        )
                    }
                case .failed, .cancelled:
                    once.done = true
                    connection.cancel()
                default:
                    break
                }
            }
            connection.start(queue: queue)
        }

        let boundPort: UInt16? = await withCheckedContinuation { continuation in
            final class Once: @unchecked Sendable { var done = false }
            let once = Once()
            listener.stateUpdateHandler = { state in
                guard !once.done else { return }
                switch state {
                case .ready:
                    once.done = true
                    continuation.resume(returning: listener.port?.rawValue)
                case .failed, .cancelled:
                    once.done = true
                    continuation.resume(returning: nil)
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }

        guard let boundPort, boundPort > 0 else {
            listener.cancel()
            return false
        }

        current?.listener.cancel()
        current = (listener, bridge, boundPort)
        return true
    }

    func close() {
        current?.listener.cancel()
        current = nil
    }
}

@main
struct DesignWorkbenchSwiftailCLI {
    static func main() async {
        setbuf(stdout, nil)
        setbuf(stderr, nil)

        do {
            switch try parseArguments(CommandLine.arguments) {
            case .help:
                printHelp()
                return
            case .run(let opts):
                try await runBridge(opts)
            }
        } catch {
            emitJSONLine(["event": "error", "message": error.localizedDescription])
            Foundation.exit(1)
        }
    }

    private static func runBridge(_ opts: BridgeCLIOptions) async throws {
        let stateDir = try SwiftailKeychainStore.restore(hostname: opts.hostname)
        let node = try TailnetNode(
            configuration: NodeConfiguration(
                stateDirectory: stateDir,
                hostname: opts.hostname,
                authKey: opts.authKey
            ),
            device: .inProcess
        )
        let certificates = try CertificateManager(node: node)
        let slot = SwiftailProxySlot(
            node: node,
            upstreamHost: opts.upstreamHost,
            upstreamPort: opts.upstreamPort
        )
        let listener = try await node.listen(port: 443)

        let runnerTask = Task {
            try await withThrowingDiscardingTaskGroup { group in
                group.addTask { try await node.run() }
                group.addTask { try await certificates.run() }
                group.addTask { await SwiftailPathFollower.follow(node: node) }
                group.addTask {
                    var announcedReady = false
                    for await certificate in certificates.certificates {
                        guard await slot.restart(with: certificate) else { continue }
                        SwiftailKeychainStore.persist(hostname: opts.hostname, removeFiles: false)
                        let status = await node.status
                        var ownerLogin = ""
                        if let firstAddr = status.addresses.first,
                           let me = await node.whoIs(firstAddr)
                        {
                            ownerLogin = me.loginName
                        }
                        if !announcedReady {
                            announcedReady = true
                            var payload: [String: String] = [
                                "event": "ready",
                                "url": "https://\(certificate.domain)",
                            ]
                            if !ownerLogin.isEmpty {
                                payload["owner"] = ownerLogin
                            }
                            emitJSONLine(payload)
                        }
                    }
                }
                group.addTask {
                    for await event in node.events {
                        if case .stateChanged(let state) = event {
                            switch state {
                            case .needsLogin(let url):
                                emitJSONLine(["event": "needs_login", "loginUrl": url.absoluteString])
                            case .needsMachineAuth:
                                emitJSONLine(["event": "needs_approval", "message": "Approve this device in Tailscale admin console"])
                            case .running:
                                SwiftailKeychainStore.persist(hostname: opts.hostname, removeFiles: false)
                                let status = await node.status
                                var payload = ["event": "waiting_certificate"]
                                if let fqdn = status.fqdn, !fqdn.isEmpty {
                                    payload["domain"] = fqdn
                                }
                                emitJSONLine(payload)
                            case .starting:
                                break
                            }
                        }
                    }
                }
                for await connection in listener {
                    group.addTask {
                        guard let target = await slot.target else {
                            await connection.abort()
                            return
                        }
                        try? await target.bridge.forward(connection, toLoopbackPort: target.port)
                    }
                }
                group.cancelAll()
            }
        }

        signal(SIGINT, SIG_IGN)
        signal(SIGTERM, SIG_IGN)
        let sigintSrc = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        let sigtermSrc = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        sigintSrc.setEventHandler { runnerTask.cancel() }
        sigtermSrc.setEventHandler { runnerTask.cancel() }
        sigintSrc.resume()
        sigtermSrc.resume()

        defer {
            sigintSrc.cancel()
            sigtermSrc.cancel()
            SwiftailKeychainStore.persist(hostname: opts.hostname, removeFiles: true)
        }

        do {
            try await runnerTask.value
        } catch is CancellationError {
            // Normal shutdown
        }
        await listener.close()
        await slot.close()
    }
}
#else
@main
struct DesignWorkbenchSwiftailCLI {
    static func main() {}
}
#endif

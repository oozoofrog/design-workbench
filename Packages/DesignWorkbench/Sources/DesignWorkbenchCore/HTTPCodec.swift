import Foundation
import Network

public enum HTTPCodecError: Error, Sendable, Equatable, LocalizedError {
    case headerTooLarge
    case bodyTooLarge
    case malformedRequest
    case malformedResponse
    case unexpectedEOF
    case timeout
    case connectionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .headerTooLarge: "HTTP header exceeded 64 KiB limit"
        case .bodyTooLarge: "Request body exceeds 1MB limit"
        case .malformedRequest: "Malformed HTTP request"
        case .malformedResponse: "Malformed HTTP response"
        case .unexpectedEOF: "Connection closed before HTTP message completed"
        case .timeout: "HTTP request timed out"
        case .connectionFailed(let m): "Connection failed: \(m)"
        }
    }
}

/// Parsed HTTP/1.1 request.
public struct HTTPRequest: Sendable {
    public var method: String
    public var target: String
    public var headers: [(String, String)]
    public var body: Data
    public var remoteIsLoopback: Bool

    public func header(_ name: String) -> String? {
        let lower = name.lowercased()
        return headers.first { $0.0.lowercased() == lower }?.1
    }

    public func hasHeader(_ name: String) -> Bool { header(name) != nil }

    /// Raw path portion of the request target (before `?`).
    public var rawPath: String {
        target.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? target
    }

    /// Raw query portion including `?`, or empty.
    public var rawSearch: String {
        guard let idx = target.firstIndex(of: "?") else { return "" }
        let search = String(target[idx...])
        return search == "?" ? "" : search
    }

    /// Percent-decoded path (`URL.pathname` parity for routing).
    public var path: String {
        rawPath.removingPercentEncoding ?? rawPath
    }
}

/// HTTP/1.1 response.
public struct HTTPResponse: Sendable {
    public var statusCode: Int
    public var headers: [(String, String)]
    public var body: Data

    public init(statusCode: Int, headers: [(String, String)] = [], body: Data = Data()) {
        self.statusCode = statusCode
        self.headers = headers
        self.body = body
    }

    public func header(_ name: String) -> String? {
        let lower = name.lowercased()
        return headers.first { $0.0.lowercased() == lower }?.1
    }

    public var bodyText: String { String(decoding: body, as: UTF8.self) }

    public func json() -> Any? { try? DWJSON.parse(body) }

    public static func reason(_ code: Int) -> String {
        switch code {
        case 200: "OK"
        case 204: "No Content"
        case 302: "Found"
        case 400: "Bad Request"
        case 401: "Unauthorized"
        case 403: "Forbidden"
        case 404: "Not Found"
        case 405: "Method Not Allowed"
        case 411: "Length Required"
        case 413: "Payload Too Large"
        case 500: "Internal Server Error"
        default: "Status"
        }
    }

    /// Serializes the head (+ body unless `omitBody`) with an explicit `Content-Length`.
    public func serialize(omitBody: Bool = false, close: Bool = true) -> Data {
        var lines = ["HTTP/1.1 \(statusCode) \(Self.reason(statusCode))"]
        for (k, v) in headers where k.lowercased() != "content-length" && k.lowercased() != "connection" {
            lines.append("\(k): \(v)")
        }
        lines.append("Content-Length: \(body.count)")
        if close { lines.append("Connection: close") }
        var data = Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        if !omitBody { data.append(body) }
        return data
    }
}

public enum HTTPCodec {
    public static let maxHeaderBytes = 64 * 1024
    public static let maxBodyBytes = 1024 * 1024
    static let headerTerminator = Data("\r\n\r\n".utf8)

    static func parseHead(_ headData: Data) -> (startLine: [String], headers: [(String, String)])? {
        guard let text = String(data: headData, encoding: .utf8) else { return nil }
        var lines = text.components(separatedBy: "\r\n")
        guard !lines.isEmpty else { return nil }
        let start = lines.removeFirst().split(separator: " ", maxSplits: 2).map(String.init)
        var headers: [(String, String)] = []
        for line in lines where !line.isEmpty {
            guard let colon = line.firstIndex(of: ":") else { return nil }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers.append((name, value))
        }
        return (start, headers)
    }

    /// Reads one HTTP/1.1 request from a server-side connection.
    public static func readRequest(from connection: NWConnection) async throws -> HTTPRequest {
        var buffer = Data()
        var headEnd: Range<Data.Index>?
        while headEnd == nil {
            guard let chunk = try await receive(connection, max: 65_536) else {
                throw HTTPCodecError.unexpectedEOF
            }
            buffer.append(chunk)
            headEnd = buffer.range(of: headerTerminator)
            if headEnd == nil && buffer.count > maxHeaderBytes { throw HTTPCodecError.headerTooLarge }
        }
        guard let headEnd, let parsed = parseHead(buffer[buffer.startIndex..<headEnd.lowerBound]),
              parsed.startLine.count >= 2
        else { throw HTTPCodecError.malformedRequest }

        var request = HTTPRequest(
            method: parsed.startLine[0].uppercased(), target: parsed.startLine[1], headers: parsed.headers,
            body: Data(), remoteIsLoopback: isLoopback(connection.endpoint))

        if request.header("Transfer-Encoding")?.lowercased().contains("chunked") == true {
            throw HTTPCodecError.malformedRequest
        }
        let contentLength = Int(request.header("Content-Length") ?? "0") ?? -1
        guard contentLength >= 0 else { throw HTTPCodecError.malformedRequest }
        guard contentLength <= maxBodyBytes else { throw HTTPCodecError.bodyTooLarge }

        var body = Data(buffer[headEnd.upperBound...])
        while body.count < contentLength {
            guard let chunk = try await receive(connection, max: 65_536) else {
                throw HTTPCodecError.unexpectedEOF
            }
            body.append(chunk)
        }
        request.body = body.prefix(contentLength)
        return request
    }

    static func isLoopback(_ endpoint: NWEndpoint) -> Bool {
        guard case .hostPort(let host, _) = endpoint else { return false }
        switch host {
        case .ipv4(let addr): return addr.isLoopback
        case .ipv6(let addr):
            if addr.isLoopback { return true }
            return "\(addr)".lowercased().hasSuffix("::ffff:127.0.0.1")
        case .name(let name, _): return name == "localhost" || name == "127.0.0.1" || name == "::1"
        @unknown default: return false
        }
    }

    /// Receives up to `max` bytes; returns nil on clean EOF.
    public static func receive(_ connection: NWConnection, max: Int) async throws -> Data? {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Data?, Error>) in
            connection.receive(minimumIncompleteLength: 1, maximumLength: max) { data, _, isComplete, error in
                if let data, !data.isEmpty {
                    cont.resume(returning: data)
                } else if let error {
                    cont.resume(throwing: error)
                } else if isComplete {
                    cont.resume(returning: nil)
                } else {
                    cont.resume(returning: Data())
                }
            }
        }
    }

    /// Sends data; resolves once the stack has processed it.
    public static func send(_ connection: NWConnection, _ data: Data) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error { cont.resume(throwing: error) } else { cont.resume() }
            })
        }
    }

    /// Writes a complete response and closes the connection.
    public static func respond(_ connection: NWConnection, _ response: HTTPResponse, headOnly: Bool = false) async {
        try? await send(connection, response.serialize(omitBody: headOnly))
        connection.cancel()
    }
}

// MARK: - Loopback HTTP client

/// Minimal HTTP/1.1 client for `127.0.0.1` used by the Hub client, tests, and tooling.
/// Built on `NWConnection` so callers fully control headers (including `Host`).
public enum LoopbackHTTPClient {
    final class OnceBox<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<T, Error>?

        init(_ continuation: CheckedContinuation<T, Error>) {
            self.continuation = continuation
        }

        func resume(_ result: Result<T, Error>) {
            lock.lock()
            let c = continuation
            continuation = nil
            lock.unlock()
            c?.resume(with: result)
        }
    }

    static func buildRequest(
        port: Int, method: String, path: String, headers: [(String, String)], body: Data?
    ) -> Data {
        var lines = ["\(method) \(path) HTTP/1.1"]
        if !headers.contains(where: { $0.0.lowercased() == "host" }) {
            lines.append("Host: 127.0.0.1:\(port)")
        }
        for (k, v) in headers where k.lowercased() != "content-length" && k.lowercased() != "connection" {
            lines.append("\(k): \(v)")
        }
        if let body {
            lines.append("Content-Length: \(body.count)")
        } else if method == "POST" || method == "PUT" {
            lines.append("Content-Length: 0")
        }
        lines.append("Connection: close")
        var data = Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        if let body { data.append(body) }
        return data
    }

    static func parseResponse(_ data: Data) -> HTTPResponse? {
        guard let headEnd = data.range(of: HTTPCodec.headerTerminator),
              let parsed = HTTPCodec.parseHead(data[data.startIndex..<headEnd.lowerBound]),
              parsed.startLine.count >= 2, let code = Int(parsed.startLine[1])
        else { return nil }
        var body = Data(data[headEnd.upperBound...])
        if let lenText = parsed.headers.first(where: { $0.0.lowercased() == "content-length" })?.1,
           let len = Int(lenText), body.count >= len {
            body = body.prefix(len)
        }
        return HTTPResponse(statusCode: code, headers: parsed.headers, body: body)
    }

    static func responseComplete(_ data: Data) -> Bool {
        guard let headEnd = data.range(of: HTTPCodec.headerTerminator),
              let parsed = HTTPCodec.parseHead(data[data.startIndex..<headEnd.lowerBound]),
              let lenText = parsed.headers.first(where: { $0.0.lowercased() == "content-length" })?.1,
              let len = Int(lenText)
        else { return false }
        return data.count - headEnd.upperBound >= len
    }

    /// Performs one request against `127.0.0.1:<port>` and returns the full response.
    public static func send(
        port: Int, method: String, path: String, headers: [(String, String)] = [], body: Data? = nil,
        timeout: TimeInterval = 5
    ) async throws -> HTTPResponse {
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)), port > 0 else {
            throw HTTPCodecError.connectionFailed("invalid port \(port)")
        }
        let connection = NWConnection(host: .ipv4(.loopback), port: nwPort, using: .tcp)
        let queue = DispatchQueue(label: "dw.loopback-client")
        let payload = buildRequest(port: port, method: method, path: path, headers: headers, body: body)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<HTTPResponse, Error>) in
                let box = OnceBox(cont)
                let accumulated = DataAccumulator()

                @Sendable func finish(_ result: Result<HTTPResponse, Error>) {
                    box.resume(result)
                    connection.cancel()
                }

                @Sendable func readMore() {
                    connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, isComplete, error in
                        if let data, !data.isEmpty { accumulated.append(data) }
                        let snapshot = accumulated.data
                        if responseComplete(snapshot) {
                            if let resp = parseResponse(snapshot) { finish(.success(resp)) } else {
                                finish(.failure(HTTPCodecError.malformedResponse))
                            }
                        } else if isComplete || error != nil {
                            if let resp = parseResponse(snapshot) {
                                finish(.success(resp))
                            } else if let error {
                                finish(.failure(HTTPCodecError.connectionFailed("\(error)")))
                            } else {
                                finish(.failure(HTTPCodecError.unexpectedEOF))
                            }
                        } else {
                            readMore()
                        }
                    }
                }

                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        connection.send(content: payload, completion: .contentProcessed { error in
                            if let error {
                                finish(.failure(HTTPCodecError.connectionFailed("\(error)")))
                            } else {
                                readMore()
                            }
                        })
                    case .failed(let error):
                        finish(.failure(HTTPCodecError.connectionFailed("\(error)")))
                    case .waiting(let error):
                        finish(.failure(HTTPCodecError.connectionFailed("\(error)")))
                    case .cancelled:
                        finish(.failure(HTTPCodecError.unexpectedEOF))
                    default:
                        break
                    }
                }
                connection.start(queue: queue)
                queue.asyncAfter(deadline: .now() + timeout) {
                    finish(.failure(HTTPCodecError.timeout))
                }
            }
        } onCancel: {
            connection.cancel()
        }
    }

    /// Convenience JSON request.
    public static func sendJSON<T: Encodable>(
        port: Int, method: String, path: String, headers: [(String, String)] = [], json: T,
        timeout: TimeInterval = 5
    ) async throws -> HTTPResponse {
        let body = try DWJSON.compactEncoder().encode(json)
        return try await send(
            port: port, method: method, path: path,
            headers: headers + [("Content-Type", "application/json")], body: body, timeout: timeout)
    }

    /// Streaming request (SSE). Yields raw body chunks after the response head; the head is
    /// yielded first as one chunk. Cancelling the consuming task closes the connection.
    public static func stream(
        port: Int, path: String, headers: [(String, String)] = []
    ) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { continuation in
            guard let nwPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else {
                continuation.finish(throwing: HTTPCodecError.connectionFailed("invalid port"))
                return
            }
            let connection = NWConnection(host: .ipv4(.loopback), port: nwPort, using: .tcp)
            let queue = DispatchQueue(label: "dw.loopback-stream")
            let payload = buildRequest(port: port, method: "GET", path: path, headers: headers, body: nil)

            @Sendable func readMore() {
                connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, isComplete, error in
                    if let data, !data.isEmpty { continuation.yield(data) }
                    if isComplete || error != nil {
                        continuation.finish()
                        connection.cancel()
                    } else {
                        readMore()
                    }
                }
            }

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connection.send(content: payload, completion: .contentProcessed { error in
                        if let error {
                            continuation.finish(throwing: error)
                        } else {
                            readMore()
                        }
                    })
                case .failed(let error):
                    continuation.finish(throwing: error)
                case .cancelled:
                    continuation.finish()
                default:
                    break
                }
            }
            continuation.onTermination = { _ in connection.cancel() }
            connection.start(queue: queue)
        }
    }
}

final class DataAccumulator: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = Data()

    func append(_ chunk: Data) {
        lock.lock()
        storage.append(chunk)
        lock.unlock()
    }

    var data: Data {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}

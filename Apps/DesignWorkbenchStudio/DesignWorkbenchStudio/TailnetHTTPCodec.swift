import DesignWorkbenchSwiftailKit
import Foundation

enum TailnetHTTPError: LocalizedError, Sendable, Equatable {
    case invalidRequest
    case malformedResponse
    case headerTooLarge
    case unexpectedEOF
    case connectionClosed

    var errorDescription: String? {
        switch self {
        case .invalidRequest: return "Invalid HTTP request for tailnet bridge."
        case .malformedResponse: return "Malformed HTTP/1.1 response from paired Mac."
        case .headerTooLarge: return "HTTP header exceeded 64 KiB limit."
        case .unexpectedEOF: return "Connection closed before HTTP message completed."
        case .connectionClosed: return "Tailnet connection closed."
        }
    }
}

struct HTTPWireRequestHead: Sendable, Equatable {
    var method: String
    var target: String
    var headers: [(String, String)]

    init(method: String, target: String, headers: [(String, String)] = []) {
        self.method = method
        self.target = target
        self.headers = headers
    }

    static func == (lhs: HTTPWireRequestHead, rhs: HTTPWireRequestHead) -> Bool {
        lhs.method == rhs.method &&
        lhs.target == rhs.target &&
        lhs.headers.count == rhs.headers.count &&
        zip(lhs.headers, rhs.headers).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
    }

    func headerValue(_ name: String) -> String? {
        let lower = name.lowercased()
        return headers.first(where: { $0.0.lowercased() == lower })?.1
    }

    var contentLength: Int? {
        guard let raw = headerValue("Content-Length"),
              let val = Int(raw.trimmingCharacters(in: .whitespaces)),
              val >= 0 else { return nil }
        return val
    }

    var isChunked: Bool {
        headerValue("Transfer-Encoding")?.lowercased().contains("chunked") == true
    }
}

struct HTTPWireResponseHead: Sendable, Equatable {
    var statusCode: Int
    var reason: String
    var headers: [(String, String)]

    static func == (lhs: HTTPWireResponseHead, rhs: HTTPWireResponseHead) -> Bool {
        lhs.statusCode == rhs.statusCode &&
        lhs.reason == rhs.reason &&
        lhs.headers.count == rhs.headers.count &&
        zip(lhs.headers, rhs.headers).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
    }

    func headerValue(_ name: String) -> String? {
        let lower = name.lowercased()
        return headers.first(where: { $0.0.lowercased() == lower })?.1
    }

    func headerDictionary() -> [String: String] {
        var dict: [String: String] = [:]
        for (k, v) in headers {
            if let existing = dict[k] {
                dict[k] = "\(existing), \(v)"
            } else {
                dict[k] = v
            }
        }
        return dict
    }

    var contentLength: Int? {
        guard let raw = headerValue("Content-Length"),
              let val = Int(raw.trimmingCharacters(in: .whitespaces)),
              val >= 0 else { return nil }
        return val
    }

    var isChunked: Bool {
        headerValue("Transfer-Encoding")?.lowercased().contains("chunked") == true
    }

    func makeHTTPURLResponse(url: URL) -> HTTPURLResponse {
        HTTPURLResponse(
            url: url,
            statusCode: statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: headerDictionary()
        ) ?? HTTPURLResponse(url: url, mimeType: nil, expectedContentLength: -1, textEncodingName: nil)
    }
}

enum TailnetHTTPCodec {
    private static let headerLimit = 65_536
    private static let delimiter = Data([0x0D, 0x0A, 0x0D, 0x0A]) // \r\n\r\n

    static func requestTarget(for url: URL) -> String {
        let path = url.path.isEmpty ? "/" : url.path
        if let query = url.query, !query.isEmpty {
            return "\(path)?\(query)"
        }
        return path
    }

    static func serializeRequest(
        _ request: URLRequest,
        extraHeaders: [(String, String)] = []
    ) throws -> Data {
        guard let url = request.url else { throw TailnetHTTPError.invalidRequest }
        let method = (request.httpMethod ?? "GET").uppercased()
        let target = requestTarget(for: url)
        let body = request.httpBody ?? Data()

        var lines = ["\(method) \(target) HTTP/1.1"]
        var suppressed: Set<String> = ["host", "connection", "content-length", "transfer-encoding"]
        for (k, _) in extraHeaders {
            suppressed.insert(k.lowercased())
        }

        let hostHeader = url.port.map { "\(url.host ?? "design-studio.tailnet"):\($0)" } ?? (url.host ?? "design-studio.tailnet")
        lines.append("Host: \(hostHeader)")

        if let existing = request.allHTTPHeaderFields {
            for (k, v) in existing {
                guard !suppressed.contains(k.lowercased()) else { continue }
                let safeK = k.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "")
                let safeV = v.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "")
                lines.append("\(safeK): \(safeV)")
            }
        }

        for (k, v) in extraHeaders {
            let safeK = k.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "")
            let safeV = v.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "")
            lines.append("\(safeK): \(safeV)")
        }

        if !body.isEmpty || method == "POST" || method == "PUT" || method == "PATCH" {
            lines.append("Content-Length: \(body.count)")
        }
        lines.append("Connection: close")

        var out = Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        if !body.isEmpty {
            out.append(body)
        }
        return out
    }

    static func serializeResponseHead(_ head: HTTPWireResponseHead, rewriteConnectionClose: Bool = false) -> Data {
        var lines = ["HTTP/1.1 \(head.statusCode) \(head.reason)"]
        for (k, v) in head.headers {
            if rewriteConnectionClose && k.lowercased() == "connection" { continue }
            lines.append("\(k): \(v)")
        }
        if rewriteConnectionClose {
            lines.append("Connection: close")
        }
        return Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
    }

    static func makeJSONResponse(statusCode: Int, reason: String, jsonObject: some Encodable) -> Data {
        let encoder = JSONEncoder()
        let body = (try? encoder.encode(jsonObject)) ?? Data("{}".utf8)
        let raw = "HTTP/1.1 \(statusCode) \(reason)\r\nContent-Type: application/json; charset=utf-8\r\nCache-Control: no-store\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        var out = Data(raw.utf8)
        out.append(body)
        return out
    }

    static func makeTextResponse(statusCode: Int, reason: String, contentType: String = "text/plain; charset=utf-8", body: String) -> Data {
        let data = Data(body.utf8)
        let raw = "HTTP/1.1 \(statusCode) \(reason)\r\nContent-Type: \(contentType)\r\nCache-Control: no-store\r\nContent-Length: \(data.count)\r\nConnection: close\r\n\r\n"
        var out = Data(raw.utf8)
        out.append(data)
        return out
    }

    static func readRequest(from connection: any ByteStreamConnection) async throws -> (HTTPWireRequestHead, Data) {
        var buffer = Data()
        while true {
            if let range = buffer.range(of: delimiter) {
                let headData = buffer.subdata(in: 0..<range.lowerBound)
                let remainder = buffer.subdata(in: range.upperBound..<buffer.endIndex)
                let head = try parseRequestHead(headData)
                let body = try await readBody(
                    from: connection,
                    initial: remainder,
                    contentLength: head.contentLength,
                    isChunked: head.isChunked,
                    eofTerminates: false
                )
                return (head, body)
            }
            if buffer.count > headerLimit {
                throw TailnetHTTPError.headerTooLarge
            }
            guard let chunk = try await connection.read(upTo: 16_384) else {
                throw TailnetHTTPError.unexpectedEOF
            }
            buffer.append(contentsOf: chunk)
        }
    }

    static func readResponse(from connection: any ByteStreamConnection) async throws -> (HTTPWireResponseHead, Data) {
        let (head, initial) = try await readResponseHead(from: connection)
        let body = try await readBody(
            from: connection,
            initial: initial,
            contentLength: head.contentLength,
            isChunked: head.isChunked,
            eofTerminates: true
        )
        return (head, body)
    }

    static func readResponseHead(from connection: any ByteStreamConnection) async throws -> (HTTPWireResponseHead, Data) {
        var buffer = Data()
        while true {
            if let range = buffer.range(of: delimiter) {
                let headData = buffer.subdata(in: 0..<range.lowerBound)
                let remainder = buffer.subdata(in: range.upperBound..<buffer.endIndex)
                let head = try parseResponseHead(headData)
                return (head, remainder)
            }
            if buffer.count > headerLimit {
                throw TailnetHTTPError.headerTooLarge
            }
            guard let chunk = try await connection.read(upTo: 16_384) else {
                throw TailnetHTTPError.unexpectedEOF
            }
            buffer.append(contentsOf: chunk)
        }
    }

    static func parseRequestHead(_ data: Data) throws -> HTTPWireRequestHead {
        guard let str = String(data: data, encoding: .utf8) else {
            throw TailnetHTTPError.malformedResponse
        }
        let lines = str.components(separatedBy: "\r\n")
        guard let reqLine = lines.first else { throw TailnetHTTPError.malformedResponse }
        let parts = reqLine.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count >= 2 else { throw TailnetHTTPError.malformedResponse }
        var headers: [(String, String)] = []
        for line in lines.dropFirst() where !line.isEmpty {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            headers.append((name, value))
        }
        return HTTPWireRequestHead(method: String(parts[0]).uppercased(), target: String(parts[1]), headers: headers)
    }

    static func parseResponseHead(_ data: Data) throws -> HTTPWireResponseHead {
        guard let str = String(data: data, encoding: .utf8) else {
            throw TailnetHTTPError.malformedResponse
        }
        let lines = str.components(separatedBy: "\r\n")
        guard let statusLine = lines.first, statusLine.hasPrefix("HTTP/") else {
            throw TailnetHTTPError.malformedResponse
        }
        let parts = statusLine.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count >= 2, let code = Int(parts[1]) else {
            throw TailnetHTTPError.malformedResponse
        }
        let reason = parts.count >= 3 ? String(parts[2]) : ""
        var headers: [(String, String)] = []
        for line in lines.dropFirst() where !line.isEmpty {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            headers.append((name, value))
        }
        return HTTPWireResponseHead(statusCode: code, reason: reason, headers: headers)
    }

    static func streamDecodedBodyBytes(
        head: HTTPWireResponseHead,
        initial: Data,
        from connection: any ByteStreamConnection,
        continuation: AsyncThrowingStream<UInt8, Error>.Continuation
    ) async {
        do {
            if head.isChunked {
                var decoder = ChunkedBodyDecoder()
                if !initial.isEmpty {
                    let out = try decoder.feed(initial)
                    for b in out { continuation.yield(b) }
                }
                while !decoder.finished {
                    if Task.isCancelled { break }
                    guard let chunk = try await connection.read(upTo: 65_536) else { break }
                    let out = try decoder.feed(Data(chunk))
                    for b in out { continuation.yield(b) }
                }
            } else if let remainingTotal = head.contentLength {
                var remaining = remainingTotal
                if !initial.isEmpty {
                    let prefix = initial.prefix(remaining)
                    for b in prefix { continuation.yield(b) }
                    remaining -= prefix.count
                }
                while remaining > 0 {
                    if Task.isCancelled { break }
                    guard let chunk = try await connection.read(upTo: min(65_536, remaining)) else { break }
                    let prefix = chunk.prefix(remaining)
                    for b in prefix { continuation.yield(b) }
                    remaining -= prefix.count
                }
            } else {
                for b in initial { continuation.yield(b) }
                while !Task.isCancelled {
                    guard let chunk = try await connection.read(upTo: 65_536) else { break }
                    for b in chunk { continuation.yield(b) }
                }
            }
            await connection.close()
            continuation.finish()
        } catch {
            await connection.abort()
            continuation.finish(throwing: error)
        }
    }

    private static func readBody(
        from connection: any ByteStreamConnection,
        initial: Data,
        contentLength: Int?,
        isChunked: Bool,
        eofTerminates: Bool
    ) async throws -> Data {
        if isChunked {
            var decoder = ChunkedBodyDecoder()
            var decoded = try decoder.feed(initial)
            while !decoder.finished {
                guard let chunk = try await connection.read(upTo: 65_536) else {
                    throw TailnetHTTPError.unexpectedEOF
                }
                decoded.append(try decoder.feed(Data(chunk)))
            }
            return decoded
        }

        if let expected = contentLength {
            var out = initial
            while out.count < expected {
                guard let chunk = try await connection.read(upTo: min(65_536, expected - out.count)) else {
                    throw TailnetHTTPError.unexpectedEOF
                }
                out.append(contentsOf: chunk)
            }
            return expected < out.count ? out.subdata(in: 0..<expected) : out
        }

        if !eofTerminates {
            return initial
        }

        var out = initial
        while let chunk = try await connection.read(upTo: 65_536) {
            out.append(contentsOf: chunk)
        }
        return out
    }
}

struct ChunkedBodyDecoder: Sendable {
    private var buffer = Data()
    private(set) var finished = false

    mutating func feed(_ incoming: Data) throws -> Data {
        guard !finished else { return Data() }
        if !incoming.isEmpty {
            buffer.append(incoming)
        }
        var output = Data()
        let crlf = Data([0x0D, 0x0A])

        while !finished {
            guard let lineEnd = buffer.range(of: crlf) else { break }
            let sizeData = buffer.subdata(in: 0..<lineEnd.lowerBound)
            guard let sizeLine = String(data: sizeData, encoding: .ascii) else {
                throw TailnetHTTPError.malformedResponse
            }
            let hexPart = sizeLine.split(separator: ";", maxSplits: 1).first.map(String.init) ?? ""
            guard let chunkSize = Int(hexPart.trimmingCharacters(in: .whitespaces), radix: 16), chunkSize >= 0 else {
                throw TailnetHTTPError.malformedResponse
            }
            if chunkSize == 0 {
                // Wait until trailing CRLF (ignoring optional trailers up to \r\n)
                let afterZero = buffer.subdata(in: lineEnd.upperBound..<buffer.endIndex)
                if afterZero.starts(with: crlf) || afterZero.range(of: Data([0x0D, 0x0A, 0x0D, 0x0A])) != nil {
                    finished = true
                    buffer.removeAll(keepingCapacity: false)
                    break
                } else if afterZero.isEmpty {
                    // May still receive \r\n; return what we have so far
                    break
                } else {
                    break
                }
            }

            let dataStart = lineEnd.upperBound
            let dataEnd = dataStart + chunkSize
            let fullEnd = dataEnd + 2 // CRLF after chunk payload
            guard buffer.count >= fullEnd else { break }

            output.append(buffer.subdata(in: dataStart..<dataEnd))
            buffer.removeSubrange(0..<fullEnd)
        }
        return output
    }
}

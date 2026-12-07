import DesignWorkbenchSwiftailKit
import Foundation

protocol StudioHTTPTransport: Sendable {
    func execute(_ request: URLRequest, timeout: TimeInterval) async throws -> (HTTPURLResponse, Data)
    func streamBytes(_ request: URLRequest) -> AsyncThrowingStream<UInt8, Error>
}

struct URLSessionStudioTransport: StudioHTTPTransport {
    private let session: URLSession

    init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.requestCachePolicy = .reloadIgnoringLocalCacheData
            config.timeoutIntervalForRequest = 30
            config.timeoutIntervalForResource = 0
            self.session = URLSession(configuration: config)
        }
    }

    func execute(_ request: URLRequest, timeout: TimeInterval) async throws -> (HTTPURLResponse, Data) {
        var req = request
        req.timeoutInterval = timeout
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw StudioAPIError.invalidURL
        }
        return (http, data)
    }

    func streamBytes(_ request: URLRequest) -> AsyncThrowingStream<UInt8, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (bytes, response) = try await session.bytes(for: request)
                    guard let http = response as? HTTPURLResponse else {
                        throw StudioAPIError.invalidURL
                    }
                    if http.statusCode == 401 {
                        throw StudioAPIError.unauthorized
                    }
                    guard (200 ..< 300).contains(http.statusCode) else {
                        throw StudioAPIError.httpError(
                            statusCode: http.statusCode,
                            message: HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
                        )
                    }
                    for try await byte in bytes {
                        if Task.isCancelled { break }
                        continuation.yield(byte)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

struct TailnetStudioTransport: StudioHTTPTransport {
    let dial: @Sendable () async throws -> any ByteStreamConnection
    let projectId: String?

    init(
        projectId: String? = nil,
        dial: @escaping @Sendable () async throws -> any ByteStreamConnection
    ) {
        self.projectId = projectId
        self.dial = dial
    }

    func execute(_ request: URLRequest, timeout: TimeInterval) async throws -> (HTTPURLResponse, Data) {
        guard let url = request.url else {
            throw StudioAPIError.invalidURL
        }
        let targetProjectId = request.value(forHTTPHeaderField: StudioHubConstants.projectHeader) ?? projectId
        var extraHeaders: [(String, String)] = []
        if let targetProjectId, !targetProjectId.isEmpty {
            extraHeaders.append((StudioHubConstants.projectHeader, targetProjectId))
        }
        let payload = try TailnetHTTPCodec.serializeRequest(request, extraHeaders: extraHeaders)

        return try await withThrowingTaskGroup(of: (HTTPURLResponse, Data).self) { group in
            group.addTask {
                let conn = try await dial()
                do {
                    try await conn.write(Array(payload))
                    let (head, body) = try await TailnetHTTPCodec.readResponse(from: conn)
                    await conn.close()
                    return (head.makeHTTPURLResponse(url: url), body)
                } catch {
                    await conn.abort()
                    throw error
                }
            }
            group.addTask {
                try await Task.sleep(for: .seconds(max(1, timeout)))
                throw URLError(.timedOut)
            }
            guard let first = try await group.next() else {
                throw URLError(.unknown)
            }
            group.cancelAll()
            return first
        }
    }

    func streamBytes(_ request: URLRequest) -> AsyncThrowingStream<UInt8, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                var activeConn: (any ByteStreamConnection)?
                do {
                    let targetProjectId = request.value(forHTTPHeaderField: StudioHubConstants.projectHeader) ?? projectId
                    var extraHeaders: [(String, String)] = []
                    if let targetProjectId, !targetProjectId.isEmpty {
                        extraHeaders.append((StudioHubConstants.projectHeader, targetProjectId))
                    }
                    let payload = try TailnetHTTPCodec.serializeRequest(request, extraHeaders: extraHeaders)
                    let conn = try await dial()
                    activeConn = conn
                    try await conn.write(Array(payload))
                    let (head, initial) = try await TailnetHTTPCodec.readResponseHead(from: conn)
                    if head.statusCode == 401 {
                        await conn.abort()
                        throw StudioAPIError.unauthorized
                    }
                    guard (200 ..< 300).contains(head.statusCode) else {
                        await conn.abort()
                        throw StudioAPIError.httpError(
                            statusCode: head.statusCode,
                            message: head.reason.isEmpty ? HTTPURLResponse.localizedString(forStatusCode: head.statusCode) : head.reason
                        )
                    }
                    await TailnetHTTPCodec.streamDecodedBodyBytes(
                        head: head,
                        initial: initial,
                        from: conn,
                        continuation: continuation
                    )
                } catch {
                    if let activeConn {
                        await activeConn.abort()
                    }
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

struct SSEParsedEvent: Sendable, Equatable {
    let event: String
    let data: String
}

struct SSELineAccumulator: Sendable {
    private var currentEvent = "message"
    private var dataLines: [String] = []

    mutating func consume(line rawLine: String) -> SSEParsedEvent? {
        let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine

        if line.isEmpty {
            guard !dataLines.isEmpty else {
                currentEvent = "message"
                return nil
            }
            let event = SSEParsedEvent(
                event: currentEvent,
                data: dataLines.joined(separator: "\n")
            )
            currentEvent = "message"
            dataLines.removeAll(keepingCapacity: true)
            return event
        }

        if line.hasPrefix(":") {
            return nil
        }

        if let colonIndex = line.firstIndex(of: ":") {
            let field = String(line[..<colonIndex])
            var value = String(line[line.index(after: colonIndex)...])
            if value.hasPrefix(" ") {
                value.removeFirst()
            }
            switch field {
            case "event":
                currentEvent = value.isEmpty ? "message" : value
            case "data":
                dataLines.append(value)
            default:
                break
            }
        } else if line == "data" {
            dataLines.append("")
        }
        return nil
    }
}

enum StudioSSEEvent: Sendable {
    case snapshot(StudioSessionResponse)
    case liveState(StudioLiveState)
    case sessionUpdated(StudioSessionResponse)
    case draftUpdated(StudioSSEDraftUpdated)
    case decision(StudioSSEDecision)
}

enum StudioAPIError: LocalizedError, Sendable, Equatable {
    case invalidURL
    case unauthorized
    case unreachableHost(url: String, isPrivateLan: Bool, underlying: String)
    case httpError(statusCode: Int, message: String)
    case decodingError(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            "Review server URL is invalid."
        case .unauthorized:
            "Unauthorized capability token (HTTP 401). Re-copy the link or token from design-workbench review."
        case let .unreachableHost(url, isPrivateLan, underlying):
            if isPrivateLan {
                "로컬 Wi-Fi 주소(\(url))에 연결할 수 없습니다. 외부 네트워크(LTE/5G·다른 Wi-Fi)에서는 Mac에서 --transport cloudflared 로 실행해 주세요. 같은 Wi-Fi라면 iOS 설정에서 로컬 네트워크 권한을 확인하세요."
            } else {
                "검토 서버(\(url))에 연결할 수 없습니다: \(underlying)"
            }
        case let .httpError(statusCode, message):
            "Server error (HTTP \(statusCode)): \(message)"
        case let .decodingError(detail):
            "Invalid server response format: \(detail)"
        }
    }
}

struct StudioServerClient: Sendable {
    private let transport: any StudioHTTPTransport

    init(session: URLSession? = nil) {
        self.transport = URLSessionStudioTransport(session: session)
    }

    init(transport: any StudioHTTPTransport) {
        self.transport = transport
    }

    func fetchSession(target: StudioConnectionTarget) async throws -> StudioSessionResponse {
        let request = try makeRequest(target: target, path: "/api/session", method: "GET")
        do {
            let (response, data) = try await transport.execute(request, timeout: 10)
            try validateHTTPResponse(response, data: data)
            return try decodeJSON(StudioSessionResponse.self, from: data)
        } catch let apiError as StudioAPIError {
            throw apiError
        } catch let urlError as URLError {
            if urlError.code == .cancelled {
                throw CancellationError()
            }
            let unreachableCodes: Set<URLError.Code> = [
                .timedOut,
                .cannotFindHost,
                .cannotConnectToHost,
                .networkConnectionLost,
                .dnsLookupFailed,
                .notConnectedToInternet,
            ]
            if unreachableCodes.contains(urlError.code) {
                throw StudioAPIError.unreachableHost(
                    url: target.baseURL.absoluteString,
                    isPrivateLan: target.isPrivateLanIP,
                    underlying: urlError.localizedDescription
                )
            }
            throw urlError
        } catch let pairingError as StudioClientPairingError {
            throw StudioAPIError.unreachableHost(
                url: target.baseURL.absoluteString,
                isPrivateLan: false,
                underlying: pairingError.localizedDescription
            )
        }
    }

    func postLiveState(
        target: StudioConnectionTarget,
        patch: StudioLiveStatePatchRequest
    ) async throws -> StudioLiveState {
        var request = try makeRequest(target: target, path: "/api/live-state", method: "POST")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(patch)
        let (response, data) = try await transport.execute(request, timeout: 15)
        try validateHTTPResponse(response, data: data)
        let decoded = try decodeJSON(StudioLiveStatePatchResponse.self, from: data)
        return decoded.liveState
    }

    func postFeedback(
        target: StudioConnectionTarget,
        payload: StudioSubmitPayload
    ) async throws -> StudioFeedbackResponse {
        var request = try makeRequest(target: target, path: "/api/feedback", method: "POST")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(payload)
        let (response, data) = try await transport.execute(request, timeout: 15)
        try validateHTTPResponse(response, data: data)
        return try decodeJSON(StudioFeedbackResponse.self, from: data)
    }

    func postFinalize(
        target: StudioConnectionTarget,
        payload: StudioSubmitPayload
    ) async throws -> StudioFinalizeResponse {
        var request = try makeRequest(target: target, path: "/api/finalize", method: "POST")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(payload)
        let (response, data) = try await transport.execute(request, timeout: 15)
        try validateHTTPResponse(response, data: data)
        return try decodeJSON(StudioFinalizeResponse.self, from: data)
    }

    func streamEvents(target: StudioConnectionTarget) -> AsyncThrowingStream<StudioSSEEvent, Error> {
        AsyncThrowingStream { continuation in
            let liveness = SSELivenessState()
            let streamTask = Task {
                do {
                    var request = try makeRequest(target: target, path: "/api/events", method: "GET")
                    request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    let bytes = transport.streamBytes(request)

                    // Accumulate raw UTF-8 bytes by 0x0A so empty SSE frame delimiter lines are preserved.
                    var lineBuffer: [UInt8] = []
                    var accumulator = SSELineAccumulator()

                    for try await byte in bytes {
                        if Task.isCancelled { break }
                        liveness.touch()
                        if byte == 0x0A {
                            let line = String(decoding: lineBuffer, as: UTF8.self)
                            lineBuffer.removeAll(keepingCapacity: true)
                            if let parsed = accumulator.consume(line: line),
                               let decoded = try decodeSSEEvent(parsed) {
                                continuation.yield(decoded)
                            }
                        } else {
                            lineBuffer.append(byte)
                        }
                    }

                    if !lineBuffer.isEmpty {
                        let line = String(decoding: lineBuffer, as: UTF8.self)
                        if let parsed = accumulator.consume(line: line),
                           let decoded = try decodeSSEEvent(parsed) {
                            continuation.yield(decoded)
                        }
                    }
                    _ = accumulator.consume(line: "")
                    if liveness.timedOut {
                        throw URLError(.timedOut)
                    }
                    continuation.finish()
                } catch {
                    if liveness.timedOut {
                        continuation.finish(throwing: URLError(.timedOut))
                    } else {
                        continuation.finish(throwing: error)
                    }
                }
            }

            let watchdog = Task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(5))
                    if Task.isCancelled { break }
                    if liveness.ageSeconds() > .seconds(35) {
                        liveness.markTimedOut()
                        streamTask.cancel()
                        break
                    }
                }
            }

            continuation.onTermination = { _ in
                watchdog.cancel()
                streamTask.cancel()
            }
        }
    }

    private final class SSELivenessState: @unchecked Sendable {
        private let lock = NSLock()
        private var lastByteAt = ContinuousClock.now
        private(set) var timedOut = false

        func touch() {
            lock.withLock { lastByteAt = .now }
        }

        func markTimedOut() {
            lock.withLock { timedOut = true }
        }

        func ageSeconds() -> Duration {
            lock.withLock { ContinuousClock.now - lastByteAt }
        }
    }

    func makeRequest(
        target: StudioConnectionTarget,
        path: String,
        method: String
    ) throws -> URLRequest {
        guard let url = URL(string: path, relativeTo: target.baseURL)?.absoluteURL else {
            throw StudioAPIError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        if let token = target.token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue(token, forHTTPHeaderField: "X-Review-Token")
        }
        return request
    }

    private func validateHTTPResponse(_ response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else {
            throw StudioAPIError.invalidURL
        }
        if http.statusCode == 401 {
            throw StudioAPIError.unauthorized
        }
        guard (200 ..< 300).contains(http.statusCode) else {
            let bodyMessage = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw StudioAPIError.httpError(
                statusCode: http.statusCode,
                message: bodyMessage.isEmpty ? HTTPURLResponse.localizedString(forStatusCode: http.statusCode) : bodyMessage
            )
        }
    }

    private func decodeJSON<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw StudioAPIError.decodingError(error.localizedDescription)
        }
    }

    private func decodeSSEEvent(_ parsed: SSEParsedEvent) throws -> StudioSSEEvent? {
        guard let data = parsed.data.data(using: .utf8) else { return nil }
        switch parsed.event {
        case "snapshot":
            return .snapshot(try decodeJSON(StudioSessionResponse.self, from: data))
        case "live_state":
            return .liveState(try decodeJSON(StudioSSELiveStateEnvelope.self, from: data).liveState)
        case "session_updated":
            return .sessionUpdated(try decodeJSON(StudioSessionResponse.self, from: data))
        case "draft_updated":
            return .draftUpdated(try decodeJSON(StudioSSEDraftUpdated.self, from: data))
        case "decision":
            return .decision(try decodeJSON(StudioSSEDecision.self, from: data))
        default:
            return nil
        }
    }
}

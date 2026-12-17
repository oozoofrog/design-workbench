#if os(macOS) && canImport(SwiftalPreview)
import Foundation

/// Return the exact source to present for approval. Never fetch it again after review.
enum NativePreviewSource {
    private static let limit = 1_048_576

    private enum Failure: String, LocalizedError {
        case address = "사용자 이름이나 암호가 없는 HTTPS 주소를 입력해 주세요."
        case response = "다운로드하지 못했습니다. 리디렉션이 없는 Swift 원본 파일 주소를 확인해 주세요."
        case size = "1 MiB 이하의 Swift 파일을 열어 주세요."
        case source = "비어 있지 않은 UTF-8 Swift 소스 파일이 필요합니다."

        var errorDescription: String? { rawValue }
    }

    @concurrent static func read(file: URL) async throws -> String {
        guard file.isFileURL, file.pathExtension.lowercased() == "swift",
              try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw Failure.source
        }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        return try decode(handle.read(upToCount: limit + 1) ?? Data())
    }

    private static func decode(_ data: Data) throws -> String {
        guard data.count <= limit else { throw Failure.size }
        guard let source = String(data: data, encoding: .utf8),
              !source.contains("\0"), !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw Failure.source
        }
        return source
    }

    // Keep the download bound to the exact HTTPS origin and path the user entered.
    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    @concurrent static func download(_ address: String) async throws -> String {
        guard let url = URL(string: address), url.scheme?.lowercased() == "https",
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else {
            throw Failure.address
        }
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        let session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.scheme?.lowercased() == "https" else { throw Failure.response }
        guard http.expectedContentLength <= Int64(limit) else { throw Failure.size }
        var data = Data()
        for try await byte in bytes {
            if data.count.isMultiple(of: 4096) { try Task.checkCancellation() }
            guard data.count < limit else { throw Failure.size }
            data.append(byte)
        }
        return try decode(data)
    }
}
#endif

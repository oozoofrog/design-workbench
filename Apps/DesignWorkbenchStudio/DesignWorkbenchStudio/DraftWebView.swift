import SwiftUI
import WebKit

/// Custom scheme handler isolating prototype HTML inside `dw-draft://<projectId>/drafts/...`
/// so untrusted draft JS can only issue `GET`/`HEAD` requests under `/drafts/` and cannot hit `/api/*` or `/v1/hub/*`.
final class DraftSchemeHandler: NSObject, WKURLSchemeHandler, @unchecked Sendable {
    typealias Loader = @Sendable (URLRequest) async throws -> (HTTPURLResponse, Data)

    private let lock = NSLock()
    private var loader: Loader?
    private var activeTasks: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var stoppedTaskIDs: Set<ObjectIdentifier> = []

    func setLoader(_ loader: Loader?) {
        lock.withLock {
            self.loader = loader
        }
    }

    static func evaluateDraftPolicy(for url: URL, method: String?) -> (allowed: Bool, projectId: String?, upstreamTarget: String?) {
        let normalizedMethod = (method ?? "GET").uppercased()
        guard normalizedMethod == "GET" || normalizedMethod == "HEAD" else {
            return (false, nil, nil)
        }
        guard url.scheme?.lowercased() == StudioHubConstants.draftScheme,
              let projectId = url.host,
              !projectId.isEmpty else {
            return (false, nil, nil)
        }
        let path = url.path.isEmpty ? "/" : url.path
        guard path == "/drafts" || path.hasPrefix("/drafts/") else {
            return (false, nil, nil)
        }
        let target = if let query = url.query, !query.isEmpty {
            "\(path)?\(query)"
        } else {
            path
        }
        return (true, projectId, target)
    }

    static func directoryRedirectHTML(location: String) -> Data? {
        guard location.hasPrefix("/drafts/"),
              let jsonLiteralData = try? JSONEncoder().encode(location),
              let jsonLiteral = String(data: jsonLiteralData, encoding: .utf8) else {
            return nil
        }
        let html = """
        <!doctype html>
        <meta charset="utf-8">
        <script>location.replace(\(jsonLiteral));</script>
        """
        return Data(html.utf8)
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        let taskID = ObjectIdentifier(urlSchemeTask as AnyObject)
        guard let url = urlSchemeTask.request.url else {
            urlSchemeTask.didFailWithError(URLError(.badURL))
            return
        }

        let policy = Self.evaluateDraftPolicy(for: url, method: urlSchemeTask.request.httpMethod)
        guard policy.allowed,
              let projectId = policy.projectId,
              let upstreamTarget = policy.upstreamTarget else {
            let forbidden = HTTPURLResponse(
                url: url,
                statusCode: 403,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "text/plain; charset=utf-8", "Cache-Control": "no-store"]
            )!
            urlSchemeTask.didReceive(forbidden)
            urlSchemeTask.didReceive(Data("Draft scheme only permits GET/HEAD under /drafts/.".utf8))
            urlSchemeTask.didFinish()
            return
        }

        let currentLoader = lock.withLock { self.loader }
        guard let currentLoader else {
            urlSchemeTask.didFailWithError(URLError(.cannotConnectToHost))
            return
        }

        guard let upstreamURL = URL(string: "https://design-studio.tailnet\(upstreamTarget)") else {
            urlSchemeTask.didFailWithError(URLError(.badURL))
            return
        }
        var forwarded = URLRequest(url: upstreamURL)
        forwarded.httpMethod = urlSchemeTask.request.httpMethod ?? "GET"
        forwarded.setValue(projectId, forHTTPHeaderField: StudioHubConstants.projectHeader)
        if let accept = urlSchemeTask.request.value(forHTTPHeaderField: "Accept") {
            forwarded.setValue(accept, forHTTPHeaderField: "Accept")
        }

        let work = Task {
            do {
                let (upstreamResponse, data) = try await currentLoader(forwarded)
                guard !self.consumeIfStopped(taskID) else { return }

                let status = upstreamResponse.statusCode
                if [301, 302, 307, 308].contains(status),
                   let rawLocation = upstreamResponse.value(forHTTPHeaderField: "Location"),
                   let redirectBody = Self.directoryRedirectHTML(location: rawLocation) {
                    let ok = HTTPURLResponse(
                        url: url,
                        statusCode: 200,
                        httpVersion: "HTTP/1.1",
                        headerFields: [
                            "Content-Type": "text/html; charset=utf-8",
                            "Cache-Control": "no-store",
                            "Content-Length": "\(redirectBody.count)",
                        ]
                    )!
                    urlSchemeTask.didReceive(ok)
                    urlSchemeTask.didReceive(redirectBody)
                    urlSchemeTask.didFinish()
                    return
                }

                var headers: [String: String] = [:]
                for (key, value) in upstreamResponse.allHeaderFields {
                    guard let k = key as? String, let v = value as? String else { continue }
                    let lower = k.lowercased()
                    if lower == "transfer-encoding" || lower == "connection" || lower == "set-cookie" {
                        continue
                    }
                    headers[k] = v
                }
                let finalResponse = HTTPURLResponse(
                    url: url,
                    statusCode: status,
                    httpVersion: "HTTP/1.1",
                    headerFields: headers
                ) ?? HTTPURLResponse(url: url, mimeType: nil, expectedContentLength: data.count, textEncodingName: nil)
                urlSchemeTask.didReceive(finalResponse)
                if !data.isEmpty {
                    urlSchemeTask.didReceive(data)
                }
                urlSchemeTask.didFinish()
            } catch {
                guard !self.consumeIfStopped(taskID) else { return }
                urlSchemeTask.didFailWithError(error)
            }
        }

        lock.withLock {
            activeTasks[taskID] = work
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
        let taskID = ObjectIdentifier(urlSchemeTask as AnyObject)
        let work = lock.withLock { () -> Task<Void, Never>? in
            stoppedTaskIDs.insert(taskID)
            return activeTasks.removeValue(forKey: taskID)
        }
        work?.cancel()
    }

    private func consumeIfStopped(_ taskID: ObjectIdentifier) -> Bool {
        lock.withLock {
            activeTasks.removeValue(forKey: taskID)
            return stoppedTaskIDs.remove(taskID) != nil
        }
    }
}

struct DraftWebView: View {
    let draftURL: URL
    let token: String?
    let reloadNonce: Int
    var schemeLoader: DraftSchemeHandler.Loader? = nil
    var grayscaleWireframe: Bool = false

    @State private var isLoading: Bool = true
    @State private var pageTitle: String = ""
    @State private var loadError: String?

    var body: some View {
        ZStack {
            DraftWebRepresentable(
                url: draftURL,
                token: token,
                reloadNonce: reloadNonce,
                schemeLoader: schemeLoader,
                grayscaleWireframe: grayscaleWireframe,
                isLoading: $isLoading,
                pageTitle: $pageTitle,
                loadError: $loadError
            )

            if isLoading {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("Loading Prototype...")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(16)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
            }

            if let loadError {
                ContentUnavailableView {
                    Label("Draft Failed to Load", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(loadError)
                }
                .background(.background)
            }
        }
    }
}

@MainActor
private final class DraftWebCoordinator: NSObject, WKNavigationDelegate {
    let schemeHandler = DraftSchemeHandler()
    var lastLoadedURL: URL?
    var lastLoadedToken: String?
    var lastReloadNonce: Int = -1
    var grayscaleWireframeEnabled: Bool = false
    var isLoadingBinding: Binding<Bool>
    var pageTitleBinding: Binding<String>
    var loadErrorBinding: Binding<String?>

    init(
        isLoading: Binding<Bool>,
        pageTitle: Binding<String>,
        loadError: Binding<String?>
    ) {
        self.isLoadingBinding = isLoading
        self.pageTitleBinding = pageTitle
        self.loadErrorBinding = loadError
    }

    func applyGrayscaleWireframe(in webView: WKWebView, enabled: Bool) {
        grayscaleWireframeEnabled = enabled
        let js: String
        if enabled {
            js = """
            (function(){
              var id = 'dw-wireframe-silhouette-style';
              if (!document.getElementById(id)) {
                var s = document.createElement('style');
                s.id = id;
                s.textContent = 'html { filter: grayscale(1) !important; } * { font-family: -apple-system, BlinkMacSystemFont, "Helvetica Neue", sans-serif !important; }';
                (document.head || document.documentElement).appendChild(s);
              }
            })();
            """
        } else {
            js = """
            (function(){
              var el = document.getElementById('dw-wireframe-silhouette-style');
              if (el) el.remove();
            })();
            """
        }
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    func loadIfNeeded(
        in webView: WKWebView,
        url: URL,
        token: String?,
        reloadNonce: Int,
        schemeLoader: DraftSchemeHandler.Loader?,
        grayscaleWireframe: Bool
    ) {
        schemeHandler.setLoader(schemeLoader)
        let wireframeChanged = grayscaleWireframeEnabled != grayscaleWireframe
        grayscaleWireframeEnabled = grayscaleWireframe

        let shouldReload =
            lastLoadedURL != url ||
            lastLoadedToken != token ||
            lastReloadNonce != reloadNonce
        if !shouldReload {
            if wireframeChanged {
                applyGrayscaleWireframe(in: webView, enabled: grayscaleWireframe)
            }
            return
        }

        lastLoadedURL = url
        lastLoadedToken = token
        lastReloadNonce = reloadNonce
        loadErrorBinding.wrappedValue = nil
        isLoadingBinding.wrappedValue = true

        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        webView.load(request)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        isLoadingBinding.wrappedValue = true
        loadErrorBinding.wrappedValue = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoadingBinding.wrappedValue = false
        pageTitleBinding.wrappedValue = webView.title ?? ""
        if grayscaleWireframeEnabled {
            applyGrayscaleWireframe(in: webView, enabled: true)
        }
    }

    func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: Error
    ) {
        isLoadingBinding.wrappedValue = false
        if (error as NSError).code != NSURLErrorCancelled {
            loadErrorBinding.wrappedValue = error.localizedDescription
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        isLoadingBinding.wrappedValue = false
        if (error as NSError).code != NSURLErrorCancelled {
            loadErrorBinding.wrappedValue = error.localizedDescription
        }
    }
}

#if os(macOS)
private struct DraftWebRepresentable: NSViewRepresentable {
    let url: URL
    let token: String?
    let reloadNonce: Int
    let schemeLoader: DraftSchemeHandler.Loader?
    let grayscaleWireframe: Bool
    @Binding var isLoading: Bool
    @Binding var pageTitle: String
    @Binding var loadError: String?

    func makeCoordinator() -> DraftWebCoordinator {
        DraftWebCoordinator(isLoading: $isLoading, pageTitle: $pageTitle, loadError: $loadError)
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.setURLSchemeHandler(context.coordinator.schemeHandler, forURLScheme: StudioHubConstants.draftScheme)
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        context.coordinator.loadIfNeeded(
            in: webView,
            url: url,
            token: token,
            reloadNonce: reloadNonce,
            schemeLoader: schemeLoader,
            grayscaleWireframe: grayscaleWireframe
        )
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.loadIfNeeded(
            in: webView,
            url: url,
            token: token,
            reloadNonce: reloadNonce,
            schemeLoader: schemeLoader,
            grayscaleWireframe: grayscaleWireframe
        )
    }
}
#else
private struct DraftWebRepresentable: UIViewRepresentable {
    let url: URL
    let token: String?
    let reloadNonce: Int
    let schemeLoader: DraftSchemeHandler.Loader?
    let grayscaleWireframe: Bool
    @Binding var isLoading: Bool
    @Binding var pageTitle: String
    @Binding var loadError: String?

    func makeCoordinator() -> DraftWebCoordinator {
        DraftWebCoordinator(isLoading: $isLoading, pageTitle: $pageTitle, loadError: $loadError)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.setURLSchemeHandler(context.coordinator.schemeHandler, forURLScheme: StudioHubConstants.draftScheme)
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        context.coordinator.loadIfNeeded(
            in: webView,
            url: url,
            token: token,
            reloadNonce: reloadNonce,
            schemeLoader: schemeLoader,
            grayscaleWireframe: grayscaleWireframe
        )
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.loadIfNeeded(
            in: webView,
            url: url,
            token: token,
            reloadNonce: reloadNonce,
            schemeLoader: schemeLoader,
            grayscaleWireframe: grayscaleWireframe
        )
    }
}
#endif

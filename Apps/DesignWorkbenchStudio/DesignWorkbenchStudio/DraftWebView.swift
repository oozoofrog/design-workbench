import SwiftUI
import WebKit

struct DraftWebView: View {
    let draftURL: URL
    let token: String?
    let reloadNonce: Int

    @State private var isLoading: Bool = true
    @State private var pageTitle: String = ""
    @State private var loadError: String?

    var body: some View {
        ZStack {
            DraftWebRepresentable(
                url: draftURL,
                token: token,
                reloadNonce: reloadNonce,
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
    var lastLoadedURL: URL?
    var lastLoadedToken: String?
    var lastReloadNonce: Int = -1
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

    func loadIfNeeded(in webView: WKWebView, url: URL, token: String?, reloadNonce: Int) {
        let shouldReload =
            lastLoadedURL != url ||
            lastLoadedToken != token ||
            lastReloadNonce != reloadNonce
        guard shouldReload else { return }

        lastLoadedURL = url
        lastLoadedToken = token
        lastReloadNonce = reloadNonce
        loadErrorBinding.wrappedValue = nil
        isLoadingBinding.wrappedValue = true

        Task { @MainActor in
            if let token, !token.isEmpty, let host = url.host,
               let cookie = HTTPCookie(properties: [
                   .domain: host,
                   .path: "/",
                   .name: "dw_review_token",
                   .value: token,
                   .secure: (url.scheme?.lowercased() == "https")
               ]) {
                await webView.configuration.websiteDataStore.httpCookieStore.setCookie(cookie)
            }

            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
            if let token, !token.isEmpty {
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                request.setValue(token, forHTTPHeaderField: "X-Review-Token")
            }
            webView.load(request)
        }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        isLoadingBinding.wrappedValue = true
        loadErrorBinding.wrappedValue = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoadingBinding.wrappedValue = false
        pageTitleBinding.wrappedValue = webView.title ?? ""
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
    @Binding var isLoading: Bool
    @Binding var pageTitle: String
    @Binding var loadError: String?

    func makeCoordinator() -> DraftWebCoordinator {
        DraftWebCoordinator(isLoading: $isLoading, pageTitle: $pageTitle, loadError: $loadError)
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        context.coordinator.loadIfNeeded(in: webView, url: url, token: token, reloadNonce: reloadNonce)
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.loadIfNeeded(in: webView, url: url, token: token, reloadNonce: reloadNonce)
    }
}
#else
private struct DraftWebRepresentable: UIViewRepresentable {
    let url: URL
    let token: String?
    let reloadNonce: Int
    @Binding var isLoading: Bool
    @Binding var pageTitle: String
    @Binding var loadError: String?

    func makeCoordinator() -> DraftWebCoordinator {
        DraftWebCoordinator(isLoading: $isLoading, pageTitle: $pageTitle, loadError: $loadError)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        context.coordinator.loadIfNeeded(in: webView, url: url, token: token, reloadNonce: reloadNonce)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.loadIfNeeded(in: webView, url: url, token: token, reloadNonce: reloadNonce)
    }
}
#endif

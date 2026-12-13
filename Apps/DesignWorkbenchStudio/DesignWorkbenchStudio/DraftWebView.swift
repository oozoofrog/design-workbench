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

// MARK: - Live Dial Bridge

/// Everything the injected JS needs, precomputed in Swift so the script itself stays logic-light.
struct DraftDialPayload: Codable, Equatable, Sendable {
    var theme: String
    var isDark: Bool
    var isHighContrast: Bool
    var grayscaleWireframe: Bool
    var hasTheme: Bool
    var dials: DialSettings
    var defaultDials: DialSettings?
    var cssVars: [String: String]
    var rootAliases: [String: String]
    var aliasNames: [String]
    var densityScale: Double
    var densityRatio: Double
    var borderWidthFactor: Double
    var roundnessFactor: Double
    var durationFast: Int
    var durationBase: Int
    var durationSlow: Int
    var easing: String
    var warmthFilter: String
    var htmlFilter: String
    var borderColor: String?
}

enum DraftDialBridge {
    static let aliasNames = [
        "--bg", "--canvas", "--surface", "--panel", "--card", "--elevated", "--surface-elevated",
        "--ink", "--text", "--text-primary", "--muted", "--text-secondary",
        "--line", "--border", "--divider", "--accent", "--accent-fg",
    ]

    private static func num(_ v: Double) -> String {
        var s = String(format: "%.3f", v)
        while s.contains(".") && (s.hasSuffix("0") || s.hasSuffix(".")) { s.removeLast() }
        return s
    }

    private static func px(_ v: CGFloat) -> String { num(Double(v)) + "px" }

    private static func densityScale(_ density: Double) -> Double {
        1.40 - (min(max(density, 0), 100) / 100) * 0.75
    }

    /// 0 → 0x, reference → 1x, 100 → 2x.
    private static func roundnessFactor(_ r: Double, ref: Double) -> Double {
        let ref = min(max(ref, 1), 99)
        let r = min(max(r, 0), 100)
        return r <= ref ? r / ref : 1 + (r - ref) / (100 - ref)
    }

    static func makePayload(
        theme: ResolvedStudioTheme?,
        dials: DialSettings,
        defaultDials: DialSettings?,
        isDark: Bool,
        isHighContrast: Bool,
        grayscaleWireframe: Bool
    ) -> DraftDialPayload {
        let ref = defaultDials ?? DialSettings(density: 50, warmth: 50, borderClarity: 50, roundness: 50, motion: 50)
        let scale = theme.map { Double($0.densityScale) } ?? densityScale(dials.density)
        let ratio = min(max(scale / densityScale(ref.density), 0.55), 1.55)
        let clarityWidth: (Double) -> Double = { 0.5 + 2.0 * min(max($0, 0), 100) / 100 }
        let borderFactor = clarityWidth(dials.borderClarity) / clarityWidth(ref.borderClarity)
        let roundFactor = roundnessFactor(dials.roundness, ref: ref.roundness)

        let motion = min(max(dials.motion, 0), 100)
        let mFactor = motion / 100
        let fast = theme?.durationFastMs ?? Int((60 + mFactor * 140).rounded())
        let base = theme?.durationBaseMs ?? Int((100 + mFactor * 260).rounded())
        let slow = theme?.durationSlowMs ?? Int((160 + mFactor * 380).rounded())
        let easing: String = theme?.motionEasing ?? (
            mFactor < 0.35 ? "cubic-bezier(0.2, 0, 0, 1)"
            : mFactor < 0.7 ? "cubic-bezier(0.22, 1, 0.36, 1)"
            : "cubic-bezier(0.34, 1.35, 0.64, 1)"
        )

        let wd = dials.warmth - ref.warmth
        var warmthFilter = ""
        if abs(wd) > 1 {
            let span = wd > 0 ? max(100 - ref.warmth, 1) : max(ref.warmth, 1)
            let d = min(max(wd / span, -1), 1)
            if d > 0 {
                warmthFilter = "sepia(\(num(0.18 * d))) saturate(\(num(1 + 0.10 * d)))"
            } else {
                let c = -d
                warmthFilter = "hue-rotate(\(num(-8 * c))deg) saturate(\(num(1 + 0.06 * c)))"
            }
        }

        var vars: [String: String] = [
            "--dw-density-scale": num(scale),
            "--dw-warmth": num(dials.warmth / 100),
            "--dw-border-clarity": num(dials.borderClarity / 100),
            "--dw-roundness": num(dials.roundness / 100),
            "--dw-motion": num(motion / 100),
            "--dw-duration-fast": "\(fast)ms",
            "--dw-duration-base": "\(base)ms",
            "--dw-duration-slow": "\(slow)ms",
            "--dw-easing": easing,
        ]
        var aliases: [String: String] = [:]
        var borderColor: String?
        if let t = theme {
            let s = t.scheme
            vars["--dw-color-canvas"] = s.canvas
            vars["--dw-color-surface"] = s.surface
            vars["--dw-color-surface-elevated"] = s.surfaceElevated
            vars["--dw-color-text-primary"] = s.textPrimary
            vars["--dw-color-text-secondary"] = s.textSecondary
            vars["--dw-color-border"] = s.border
            vars["--dw-color-border-strong"] = s.borderStrong
            vars["--dw-color-accent"] = s.accent
            vars["--dw-color-accent-foreground"] = s.accentForeground
            vars["--dw-color-danger"] = s.danger
            vars["--dw-color-success"] = s.success
            vars["--dw-color-warning"] = s.warning
            vars["--dw-space-xs"] = px(t.spacingXS)
            vars["--dw-space-sm"] = px(t.spacingSM)
            vars["--dw-space-md"] = px(t.spacingMD)
            vars["--dw-space-lg"] = px(t.spacingLG)
            vars["--dw-space-panel"] = px(t.panelPadding)
            vars["--dw-space-row-gap"] = px(t.rowGap)
            vars["--dw-radius-sm"] = px(t.radiusSM)
            vars["--dw-radius-md"] = px(t.radiusMD)
            vars["--dw-radius-lg"] = px(t.radiusLG)
            vars["--dw-border-width"] = px(t.borderWidth)
            vars["--dw-border-strong-width"] = px(t.strongBorderWidth)
            aliases = [
                "--bg": s.canvas, "--canvas": s.canvas,
                "--surface": s.surface, "--panel": s.surface, "--card": s.surface,
                "--elevated": s.surfaceElevated, "--surface-elevated": s.surfaceElevated,
                "--ink": s.textPrimary, "--text": s.textPrimary, "--text-primary": s.textPrimary,
                "--muted": s.textSecondary, "--text-secondary": s.textSecondary,
                "--line": s.border, "--border": s.border, "--divider": s.border,
                "--accent": s.accent, "--accent-fg": s.accentForeground,
            ]
            if abs(dials.borderClarity - ref.borderClarity) > 0.5 {
                borderColor = dials.borderClarity > 60 ? s.borderStrong : s.border
            }
        }

        return DraftDialPayload(
            theme: isDark ? "dark" : "light",
            isDark: isDark,
            isHighContrast: isHighContrast,
            grayscaleWireframe: grayscaleWireframe,
            hasTheme: theme != nil,
            dials: dials,
            defaultDials: defaultDials,
            cssVars: vars,
            rootAliases: aliases,
            aliasNames: aliasNames,
            densityScale: scale,
            densityRatio: ratio,
            borderWidthFactor: borderFactor,
            roundnessFactor: roundFactor,
            durationFast: fast,
            durationBase: base,
            durationSlow: slow,
            easing: easing,
            warmthFilter: warmthFilter,
            htmlFilter: grayscaleWireframe ? "grayscale(1)" : warmthFilter,
            borderColor: borderColor
        )
    }

    static func encodePayload(_ payload: DraftDialPayload) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(payload), let s = String(data: data, encoding: .utf8) else { return "null" }
        // U+2028/2029 are legal in modern JS strings, but escape them anyway for older engines.
        return s.replacingOccurrences(of: "\u{2028}", with: "\\u2028").replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }

    static func makeSyncScript(
        theme: ResolvedStudioTheme?,
        dials: DialSettings,
        defaultDials: DialSettings?,
        isDark: Bool,
        isHighContrast: Bool,
        grayscaleWireframe: Bool
    ) -> String {
        makeSyncScript(payload: makePayload(
            theme: theme, dials: dials, defaultDials: defaultDials,
            isDark: isDark, isHighContrast: isHighContrast, grayscaleWireframe: grayscaleWireframe
        ))
    }

    static let payloadBegin = "/*DW_PAYLOAD_BEGIN*/"
    static let payloadEnd = "/*DW_PAYLOAD_END*/"

    static func makeSyncScript(payload: DraftDialPayload) -> String {
        "(function(P){\n" + runtimeBody + "\n})(" + payloadBegin + encodePayload(payload) + payloadEnd + ");"
    }

    private static let runtimeBody = #"""
    try {
      var d = document, root = d.documentElement;
      if (!root || !d.body) return;
      var px = function (s) { var v = parseFloat(s); return isFinite(v) ? v : 0; };
      var near1 = function (v) { return Math.abs(v - 1) < 0.001; };
      var SIDES = ['Top', 'Right', 'Bottom', 'Left'];
      var CORNERS = ['TopLeft', 'TopRight', 'BottomRight', 'BottomLeft'];
      var B = window.__dwBaseline;
      if (!B) {
        B = { aliases: {}, items: [] };
        var rcs = getComputedStyle(root);
        P.aliasNames.forEach(function (n) {
          var v = rcs.getPropertyValue(n);
          if (v && v.trim()) B.aliases[n] = v.trim();
        });
        var skip = { HTML: 1, HEAD: 1, SCRIPT: 1, STYLE: 1, LINK: 1, META: 1, TITLE: 1, NOSCRIPT: 1, SVG: 1 };
        var all = d.body.querySelectorAll('*');
        for (var i = 0; i < all.length; i++) {
          var el = all[i];
          if (skip[el.tagName.toUpperCase()] || el.id === 'dw-motion-preview-bar') continue;
          if (el.closest('svg') || !el.getClientRects().length) continue;
          var c = getComputedStyle(el), it = { el: el, o: {} };
          var pad = SIDES.map(function (s) { return px(c['padding' + s]); });
          if (pad.some(function (v) { return v > 0; })) it.pad = pad;
          var rg = px(c.rowGap), cg = px(c.columnGap);
          if (rg > 0 || cg > 0) it.gap = [rg, cg];
          var bw = SIDES.map(function (s) { return px(c['border' + s + 'Width']); });
          if (bw.some(function (v) { return v > 0; })) it.bw = bw;
          var rawR = CORNERS.map(function (k) { return c['border' + k + 'Radius']; });
          if (!rawR.some(function (v) { return String(v).indexOf('%') >= 0; })) {
            var br = rawR.map(px), mx = Math.max.apply(null, br);
            var rc = el.getBoundingClientRect();
            var round = Math.abs(rc.width - rc.height) < 1 && mx >= rc.width * 0.48;
            var pill = mx >= Math.min(rc.width, rc.height) * 0.48;
            if (mx > 0 && mx < 900 && !round && !pill) it.br = br;
          }
          if (it.pad || it.gap || it.bw || it.br) {
            el.setAttribute('data-dw-dialed', '');
            B.items.push(it);
          }
        }
        window.__dwBaseline = B;
      }

      var head = d.head || root;
      var vars = Object.keys(P.cssVars).sort().map(function (k) { return k + ':' + P.cssVars[k]; }).join(';');
      var css = ':root{' + vars + '}';
      if (P.htmlFilter) css += 'html{filter:' + P.htmlFilter + ' !important}';
      css += 'html [data-dw-dialed]{transition-property:padding,gap,border-width,border-color,border-radius,background-color,color;' +
        'transition-duration:var(--dw-duration-base);transition-timing-function:var(--dw-easing)}';
      var st = d.getElementById('dw-live-dials-style');
      if (!st) { st = d.createElement('style'); st.id = 'dw-live-dials-style'; head.appendChild(st); }
      if (st.textContent !== css) st.textContent = css;

      var ws = d.getElementById('dw-wireframe-silhouette-style');
      if (P.grayscaleWireframe) {
        if (!ws) {
          ws = d.createElement('style'); ws.id = 'dw-wireframe-silhouette-style';
          ws.textContent = '* { font-family: -apple-system, BlinkMacSystemFont, "Helvetica Neue", sans-serif !important; }';
          head.appendChild(ws);
        }
      } else if (ws) { ws.remove(); }

      root.dataset.theme = P.isDark ? 'dark' : 'light';
      root.dataset.dwContrast = P.isHighContrast ? 'more' : 'normal';
      root.style.colorScheme = P.isDark ? 'dark' : 'light';
      Object.keys(P.rootAliases).forEach(function (n) {
        if (B.aliases[n] !== undefined) root.style.setProperty(n, P.rootAliases[n]);
      });

      var setP = function (it, prop, val) {
        var s = it.el.style;
        if (!(prop in it.o)) it.o[prop] = s.getPropertyValue(prop);
        s.setProperty(prop, val === null ? it.o[prop] : val);
      };
      var f2 = function (v) { return v.toFixed(2) + 'px'; };
      var dr = near1(P.densityRatio) ? null : P.densityRatio;
      var bf = near1(P.borderWidthFactor) ? null : P.borderWidthFactor;
      var rf = near1(P.roundnessFactor) ? null : P.roundnessFactor;
      B.items.forEach(function (it) {
        if (it.pad) SIDES.forEach(function (s, k) {
          setP(it, 'padding-' + s.toLowerCase(), dr === null ? null : f2(it.pad[k] * dr));
        });
        if (it.gap) {
          setP(it, 'row-gap', dr === null ? null : f2(it.gap[0] * dr));
          setP(it, 'column-gap', dr === null ? null : f2(it.gap[1] * dr));
        }
        if (it.bw) SIDES.forEach(function (s, k) {
          if (!(it.bw[k] > 0)) return;
          var l = s.toLowerCase();
          setP(it, 'border-' + l + '-width', bf === null ? null : f2(Math.max(0.5, it.bw[k] * bf)));
          setP(it, 'border-' + l + '-color', P.borderColor ? P.borderColor : null);
        });
        if (it.br) CORNERS.forEach(function (k, i) {
          var n = k.replace(/([A-Z])/g, '-$1').toLowerCase().slice(1);
          setP(it, 'border-' + n + '-radius', rf === null ? null : f2(it.br[i] * rf));
        });
      });

      var m = P.dials.motion;
      if (window.__dwLastMotion !== undefined && window.__dwLastMotion !== m && d.body.animate) {
        var bar = d.getElementById('dw-motion-preview-bar');
        if (!bar) {
          bar = d.createElement('div'); bar.id = 'dw-motion-preview-bar';
          bar.style.cssText = 'position:fixed;top:0;left:0;width:100%;height:3px;pointer-events:none;' +
            'z-index:2147483647;transform-origin:left center;opacity:0;';
          d.body.appendChild(bar);
        }
        bar.style.background = P.cssVars['--dw-color-accent'] || '#0A84FF';
        var sx = Math.max(0.04, m / 100);
        bar.animate(
          [{ transform: 'scaleX(0)', opacity: 1, offset: 0 },
           { transform: 'scaleX(' + sx + ')', opacity: 1, offset: 0.75 },
           { transform: 'scaleX(' + sx + ')', opacity: 0, offset: 1 }],
          { duration: P.durationBase, easing: P.easing }
        );
      }
      window.__dwLastMotion = m;

      window.__dwDials = P;
      window.dispatchEvent(new CustomEvent('dw:dials-change', { detail: P }));
    } catch (e) { if (window.console) console.warn('dw dial bridge', e); }
    """#
}

struct DraftWebView: View {
    let draftURL: URL
    let token: String?
    let reloadNonce: Int
    var schemeLoader: DraftSchemeHandler.Loader? = nil
    var grayscaleWireframe: Bool = false
    var theme: ResolvedStudioTheme? = nil
    var dials: DialSettings = DialSettings(density: 50, warmth: 50, borderClarity: 50, roundness: 50, motion: 50)
    var defaultDials: DialSettings? = nil
    var isDark: Bool = false
    var isHighContrast: Bool = false

    @State private var isLoading: Bool = true
    @State private var pageTitle: String = ""
    @State private var loadError: String?

    private var payload: DraftDialPayload {
        DraftDialBridge.makePayload(
            theme: theme, dials: dials, defaultDials: defaultDials,
            isDark: isDark, isHighContrast: isHighContrast, grayscaleWireframe: grayscaleWireframe
        )
    }

    var body: some View {
        ZStack {
            DraftWebRepresentable(
                url: draftURL,
                token: token,
                reloadNonce: reloadNonce,
                schemeLoader: schemeLoader,
                payload: payload,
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
    var currentPayload: DraftDialPayload?
    var lastAppliedPayload: DraftDialPayload?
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

    func applyPayload(in webView: WKWebView, payload: DraftDialPayload) {
        lastAppliedPayload = payload
        webView.evaluateJavaScript(DraftDialBridge.makeSyncScript(payload: payload), completionHandler: nil)
    }

    func loadIfNeeded(
        in webView: WKWebView,
        url: URL,
        token: String?,
        reloadNonce: Int,
        schemeLoader: DraftSchemeHandler.Loader?,
        payload: DraftDialPayload
    ) {
        schemeHandler.setLoader(schemeLoader)
        currentPayload = payload

        let shouldReload =
            lastLoadedURL != url ||
            lastLoadedToken != token ||
            lastReloadNonce != reloadNonce
        if !shouldReload {
            if lastAppliedPayload != payload {
                applyPayload(in: webView, payload: payload)
            }
            return
        }

        lastLoadedURL = url
        lastLoadedToken = token
        lastReloadNonce = reloadNonce
        lastAppliedPayload = nil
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
        if let payload = currentPayload {
            applyPayload(in: webView, payload: payload)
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
    let payload: DraftDialPayload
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
            in: webView, url: url, token: token, reloadNonce: reloadNonce,
            schemeLoader: schemeLoader, payload: payload
        )
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.loadIfNeeded(
            in: webView, url: url, token: token, reloadNonce: reloadNonce,
            schemeLoader: schemeLoader, payload: payload
        )
    }
}
#else
private struct DraftWebRepresentable: UIViewRepresentable {
    let url: URL
    let token: String?
    let reloadNonce: Int
    let schemeLoader: DraftSchemeHandler.Loader?
    let payload: DraftDialPayload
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
            in: webView, url: url, token: token, reloadNonce: reloadNonce,
            schemeLoader: schemeLoader, payload: payload
        )
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.loadIfNeeded(
            in: webView, url: url, token: token, reloadNonce: reloadNonce,
            schemeLoader: schemeLoader, payload: payload
        )
    }
}
#endif

import DesignWorkbenchSwiftailKit
import Foundation
import Testing
@testable import DesignWorkbenchStudio

@Suite(.serialized)
struct DesignWorkbenchStudioTests {
    @Test func parseConnectionTargetFromDeepLinkAndDirectURL() {
        let direct = StudioConnectionTarget.parse("https://studio.example.ts.net:8443/?t=secret-123")
        #expect(direct != nil)
        #expect(direct?.baseURL.absoluteString == "https://studio.example.ts.net:8443")
        #expect(direct?.token == "secret-123")

        let encodedNested = "https://trycloudflare.example/studio?t=tok_999"
            .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!
        let deepLink = StudioConnectionTarget.parse("design-workbench://connect?url=\(encodedNested)")
        #expect(deepLink != nil)
        #expect(deepLink?.baseURL.absoluteString == "https://trycloudflare.example")
        #expect(deepLink?.token == "tok_999")

        let lanWithFallback = StudioConnectionTarget.parse("http://192.168.1.25:4120/drafts/ipad", fallbackToken: "manual-tok")
        #expect(lanWithFallback?.baseURL.absoluteString == "http://192.168.1.25:4120")
        #expect(lanWithFallback?.token == "manual-tok")

        #expect(StudioConnectionTarget.parse("ftp://invalid.host") == nil)
        #expect(StudioConnectionTarget.parse("   ") == nil)
    }

    @Test func resolveThemeComputesDeterministicDialsAndTypeScale() {
        let light = SemanticColorScheme(
            canvas: "#F7F5F0",
            surface: "#FFFFFF",
            surfaceElevated: "#FFFDF9",
            textPrimary: "#181A1F",
            textSecondary: "#5A606B",
            border: "#DCD7CD",
            borderStrong: "#B5AEA0",
            accent: "#1F5E5B",
            accentForeground: "#FFFFFF",
            danger: "#B42318",
            success: "#146C43",
            warning: "#9A5B04"
        )
        let dark = SemanticColorScheme(
            canvas: "#121518",
            surface: "#1A1E23",
            surfaceElevated: "#232930",
            textPrimary: "#F2F4F7",
            textSecondary: "#9DA7B3",
            border: "#2E3640",
            borderStrong: "#4B5666",
            accent: "#4FB3AA",
            accentForeground: "#0B1413",
            danger: "#F97066",
            success: "#47CD89",
            warning: "#FDB022"
        )
        let candidate = CandidateDirection(
            id: "calm",
            name: "Calm",
            tagline: "Tag",
            rationale: "Rationale",
            referenceMetaphor: "Desk",
            palette: CandidatePalette(light: light, dark: dark),
            typography: TypographySpec(
                displayFont: "New York",
                bodyFont: "SF Pro",
                monoFont: "SF Mono",
                appleFontDesign: .serif,
                baseSizePx: 15,
                scaleRatio: 1.2
            ),
            defaultDials: DialSettings(density: 20, warmth: 70, borderClarity: 50, roundness: 50, motion: 40),
            default3D: nil,
            appleNotes: nil,
            sceneNotes: nil
        )

        let spacious = StudioTokenMath.resolveTheme(
            candidate: candidate,
            dials: DialSettings(density: 20, warmth: 50, borderClarity: 40, roundness: 20, motion: 30),
            isDark: false,
            isHighContrast: false
        )
        let denseCrisp = StudioTokenMath.resolveTheme(
            candidate: candidate,
            dials: DialSettings(density: 85, warmth: 50, borderClarity: 80, roundness: 90, motion: 30),
            isDark: false,
            isHighContrast: false
        )

        #expect(denseCrisp.panelPadding < spacious.panelPadding)
        #expect(denseCrisp.radiusLG > spacious.radiusLG)
        #expect(spacious.borderWidth == 1.0)
        #expect(denseCrisp.borderWidth == 1.5)
        #expect(spacious.captionSize < spacious.bodySize)
        #expect(spacious.bodySize < spacious.headlineSize)
        #expect(spacious.headlineSize < spacious.titleSize)

        let highContrast = StudioTokenMath.resolveTheme(
            candidate: candidate,
            dials: candidate.defaultDials,
            isDark: true,
            isHighContrast: true
        )
        #expect(highContrast.scheme.textPrimary == "#FFFFFF")
    }

    @Test func sseAccumulatorPreservesEmptyDelimiterLinesAndComments() {
        var acc = SSELineAccumulator()
        #expect(acc.consume(line: ": keepalive") == nil)
        #expect(acc.consume(line: "event: live_state\r") == nil)
        #expect(acc.consume(line: "data: {\"liveState\":\r") == nil)
        #expect(acc.consume(line: "data: {\"revision\":2}}\r") == nil)

        let event = acc.consume(line: "")
        #expect(event == SSEParsedEvent(event: "live_state", data: "{\"liveState\":\n{\"revision\":2}}"))

        // Subsequent empty lines do not re-emit prior event; default event name resets to message.
        #expect(acc.consume(line: "") == nil)
        #expect(acc.consume(line: "data: ping") == nil)
        let second = acc.consume(line: "")
        #expect(second == SSEParsedEvent(event: "message", data: "ping"))
    }

    @Test func decodeSessionResponsePayloadFromBackend() throws {
        let json = """
        {
          "session": {
            "version": 1,
            "round": 1,
            "project": {
              "name": "Ribbonpage",
              "slug": "ribbonpage",
              "oneLiner": "iPad document reader",
              "audience": "Engineers",
              "platforms": ["apple", "3d"],
              "references": ["Linear"],
              "constraints": ["No AI slop"]
            },
            "realContent": {
              "appTitle": "Ribbonpage",
              "primaryAction": "Import PDF",
              "secondaryAction": "Filter",
              "navItems": ["Library", "Annotations"],
              "metrics": [{"label": "Docs", "value": "12", "delta": "+2"}],
              "workspaceTitle": "Inbox",
              "workspaceItems": [{"title": "RFC-9110", "subtitle": "HTTP Semantics", "status": "Open", "meta": "10p"}],
              "longStringSample": "Sample long text",
              "emptyState": {"title": "Empty", "body": "Nothing yet", "action": "Add"},
              "errorState": {"title": "Error", "body": "Failed", "retryLabel": "Retry"},
              "sceneSubject": {"name": "Desk Reader", "caption": "3D Preview", "presetKind": "architectural-object"}
            },
            "candidates": [
              {
                "id": "desk-split-calm",
                "name": "Desk Split Calm",
                "tagline": "Quiet paper workspace",
                "rationale": "Focus on reading",
                "referenceMetaphor": "Drafting table",
                "palette": {
                  "light": {
                    "canvas": "#F7F5F0", "surface": "#FFFFFF", "surfaceElevated": "#FFFDF9",
                    "textPrimary": "#111111", "textSecondary": "#555555", "border": "#DDDDDD",
                    "borderStrong": "#AAAAAA", "accent": "#1F5E5B", "accentForeground": "#FFFFFF",
                    "danger": "#B42318", "success": "#146C43", "warning": "#9A5B04"
                  },
                  "dark": {
                    "canvas": "#121518", "surface": "#1A1E23", "surfaceElevated": "#232930",
                    "textPrimary": "#F2F4F7", "textSecondary": "#9DA7B3", "border": "#2E3640",
                    "borderStrong": "#4B5666", "accent": "#4FB3AA", "accentForeground": "#0B1413",
                    "danger": "#F97066", "success": "#47CD89", "warning": "#FDB022"
                  }
                },
                "typography": {
                  "displayFont": "New York", "bodyFont": "SF Pro", "monoFont": "SF Mono",
                  "appleFontDesign": "serif", "baseSizePx": 15, "scaleRatio": 1.2
                },
                "defaultDials": {"density": 40, "warmth": 60, "borderClarity": 50, "roundness": 55, "motion": 45},
                "default3D": {
                  "lightingMood": "studio-softbox", "materialFeel": "matte-ceramic",
                  "cameraPerspective": "product-hero", "motionBudget": "interactive-60fps-fallback",
                  "baseMaterialColor": "#EAE4D9", "accentMaterialColor": "#1F5E5B",
                  "backdropLight": "#F7F5F0", "backdropDark": "#121518"
                }
              }
            ],
            "drafts": [{"id": "ipad-draft", "label": "iPad Prototype", "path": "docs/design/ipad-design-draft.html", "candidateId": "desk-split-calm"}]
          },
          "feedback": null,
          "drafts": [{"id": "ipad-draft", "label": "iPad Prototype", "relativePath": "docs/design/ipad-design-draft.html", "url": "/drafts/ipad-draft", "candidateId": "desk-split-calm"}],
          "reviewStatus": {
            "version": 1, "status": "pending", "round": 1, "projectSlug": "ribbonpage",
            "transport": "swiftail", "startedAt": "2026-12-07T00:00:00.000Z", "closedAt": null,
            "drafts": [{"id": "ipad-draft", "label": "iPad Prototype", "relativePath": "docs/design/ipad-design-draft.html", "url": "/drafts/ipad-draft", "candidateId": "desk-split-calm"}],
            "remotedebug": null, "swiftail": {"url": "https://studio.tailnet.ts.net", "owner": "oozoofrog"},
            "lastEvent": null
          },
          "liveState": {
            "revision": 3, "updatedAt": "2026-12-07T00:01:00.000Z",
            "selectedCandidateId": "desk-split-calm",
            "dials": {"density": 40, "warmth": 60, "borderClarity": 50, "roundness": 55, "motion": 45},
            "rejectedPatterns": [], "notes": "", "activeDraftId": "ipad-draft"
          }
        }
        """

        let decoded = try JSONDecoder().decode(StudioSessionResponse.self, from: Data(json.utf8))
        #expect(decoded.session.project.slug == "ribbonpage")
        #expect(decoded.drafts.first?.url == "/drafts/ipad-draft")
        #expect(decoded.reviewStatus.transport == .swiftail)
        #expect(decoded.session.candidates.first?.default3D?.materialFeel == .matteCeramic)
        #expect(decoded.liveState.revision == 3)
    }

    @Test func serverClientInjectsAuthHeadersAndMaps401() async throws {
        let target = StudioConnectionTarget(
            baseURL: URL(string: "https://review.example.test:8443")!,
            token: "cap_tok_abc"
        )

        let req = try StudioServerClient().makeRequest(target: target, path: "/api/session", method: "GET")
        #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer cap_tok_abc")
        #expect(req.value(forHTTPHeaderField: "X-Review-Token") == "cap_tok_abc")
        #expect(req.url?.absoluteString == "https://review.example.test:8443/api/session")

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockStudioURLProtocol.self]
        MockStudioURLProtocol.setNextResponse(statusCode: 401, data: Data("{\"error\":\"Unauthorized\"}".utf8))
        let mockedClient = StudioServerClient(session: URLSession(configuration: config))

        do {
            _ = try await mockedClient.fetchSession(target: target)
            Issue.record("Expected unauthorized error")
        } catch let error as StudioAPIError {
            #expect(error == .unauthorized)
        }
    }

    @Test @MainActor func storeLoadsSamplePreviewAndUpdatesDials() {
        let memoryTokens = InMemoryTokenStore()
        let suiteName = "dev.oozoofrog.design-workbench.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = StudioAppStore(tokenStore: memoryTokens, userDefaults: defaults)
        store.loadSamplePreview()

        #expect(store.isSamplePreview == true)
        #expect(store.session != nil)
        #expect(!store.selectedCandidateId.isEmpty)
        store.dials.density = 72
        #expect(store.dials.density == 72)
    }

    @Test @MainActor func handleIncomingDeepLinkTransitionsToConnectingAndSupportsCancel() {
        let memoryTokens = InMemoryTokenStore()
        let suiteName = "dev.oozoofrog.design-workbench.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockStudioURLProtocol.self]
        MockStudioURLProtocol.setNextResponse(statusCode: 500, data: Data("{}".utf8))
        let client = StudioServerClient(session: URLSession(configuration: config))

        let store = StudioAppStore(client: client, tokenStore: memoryTokens, userDefaults: defaults)
        store.showConnectionSheet = true

        let encoded = "http://172.30.1.99:51424/?t=tok_live"
            .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!
        store.handleIncomingURL(URL(string: "design-workbench://connect?url=\(encoded)")!)

        #expect(store.connectionPhase == .connecting)
        #expect(store.showConnectionSheet == false)
        #expect(store.activeTarget?.baseURL.absoluteString == "http://172.30.1.99:51424")
        #expect(store.activeTarget?.isPrivateLanIP == true)
        #expect(store.lastIncomingURLString == "http://172.30.1.99:51424")

        store.cancelConnection()
        #expect(store.connectionPhase == .disconnected)
        #expect(store.actionError == nil)
    }

    @Test @MainActor func selectDraftSyncsMatchingCandidateAndPreservesWhenUnlinked() async throws {
        RecordingLiveStateURLProtocol.reset()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [RecordingLiveStateURLProtocol.self]
        let client = StudioServerClient(session: URLSession(configuration: config))

        let memoryTokens = InMemoryTokenStore()
        let suiteName = "dev.oozoofrog.design-workbench.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = StudioAppStore(client: client, tokenStore: memoryTokens, userDefaults: defaults)
        store.loadSamplePreview()

        let baseCandidate = try #require(store.session?.candidates.first)
        var cand1 = baseCandidate
        cand1.id = "wiley-classic-print"
        cand1.name = "Wiley Classic Print"
        cand1.defaultDials = DialSettings(density: 38, warmth: 45, borderClarity: 55, roundness: 50, motion: 45)

        var cand2 = baseCandidate
        cand2.id = "modern-ereader-yellow"
        cand2.name = "Modern Ereader Yellow"
        cand2.defaultDials = DialSettings(density: 64, warmth: 55, borderClarity: 60, roundness: 65, motion: 40)

        var session = try #require(store.session)
        session.candidates = [cand1, cand2]

        let draft1 = MountedDraftInfo(
            id: "wiley-classic-print",
            label: "Classic Print",
            relativePath: "docs/design/classic.html",
            url: "/drafts/wiley-classic-print",
            candidateId: "wiley-classic-print"
        )
        let draft2 = MountedDraftInfo(
            id: "modern-ereader-yellow",
            label: "Modern eReader",
            relativePath: "docs/design/ereader.html",
            url: "/drafts/modern-ereader-yellow",
            candidateId: "modern-ereader-yellow"
        )
        let overviewDraft = MountedDraftInfo(
            id: "overview-sheet",
            label: "Overview",
            relativePath: "docs/design/overview.html",
            url: "/drafts/overview-sheet",
            candidateId: nil
        )

        store.isSamplePreview = false
        store.activeTarget = StudioConnectionTarget(baseURL: URL(string: "http://127.0.0.1:4381")!, token: "tok")
        store.session = session
        store.drafts = [draft1, draft2, overviewDraft]
        store.selectedCandidateId = cand1.id
        store.activeDraftId = draft1.id
        store.dials = cand1.defaultDials

        try await Task.sleep(for: .milliseconds(220))
        RecordingLiveStateURLProtocol.reset()

        store.selectDraft(draft2)
        #expect(store.activeDraftId == "modern-ereader-yellow")
        #expect(store.selectedCandidateId == "modern-ereader-yellow")
        #expect(store.dials.density == 64)

        try await Task.sleep(for: .milliseconds(220))
        #expect(RecordingLiveStateURLProtocol.liveStateRequestCount() == 1)

        store.selectDraft(overviewDraft)
        #expect(store.activeDraftId == "overview-sheet")
        #expect(store.selectedCandidateId == "modern-ereader-yellow")
    }

    @Test @MainActor func handleIncomingLoopbackURLConnectsImmediatelyWithoutToken() {
        let memoryTokens = InMemoryTokenStore()
        let suiteName = "dev.oozoofrog.design-workbench.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [LoopbackMockURLProtocol.self]
        let client = StudioServerClient(session: URLSession(configuration: config))

        let store = StudioAppStore(client: client, tokenStore: memoryTokens, userDefaults: defaults)
        store.showConnectionSheet = true

        let encoded127 = "http://127.0.0.1:4381"
            .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!
        store.handleIncomingURL(URL(string: "design-workbench://connect?url=\(encoded127)")!)

        #expect(store.connectionPhase == .connecting)
        #expect(store.showConnectionSheet == false)
        #expect(store.activeTarget?.baseURL.absoluteString == "http://127.0.0.1:4381")
        #expect(store.activeTarget?.token == nil)
        #expect(store.activeTarget?.isLoopbackHost == true)
        store.cancelConnection()

        store.showConnectionSheet = true
        let encodedLocalhost = "http://localhost:4381"
            .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!
        store.handleIncomingURL(URL(string: "design-workbench://connect?url=\(encodedLocalhost)")!)

        #expect(store.connectionPhase == .connecting)
        #expect(store.showConnectionSheet == false)
        #expect(store.activeTarget?.baseURL.absoluteString == "http://localhost:4381")
        #expect(store.activeTarget?.token == nil)
        #expect(store.activeTarget?.isLoopbackHost == true)
        store.cancelConnection()

        let encodedRemote = "https://remote.example.test"
            .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!
        store.handleIncomingURL(URL(string: "design-workbench://connect?url=\(encodedRemote)")!)

        #expect(store.connectionPhase == .disconnected)
        #expect(store.showConnectionSheet == true)
        #expect(store.pendingConnectionInput == "https://remote.example.test")
    }

    @Test func deviceNameSanitizerStripsControlsPreservesJoinersAndCapsUTF8() {
        let dirty = "  \u{0007}My\u{202E} iPad\u{200D}Pro\u{200C}  \n"
        let sanitized = PairingDeviceNameSanitizer.sanitize(dirty, fallback: "iPad")
        #expect(!sanitized.unicodeScalars.contains(Unicode.Scalar(0x0007)!))
        #expect(!sanitized.unicodeScalars.contains(Unicode.Scalar(0x202E)!))
        #expect(sanitized.unicodeScalars.contains(Unicode.Scalar(0x200D)!))
        #expect(sanitized.unicodeScalars.contains(Unicode.Scalar(0x200C)!))
        #expect(sanitized == "My iPad\u{200D}Pro\u{200C}")

        let empty = PairingDeviceNameSanitizer.sanitize("\u{0000}\u{202E}   ", fallback: "FallbackDevice")
        #expect(empty == "FallbackDevice")

        let koreanLong = String(repeating: "디자인스튜디오", count: 12)
        let capped = PairingDeviceNameSanitizer.sanitize(koreanLong, fallback: "Device")
        #expect(capped.utf8.count <= PairingDeviceNameSanitizer.maxBytes)
        #expect(String(bytes: Array(capped.utf8), encoding: .utf8) == capped)
    }

    @Test func incomingRouteClassifierParsesPairSessionConnectAndRejectsInvalid() {
        let pairURL = "design-workbench://pair#v=1&host=mac.tail.ts.net&port=4747&code=123456"
        #expect(StudioIncomingRoute.classify(pairURL) == .pairingOffer(pairURL))

        #expect(StudioIncomingRoute.classify("design-workbench://session?project=p_1234abcd") == .hubProject("p_1234abcd"))
        #expect(StudioIncomingRoute.classify("design-workbench://session/p_5678efgh") == .hubProject("p_5678efgh"))

        let encoded = "http://127.0.0.1:4381"
            .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!
        if case let .directServer(target) = StudioIncomingRoute.classify("design-workbench://connect?url=\(encoded)") {
            #expect(target.baseURL.absoluteString == "http://127.0.0.1:4381")
        } else {
            Issue.record("Expected directServer route")
        }

        if case .invalid = StudioIncomingRoute.classify("   ") {
            // expected
        } else {
            Issue.record("Expected invalid route for empty input")
        }
    }

    @Test func tailnetHTTPTransportFramesHeadersDecodesChunkedAndStreamsSSE() async throws {
        let chunkedHTTPResponse = Data(
            "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nTransfer-Encoding: chunked\r\n\r\n5\r\n{\"ok\"\r\n6\r\n:true}\r\n0\r\n\r\n".utf8
        )
        let firstConn = InMemoryByteStreamConnection(chunks: [chunkedHTTPResponse])
        let transport = TailnetStudioTransport(projectId: "p_demo1234") {
            firstConn
        }

        var postRequest = URLRequest(url: URL(string: "http://127.0.0.1/api/feedback")!)
        postRequest.httpMethod = "POST"
        postRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        postRequest.httpBody = Data("{\"round\":1}".utf8)

        let (response, data) = try await transport.execute(postRequest, timeout: 5)
        #expect(response.statusCode == 200)
        #expect(String(data: data, encoding: .utf8) == "{\"ok\":true}")
        let wireText = String(data: firstConn.writtenData(), encoding: .utf8) ?? ""
        #expect(wireText.contains("POST /api/feedback HTTP/1.1\r\n"))
        #expect(wireText.contains("X-DW-Project-Id: p_demo1234\r\n"))
        #expect(wireText.contains("Content-Length: 11\r\n"))

        let sseRaw = Data(
            "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\n\r\nevent: live_state\ndata: {\"revision\":3}\n\n".utf8
        )
        let sseConn = InMemoryByteStreamConnection(chunks: [sseRaw.prefix(32), sseRaw.dropFirst(32)])
        let sseTransport = TailnetStudioTransport(projectId: "p_demo1234") {
            sseConn
        }
        let sseRequest = URLRequest(url: URL(string: "http://127.0.0.1/api/events")!)
        var acc = SSELineAccumulator()
        var lineBytes: [UInt8] = []
        var parsedEvents: [SSEParsedEvent] = []
        for try await byte in sseTransport.streamBytes(sseRequest) {
            if byte == 0x0A {
                let line = String(decoding: lineBytes, as: UTF8.self)
                lineBytes.removeAll(keepingCapacity: true)
                if let ev = acc.consume(line: line) {
                    parsedEvents.append(ev)
                }
            } else {
                lineBytes.append(byte)
            }
        }
        #expect(parsedEvents == [SSEParsedEvent(event: "live_state", data: "{\"revision\":3}")])
    }

    @Test @MainActor func draftSchemeHandlerEnforcesDraftGetHeadPolicyAndDirectoryRedirect() {
        let allowedGet = DraftSchemeHandler.evaluateDraftPolicy(
            for: URL(string: "dw-draft://p_abc/drafts/home/index.html?v=1")!,
            method: "GET"
        )
        #expect(allowedGet.allowed == true)
        #expect(allowedGet.projectId == "p_abc")
        #expect(allowedGet.upstreamTarget == "/drafts/home/index.html?v=1")

        let blockedPost = DraftSchemeHandler.evaluateDraftPolicy(
            for: URL(string: "dw-draft://p_abc/drafts/home")!,
            method: "POST"
        )
        #expect(blockedPost.allowed == false)

        let blockedAPI = DraftSchemeHandler.evaluateDraftPolicy(
            for: URL(string: "dw-draft://p_abc/api/finalize")!,
            method: "GET"
        )
        #expect(blockedAPI.allowed == false)

        let redirectHTML = DraftSchemeHandler.directoryRedirectHTML(location: "/drafts/home/")
        let htmlString = redirectHTML.flatMap { String(data: $0, encoding: .utf8) }
        #expect(htmlString?.contains("location.replace(\"\\/drafts\\/home\\/\")") == true || htmlString?.contains("location.replace(\"/drafts/home/\")") == true)
        #expect(DraftSchemeHandler.directoryRedirectHTML(location: "/api/session") == nil)
    }

    @Test @MainActor func hubProjectFocusDoesNotHijackActiveSessionAndHotUpgradesIdleRound() {
        let memoryTokens = InMemoryTokenStore()
        let suiteName = "dev.oozoofrog.design-workbench.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [LoopbackMockURLProtocol.self]
        let client = StudioServerClient(session: URLSession(configuration: config))
        let store = StudioAppStore(client: client, tokenStore: memoryTokens, userDefaults: defaults)

        let pOne = HubProjectSummary(
            projectId: "p_one",
            projectName: "Project One",
            projectSlug: "project-one",
            projectDir: "/tmp/p1",
            transport: .hub,
            status: .pending,
            round: 1,
            activity: .live,
            draftCount: 1,
            updatedAt: "2026-12-07T18:00:00Z",
            expiresAt: nil,
            localPort: 4100,
            lastError: nil
        )
        let pTwo = HubProjectSummary(
            projectId: "p_two",
            projectName: "Project Two",
            projectSlug: "project-two",
            projectDir: "/tmp/p2",
            transport: .hub,
            status: .pending,
            round: 1,
            activity: .live,
            draftCount: 1,
            updatedAt: "2026-12-07T18:01:00Z",
            expiresAt: nil,
            localPort: 4101,
            lastError: nil
        )

        let pick1 = store.applyHubProjectsUpdate([pOne], hostName: "My Mac")
        #expect(pick1?.projectId == "p_one")
        #expect(store.focusedProjectId == "p_one")
        #expect(store.hubHostName == "My Mac")
        #expect(store.unseenLiveAnnouncement == nil)

        let pick2 = store.applyHubProjectsUpdate([pOne, pTwo])
        #expect(pick2 == nil)
        #expect(store.focusedProjectId == "p_one")
        #expect(store.unseenLiveAnnouncement?.projectId == "p_two")

        var pOneIdle = pOne
        pOneIdle.status = .feedbackReceived
        pOneIdle.activity = .idle
        let pick3 = store.applyHubProjectsUpdate([pOneIdle, pTwo])
        #expect(pick3 == nil)
        #expect(store.focusedProjectId == "p_one")
        #expect(store.statusBanner?.contains("Round 2") == true)

        var pOneRound2 = pOne
        pOneRound2.round = 2
        pOneRound2.status = .pending
        pOneRound2.activity = .live
        let pick4 = store.applyHubProjectsUpdate([pOneRound2, pTwo])
        #expect(pick4?.projectId == "p_one")
        #expect(store.focusedProjectId == "p_one")
    }

    @Test @MainActor func submitDecisionSendsReviseRejectAndHoldIntentsAndUpdatesStatus() async throws {
        RecordingDecisionURLProtocol.reset()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [RecordingDecisionURLProtocol.self]
        let client = StudioServerClient(session: URLSession(configuration: config))

        let memoryTokens = InMemoryTokenStore()
        let suiteName = "dev.oozoofrog.design-workbench.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = StudioAppStore(client: client, tokenStore: memoryTokens, userDefaults: defaults)
        store.loadSamplePreview()
        store.isSamplePreview = false
        store.activeTarget = StudioConnectionTarget(baseURL: URL(string: "http://127.0.0.1:4381")!, token: "tok")
        store.reviewStatus = ReviewStatusSnapshot(
            version: 1,
            status: .pending,
            round: 1,
            projectSlug: "sample-preview",
            transport: .hub,
            startedAt: "2026-12-07T18:00:00Z",
            expiresAt: nil,
            closedAt: nil,
            drafts: [],
            remotedebug: nil,
            swiftail: nil,
            lastEvent: nil
        )
        store.notes = "시안 대칭성 보완 요청"

        await store.submitDecision(.revise)
        #expect(store.reviewStatus?.status == .feedbackReceived)
        #expect(store.statusBanner?.contains("수정 요청") == true)

        await store.submitDecision(.hold)
        #expect(store.reviewStatus?.status == .held)
        #expect(store.statusBanner?.contains("보류") == true)

        await store.submitDecision(.reject)
        #expect(store.reviewStatus?.status == .rejected)
        #expect(store.statusBanner?.contains("반려") == true)

        let recorded = RecordingDecisionURLProtocol.recordedDecisions()
        #expect(recorded == ["revise", "hold", "reject"])
    }

    @Test @MainActor func hubProjectCatalogShowsIdleListWithoutAutoHijackAndSupportsReturnToProjectList() {
        let memoryTokens = InMemoryTokenStore()
        let suiteName = "dev.oozoofrog.design-workbench.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [LoopbackMockURLProtocol.self]
        let client = StudioServerClient(session: URLSession(configuration: config))
        let store = StudioAppStore(client: client, tokenStore: memoryTokens, userDefaults: defaults)

        let nightRunIdle = HubProjectSummary(
            projectId: "p_nightrun",
            projectName: "NightRun",
            projectSlug: "nightrun",
            projectDir: "/Volumes/eyedisk/develop/games/NightRun",
            transport: .hub,
            status: .feedbackReceived,
            round: 1,
            activity: .idle,
            draftCount: 6,
            updatedAt: "2026-12-07T18:40:00Z",
            expiresAt: nil,
            localPort: nil,
            lastError: nil
        )

        let initialPick = store.applyHubProjectsUpdate([nightRunIdle], hostName: "oozoofrog Mac")
        #expect(initialPick == nil)
        #expect(store.focusedProjectId == nil)
        #expect(store.hubProjects.count == 1)

        var nightRunLive = nightRunIdle
        nightRunLive.activity = .live
        nightRunLive.localPort = 4399
        let livePick = store.applyHubProjectsUpdate([nightRunLive])
        #expect(livePick?.projectId == "p_nightrun")
        #expect(store.focusedProjectId == "p_nightrun")

        store.loadSamplePreview()
        store.isSamplePreview = false
        store.returnToProjectList()
        #expect(store.userBrowsingProjectList == true)
        #expect(store.focusedProjectId == nil)
        #expect(store.session == nil)

        let whileBrowsing = store.applyHubProjectsUpdate([nightRunLive])
        #expect(whileBrowsing == nil)
        #expect(store.unseenLiveAnnouncement?.projectId == "p_nightrun")
    }
}

private final class InMemoryTokenStore: TokenStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [String: String] = [:]

    func saveToken(_ token: String, for account: String) {
        lock.withLock { tokens[account] = token }
    }

    func loadToken(for account: String) -> String? {
        lock.withLock { tokens[account] }
    }

    func deleteToken(for account: String) {
        _ = lock.withLock { tokens.removeValue(forKey: account) }
    }
}

private final class MockStudioURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var nextStatusCode: Int = 200
    nonisolated(unsafe) private static var nextData: Data = Data()

    static func setNextResponse(statusCode: Int, data: Data) {
        lock.withLock {
            nextStatusCode = statusCode
            nextData = data
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let (status, payload) = Self.lock.withLock { (Self.nextStatusCode, Self.nextData) }
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: payload)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class RecordingLiveStateURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var count: Int = 0

    static func reset() {
        lock.withLock { count = 0 }
    }

    static func liveStateRequestCount() -> Int {
        lock.withLock { count }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        if request.url?.path == "/api/live-state" {
            Self.lock.withLock { Self.count += 1 }
        }
        let body = """
        {
          "ok": true,
          "liveState": {
            "revision": 2,
            "updatedAt": "2026-12-07T08:30:00Z",
            "selectedCandidateId": "modern-ereader-yellow",
            "dials": {"density": 64, "warmth": 55, "borderClarity": 60, "roundness": 65, "motion": 40},
            "rejectedPatterns": [],
            "notes": "",
            "activeDraftId": "modern-ereader-yellow"
          }
        }
        """
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class LoopbackMockURLProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: 500,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("{}".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class InMemoryByteStreamConnection: ByteStreamConnection, @unchecked Sendable {
    private let lock = NSLock()
    private var readQueue: [Data]
    private var outgoing = Data()

    init(chunks: [Data]) {
        self.readQueue = chunks
    }

    func writtenData() -> Data {
        lock.withLock { outgoing }
    }

    func read(upTo maximumLength: Int) async throws -> [UInt8]? {
        lock.withLock {
            guard !readQueue.isEmpty else { return nil }
            let next = readQueue.removeFirst()
            if next.count <= maximumLength {
                return Array(next)
            }
            let prefix = next.prefix(maximumLength)
            let remainder = next.dropFirst(maximumLength)
            readQueue.insert(Data(remainder), at: 0)
            return Array(prefix)
        }
    }

    func write(_ bytes: [UInt8]) async throws {
        lock.withLock {
            outgoing.append(contentsOf: bytes)
        }
    }

    func finishWriting() async throws {}
    func close() async {}
    func abort() async {}
}

private final class RecordingDecisionURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var capturedDecisions: [String] = []

    static func reset() {
        lock.withLock { capturedDecisions.removeAll() }
    }

    static func recordedDecisions() -> [String] {
        lock.withLock { capturedDecisions }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var bodyData = request.httpBody ?? Data()
        if bodyData.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buf = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buf, maxLength: buf.count)
                if count <= 0 { break }
                bodyData.append(contentsOf: buf[0..<count])
            }
        }

        let payload = (try? JSONDecoder().decode(StudioSubmitPayload.self, from: bodyData))
        let decisionRaw = payload?.decision?.rawValue ?? "revise"
        if request.url?.path == "/api/feedback" {
            Self.lock.withLock { Self.capturedDecisions.append(decisionRaw) }
        }

        let statusRaw: String = switch decisionRaw {
        case "reject": "rejected"
        case "hold": "held"
        default: "feedback_received"
        }

        let responseObj: [String: Any] = [
            "ok": true,
            "status": statusRaw,
            "decision": decisionRaw,
            "savedPath": ".design-env/feedback.json",
            "feedback": [
                "version": 1,
                "round": 1,
                "timestamp": "2026-12-07T18:50:00Z",
                "selectedCandidateId": payload?.selectedCandidateId ?? "warm-folio",
                "dials": ["density": 38, "warmth": 68, "borderClarity": 52, "roundness": 58, "motion": 46],
                "rejectedPatterns": payload?.rejectedPatterns ?? [],
                "notes": payload?.notes ?? "",
                "decision": decisionRaw
            ]
        ]
        let data = (try? JSONSerialization.data(withJSONObject: responseObj)) ?? Data("{}".utf8)
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

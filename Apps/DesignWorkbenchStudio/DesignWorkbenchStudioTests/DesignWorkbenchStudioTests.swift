import DesignWorkbenchSwiftailKit
import Foundation
import Testing
@testable import DesignWorkbenchStudio

@Suite(.serialized)
struct DesignWorkbenchStudioTests {
    @Test func reviewTransportDecodesLegacyValuesAsLocal() throws {
        struct Box: Codable { var transport: ReviewTransport }
        let retiredCloud = "cloud" + "flared"
        for legacy in [retiredCloud, "lan", "swiftail", "local"] {
            let box = try JSONDecoder().decode(Box.self, from: Data("{\"transport\":\"\(legacy)\"}".utf8))
            #expect(box.transport == .local)
        }
        let hub = try JSONDecoder().decode(Box.self, from: Data("{\"transport\":\"hub\"}".utf8))
        #expect(hub.transport == .hub)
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
        #expect(spacious.borderWidth == 1.25)
        #expect(denseCrisp.borderWidth == 2.0)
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

    private func liveCandidate() -> CandidateDirection {
        let light = SemanticColorScheme(
            canvas: "#F7F5F0", surface: "#FFFFFF", surfaceElevated: "#FFFDF9",
            textPrimary: "#181A1F", textSecondary: "#5A606B", border: "#DCD7CD", borderStrong: "#B5AEA0",
            accent: "#1F5E5B", accentForeground: "#FFFFFF", danger: "#B42318", success: "#146C43", warning: "#9A5B04")
        let dark = SemanticColorScheme(
            canvas: "#121518", surface: "#1A1E23", surfaceElevated: "#232930",
            textPrimary: "#F2F4F7", textSecondary: "#9DA7B3", border: "#2E3640", borderStrong: "#4B5666",
            accent: "#4FB3AA", accentForeground: "#0B1413", danger: "#F97066", success: "#47CD89", warning: "#FDB022")
        return CandidateDirection(
            id: "calm", name: "Calm", tagline: "Tag", rationale: "Rationale", referenceMetaphor: "Desk",
            palette: CandidatePalette(light: light, dark: dark),
            typography: TypographySpec(
                displayFont: "New York", bodyFont: "SF Pro", monoFont: "SF Mono",
                appleFontDesign: .serif, baseSizePx: 15, scaleRatio: 1.2),
            defaultDials: DialSettings(density: 20, warmth: 70, borderClarity: 50, roundness: 50, motion: 40),
            default3D: nil, appleNotes: nil, sceneNotes: nil)
    }

    private func liveTheme(density: Double = 50, warmth: Double = 50, border: Double = 50,
                           roundness: Double = 50, motion: Double = 50) -> ResolvedStudioTheme {
        StudioTokenMath.resolveTheme(
            candidate: liveCandidate(),
            dials: DialSettings(density: density, warmth: warmth, borderClarity: border, roundness: roundness, motion: motion),
            isDark: false, isHighContrast: false)
    }

    @Test func allFiveDialsProduceMonotonicDistinctTokens() {
        let d0 = liveTheme(density: 0), d1 = liveTheme(density: 100)
        #expect(abs(d0.densityScale - 1.40) < 0.001 && abs(d1.densityScale - 0.65) < 0.001)
        #expect(d0.panelPadding > d1.panelPadding * 1.8)

        let cool = liveTheme(warmth: 0), warm = liveTheme(warmth: 100)
        #expect(cool.warmthDelta == -1 && warm.warmthDelta == 1)
        #expect(cool.scheme.canvas != warm.scheme.canvas)
        #expect(cool.scheme.border != warm.scheme.border)

        let b0 = liveTheme(border: 0), b1 = liveTheme(border: 100)
        #expect(b0.borderWidth == 0.5 && b1.borderWidth == 2.5)
        #expect(b0.strongBorderWidth == 1.0 && b1.strongBorderWidth == 3.0)
        #expect(b1.borderClarityFactor > b0.borderClarityFactor)
        #expect(liveTheme(border: 30).borderWidth < liveTheme(border: 60).borderWidth)

        let r0 = liveTheme(roundness: 0), r1 = liveTheme(roundness: 100)
        #expect(r0.radiusLG == 0 && r1.radiusSM == 10 && r1.radiusMD == 18 && r1.radiusLG == 28)

        let m0 = liveTheme(motion: 0), m1 = liveTheme(motion: 100)
        #expect(m1.springResponse > m0.springResponse && m1.springDamping < m0.springDamping)
        #expect(m0.durationFastMs == 60 && m1.durationSlowMs == 540 && m1.durationBaseMs == 360)
        #expect(m0.motionEasing != m1.motionEasing)
        #expect(m0 != m1)
    }

    @Test func canvasBindingFollowsBorderAndDensityDials() {
        let stroke = StrokeLayer(paint: .solid(CanvasRGBA(r: 0, g: 0, b: 0, a: 1), token: .border), width: 1)
        var node = CanvasNode(name: "n", kind: .rectangle, frame: CanvasRect(x: 0, y: 0, width: 10, height: 10))
        node.strokes = [stroke]
        node.autoLayout = AutoLayoutConfig(gap: 12, padding: .all(16))
        let soft = liveTheme(border: 0), crisp = liveTheme(border: 100)
        #expect(CanvasTokenBinding.resolvedStrokes(for: node, theme: soft)[0].width == 0.5)
        #expect(CanvasTokenBinding.resolvedStrokes(for: node, theme: crisp)[0].width == 2.5)
        let spacious = CanvasTokenBinding.resolvedAutoLayout(for: node, theme: liveTheme(density: 0))!
        let dense = CanvasTokenBinding.resolvedAutoLayout(for: node, theme: liveTheme(density: 100))!
        #expect(spacious.padding.top > dense.padding.top)
        #expect(spacious.gap > dense.gap)
        #expect(CanvasTokenBinding.resolvedAutoLayout(for: node, theme: nil)?.padding.top == 16)
    }

    @Test func sseAccumulatorPreservesEmptyDelimiterLinesAndComments() {
        var acc = SSELineAccumulator()
        #expect(acc.consume(line: ": keepalive") == nil)
        #expect(acc.consume(line: "event: live_state\r") == nil)
        #expect(acc.consume(line: "data: {\"liveState\":\r") == nil)
        #expect(acc.consume(line: "data: {\"revision\":2}}\r") == nil)

        let event = acc.consume(line: "")
        #expect(event == SSEParsedEvent(event: "live_state", data: "{\"liveState\":\n{\"revision\":2}}"))

        #expect(acc.consume(line: "") == nil)
        #expect(acc.consume(line: "data: ping") == nil)
        let second = acc.consume(line: "")
        #expect(second == SSEParsedEvent(event: "message", data: "ping"))
    }

    @Test func decodeSessionResponsePayloadFromBackend() throws {
        let decoded = try JSONDecoder().decode(StudioSessionResponse.self, from: Data(Self.sampleSessionResponseJSON.utf8))
        #expect(decoded.session.project.slug == "ribbonpage")
        #expect(decoded.drafts.first?.url == "/drafts/ipad-draft")
        #expect(decoded.reviewStatus.transport == .local)
        #expect(decoded.session.candidates.first?.default3D?.materialFeel == .matteCeramic)
        #expect(decoded.liveState.revision == 3)
    }

    @Test func serverClientInjectsAuthHeadersAndMaps401() async throws {
        let target = StudioConnectionTarget(
            baseURL: URL(string: "https://design-studio.tailnet")!,
            token: "cap_tok_abc"
        )

        let req = try StudioServerClient().makeRequest(target: target, path: "/api/session", method: "GET")
        #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer cap_tok_abc")
        #expect(req.value(forHTTPHeaderField: "X-Review-Token") == "cap_tok_abc")
        #expect(req.url?.absoluteString == "https://design-studio.tailnet/api/session")

        let mockTransport = MockStudioHTTPTransport { request, _ in
            (
                HTTPURLResponse(
                    url: request.url!,
                    statusCode: 401,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Type": "application/json"]
                )!,
                Data("{\"error\":\"Unauthorized\"}".utf8)
            )
        }
        let mockedClient = StudioServerClient(transport: mockTransport)

        do {
            _ = try await mockedClient.fetchSession(target: target)
            Issue.record("Expected unauthorized error")
        } catch let error as StudioAPIError {
            #expect(error == .unauthorized)
        }
    }

    @Test @MainActor func storeLoadsSamplePreviewAndUpdatesDials() {
        let store = StudioAppStore()
        store.loadSamplePreview()

        #expect(store.isSamplePreview == true)
        #expect(store.session != nil)
        #expect(!store.selectedCandidateId.isEmpty)
        store.dials.density = 72
        #expect(store.dials.density == 72)
    }

    @Test @MainActor func connectTailnetTargetTransitionsToConnectingAndSupportsCancel() {
        let mockTransport = MockStudioHTTPTransport { request, _ in
            try await Task.sleep(for: .milliseconds(250))
            return (
                HTTPURLResponse(url: request.url!, statusCode: 500, httpVersion: "HTTP/1.1", headerFields: nil)!,
                Data("{}".utf8)
            )
        }
        let store = StudioAppStore(client: StudioServerClient(transport: mockTransport))
        store.connect(target: StudioConnectionTarget(baseURL: URL(string: "https://design-studio.tailnet")!, token: nil))

        #expect(store.connectionPhase == .connecting)
        #expect(store.activeTarget?.baseURL.absoluteString == "https://design-studio.tailnet")

        store.cancelConnection()
        #expect(store.connectionPhase == .disconnected)
        #expect(store.actionError == nil)
    }

    @Test @MainActor func selectDraftSyncsMatchingCandidateAndPreservesWhenUnlinked() async throws {
        let counter = RequestCounter()
        let mockTransport = MockStudioHTTPTransport { request, _ in
            if request.url?.path == "/api/live-state" {
                counter.increment()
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
            return (
                HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Type": "application/json"]
                )!,
                Data(body.utf8)
            )
        }

        let store = StudioAppStore(client: StudioServerClient(transport: mockTransport))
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
        store.activeTarget = StudioConnectionTarget(baseURL: URL(string: "https://design-studio.tailnet")!, token: nil)
        store.session = session
        store.drafts = [draft1, draft2, overviewDraft]
        store.selectedCandidateId = cand1.id
        store.activeDraftId = draft1.id
        store.dials = cand1.defaultDials

        try await Task.sleep(for: .milliseconds(160))
        counter.reset()

        store.selectDraft(draft2)
        #expect(store.activeDraftId == "modern-ereader-yellow")
        #expect(store.selectedCandidateId == "modern-ereader-yellow")
        #expect(store.dials.density == 64)

        try await Task.sleep(for: .milliseconds(160))
        #expect(counter.value() == 1)

        store.selectDraft(overviewDraft)
        #expect(store.activeDraftId == "overview-sheet")
        #expect(store.selectedCandidateId == "modern-ereader-yellow")
    }

    @Test @MainActor func handleIncomingLegacyConnectAndHTTPLinksAreRejectedWithoutConnecting() {
        let store = StudioAppStore()

        store.handleIncomingURL(URL(string: "design-workbench://connect?url=http%3A%2F%2Fexample.test")!)
        #expect(store.connectionPhase == .disconnected)
        #expect(store.activeTarget == nil)
        #expect(store.actionError != nil)

        store.actionError = nil
        store.handleIncomingURL(URL(string: "https://remote.example.test/?t=tok")!)
        #expect(store.connectionPhase == .disconnected)
        #expect(store.activeTarget == nil)
        #expect(store.actionError != nil)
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

    @Test func incomingRouteClassifierParsesPairAndSessionAndRejectsLegacyConnectAndWebURLs() {
        let pairURL = "design-workbench://pair#v=1&host=mac.tail.ts.net&port=4747&code=123456"
        #expect(StudioIncomingRoute.classify(pairURL) == .pairingOffer(pairURL))

        #expect(StudioIncomingRoute.classify("design-workbench://session?project=p_1234abcd") == .hubProject("p_1234abcd"))
        #expect(StudioIncomingRoute.classify("design-workbench://session/p_5678efgh") == .hubProject("p_5678efgh"))

        let encoded = "http://example.test:4381"
            .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!
        let legacyConnect = "design-workbench://connect?url=\(encoded)"
        #expect(StudioIncomingRoute.classify(legacyConnect) == .invalid(legacyConnect))
        #expect(StudioIncomingRoute.classify("https://studio.example.ts.net/?t=secret") == .invalid("https://studio.example.ts.net/?t=secret"))
        #expect(StudioIncomingRoute.classify("http://example.test:4381") == .invalid("http://example.test:4381"))
    }

    @Test func tailnetHTTPTransportFramesHeadersDecodesChunkedAndStreamsSSE() async throws {
        let chunkedHTTPResponse = Data(
            "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nTransfer-Encoding: chunked\r\n\r\n5\r\n{\"ok\"\r\n6\r\n:true}\r\n0\r\n\r\n".utf8
        )
        let firstConn = InMemoryByteStreamConnection(chunks: [chunkedHTTPResponse])
        let transport = TailnetStudioTransport(projectId: "p_demo1234") {
            firstConn
        }

        var postRequest = URLRequest(url: URL(string: "https://design-studio.tailnet/api/feedback")!)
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
        let sseRequest = URLRequest(url: URL(string: "https://design-studio.tailnet/api/events")!)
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
        let store = StudioAppStore()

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
            hasCanvas: false,
            updatedAt: "2026-12-07T18:00:00Z",
            expiresAt: nil,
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
            hasCanvas: false,
            updatedAt: "2026-12-07T18:01:00Z",
            expiresAt: nil,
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
        let captured = DecisionRecorder()
        let transport = MockStudioHTTPTransport { request, _ in
            let bodyData = request.httpBody ?? Data()
            let payload = try? JSONDecoder().decode(StudioSubmitPayload.self, from: bodyData)
            let decisionRaw = payload?.decision?.rawValue ?? "revise"
            if request.url?.path == "/api/feedback" {
                captured.append(decisionRaw)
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
            return (
                HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Type": "application/json"]
                )!,
                data
            )
        }

        let store = StudioAppStore(client: StudioServerClient(transport: transport))
        store.loadSamplePreview()
        store.isSamplePreview = false
        store.activeTarget = StudioConnectionTarget(baseURL: URL(string: "https://design-studio.tailnet")!, token: nil)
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

        #expect(captured.values() == ["revise", "hold", "reject"])
    }

    @Test @MainActor func hubProjectCatalogShowsIdleListWithoutAutoHijackAndSupportsReturnToProjectList() {
        let store = StudioAppStore()

        let nightRunIdle = HubProjectSummary(
            projectId: "p_nightrun",
            projectName: "NightRun",
            projectSlug: "nightrun",
            projectDir: "/Users/oozoofrog/develop/games/NightRun",
            transport: .hub,
            status: .feedbackReceived,
            round: 1,
            activity: .idle,
            draftCount: 6,
            hasCanvas: false,
            updatedAt: "2026-12-07T18:40:00Z",
            expiresAt: nil,
            lastError: nil
        )

        let initialPick = store.applyHubProjectsUpdate([nightRunIdle], hostName: "oozoofrog Mac")
        #expect(initialPick == nil)
        #expect(store.focusedProjectId == nil)
        #expect(store.hubProjects.count == 1)

        var nightRunLive = nightRunIdle
        nightRunLive.activity = .live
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

    #if os(macOS)
    @Test func localWorkspaceEngineReadsDraftsSavesCanvasWritesDecisionsAndServesTailnet() async throws {
        let tempBase = FileManager.default.temporaryDirectory
            .appendingPathComponent("dw-ws-test-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let supportDir = tempBase.appendingPathComponent("support", isDirectory: true)
        let projectDir = tempBase.appendingPathComponent("project", isDirectory: true)
        let bundleDir = projectDir.appendingPathComponent("docs/bundle", isDirectory: true)
        try FileManager.default.createDirectory(at: projectDir.appendingPathComponent(".design-env"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: bundleDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempBase) }

        let sessionSample = StudioSessionResponse.self
        _ = sessionSample
        let sessionDecoded = try JSONDecoder().decode(StudioSessionResponse.self, from: Data(Self.sampleSessionResponseJSON.utf8))
        var session = sessionDecoded.session
        session.drafts = [
            SessionDraftSpec(id: "bundle", label: "Bundle", path: "docs/bundle", candidateId: "desk-split-calm", entryPoint: nil)
        ]
        try JSONEncoder().encode(session).write(to: projectDir.appendingPathComponent(".design-env/session.json"))
        try Data("<!doctype html><h1>Bundle</h1>".utf8).write(to: bundleDir.appendingPathComponent("index.html"))
        try Data("console.log('bundle');".utf8).write(to: bundleDir.appendingPathComponent("app.js"))

        let engine = LocalWorkspaceEngine(
            supportRoot: supportDir,
            hostId: "h_test",
            hostName: "Test Mac",
            appVersion: "0.1.0",
            compileHandler: { _, _ in [".design-env/tokens.json", "DESIGN.md"] }
        )

        let reg = try await engine.registerProjectDirectory(projectDir)
        let projectId = reg.entry.projectId
        #expect(reg.list.count == 1)

        // Confined draft serving & 302 redirect via direct in-process loader (zero HTTP!)
        let loader = engine.makeLocalDraftLoader(projectId: projectId)
        let (redirResp, _) = try await loader(URLRequest(url: URL(string: "https://design-studio.tailnet/drafts/bundle")!))
        #expect(redirResp.statusCode == 302)
        #expect(redirResp.value(forHTTPHeaderField: "Location") == "/drafts/bundle/")

        let (jsResp, jsData) = try await loader(URLRequest(url: URL(string: "https://design-studio.tailnet/drafts/bundle/app.js")!))
        #expect(jsResp.statusCode == 200)
        #expect(String(data: jsData, encoding: .utf8) == "console.log('bundle');")

        let (escapeResp, _) = try await loader(URLRequest(url: URL(string: "https://design-studio.tailnet/drafts/bundle/../../.design-env/session.json")!))
        #expect(escapeResp.statusCode == 403)

        // Canvas save & Tailnet dispatch directly to LocalWorkspaceEngine
        let canvasPayload = Data("{\"schemaVersion\":1,\"revision\":4,\"name\":\"Demo Canvas\"}".utf8)
        let saveResp = try await engine.saveCanvas(projectId: projectId, data: canvasPayload, clientId: "mac")
        #expect(saveResp.ok == true)
        #expect(saveResp.revision >= 4)

        let tailnetReq = try TailnetHTTPCodec.serializeRequest(
            URLRequest(url: URL(string: "https://design-studio.tailnet/api/canvas")!),
            extraHeaders: [(StudioHubConstants.projectHeader, projectId)]
        )
        let conn = InMemoryByteStreamConnection(chunks: [tailnetReq])
        let peer = StudioPairedPeerInfo(
            stableID: "peer1",
            deviceName: "iPad",
            nodeName: "ipad",
            loginName: "user",
            pairedAt: Date()
        )
        await MacStudioHub.handleTailnetConnection(conn, from: peer, engine: engine)
        let tailnetRaw = String(data: conn.writtenData(), encoding: .utf8) ?? ""
        #expect(tailnetRaw.contains("200 OK"))
        #expect(tailnetRaw.contains("\"Demo Canvas\""))

        // Approve writes decisions.json and invokes compile handler without localhost HTTP
        let finalizeResp = try await engine.approveAndCompile(
            projectId: projectId,
            payload: StudioSubmitPayload(
                selectedCandidateId: "desk-split-calm",
                dials: session.candidates[0].defaultDials,
                dials3D: session.candidates[0].default3D,
                rejectedPatterns: ["slop"],
                notes: "Approved directly"
            )
        )
        #expect(finalizeResp.writtenFiles == [".design-env/tokens.json", "DESIGN.md"])
        #expect(FileManager.default.fileExists(atPath: projectDir.appendingPathComponent(".design-env/decisions.json").path))
    }
    #endif

    @Test @MainActor func candidateSwitchSyncsDraftEvenFromUnboundInitialDraftAndSwitchesCanvasPage() throws {
        let store = StudioAppStore()
        store.loadSamplePreview()

        // Sample preview starter canvas must have one page per candidate with candidateId set
        let pages = store.canvasEditor.document.pages
        #expect(pages.count == 2)
        #expect(pages[0].candidateId == "warm-folio")
        #expect(pages[1].candidateId == "precision-grid")
        #expect(store.canvasEditor.document.activePageId == pages[0].id)

        // Start on an unbound draft (candidateId == nil) to verify the old guard bug is fixed
        store.drafts = [
            MountedDraftInfo(id: "shared-intro", label: "Intro", relativePath: "docs/intro.html", url: "/drafts/shared-intro", candidateId: nil),
            MountedDraftInfo(id: "draft-precision", label: "Precision Draft", relativePath: "docs/precision.html", url: "/drafts/draft-precision", candidateId: "precision-grid"),
        ]
        store.activeDraftId = "shared-intro"

        store.selectedCandidateId = "precision-grid"
        #expect(store.activeDraftId == "draft-precision")
        #expect(store.canvasEditor.document.activePageId == pages[1].id)

        // Manual Canvas page switch remains allowed for cross-token inspection
        store.canvasEditor.selectPage(pages[0].id)
        #expect(store.canvasEditor.document.activePageId == pages[0].id)

        // Grayscale wireframe toggle state
        #expect(store.previewGrayscaleWireframe == false)
        store.previewGrayscaleWireframe = true
        #expect(store.previewGrayscaleWireframe == true)

        // CanvasPage candidateId Codable round-trip
        let encoded = try JSONEncoder().encode(store.canvasEditor.document)
        let decoded = try JSONDecoder().decode(CanvasDocument.self, from: encoded)
        #expect(decoded.pages.map(\.candidateId) == ["warm-folio", "precision-grid"])
    }

    private static let sampleSessionResponseJSON = """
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
}

private struct MockStudioHTTPTransport: StudioHTTPTransport {
    let handler: @Sendable (URLRequest, TimeInterval) async throws -> (HTTPURLResponse, Data)

    func execute(_ request: URLRequest, timeout: TimeInterval) async throws -> (HTTPURLResponse, Data) {
        try await handler(request, timeout)
    }

    func streamBytes(_ request: URLRequest) -> AsyncThrowingStream<UInt8, Error> {
        AsyncThrowingStream { $0.finish() }
    }
}

private final class RequestCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func increment() { lock.withLock { count += 1 } }
    func reset() { lock.withLock { count = 0 } }
    func value() -> Int { lock.withLock { count } }
}

private final class DecisionRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String] = []
    func append(_ v: String) { lock.withLock { items.append(v) } }
    func values() -> [String] { lock.withLock { items } }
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

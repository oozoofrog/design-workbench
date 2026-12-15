#if os(macOS)
import AppKit
import CoreGraphics
import Foundation
import Metal
import Swiftal
import Testing
import WebKit
@testable import DesignWorkbenchStudio

// MARK: - Helpers

private let hasMetal = MTLCreateSystemDefaultDevice() != nil

private struct Pixels {
    let width: Int
    let height: Int
    let bytes: [UInt8]

    init(_ image: CGImage) {
        let w = image.width
        let h = image.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        data.withUnsafeMutableBytes { raw in
            let context = CGContext(
                data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
            context?.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        width = w
        height = h
        bytes = data
    }

    var distinctColors: Int {
        var seen = Set<UInt32>()
        for index in stride(from: 0, to: bytes.count, by: 4) {
            seen.insert(UInt32(bytes[index]) << 16 | UInt32(bytes[index + 1]) << 8 | UInt32(bytes[index + 2]))
            if seen.count > 8 { break }
        }
        return seen.count
    }

    func count(where predicate: (UInt8, UInt8, UInt8) -> Bool) -> Int {
        var total = 0
        for index in stride(from: 0, to: bytes.count, by: 4) where predicate(bytes[index], bytes[index + 1], bytes[index + 2]) {
            total += 1
        }
        return total
    }
}

/// Writes `image` as `<DBP_SNAPSHOT_DIR>/<name>.png` when the env var is set (visual inspection aid).
private func dumpSnapshot(_ image: CGImage, named name: String) {
    guard let dir = ProcessInfo.processInfo.environment["DBP_SNAPSHOT_DIR"] else { return }
    let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name).png")
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let rep = NSBitmapImageRep(cgImage: image)
    try? rep.representation(using: .png, properties: [:])?.write(to: url)
}

private func render<Root: SwiftalView>(
    _ root: Root, width: Float, height: Float, palette: DBPPalette, name: String,
    textures: [TextureKey: CGImage] = [:]
) throws -> CGImage {
    let (image, scene, _) = try SwiftalSnapshot.render(
        root: root, viewport: Size2D(width: width, height: height), scale: 1,
        clearColor: palette.ground, textures: textures
    )
    #expect(image.width == Int(width) && image.height == Int(height))
    #expect(!scene.primitives.isEmpty, "\(name) emitted no primitives")
    dumpSnapshot(image, named: name)
    return image
}

private func sampleProjects() -> [HubProjectSummary] {
    func make(_ id: String, _ name: String, activity: HubProjectActivityState, status: ReviewStatus, round: Int) -> HubProjectSummary {
        HubProjectSummary(
            projectId: id, projectName: name, projectSlug: id, projectDir: "/Users/dev/projects/\(id)",
            transport: .hub, status: status, round: round, activity: activity, draftCount: round + 1,
            hasCanvas: true, updatedAt: "2026-12-15T09:00:00Z", expiresAt: nil, lastError: nil
        )
    }
    return [
        make("p1", "Atlas Dashboard", activity: .live, status: .pending, round: 2),
        make("p2", "Harbor Mobile", activity: .idle, status: .finalized, round: 4),
        make("p3", "Lumen Storefront", activity: .live, status: .feedbackReceived, round: 1),
    ]
}

@MainActor
private func makeSampleStore() -> (StudioAppStore, StudioViewStateBridge) {
    let store = StudioAppStore()
    store.loadSamplePreview()
    return (store, StudioViewStateBridge(store: store))
}

@MainActor
private func sampleDraftBar(from bridge: StudioViewStateBridge, drafts: Int = 3) -> DraftBarSnapshot {
    var bar = bridge.draftBar
    bar.drafts = (0..<drafts).map {
        MountedDraftInfo(id: "d\($0)", label: "Draft \($0 + 1)", relativePath: nil, url: "/drafts/d\($0)/index.html", candidateId: nil)
    }
    bar.selectedDraftId = "d0"
    bar.reviewStatus = .pending
    bar.decisionStatusLabel = ReviewStatus.pending.badgeTitle
    bar.reviewerNoteDraft = "헤더 간격을 더 줄여 주세요"
    return bar
}

private func sampleShell(projects: [HubProjectSummary], active: String? = nil) -> StudioShellSnapshot {
    StudioShellSnapshot(
        stage: .specimen, availableStages: [.draw, .specimen], windowTitle: "Design Studio",
        activeProjectId: active, activeProjectName: nil, activeProjectDir: nil, projects: projects,
        selectedCandidateId: "", selectedDraftId: nil, grayscaleSilhouette: false, isInspectorVisible: true,
        isLayersSidebarVisible: true, connectionLabel: "Disconnected", isLive: false, isSamplePreview: false,
        hubEnabled: true, hubRunning: true, hubPeerCount: 2, pendingApprovalCount: 1, actionError: nil,
        statusBanner: nil, isProjectBrowser: true, isStandaloneCanvas: false, hasSession: false
    )
}

private func samplePairing(offerURI: String? = "design-workbench://pair#test") -> PairingSnapshot {
    PairingSnapshot(
        hubEnabled: true, hubRunning: true, statusCode: "running", hostName: "Studio-Mac",
        tailnetAddress: "studio-mac.tail1234.ts.net", tailnetPeerCount: 3,
        pairedDevices: [
            PairedDeviceSnapshot(stableID: "n1", deviceName: "iPhone 17 Pro", nodeName: "iphone", loginName: "me@example.com", pairedAt: Date()),
        ],
        pendingApprovals: [
            PairingApprovalSnapshot(id: UUID(), stableID: "n2", deviceName: "iPad Air", nodeName: "ipad", loginName: "me@example.com", confirmationCode: "123456"),
        ],
        remotePairing: RemotePairPublicStatus(
            remoteApprovalEnabled: false, approverPinned: false, approverName: nil, approverFingerprint: nil,
            listening: false, window: nil, request: nil,
            recovery: .init(present: false, validUntil: nil, remainingCodes: 0, lockedUntil: nil), lastEvent: nil
        ),
        recoveryKit: .init(present: false, validUntil: nil, remainingCodes: 0, lockedUntil: nil),
        hasFreshRecoveryKit: false, offerURI: offerURI, offerExpiresAt: Date().addingTimeInterval(300),
        offerCarriesAuthKey: false, lastError: nil
    )
}

// MARK: - QR code

@Suite("Swiftal QR code generator")
struct SwiftalQRCodeTests {
    @Test func generatesCrispBlackAndWhiteImage() throws {
        let image = try #require(QRCodeImageGenerator.generate(from: "design-workbench://pair#test", size: 192))
        #expect(image.width == 192 && image.height == 192)

        let pixels = Pixels(image)
        let black = pixels.count { r, g, b in r < 16 && g < 16 && b < 16 }
        let white = pixels.count { r, g, b in r > 239 && g > 239 && b > 239 }
        #expect(black > 0, "QR must contain black modules")
        #expect(white > 0, "QR must contain white modules")
        #expect(black + white == pixels.width * pixels.height, "modules must be nearest-neighbour: only pure black and white")
        #expect(pixels.distinctColors == 2)
    }

    @Test func differentPayloadsProduceDifferentSymbols() throws {
        let a = try #require(QRCodeImageGenerator.generate(from: "design-workbench://pair#a", size: 200))
        let b = try #require(QRCodeImageGenerator.generate(from: "design-workbench://pair#b", size: 200))
        #expect(Pixels(a).bytes != Pixels(b).bytes)
    }

    @Test func rejectsEmptyInput() {
        #expect(QRCodeImageGenerator.generate(from: "", size: 192) == nil)
        #expect(QRCodeImageGenerator.generate(from: "x", size: 0) == nil)
    }

    @Test func tooSmallSizeStillKeepsIntegerModules() throws {
        let image = try #require(QRCodeImageGenerator.generate(from: "design-workbench://pair#test", size: 8))
        #expect(image.width >= 8 && image.width == image.height)
        #expect(Pixels(image).distinctColors == 2)
    }
}

// MARK: - Headless GPU snapshots

@Suite("Swiftal draft / browser / pairing snapshots", .enabled(if: hasMetal, "Requires Metal GPU"))
@MainActor
struct SwiftalSnapshotRenderTests {
    @Test(arguments: [DBPPalette.dark, DBPPalette.light])
    func topAndDecisionBarsRender(palette: DBPPalette) throws {
        let (_, bridge) = makeSampleStore()
        let bar = sampleDraftBar(from: bridge)
        #expect(bar.candidates.count > 1)

        let tag = palette.isDark ? "dark" : "light"
        let top = try render(
            SwiftalDraftTopBarView(bar: bar, palette: palette),
            width: 900, height: SwiftalDraftTopBarView.height, palette: palette, name: "draft-topbar-\(tag)"
        )
        #expect(Pixels(top).distinctColors > 3)

        let decision = try render(
            SwiftalDraftDecisionBarView(bar: bar, palette: palette),
            width: 900, height: SwiftalDraftDecisionBarView.height, palette: palette, name: "draft-decision-\(tag)"
        )
        #expect(Pixels(decision).distinctColors > 3)

        // Disabled decisions are dimmed, so the pixels must differ from the enabled bar.
        let disabled = try render(
            SwiftalDraftDecisionBarView(bar: bar, palette: palette, actionsEnabled: false),
            width: 900, height: SwiftalDraftDecisionBarView.height, palette: palette, name: "draft-decision-disabled-\(tag)"
        )
        #expect(Pixels(disabled).bytes != Pixels(decision).bytes)
    }

    @Test func decisionBarExposesMemoFieldAndDecisionButtons() throws {
        let (_, bridge) = makeSampleStore()
        let bar = sampleDraftBar(from: bridge)
        let (_, scene, _) = try SwiftalSnapshot.render(
            root: SwiftalDraftDecisionBarView(bar: bar, palette: .dark),
            viewport: Size2D(width: 900, height: 56), scale: 1, clearColor: DBPPalette.dark.ground
        )
        let field = try #require(scene.textInputRegions.first { $0.id == "draft.memo" })
        #expect(field.text == "헤더 간격을 더 줄여 주세요")
        #expect(field.placeholder == "수정·반려·보류 메모 입력...")
        let labels = Set(scene.textRuns.map(\.text))
        for title in ["보류", "반려", "수정 요청", "승인 · 확정"] {
            #expect(labels.contains(title), "missing decision button \(title)")
        }
    }

    @Test func topBarShowsCandidateLettersAndDraftChips() throws {
        let (_, bridge) = makeSampleStore()
        let bar = sampleDraftBar(from: bridge)
        let (_, scene, _) = try SwiftalSnapshot.render(
            root: SwiftalDraftTopBarView(bar: bar, palette: .dark),
            viewport: Size2D(width: 900, height: 72), scale: 1, clearColor: DBPPalette.dark.ground
        )
        let labels = scene.textRuns.map(\.text)
        #expect(labels.contains("후보") && labels.contains("시안") && labels.contains("Reload Draft"))
        let first = try #require(bar.candidates.first)
        #expect(labels.contains("A · \(first.name)"))
        #expect(labels.contains("Draft 1") && labels.contains("Draft 3"))
    }

    @Test(arguments: [DBPPalette.dark, DBPPalette.light])
    func projectBrowserAndSidebarRender(palette: DBPPalette) throws {
        let shell = sampleShell(projects: sampleProjects(), active: "p2")
        let state = SwiftalProjectBrowserState(shell: shell, palette: palette, canRegisterFolders: true)
        let tag = palette.isDark ? "dark" : "light"

        let browser = try render(
            SwiftalProjectBrowserRootView(state: state), width: 960, height: 640, palette: palette, name: "browser-\(tag)"
        )
        #expect(Pixels(browser).distinctColors > 3)

        let sidebar = try render(
            SwiftalProjectSidebarRootView(state: state), width: 260, height: 520, palette: palette, name: "sidebar-\(tag)"
        )
        #expect(Pixels(sidebar).distinctColors > 3)

        let empty = SwiftalProjectBrowserState(shell: sampleShell(projects: []), palette: palette, canRegisterFolders: false)
        _ = try render(SwiftalProjectBrowserRootView(state: empty), width: 960, height: 640, palette: palette, name: "browser-empty-\(tag)")
        _ = try render(SwiftalProjectSidebarRootView(state: empty), width: 260, height: 520, palette: palette, name: "sidebar-empty-\(tag)")
    }

    @Test func browserListsProjectCardsAndPrimaryActions() throws {
        let state = SwiftalProjectBrowserState(shell: sampleShell(projects: sampleProjects()), palette: .dark, canRegisterFolders: true)
        let (_, scene, _) = try SwiftalSnapshot.render(
            root: SwiftalProjectBrowserRootView(state: state),
            viewport: Size2D(width: 960, height: 700), scale: 1, clearColor: DBPPalette.dark.ground
        )
        let labels = Set(scene.textRuns.map(\.text))
        for title in ["Design Studio", "프로젝트 폴더 열기", "새 캔버스", "페어링 설정", "샘플 시안 둘러보기",
                      "Atlas Dashboard", "Harbor Mobile", "Lumen Storefront"] {
            #expect(labels.contains(title), "missing \(title)")
        }
    }

    @Test func sidebarMarksActiveProjectAndOffersFolderRegistration() throws {
        let state = SwiftalProjectBrowserState(
            shell: sampleShell(projects: sampleProjects(), active: "p2"), palette: .dark, canRegisterFolders: true
        )
        let (_, scene, _) = try SwiftalSnapshot.render(
            root: SwiftalProjectSidebarRootView(state: state),
            viewport: Size2D(width: 260, height: 520), scale: 1, clearColor: DBPPalette.dark.ground
        )
        let labels = Set(scene.textRuns.map(\.text))
        #expect(labels.contains("+ 폴더 등록"))
        #expect(labels.contains("Round 4 · \(ReviewStatus.finalized.badgeTitle)"))
    }

    @Test(arguments: [DBPPalette.dark, DBPPalette.light])
    func pairingRootRendersRegisteredQRTexture(palette: DBPPalette) throws {
        let snapshot = samplePairing()
        let uri = try #require(snapshot.offerURI)
        let qr = try #require(QRCodeImageGenerator.generate(from: uri, size: SwiftalPairingSheetController.qrPixelSize))
        // Unique names: the texture registry is shared by every renderer on the Metal context.
        let key = TextureKey("pairing.qr.test.\(UUID().uuidString)", revision: 1)
        var state = SwiftalPairingState.initial(snapshot, palette: palette)
        state.qrKey = key
        state.extras.nodeReady = true
        var missing = state
        missing.qrKey = TextureKey("pairing.qr.never-registered.\(UUID().uuidString)", revision: 1)
        let tag = palette.isDark ? "dark" : "light"

        let withQR = try render(
            SwiftalPairingRootView(state: state), width: 560, height: 1100, palette: palette,
            name: "pairing-\(tag)", textures: [key: qr]
        )
        let withoutQR = try render(
            SwiftalPairingRootView(state: missing), width: 560, height: 1100, palette: palette,
            name: "pairing-noqr-\(tag)"
        )
        let darkPixels = { (image: CGImage) in Pixels(image).count { r, g, b in r < 24 && g < 24 && b < 24 } }
        #expect(Pixels(withQR).distinctColors > 3)
        // The QR modules are pure black; they exist only when the registered texture is drawn.
        #expect(darkPixels(withQR) > darkPixels(withoutQR) + 2000)
    }

    @Test func pairingRootShowsHubSectionsAndActions() throws {
        var state = SwiftalPairingState.initial(samplePairing(), palette: .dark)
        state.qrKey = TextureKey("pairing.qr.test", revision: 1)
        state.extras.nodeReady = true
        let (_, scene, _) = try SwiftalSnapshot.render(
            root: SwiftalPairingRootView(state: state),
            viewport: Size2D(width: 560, height: 1300), scale: 1, clearColor: DBPPalette.dark.ground
        )
        let labels = Set(scene.textRuns.map(\.text))
        for title in ["Mac Studio Hub", "닫기", "Hub", "페어링 승인 요청", "iPad Air", "123 456", "허용", "거부",
                      "새 페어링 코드", "링크 복사", "QR 닫기", "iPhone 17 Pro", "연결 해제",
                      "원격 페어링 설정", "복구 키트 생성"] {
            #expect(labels.contains(title), "missing \(title)")
        }
    }
}

// MARK: - Controllers (AppKit)

@Suite("Swiftal draft / browser / pairing controllers", .enabled(if: hasMetal, "Requires Metal GPU"))
@MainActor
struct SwiftalControllerTests {
    private func allSubviews(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap { allSubviews(of: $0) }
    }

    private func draftLoader(html: String = "<!doctype html><html><body><h1>Draft</h1></body></html>") -> DraftSchemeHandler.Loader {
        { request in
            let url = request.url ?? URL(string: "https://design-studio.tailnet/drafts/index.html")!
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Type": "text/html; charset=utf-8"])!
            return (response, Data(html.utf8))
        }
    }

    // MARK: Draft stage

    @Test func draftStageStacksMetalBarsAndWebViewWithoutOverlap() throws {
        let (store, bridge) = makeSampleStore()
        let controller = SwiftalDraftStageViewController(store: store, bridge: bridge)
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 640))
        controller.view.frame = host.bounds
        controller.view.autoresizingMask = [.width, .height]
        host.addSubview(controller.view)
        host.layoutSubtreeIfNeeded()

        let hosts = allSubviews(of: controller.view).compactMap { $0 as? SwiftalHostView }
        let webViews = allSubviews(of: controller.view).compactMap { $0 as? WKWebView }
        #expect(hosts.count == 2)
        #expect(webViews.count == 1)

        let top = try #require(controller.topBarHost).frame
        let bottom = try #require(controller.decisionBarHost).frame
        let web = controller.webView.frame
        #expect(top.height == CGFloat(SwiftalDraftTopBarView.height))
        #expect(bottom.height == CGFloat(SwiftalDraftDecisionBarView.height))
        #expect(web.height > 300)
        #expect(top.intersection(web).height <= 0.5 && bottom.intersection(web).height <= 0.5)
        #expect(top.intersection(bottom).isNull || top.intersection(bottom).height <= 0.5)
        #expect(abs(top.width - 900) < 0.5 && abs(web.width - 900) < 0.5 && abs(bottom.width - 900) < 0.5)
        // Top bar above the web view above the decision bar (AppKit y grows upwards).
        #expect(top.minY >= web.maxY - 0.5 && web.minY >= bottom.maxY - 0.5)
    }

    @Test func webPlanOnlyReloadsForNewPageNotForDialChanges() {
        let url = URL(string: "dw-draft://p1/drafts/a/index.html")!
        let key = SwiftalDraftWebController.LoadKey(url: url, token: nil, nonce: 0)
        let a = DraftDialBridge.makePayload(theme: nil, dials: .init(density: 50, warmth: 50, borderClarity: 50, roundness: 50, motion: 50),
                                            defaultDials: nil, isDark: false, isHighContrast: false, grayscaleWireframe: false)
        var b = a
        b.isDark = true
        var c = a
        c.grayscaleWireframe = true
        let plan = SwiftalDraftWebController.plan

        #expect(plan(nil, key, nil, a) == .reload)
        #expect(plan(key, key, a, a) == .none)
        #expect(plan(key, key, a, b) == .applyPayload)
        #expect(plan(key, key, a, c) == .applyPayload)
        #expect(plan(key, key, nil, a) == .applyPayload)
        #expect(plan(key, .init(url: url, token: nil, nonce: 1), a, a) == .reload)
        #expect(plan(key, .init(url: url, token: "t", nonce: 0), a, a) == .reload)
        #expect(plan(key, .init(url: URL(string: "dw-draft://p1/drafts/b/index.html")!, token: nil, nonce: 0), a, a) == .reload)
    }

    @Test func draftStageRegistersSchemeHandlerAndAppliesDialsWithoutReloading() throws {
        let (store, bridge) = makeSampleStore()
        let controller = SwiftalDraftStageViewController(store: store, bridge: bridge)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 640),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        controller.view.layoutSubtreeIfNeeded()
        defer { window.contentViewController = nil }

        let web = controller.webController
        // The `dw-draft` scheme is served by the shared `DraftSchemeHandler`.
        let registered = web.webView.configuration.urlSchemeHandler(forURLScheme: StudioHubConstants.draftScheme)
        #expect(registered === web.schemeHandler)

        let bar = sampleDraftBar(from: bridge)
        let url = URL(string: "dw-draft://p1/drafts/d0/index.html")!
        func push(density: Double, dark: Bool = false, nonce: Int = 0) {
            controller.update(
                bar: bar, theme: nil,
                dials: DialSettings(density: density, warmth: 50, borderClarity: 50, roundness: 50, motion: 50),
                defaultDials: nil, isDark: dark, isHighContrast: false, grayscale: false,
                draftURL: url, loader: draftLoader(), reloadNonce: nonce
            )
        }

        push(density: 20)
        #expect(web.loadCount == 1)
        #expect(!controller.webView.isHidden)

        // Dial / appearance changes are applied through `DraftDialBridge` and never reload the page.
        let applied = web.payloadApplyCount
        push(density: 80, dark: true)
        push(density: 90, dark: true)
        #expect(web.loadCount == 1)
        #expect(web.payloadApplyCount == applied + 2)

        // Identical inputs are a no-op.
        push(density: 90, dark: true)
        #expect(web.loadCount == 1 && web.payloadApplyCount == applied + 2)

        // A new reload nonce (store.reloadActiveDraft) and the Reload Draft button reload the page.
        push(density: 90, dark: true, nonce: 1)
        #expect(web.loadCount == 2)
        controller.reloadDraft()
        #expect(web.loadCount == 3)

        // No draft: nothing loads and the web view is hidden behind the placeholder.
        controller.update(bar: bar, theme: nil, dials: store.dials, defaultDials: nil, isDark: false,
                          isHighContrast: false, grayscale: false, draftURL: nil, loader: nil)
        #expect(controller.webView.isHidden)
        #expect(web.loadCount == 3)
    }

    @Test func decisionConfirmationsUseNativeAlertsAndRespectDisabledState() throws {
        let (store, bridge) = makeSampleStore()
        let controller = SwiftalDraftStageViewController(store: store, bridge: bridge)
        _ = controller.view
        var presented: [NSAlert] = []
        controller.confirmationPresenter = { alert, _, completion in
            presented.append(alert)
            completion(false)
        }

        // Sample previews cannot submit decisions: no alert, no submission.
        controller.requestApprove()
        controller.requestReject()
        #expect(presented.isEmpty)

        store.isSamplePreview = false
        store.activeTarget = StudioConnectionTarget(baseURL: URL(string: "http://127.0.0.1:1")!, token: nil)
        controller.requestApprove()
        controller.requestReject()
        #expect(presented.count == 2)
        #expect(presented[0].messageText == "현재 시안을 승인 · 확정하고 토큰을 컴파일할까요?")
        #expect(presented[0].buttons.map(\.title) == ["승인 · 확정", "취소"])
        #expect(presented[1].messageText == "현재 시안을 반려할까요?")
        #expect(presented[1].buttons.map(\.title) == ["반려 제출", "취소"])
        #expect(presented[1].buttons[0].hasDestructiveAction)
        #expect(store.actionError == nil, "declined confirmations must not submit anything")
    }

    // MARK: Project browser / sidebar

    @Test func browserAndSidebarControllersHostMetalAndAcceptShellUpdates() throws {
        let (store, bridge) = makeSampleStore()
        let browser = SwiftalProjectBrowserViewController(store: store, bridge: bridge)
        let sidebar = SwiftalProjectSidebarViewController(store: store, bridge: bridge)
        browser.view.frame = NSRect(x: 0, y: 0, width: 900, height: 600)
        sidebar.view.frame = NSRect(x: 0, y: 0, width: 260, height: 600)
        browser.view.layoutSubtreeIfNeeded()
        sidebar.view.layoutSubtreeIfNeeded()

        let browserHost = try #require(browser.hostView)
        let sidebarHost = try #require(sidebar.hostView)
        #expect(browserHost.frame.size == browser.view.bounds.size)
        #expect(sidebarHost.frame.size == sidebar.view.bounds.size)

        let shell = sampleShell(projects: sampleProjects(), active: "p1")
        browser.update(shell)
        sidebar.update(shell)
        #expect(browserHost.frame.size == browser.view.bounds.size)
    }

    // MARK: Pairing sheet

    @Test func pairingSheetRegistersQRTextureAndTracksOfferChanges() throws {
        let (store, bridge) = makeSampleStore()
        let controller = SwiftalPairingSheetController(store: store, bridge: bridge)
        let host = try #require(controller.hostView)

        controller.update(samplePairing(offerURI: "design-workbench://pair#one"))
        let first = try #require(controller.qrTextureKey)
        #expect(host.textures.revision(for: first) == first.revision)
        #expect(host.textures.texture(for: first) != nil)

        controller.update(samplePairing(offerURI: "design-workbench://pair#two"))
        let second = try #require(controller.qrTextureKey)
        #expect(second.revision > first.revision)
        #expect(host.textures.revision(for: second) == second.revision)

        // Same offer: texture is kept, not regenerated.
        controller.update(samplePairing(offerURI: "design-workbench://pair#two"))
        #expect(controller.qrTextureKey == second)

        controller.update(samplePairing(offerURI: nil))
        #expect(controller.qrTextureKey == nil)
    }

    @Test func pairingSheetCopiesOfferLinkToPasteboardHook() throws {
        let (store, bridge) = makeSampleStore()
        let controller = SwiftalPairingSheetController(store: store, bridge: bridge)
        var copied: [String] = []
        controller.copyToPasteboard = { copied.append($0) }

        controller.update(samplePairing(offerURI: "design-workbench://pair#copy-me"))
        controller.copyOfferLink()
        #expect(copied == ["design-workbench://pair#copy-me"])

        var withKey = samplePairing(offerURI: "design-workbench://pair#secret")
        withKey.offerCarriesAuthKey = true
        controller.update(withKey)
        controller.copyOfferLink()
        #expect(copied.count == 1, "links that carry an auth key must never be copied")
    }

    @Test func pairingSheetWindowIsAppKitSheetWithMetalContent() throws {
        let (store, bridge) = makeSampleStore()
        let controller = SwiftalPairingSheetController(store: store, bridge: bridge)
        let window = try #require(controller.window)
        let content = try #require(window.contentView)
        #expect(content.subviews.contains { $0 is SwiftalHostView })
        #expect(window.styleMask.contains(.titled))
        #expect(!window.isReleasedWhenClosed)
    }
}
#endif

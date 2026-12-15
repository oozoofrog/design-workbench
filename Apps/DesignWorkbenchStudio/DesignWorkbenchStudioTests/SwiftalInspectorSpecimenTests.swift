#if os(macOS)
import CoreGraphics
import Foundation
import Metal
import Swiftal
import Testing
@testable import DesignWorkbenchStudio

/// Headless pixel tests for the pure-Metal Inspector / Native Specimen panes.
@MainActor
@Suite("Swiftal Inspector & Specimen")
struct SwiftalInspectorSpecimenTests {
    private static let inspectorViewport = Size2D(width: 320, height: 1500)
    private static let specimenViewport = Size2D(width: 900, height: 1100)

    /// Spacious / Warm / Soft / Pill / Immediate.
    private static let softDials = DialSettings(density: 0, warmth: 100, borderClarity: 0, roundness: 100, motion: 0)
    /// Dense / Cool / Crisp / Sharp / Spring.
    private static let crispDials = DialSettings(density: 100, warmth: 0, borderClarity: 100, roundness: 0, motion: 100)

    // MARK: Fixtures

    private func makeStore(dials: DialSettings? = nil, grayscale: Bool = false) -> (StudioAppStore, StudioViewStateBridge) {
        let store = StudioAppStore()
        store.loadSamplePreview()
        if let dials { store.dials = dials }
        store.previewGrayscaleWireframe = grayscale
        let bridge = StudioViewStateBridge(store: store, isSystemDark: false)
        return (store, bridge)
    }

    private struct Bitmap {
        let width: Int
        let height: Int
        let bytes: [UInt8]

        var pixelCount: Int { width * height }

        func differingPixels(from other: Bitmap, tolerance: Int = 2) -> Int {
            precondition(width == other.width && height == other.height)
            var count = 0
            for index in stride(from: 0, to: bytes.count, by: 4) {
                for channel in 0..<3 where abs(Int(bytes[index + channel]) - Int(other.bytes[index + channel])) > tolerance {
                    count += 1
                    break
                }
            }
            return count
        }

        /// (pixels with a channel spread > 2, mean channel spread).
        func chroma() -> (colored: Int, mean: Double) {
            var colored = 0
            var total = 0
            for index in stride(from: 0, to: bytes.count, by: 4) {
                let r = Int(bytes[index]), g = Int(bytes[index + 1]), b = Int(bytes[index + 2])
                let spread = max(r, g, b) - min(r, g, b)
                total += spread
                if abs(r - g) > 2 || abs(g - b) > 2 { colored += 1 }
            }
            return (colored, Double(total) / Double(max(1, pixelCount)))
        }

        func distinctColors() -> Int {
            var set = Set<UInt32>()
            for index in stride(from: 0, to: bytes.count, by: 4) {
                set.insert(UInt32(bytes[index]) << 16 | UInt32(bytes[index + 1]) << 8 | UInt32(bytes[index + 2]))
                if set.count > 64 { break }
            }
            return set.count
        }
    }

    private func bitmap(_ image: CGImage) throws -> Bitmap {
        let width = image.width, height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        #expect(drawn)
        return Bitmap(width: width, height: height, bytes: bytes)
    }

    private func renderInspector(_ snapshot: InspectorSnapshot, liveDials: DialSettings? = nil)
        throws -> (Bitmap, RenderScene) {
        let root = SwiftalInspectorRootView(
            snapshot: snapshot,
            liveDials: liveDials,
            local: SwiftalInspectorLocalState(isSamplePreview: true, actionsDisabled: true, isDark: true)
        )
        let (image, scene, _) = try SwiftalSnapshot.render(
            root: root, viewport: Self.inspectorViewport, scale: 2, clearColor: SwiftalInspectorChrome.dark.background
        )
        #expect(image.width == Int(Self.inspectorViewport.width * 2))
        #expect(image.height == Int(Self.inspectorViewport.height * 2))
        return (try bitmap(image), scene)
    }

    private func renderSpecimen(_ snapshot: SpecimenSnapshot, content: RealServiceContent?, liveDials: DialSettings? = nil)
        throws -> (Bitmap, RenderScene) {
        let root = SwiftalSpecimenRootView(snapshot: snapshot, content: content, liveDials: liveDials)
        let (image, scene, _) = try SwiftalSnapshot.render(
            root: root, viewport: Self.specimenViewport, scale: 2, clearColor: ColorRGBA(r: 0.5, g: 0.5, b: 0.5)
        )
        #expect(image.width == Int(Self.specimenViewport.width * 2))
        #expect(image.height == Int(Self.specimenViewport.height * 2))
        return (try bitmap(image), scene)
    }

    // MARK: Inspector

    @Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil, "Requires Metal GPU"))
    func inspectorRendersAllSectionsHeadlessly() throws {
        let (_, bridge) = makeStore()
        let snapshot = bridge.inspector
        #expect(snapshot.selectedCandidate != nil)

        let (pixels, scene) = try renderInspector(snapshot)
        #expect(pixels.distinctColors() > 8, "Rendered inspector must contain visible content")

        let texts = Set(scene.textRuns.map(\.text))
        for title in ["후보 방향", "Design Dials", "Reject Patterns", "Reviewer Notes", "수정 요청", "승인 · 확정", "보류", "반려",
                      "Density", "Warmth", "Border Clarity", "Roundness", "Motion", "Reset Dials",
                      "Spacious", "Dense", "Cool", "Warm", "Soft", "Crisp", "Sharp", "Pill", "Immediate", "Spring"] {
            #expect(texts.contains(title), "Missing inspector copy: \(title)")
        }

        let identifiers = Set(scene.accessibilityNodes.compactMap(\.identifier))
        for id in ["inspector.dial.density", "inspector.dial.warmth", "inspector.dial.borderClarity",
                   "inspector.dial.roundness", "inspector.dial.motion", "inspector.resetDials",
                   "inspector.decision.revise", "inspector.decision.approve", "inspector.decision.hold",
                   "inspector.decision.reject", "inspector.antiPattern", "inspector.notes", "inspector.motionPreview"] {
            #expect(identifiers.contains(id), "Missing accessibility identifier: \(id)")
        }
        #expect(scene.scrollRegions.contains { $0.id == "inspector.scroll" })
    }

    @Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil, "Requires Metal GPU"))
    func inspectorReadoutsMatchInspectorPanelFormatting() throws {
        let (_, softBridge) = makeStore(dials: Self.softDials)
        let soft = try #require(softBridge.inspector.theme)
        #expect(SwiftalInspectorDial.density.readout(theme: soft) == "pad \(SwiftalInspectorDial.pt(soft.panelPadding))")
        #expect(SwiftalInspectorDial.warmth.readout(theme: soft) == "Warm")
        #expect(SwiftalInspectorDial.borderClarity.readout(theme: soft) == "0.50pt")
        #expect(SwiftalInspectorDial.roundness.readout(theme: soft) == "18pt")
        #expect(SwiftalInspectorDial.motion.readout(theme: soft) == "0.10s")

        let (_, crispBridge) = makeStore(dials: Self.crispDials)
        let crisp = try #require(crispBridge.inspector.theme)
        #expect(SwiftalInspectorDial.warmth.readout(theme: crisp) == "Cool")
        #expect(SwiftalInspectorDial.borderClarity.readout(theme: crisp) == "2.50pt")
        #expect(SwiftalInspectorDial.roundness.readout(theme: crisp) == "0pt")
        #expect(SwiftalInspectorDial.motion.readout(theme: crisp) == "0.36s")

        let (_, scene) = try renderInspector(crispBridge.inspector)
        let texts = Set(scene.textRuns.map(\.text))
        #expect(texts.contains("2.50pt"))
        #expect(texts.contains("0.36s"))
    }

    @Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil, "Requires Metal GPU"))
    func inspectorDialExtremesProduceDistinctPixels() throws {
        let (_, softBridge) = makeStore(dials: Self.softDials)
        let (_, crispBridge) = makeStore(dials: Self.crispDials)
        let (soft, _) = try renderInspector(softBridge.inspector)
        let (crisp, _) = try renderInspector(crispBridge.inspector)
        let differing = soft.differingPixels(from: crisp)
        #expect(differing > soft.pixelCount / 500, "Dial extremes changed only \(differing) pixels")
    }

    @Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil, "Requires Metal GPU"))
    func inspectorLiveDialsOverrideSnapshotWithoutStoreRoundTrip() throws {
        let (_, bridge) = makeStore(dials: Self.softDials)
        let snapshot = bridge.inspector
        let (committed, _) = try renderInspector(snapshot)
        let (live, scene) = try renderInspector(snapshot, liveDials: Self.crispDials)
        #expect(committed.differingPixels(from: live) > committed.pixelCount / 500)
        // The live readouts come from the re-resolved theme, not the (stale) snapshot theme.
        #expect(Set(scene.textRuns.map(\.text)).contains("0.36s"))
    }

    // MARK: Specimen

    @Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil, "Requires Metal GPU"))
    func specimenRendersArchetypeAndSwatchesHeadlessly() throws {
        let (store, bridge) = makeStore()
        let snapshot = bridge.specimen
        let theme = try #require(snapshot.theme)
        let (pixels, scene) = try renderSpecimen(snapshot, content: store.session?.realContent)
        #expect(pixels.distinctColors() > 8)

        let texts = Set(scene.textRuns.map(\.text))
        let content = try #require(store.session?.realContent)
        #expect(texts.contains(content.appTitle))
        for label in ["Canvas", "Surface", "Elevated", "Accent", "Text", "Border"] {
            #expect(texts.contains { $0.hasPrefix("\(label) #") }, "Missing swatch: \(label)")
        }
        #expect(texts.contains("Canvas \(theme.scheme.canvas)"))
        for state in SpecimenStressState.allCases {
            #expect(texts.contains(state.title), "Missing surface state segment: \(state.title)")
        }
        for candidate in snapshot.candidates {
            #expect(texts.contains(candidate.name), "Missing candidate card: \(candidate.name)")
        }
        #expect(scene.scrollRegions.contains { $0.id == "specimen.scroll" })
    }

    @Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil, "Requires Metal GPU"))
    func specimenRendersEveryCandidateArchetypeAndStressState() throws {
        let (store, bridge) = makeStore()
        let content = store.session?.realContent
        var renders: [Bitmap] = []
        for candidate in bridge.specimen.candidates {
            store.selectedCandidateId = candidate.id
            bridge.refreshNow()
            let (pixels, _) = try renderSpecimen(bridge.specimen, content: content)
            #expect(pixels.distinctColors() > 8)
            renders.append(pixels)
        }
        for index in renders.indices.dropFirst() {
            #expect(renders[index].differingPixels(from: renders[0]) > 0, "Candidate \(index) renders identically")
        }
        for state in SpecimenStressState.allCases where state != .normal {
            store.stressState = state
            bridge.refreshNow()
            let (_, scene) = try renderSpecimen(bridge.specimen, content: content)
            let texts = Set(scene.textRuns.map(\.text))
            switch state {
            case .longCopy: #expect(texts.contains("Long Copy & Dynamic Type Stress"))
            case .empty: #expect(texts.contains(try #require(content?.emptyState.title)))
            case .error: #expect(texts.contains(try #require(content?.errorState.title)))
            case .normal: break
            }
        }
    }

    @Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil, "Requires Metal GPU"))
    func specimenDialExtremesProduceDistinctPixels() throws {
        let (store, softBridge) = makeStore(dials: Self.softDials)
        let (_, crispBridge) = makeStore(dials: Self.crispDials)
        let content = store.session?.realContent
        let (soft, _) = try renderSpecimen(softBridge.specimen, content: content)
        let (crisp, _) = try renderSpecimen(crispBridge.specimen, content: content)
        let differing = soft.differingPixels(from: crisp)
        #expect(differing > soft.pixelCount / 50, "Dial extremes changed only \(differing) pixels")

        // previewDials path: the soft snapshot rendered with crisp live dials matches the crisp commit's look.
        let (preview, _) = try renderSpecimen(softBridge.specimen, content: content, liveDials: Self.crispDials)
        #expect(preview.differingPixels(from: soft) > soft.pixelCount / 50)
    }

    @Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil, "Requires Metal GPU"))
    func specimenGrayscaleDesaturatesEveryPixel() throws {
        let (store, colorBridge) = makeStore()
        let (_, grayBridge) = makeStore(grayscale: true)
        #expect(grayBridge.specimen.grayscale)
        let content = store.session?.realContent

        let (color, _) = try renderSpecimen(colorBridge.specimen, content: content)
        let (gray, _) = try renderSpecimen(grayBridge.specimen, content: content)
        let colorChroma = color.chroma()
        let grayChroma = gray.chroma()

        #expect(colorChroma.colored > 0, "Colour render should contain chromatic pixels")
        // Every studio token is desaturated to luma. The only residue allowed is Swiftal's built-in
        // `SegmentedControl`, which hard-codes its selected label to `ColorRGBA.ground` (#090A15).
        #expect(grayChroma.colored <= gray.pixelCount / 2000,
                "\(grayChroma.colored) of \(gray.pixelCount) pixels kept chroma > 2 in grayscale silhouette")
        #expect(grayChroma.mean < colorChroma.mean * 0.1,
                "Mean chroma \(grayChroma.mean) is not measurably lower than colour \(colorChroma.mean)")
    }

    // MARK: Controllers

    @Test func controllersExposeSignalsAndApplySnapshots() {
        let (store, bridge) = makeStore()
        let inspector = SwiftalInspectorViewController(store: store, bridge: bridge)
        let specimen = SwiftalSpecimenViewController(store: store, bridge: bridge)
        #expect(inspector.snapshotSignal.peek() == bridge.inspector)
        #expect(specimen.snapshotSignal.peek() == bridge.specimen)

        specimen.previewDials(Self.crispDials)
        #expect(specimen.dialsSignal.peek() == Self.crispDials)

        store.dials = Self.softDials
        bridge.refreshNow()
        inspector.update(bridge.inspector)
        specimen.update(bridge.specimen)
        #expect(inspector.dialsSignal.peek() == Self.softDials)
        #expect(specimen.dialsSignal.peek() == Self.softDials)
        #expect(inspector.localState.peek().isSamplePreview)
        #expect(inspector.localState.peek().actionsDisabled)
    }
}
#endif

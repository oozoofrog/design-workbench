#if os(macOS)
import AppKit
import Foundation
import Metal
import simd
import Testing
@testable import DesignWorkbenchStudio

struct Scene3DMetalRendererTests {
    private static let width = 256
    private static let height = 192

    private func makeRenderer(
        mood: LightingMood = .studioSoftbox,
        feel: MaterialFeel = .matteCeramic,
        camera: CameraPerspective = .productHero,
        motion: MotionBudget3D = .staticLowPower,
        grayscale: Bool = false
    ) throws -> Scene3DMetalRenderer {
        guard MTLCreateSystemDefaultDevice() != nil else { throw Scene3DMetalError.noDevice }
        let renderer = try Scene3DMetalRenderer()
        var dials = Scene3DMetalRenderer.defaultDials
        dials.lightingMood = mood
        dials.materialFeel = feel
        dials.cameraPerspective = camera
        dials.motionBudget = motion
        renderer.configure(theme: Scene3DMetalRenderer.defaultTheme, dials: dials, grayscale: grayscale)
        return renderer
    }

    private func render(
        mood: LightingMood = .studioSoftbox,
        feel: MaterialFeel = .matteCeramic,
        camera: CameraPerspective = .productHero,
        grayscale: Bool = false
    ) throws -> [UInt8] {
        let renderer = try makeRenderer(mood: mood, feel: feel, camera: camera, grayscale: grayscale)
        return try renderer.renderOffscreenBGRA(width: Self.width, height: Self.height)
    }

    /// Fraction of pixels whose BGR differs by more than `tolerance` in any channel.
    private func differingFraction(_ a: [UInt8], _ b: [UInt8], tolerance: Int = 2) -> Double {
        #expect(a.count == b.count)
        var differing = 0
        for pixel in 0 ..< (a.count / 4) {
            let o = pixel * 4
            if abs(Int(a[o]) - Int(b[o])) > tolerance
                || abs(Int(a[o + 1]) - Int(b[o + 1])) > tolerance
                || abs(Int(a[o + 2]) - Int(b[o + 2])) > tolerance {
                differing += 1
            }
        }
        return Double(differing) / Double(a.count / 4)
    }

    // MARK: Pipeline + offscreen

    @Test func rendererInitializesAndCompilesPipelineOnHostGPU() throws {
        let renderer = try makeRenderer()
        #expect(renderer.colorPixelFormat == .bgra8Unorm)
        #expect(renderer.depthPixelFormat == .depth32Float)
        #expect(renderer.sampleCount >= 1)
        #expect(Scene3DMetalRenderer.shaderSource.contains("sceneFragment"))
    }

    @Test func rendererAcceptsInjectedDeviceAndQueue() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let queue = try #require(device.makeCommandQueue())
        let renderer = try Scene3DMetalRenderer(device: nil, commandQueue: queue)
        #expect(renderer.device.registryID == device.registryID)
        #expect(renderer.commandQueue === queue)
    }

    @Test func offscreenRenderProducesNonUniformImage() throws {
        let renderer = try makeRenderer()
        let image = try renderer.renderOffscreen(width: Self.width, height: Self.height)
        #expect(image.width == Self.width)
        #expect(image.height == Self.height)

        let bytes = try renderer.renderOffscreenBGRA(width: Self.width, height: Self.height)
        #expect(bytes.count == Self.width * Self.height * 4)

        var colors = Set<UInt32>()
        for pixel in 0 ..< (bytes.count / 4) {
            let o = pixel * 4
            colors.insert(UInt32(bytes[o]) | UInt32(bytes[o + 1]) << 8 | UInt32(bytes[o + 2]) << 16)
        }
        #expect(colors.count > 200, "expected a shaded scene, got \(colors.count) distinct colors")
        #expect(bytes.enumerated().allSatisfy { $0.offset % 4 != 3 || $0.element == 255 }, "alpha must stay opaque")

        // The hero sits in the middle, the canvas shows in the corner.
        func pixel(_ x: Int, _ y: Int) -> [UInt8] {
            let o = (y * Self.width + x) * 4
            return Array(bytes[o ..< o + 3])
        }
        #expect(pixel(2, 2) != pixel(Self.width / 2, Self.height / 2))
    }

    @Test func offscreenRenderIsDeterministic() throws {
        let a = try render()
        let b = try render()
        #expect(a == b)
    }

    @Test func offscreenRenderRejectsInvalidSize() throws {
        let renderer = try makeRenderer()
        #expect(throws: Scene3DMetalError.self) { try renderer.renderOffscreenBGRA(width: 0, height: 10) }
        #expect(throws: Scene3DMetalError.self) { try renderer.renderOffscreenBGRA(width: 10, height: 20000) }
    }

    @Test func offscreenRenderHandlesResizeBetweenFrames() throws {
        let renderer = try makeRenderer()
        let small = try renderer.renderOffscreenBGRA(width: 64, height: 64)
        let wide = try renderer.renderOffscreenBGRA(width: 200, height: 80)
        let narrow = try renderer.renderOffscreenBGRA(width: 80, height: 200)
        #expect(small.count == 64 * 64 * 4)
        #expect(wide.count == 200 * 80 * 4)
        #expect(narrow.count == 80 * 200 * 4)
    }

    // MARK: Dial responsiveness

    @Test func everyLightingMoodRendersDistinctFrames() throws {
        let frames = try LightingMood.allCases.map { try render(mood: $0) }
        for i in frames.indices {
            for j in frames.indices where j > i {
                let fraction = differingFraction(frames[i], frames[j])
                #expect(fraction > 0.01, "\(LightingMood.allCases[i]) vs \(LightingMood.allCases[j]) differ in only \(fraction)")
            }
        }
    }

    @Test func everyMaterialFeelRendersDistinctFrames() throws {
        let frames = try MaterialFeel.allCases.map { try render(feel: $0) }
        for i in frames.indices {
            for j in frames.indices where j > i {
                let fraction = differingFraction(frames[i], frames[j])
                #expect(fraction > 0.01, "\(MaterialFeel.allCases[i]) vs \(MaterialFeel.allCases[j]) differ in only \(fraction)")
            }
        }
    }

    @Test func everyCameraPerspectiveRendersDistinctFrames() throws {
        let frames = try CameraPerspective.allCases.map { try render(camera: $0) }
        for i in frames.indices {
            for j in frames.indices where j > i {
                let fraction = differingFraction(frames[i], frames[j])
                #expect(fraction > 0.01, "\(CameraPerspective.allCases[i]) vs \(CameraPerspective.allCases[j]) differ in only \(fraction)")
            }
        }
    }

    @Test func grayscaleSilhouetteDesaturatesTheWholeFrame() throws {
        let color = try render(feel: .brushedMetal)
        let gray = try render(feel: .brushedMetal, grayscale: true)
        #expect(differingFraction(color, gray) > 0.05)
        for pixel in 0 ..< (gray.count / 4) {
            let o = pixel * 4
            #expect(gray[o] == gray[o + 1] && gray[o + 1] == gray[o + 2], "pixel \(pixel) is not neutral")
            if gray[o] != gray[o + 1] || gray[o + 1] != gray[o + 2] { break }
        }
    }

    @Test func themeColorsDriveTheFrame() throws {
        let renderer = try makeRenderer()
        let baseline = try renderer.renderOffscreenBGRA(width: Self.width, height: Self.height)

        var scheme = Scene3DMetalRenderer.defaultTheme.scheme
        scheme.canvas = "#F4EFE6"
        scheme.surface = "#E7E0D2"
        scheme.accent = "#D9480F"
        let theme = ResolvedStudioTheme(
            scheme: scheme, spacingXS: 4, spacingSM: 8, spacingMD: 14, spacingLG: 20, panelPadding: 18, rowGap: 10,
            radiusSM: 5, radiusMD: 9, radiusLG: 14, borderWidth: 1, strongBorderWidth: 2, springResponse: 0.3,
            springDamping: 0.8, densityScale: 1, warmthDelta: 0, borderClarityFactor: 0.5, durationFastMs: 100,
            durationBaseMs: 200, durationSlowMs: 300, motionEasing: "linear", captionSize: 11, bodySize: 14,
            calloutSize: 16, headlineSize: 18, titleSize: 22, displaySize: 28, fontDesign: .default
        )
        renderer.configure(theme: theme, dials: renderer.dials, grayscale: false)
        let themed = try renderer.renderOffscreenBGRA(width: Self.width, height: Self.height)
        #expect(differingFraction(baseline, themed) > 0.5)
    }

    @Test func turntableAngleChangesTheFrameButSameAngleDoesNot() throws {
        let renderer = try makeRenderer(motion: .interactive60fpsFallback)
        let first = try renderer.renderOffscreenBGRA(width: Self.width, height: Self.height)
        renderer.advance(deltaTime: 2.0)
        let spun = try renderer.renderOffscreenBGRA(width: Self.width, height: Self.height)
        #expect(differingFraction(first, spun) > 0.002)
        #expect(renderer.wantsContinuousAnimation)
        let again = try renderer.renderOffscreenBGRA(width: Self.width, height: Self.height)
        #expect(spun == again, "rendering must not advance animation state by itself")
    }

    // MARK: Camera

    @Test func orbitPitchAndZoomAreClamped() throws {
        let renderer = try makeRenderer()
        renderer.orbit(deltaYaw: 0.4, deltaPitch: 10)
        #expect(renderer.pitch == Scene3DMetalRenderer.pitchRange.upperBound)
        renderer.orbit(deltaYaw: 0, deltaPitch: -20)
        #expect(renderer.pitch == Scene3DMetalRenderer.pitchRange.lowerBound)

        let preset = renderer.style.camera
        renderer.zoom(scale: 0.0001)
        #expect(renderer.distance == preset.minDistance)
        renderer.zoom(scale: 10000)
        #expect(renderer.distance == preset.maxDistance)

        renderer.resetCamera()
        #expect(renderer.yaw == preset.yaw)
        #expect(renderer.pitch == preset.pitch)
        #expect(renderer.distance == preset.distance)
    }

    @Test func orbitedFrameDiffersAndResetRestoresIt() throws {
        let renderer = try makeRenderer()
        let home = try renderer.renderOffscreenBGRA(width: Self.width, height: Self.height)
        renderer.orbit(deltaYaw: 1.2, deltaPitch: 0.3)
        renderer.zoom(scale: 0.7)
        let moved = try renderer.renderOffscreenBGRA(width: Self.width, height: Self.height)
        #expect(differingFraction(home, moved) > 0.02)
        renderer.resetCamera()
        #expect(try renderer.renderOffscreenBGRA(width: Self.width, height: Self.height) == home)
    }

    @Test func changingPerspectiveResetsCameraButChangingMoodKeepsIt() throws {
        let renderer = try makeRenderer()
        renderer.orbit(deltaYaw: 0.9, deltaPitch: 0.2)
        let yaw = renderer.yaw
        var dials = renderer.dials
        dials.lightingMood = .dramaticRim
        renderer.configure(theme: Scene3DMetalRenderer.defaultTheme, dials: dials, grayscale: false)
        #expect(renderer.yaw == yaw)
        dials.cameraPerspective = .isometricPrecision
        renderer.configure(theme: Scene3DMetalRenderer.defaultTheme, dials: dials, grayscale: false)
        #expect(renderer.yaw == Scene3DCameraPreset.preset(for: .isometricPrecision).yaw)
    }

    // MARK: Geometry

    @Test func proceduralMeshesWindCounterClockwiseOutward() {
        let meshes: [(String, Scene3DMesh)] = [
            ("ground", Scene3DMeshBuilder.groundDisc(radius: 6)),
            ("plinth", Scene3DMeshBuilder.roundedCylinder(radius: 1.35, height: 0.22, bevel: 0.06)),
            ("sphere", Scene3DMeshBuilder.sphere(radius: 0.3)),
            ("torus", Scene3DMeshBuilder.torus(majorRadius: 0.85, minorRadius: 0.045)),
            ("prism", Scene3DMeshBuilder.facetedPrism(bottomRadius: 0.38, topRadius: 0.3, height: 1.25)),
        ]
        for (name, mesh) in meshes {
            #expect(!mesh.indices.isEmpty)
            #expect(mesh.indices.count % 3 == 0)
            #expect(mesh.indices.allSatisfy { Int($0) < mesh.vertices.count })
            var checked = 0
            for t in stride(from: 0, to: mesh.indices.count, by: 3) {
                let v0 = mesh.vertices[Int(mesh.indices[t])], v1 = mesh.vertices[Int(mesh.indices[t + 1])]
                let v2 = mesh.vertices[Int(mesh.indices[t + 2])]
                let geometric = simd_cross(v1.position - v0.position, v2.position - v0.position)
                // Pole/center fans contain zero-area triangles whose cross product is FMA rounding noise.
                guard simd_length(geometric) > 1e-5 else { continue }
                checked += 1
                let averaged = v0.normal + v1.normal + v2.normal
                #expect(simd_dot(geometric, averaged) > 0, "\(name) triangle \(t / 3) faces inward")
                if simd_dot(geometric, averaged) <= 0 { break }
            }
            #expect(checked > 0)
        }
    }

    // MARK: Frame policy + view

    @Test func framePolicyPausesForStaticReducedMotionAndHiddenWindows() {
        #expect(Scene3DFramePolicy.animates(budget: .interactive60fpsFallback, reduceMotion: false, windowVisible: true))
        #expect(!Scene3DFramePolicy.animates(budget: .staticLowPower, reduceMotion: false, windowVisible: true))
        #expect(!Scene3DFramePolicy.animates(budget: .interactive60fpsFallback, reduceMotion: true, windowVisible: true))
        #expect(!Scene3DFramePolicy.animates(budget: .interactive60fpsFallback, reduceMotion: false, windowVisible: false))
        #expect(Scene3DFramePolicy.frameRate.maximum == 60)
    }

    @MainActor
    @Test func viewExposesAccessibilityGroupAndStaysIdleWhenStatic() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw Scene3DMetalError.noDevice }
        let view = Scene3DMetalView(frame: NSRect(x: 0, y: 0, width: 320, height: 240))
        #expect(view.accessibilityRole() == .group)
        #expect(view.accessibilityIdentifier() == "design-studio.stage.scene3d-metal")
        #expect(view.isAccessibilityElement())
        #expect(view.layer is CAMetalLayer)
        let layer = try #require(view.layer as? CAMetalLayer)
        #expect(layer.pixelFormat == .bgra8Unorm)

        var dials = Scene3DMetalRenderer.defaultDials
        dials.motionBudget = .staticLowPower
        view.update(theme: Scene3DMetalRenderer.defaultTheme, dials: dials, grayscale: false)
        #expect(!view.isAnimating)
        #expect(view.isFrameDriverIdle)
        #expect(view.accessibilityLabel()?.contains("Studio Softbox") == true)

        dials.lightingMood = .dramaticRim
        view.update(theme: Scene3DMetalRenderer.defaultTheme, dials: dials, grayscale: true)
        #expect(view.accessibilityLabel()?.contains("Dramatic Rim") == true)
    }

    @MainActor
    @Test func viewInteractionClampsAndResets() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw Scene3DMetalError.noDevice }
        let view = Scene3DMetalView(frame: NSRect(x: 0, y: 0, width: 320, height: 240))
        let renderer = try #require(view.renderer)
        let home = (renderer.yaw, renderer.pitch, renderer.distance)

        view.orbit(deltaYaw: 0.5, deltaPitch: 5)
        #expect(renderer.pitch == Scene3DMetalRenderer.pitchRange.upperBound)
        view.zoom(scale: 1e-4)
        #expect(renderer.distance == renderer.style.camera.minDistance)
        view.resetCamera()
        #expect((renderer.yaw, renderer.pitch, renderer.distance) == home)
    }
}
#endif

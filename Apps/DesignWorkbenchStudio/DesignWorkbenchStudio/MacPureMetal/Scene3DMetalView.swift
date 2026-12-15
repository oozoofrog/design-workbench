#if os(macOS)
import AppKit
import CoreGraphics
import Metal
import QuartzCore
import simd

/// The 3D dial bundle (`LightingMood`, `MaterialFeel`, `CameraPerspective`, `MotionBudget3D` + candidate colors).
typealias Scene3DDials = Dial3DSettings

// MARK: - Errors

enum Scene3DMetalError: Error, LocalizedError {
    case noDevice
    case noCommandQueue
    case shaderCompilation(String)
    case pipeline(String)
    case invalidSize(width: Int, height: Int)
    case textureAllocation
    case commandFailed(String)
    case imageEncoding

    var errorDescription: String? {
        switch self {
        case .noDevice: "No Metal device is available."
        case .noCommandQueue: "Could not create a Metal command queue."
        case let .shaderCompilation(message): "Scene3D shader compilation failed: \(message)"
        case let .pipeline(message): "Scene3D pipeline creation failed: \(message)"
        case let .invalidSize(width, height): "Invalid offscreen size \(width)x\(height)."
        case .textureAllocation: "Could not allocate a Scene3D render target."
        case let .commandFailed(message): "Scene3D GPU command failed: \(message)"
        case .imageEncoding: "Could not encode the Scene3D frame as an image."
        }
    }
}

// MARK: - Shared GPU layouts

struct Scene3DVertex {
    var position: SIMD3<Float>
    var normal: SIMD3<Float>
}

/// Mirrors `FrameUniforms` in the MSL source. Every member is 16-byte aligned on both sides.
struct Scene3DFrameUniforms {
    var viewProj = matrix_identity_float4x4
    var cameraPos = SIMD4<Float>(repeating: 0)
    var viewDir = SIMD4<Float>(repeating: 0) // xyz: toward camera, w: 1 when orthographic
    var keyDir = SIMD4<Float>(repeating: 0)
    var keyColor = SIMD4<Float>(repeating: 0)
    var fillDir = SIMD4<Float>(repeating: 0)
    var fillColor = SIMD4<Float>(repeating: 0)
    var rimDir = SIMD4<Float>(repeating: 0)
    var rimColor = SIMD4<Float>(repeating: 0)
    var skyColor = SIMD4<Float>(repeating: 0)
    var groundColor = SIMD4<Float>(repeating: 0)
    var bgColor = SIMD4<Float>(repeating: 0)
    var gridColor = SIMD4<Float>(repeating: 0)
    var params = SIMD4<Float>(repeating: 0) // x grayscale, y gridStrength, z shadowStrength
}

/// Mirrors `DrawUniforms` in the MSL source.
struct Scene3DDrawUniforms {
    var model = matrix_identity_float4x4
    var baseColor = SIMD4<Float>(repeating: 1)
    var material = SIMD4<Float>(repeating: 0) // roughness, metallic, specular, rim
    var extra = SIMD4<Float>(repeating: 0) // alpha, kind (0 object, 1 ground, 2 wire), clay
}

// MARK: - Style (pure; theme + dials -> GPU-ready parameters)

struct Scene3DSurface: Equatable {
    var roughness: Float
    var metallic: Float
    var specular: Float
    var rim: Float
    var alpha: Float = 1
    var clay = false
    var translucent = false
}

struct Scene3DCameraPreset: Equatable {
    var orthographic: Bool
    var fovDegrees: Float
    var orthoHalfHeight: Float
    var yaw: Float
    var pitch: Float
    var distance: Float

    static func preset(for perspective: CameraPerspective) -> Scene3DCameraPreset {
        switch perspective {
        case .isometricPrecision:
            Scene3DCameraPreset(orthographic: true, fovDegrees: 0, orthoHalfHeight: 1.75,
                                yaw: .pi / 4, pitch: 0.55, distance: 6.0)
        case .productHero:
            Scene3DCameraPreset(orthographic: false, fovDegrees: 38, orthoHalfHeight: 0,
                                yaw: 0.63, pitch: 0.35, distance: 5.4)
        case .spatialPerspective:
            Scene3DCameraPreset(orthographic: false, fovDegrees: 50, orthoHalfHeight: 0,
                                yaw: 0.56, pitch: 0.32, distance: 4.1)
        }
    }

    var minDistance: Float { distance * 0.45 }
    var maxDistance: Float { distance * 2.2 }
}

struct Scene3DStyle: Equatable {
    // Colors are linear RGB.
    var background: SIMD3<Float>
    var surface: SIMD3<Float>
    var surfaceElevated: SIMD3<Float>
    var accent: SIMD3<Float>
    var baseMaterial: SIMD3<Float>
    var gridLine: SIMD3<Float>
    var wireLine: SIMD3<Float>

    var keyDirection: SIMD3<Float>
    var keyColor: SIMD3<Float>
    var fillDirection: SIMD3<Float>
    var fillColor: SIMD3<Float>
    var rimDirection: SIMD3<Float>
    var rimColor: SIMD3<Float>
    var skyColor: SIMD3<Float>
    var groundColor: SIMD3<Float>
    var gridStrength: Float
    var shadowStrength: Float

    var feel: MaterialFeel
    var camera: Scene3DCameraPreset
    var grayscale: Bool

    // MARK: Color helpers

    static func srgbToLinear(_ v: Float) -> Float {
        v <= 0.04045 ? v / 12.92 : powf((v + 0.055) / 1.055, 2.4)
    }

    static func linearToSRGB(_ v: Float) -> Float {
        let c = min(max(v, 0), 1)
        return c <= 0.0031308 ? c * 12.92 : 1.055 * powf(c, 1 / 2.4) - 0.055
    }

    static func linearColor(hex: String, fallback: SIMD3<Float>) -> SIMD3<Float> {
        guard let rgb = StudioTokenMath.parseHex(hex) else { return fallback }
        return SIMD3<Float>(
            srgbToLinear(Float(rgb.red / 255)),
            srgbToLinear(Float(rgb.green / 255)),
            srgbToLinear(Float(rgb.blue / 255))
        )
    }

    static func luminance(_ c: SIMD3<Float>) -> Float {
        simd_dot(c, SIMD3<Float>(0.2126, 0.7152, 0.0722))
    }

    /// Black-body approximation (Tanner Helland) returned as linear RGB with max channel 1.
    static func kelvinColor(_ kelvin: Float) -> SIMD3<Float> {
        let t = kelvin / 100
        let r: Float = t <= 66 ? 255 : 329.698727446 * powf(t - 60, -0.1332047592)
        let g: Float = t <= 66 ? 99.4708025861 * logf(t) - 161.1195681661
            : 288.1221695283 * powf(t - 60, -0.0755148492)
        let b: Float = t >= 66 ? 255 : (t <= 19 ? 0 : 138.5177312231 * logf(t - 10) - 305.0447927307)
        let srgb = SIMD3<Float>(min(max(r, 0), 255), min(max(g, 0), 255), min(max(b, 0), 255)) / 255
        return SIMD3<Float>(srgbToLinear(srgb.x), srgbToLinear(srgb.y), srgbToLinear(srgb.z))
    }

    /// Final clear color in display (sRGB-encoded) space; gray when the silhouette flag is on.
    var clearColorEncoded: SIMD3<Float> {
        var c = background
        if grayscale { c = SIMD3<Float>(repeating: Self.luminance(c)) }
        return SIMD3<Float>(Self.linearToSRGB(c.x), Self.linearToSRGB(c.y), Self.linearToSRGB(c.z))
    }

    // MARK: Resolve

    static func resolve(theme: ResolvedStudioTheme, dials: Scene3DDials, grayscale: Bool) -> Scene3DStyle {
        let scheme = theme.scheme
        let neutral = SIMD3<Float>(repeating: 0.5)
        let background = linearColor(hex: scheme.canvas, fallback: neutral * 0.1)
        let surface = linearColor(hex: scheme.surface, fallback: neutral * 0.4)
        let elevated = linearColor(hex: scheme.surfaceElevated, fallback: neutral * 0.5)
        let accent = linearColor(hex: scheme.accent, fallback: SIMD3<Float>(0.1, 0.4, 0.9))
        let base = linearColor(hex: dials.baseMaterialColor, fallback: elevated)
        let grid = linearColor(hex: scheme.border, fallback: neutral * 0.3)
        let wire = linearColor(hex: scheme.borderStrong, fallback: neutral * 0.6)

        let lighting = lighting(for: dials.lightingMood)
        let keyColor = kelvinColor(lighting.keyKelvin) * lighting.keyIntensity
        let fillColor = lighting.fillTint * lighting.fillIntensity
        let rimColor = kelvinColor(lighting.rimKelvin) * lighting.rimIntensity

        return Scene3DStyle(
            background: background,
            surface: surface,
            surfaceElevated: elevated,
            accent: accent,
            baseMaterial: base,
            gridLine: grid,
            wireLine: wire,
            keyDirection: simd_normalize(lighting.keyDirection),
            keyColor: keyColor,
            fillDirection: simd_normalize(SIMD3<Float>(0.8, 0.25, 0.3)),
            fillColor: fillColor,
            rimDirection: simd_normalize(SIMD3<Float>(0.3, 0.45, -0.85)),
            rimColor: rimColor,
            skyColor: lighting.sky * lighting.ambient,
            groundColor: lighting.ground * lighting.ambient,
            gridStrength: lighting.gridStrength,
            shadowStrength: lighting.shadowStrength,
            feel: dials.materialFeel,
            camera: Scene3DCameraPreset.preset(for: dials.cameraPerspective),
            grayscale: grayscale
        )
    }

    private struct Lighting {
        var keyKelvin: Float
        var keyIntensity: Float
        var keyDirection: SIMD3<Float>
        var fillIntensity: Float
        var fillTint: SIMD3<Float>
        var rimKelvin: Float
        var rimIntensity: Float
        var ambient: Float
        var sky: SIMD3<Float>
        var ground: SIMD3<Float>
        var gridStrength: Float
        var shadowStrength: Float
    }

    private static func lighting(for mood: LightingMood) -> Lighting {
        switch mood {
        case .studioSoftbox:
            Lighting(keyKelvin: 5800, keyIntensity: 1.15, keyDirection: SIMD3(-0.45, 0.8, 0.75),
                     fillIntensity: 0.35, fillTint: SIMD3(0.9, 0.95, 1.0),
                     rimKelvin: 6500, rimIntensity: 0.25, ambient: 0.32,
                     sky: SIMD3(0.9, 0.93, 1.0), ground: SIMD3(0.45, 0.42, 0.4),
                     gridStrength: 0.8, shadowStrength: 0.55)
        case .naturalDaylight:
            Lighting(keyKelvin: 6500, keyIntensity: 1.35, keyDirection: SIMD3(-0.35, 0.95, 0.55),
                     fillIntensity: 0.3, fillTint: SIMD3(0.7, 0.82, 1.0),
                     rimKelvin: 7500, rimIntensity: 0.15, ambient: 0.5,
                     sky: SIMD3(0.55, 0.7, 1.0), ground: SIMD3(0.6, 0.5, 0.38),
                     gridStrength: 0.7, shadowStrength: 0.6)
        case .highKeyMinimal:
            Lighting(keyKelvin: 6200, keyIntensity: 0.85, keyDirection: SIMD3(-0.3, 0.9, 0.7),
                     fillIntensity: 0.55, fillTint: SIMD3(1.0, 1.0, 1.0),
                     rimKelvin: 6500, rimIntensity: 0.2, ambient: 0.8,
                     sky: SIMD3(1.0, 1.0, 1.0), ground: SIMD3(0.85, 0.85, 0.85),
                     gridStrength: 0.35, shadowStrength: 0.22)
        case .dramaticRim:
            Lighting(keyKelvin: 4900, keyIntensity: 0.75, keyDirection: SIMD3(-0.8, 0.35, 0.45),
                     fillIntensity: 0.04, fillTint: SIMD3(0.6, 0.7, 1.0),
                     rimKelvin: 8500, rimIntensity: 2.4, ambient: 0.06,
                     sky: SIMD3(0.6, 0.7, 1.0), ground: SIMD3(0.3, 0.3, 0.35),
                     gridStrength: 0.9, shadowStrength: 0.85)
        }
    }

    // MARK: Materials

    func heroSurface(accentSlot: Bool) -> Scene3DSurface {
        switch feel {
        case .matteCeramic:
            accentSlot
                ? Scene3DSurface(roughness: 0.62, metallic: 0.04, specular: 0.45, rim: 0.12)
                : Scene3DSurface(roughness: 0.82, metallic: 0.04, specular: 0.35, rim: 0.10)
        case .brushedMetal:
            accentSlot
                ? Scene3DSurface(roughness: 0.22, metallic: 0.95, specular: 1.0, rim: 0.30)
                : Scene3DSurface(roughness: 0.30, metallic: 0.92, specular: 1.0, rim: 0.25)
        case .translucentGlass:
            accentSlot
                ? Scene3DSurface(roughness: 0.10, metallic: 0.05, specular: 1.0, rim: 0.9, alpha: 0.55, translucent: true)
                : Scene3DSurface(roughness: 0.14, metallic: 0.05, specular: 1.0, rim: 0.9, alpha: 0.36, translucent: true)
        case .cadClayWire:
            Scene3DSurface(roughness: 0.9, metallic: 0, specular: 0, rim: 0, clay: true)
        }
    }

    func plinthSurface() -> Scene3DSurface {
        switch feel {
        case .matteCeramic: Scene3DSurface(roughness: 0.7, metallic: 0, specular: 0.3, rim: 0.05)
        case .brushedMetal: Scene3DSurface(roughness: 0.45, metallic: 0.6, specular: 0.8, rim: 0.12)
        case .translucentGlass: Scene3DSurface(roughness: 0.3, metallic: 0, specular: 0.5, rim: 0.1)
        case .cadClayWire: Scene3DSurface(roughness: 0.9, metallic: 0, specular: 0, rim: 0, clay: true)
        }
    }

    var wireframe: Bool { feel == .cadClayWire }
}

// MARK: - Procedural geometry

struct Scene3DMesh {
    var vertices: [Scene3DVertex] = []
    var indices: [UInt32] = []

    mutating func append(_ other: Scene3DMesh) -> (start: Int, count: Int) {
        let base = UInt32(vertices.count)
        let start = indices.count
        vertices.append(contentsOf: other.vertices)
        indices.append(contentsOf: other.indices.map { $0 + base })
        return (start, other.indices.count)
    }
}

enum Scene3DMeshBuilder {
    struct ProfilePoint {
        var r: Float
        var y: Float
        var nr: Float
        var ny: Float
    }

    /// Revolves a profile about +Y. The profile must be traversed with the outside on its right
    /// (bottom -> up the side -> inward along the top) so triangles wind counter-clockwise.
    static func lathe(profile: [ProfilePoint], segments: Int) -> Scene3DMesh {
        var mesh = Scene3DMesh()
        let columns = segments + 1
        for point in profile {
            for j in 0 ..< columns {
                let theta = 2 * Float.pi * Float(j) / Float(segments)
                let c = cosf(theta), s = sinf(theta)
                mesh.vertices.append(Scene3DVertex(
                    position: SIMD3(point.r * c, point.y, point.r * s),
                    normal: SIMD3(point.nr * c, point.ny, point.nr * s)
                ))
            }
        }
        for i in 0 ..< max(0, profile.count - 1) {
            for j in 0 ..< segments {
                let a = UInt32(i * columns + j), b = a + 1
                let c = UInt32((i + 1) * columns + j), d = c + 1
                mesh.indices.append(contentsOf: [a, c, b, b, c, d])
            }
        }
        return mesh
    }

    static func groundDisc(radius: Float, segments: Int = 96) -> Scene3DMesh {
        let profile = [
            ProfilePoint(r: radius, y: 0, nr: 0, ny: 1),
            ProfilePoint(r: radius * 0.5, y: 0, nr: 0, ny: 1),
            ProfilePoint(r: 0, y: 0, nr: 0, ny: 1),
        ]
        return lathe(profile: profile, segments: segments)
    }

    static func roundedCylinder(radius: Float, height: Float, bevel: Float, bevelSteps: Int = 6, segments: Int = 72) -> Scene3DMesh {
        var profile: [ProfilePoint] = []
        for k in 0 ... bevelSteps { // bottom arc: -90deg -> 0deg
            let a = -Float.pi / 2 + (Float.pi / 2) * Float(k) / Float(bevelSteps)
            profile.append(ProfilePoint(r: radius - bevel + bevel * cosf(a), y: bevel + bevel * sinf(a),
                                        nr: cosf(a), ny: sinf(a)))
        }
        for k in 0 ... bevelSteps { // top arc: 0deg -> 90deg
            let a = (Float.pi / 2) * Float(k) / Float(bevelSteps)
            profile.append(ProfilePoint(r: radius - bevel + bevel * cosf(a), y: height - bevel + bevel * sinf(a),
                                        nr: cosf(a), ny: sinf(a)))
        }
        profile.append(ProfilePoint(r: 0, y: height, nr: 0, ny: 1))
        return lathe(profile: profile, segments: segments)
    }

    static func sphere(radius: Float, rings: Int = 20, segments: Int = 40) -> Scene3DMesh {
        var profile: [ProfilePoint] = []
        for k in 0 ... rings {
            let phi = -Float.pi / 2 + Float.pi * Float(k) / Float(rings)
            profile.append(ProfilePoint(r: radius * cosf(phi), y: radius * sinf(phi), nr: cosf(phi), ny: sinf(phi)))
        }
        return lathe(profile: profile, segments: segments)
    }

    static func torus(majorRadius: Float, minorRadius: Float, majorSegments: Int = 72, minorSegments: Int = 20) -> Scene3DMesh {
        var mesh = Scene3DMesh()
        for i in 0 ... majorSegments {
            let u = 2 * Float.pi * Float(i) / Float(majorSegments)
            for j in 0 ... minorSegments {
                let v = 2 * Float.pi * Float(j) / Float(minorSegments)
                let ring = majorRadius + minorRadius * cosf(v)
                mesh.vertices.append(Scene3DVertex(
                    position: SIMD3(ring * cosf(u), minorRadius * sinf(v), ring * sinf(u)),
                    normal: SIMD3(cosf(v) * cosf(u), sinf(v), cosf(v) * sinf(u))
                ))
            }
        }
        let stride = minorSegments + 1
        for i in 0 ..< majorSegments {
            for j in 0 ..< minorSegments {
                let a = UInt32(i * stride + j), b = a + 1
                let c = UInt32((i + 1) * stride + j), d = c + 1
                mesh.indices.append(contentsOf: [a, b, c, c, b, d])
            }
        }
        return mesh
    }

    /// Faceted, flat-shaded tapered prism (hex by default) with its base on y = 0.
    static func facetedPrism(sides: Int = 6, bottomRadius: Float, topRadius: Float, height: Float) -> Scene3DMesh {
        var mesh = Scene3DMesh()
        func point(_ k: Int, radius: Float, y: Float) -> SIMD3<Float> {
            let t = 2 * Float.pi * Float(k) / Float(sides)
            return SIMD3(radius * cosf(t), y, radius * sinf(t))
        }
        func addTriangle(_ p0: SIMD3<Float>, _ p1: SIMD3<Float>, _ p2: SIMD3<Float>, normal: SIMD3<Float>) {
            let base = UInt32(mesh.vertices.count)
            for p in [p0, p1, p2] { mesh.vertices.append(Scene3DVertex(position: p, normal: normal)) }
            mesh.indices.append(contentsOf: [base, base + 1, base + 2])
        }
        let topCenter = SIMD3<Float>(0, height, 0)
        for k in 0 ..< sides {
            let b0 = point(k, radius: bottomRadius, y: 0), b1 = point(k + 1, radius: bottomRadius, y: 0)
            let t0 = point(k, radius: topRadius, y: height), t1 = point(k + 1, radius: topRadius, y: height)
            let n = simd_normalize(simd_cross(t0 - b0, b1 - b0))
            addTriangle(b0, t0, b1, normal: n)
            addTriangle(b1, t0, t1, normal: n)
            addTriangle(topCenter, t1, t0, normal: SIMD3(0, 1, 0))
        }
        return mesh
    }
}

// MARK: - Matrix helpers

enum Scene3DMath {
    static func perspective(fovY: Float, aspect: Float, near: Float, far: Float) -> float4x4 {
        let ys = 1 / tanf(fovY / 2), xs = ys / aspect, zs = far / (near - far)
        return float4x4(columns: (
            SIMD4(xs, 0, 0, 0), SIMD4(0, ys, 0, 0), SIMD4(0, 0, zs, -1), SIMD4(0, 0, zs * near, 0)
        ))
    }

    static func orthographic(halfHeight: Float, aspect: Float, near: Float, far: Float) -> float4x4 {
        let ys = 1 / halfHeight, xs = ys / aspect, zs = 1 / (near - far)
        return float4x4(columns: (
            SIMD4(xs, 0, 0, 0), SIMD4(0, ys, 0, 0), SIMD4(0, 0, zs, 0), SIMD4(0, 0, zs * near, 1)
        ))
    }

    static func lookAt(eye: SIMD3<Float>, target: SIMD3<Float>, up: SIMD3<Float>) -> float4x4 {
        let f = simd_normalize(target - eye)
        let s = simd_normalize(simd_cross(f, up))
        let u = simd_cross(s, f)
        return float4x4(columns: (
            SIMD4(s.x, u.x, -f.x, 0), SIMD4(s.y, u.y, -f.y, 0), SIMD4(s.z, u.z, -f.z, 0),
            SIMD4(-simd_dot(s, eye), -simd_dot(u, eye), simd_dot(f, eye), 1)
        ))
    }

    static func translation(_ t: SIMD3<Float>) -> float4x4 {
        float4x4(columns: (SIMD4(1, 0, 0, 0), SIMD4(0, 1, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(t.x, t.y, t.z, 1)))
    }

    static func rotationX(_ a: Float) -> float4x4 {
        let c = cosf(a), s = sinf(a)
        return float4x4(columns: (SIMD4(1, 0, 0, 0), SIMD4(0, c, s, 0), SIMD4(0, -s, c, 0), SIMD4(0, 0, 0, 1)))
    }

    static func rotationY(_ a: Float) -> float4x4 {
        let c = cosf(a), s = sinf(a)
        return float4x4(columns: (SIMD4(c, 0, -s, 0), SIMD4(0, 1, 0, 0), SIMD4(s, 0, c, 0), SIMD4(0, 0, 0, 1)))
    }
}

// MARK: - Renderer

final class Scene3DMetalRenderer {
    let device: MTLDevice
    let commandQueue: MTLCommandQueue
    let colorPixelFormat: MTLPixelFormat = .bgra8Unorm
    let depthPixelFormat: MTLPixelFormat = .depth32Float
    let sampleCount: Int

    private(set) var style: Scene3DStyle
    private(set) var dials: Scene3DDials
    private(set) var yaw: Float
    private(set) var pitch: Float
    private(set) var distance: Float
    /// Assembly turntable angle in radians; advanced by the view's frame driver.
    var turntableAngle: Float = 0

    static let pitchRange: ClosedRange<Float> = 0.07 ... 1.48
    static let turntableSpeed: Float = 2 * .pi / 18 // matches the SceneKit canvas (18 s / revolution)
    static let target = SIMD3<Float>(0, 0.8, 0)

    private enum Role { case ground, plinth, monolith, ring, sphere(Int) }

    private struct Part {
        var role: Role
        var indexStart: Int
        var indexCount: Int
        var localCenter: SIMD3<Float>
    }

    private let opaquePipeline: MTLRenderPipelineState
    private let glassPipeline: MTLRenderPipelineState
    private let depthWrite: MTLDepthStencilState
    private let depthNoWrite: MTLDepthStencilState
    private let depthLessEqual: MTLDepthStencilState
    private let vertexBuffer: MTLBuffer
    private let indexBuffer: MTLBuffer
    private let parts: [Part]

    private var msaaColor: MTLTexture?
    private var depthTexture: MTLTexture?
    private var targetSize = (width: 0, height: 0)

    private static let spherePlacements: [(position: SIMD3<Float>, radius: Float, accent: Bool)] = [
        (SIMD3(0.55, 0.48, 0.25), 0.26, true),
        (SIMD3(0.88, 0.39, -0.12), 0.17, false),
        (SIMD3(0.30, 0.33, 0.62), 0.11, true),
    ]
    private static let plinthHeight: Float = 0.22
    private static let monolithHeight: Float = 1.25
    private static let ringCenter = SIMD3<Float>(0, 1.0, 0)

    init(device: MTLDevice? = nil, commandQueue: MTLCommandQueue? = nil,
         theme: ResolvedStudioTheme? = nil, dials: Scene3DDials? = nil, grayscale: Bool = false) throws {
        let resolvedDevice: MTLDevice
        if let commandQueue {
            resolvedDevice = commandQueue.device
        } else if let device {
            resolvedDevice = device
        } else if let system = MTLCreateSystemDefaultDevice() {
            resolvedDevice = system
        } else {
            throw Scene3DMetalError.noDevice
        }
        guard let queue = commandQueue ?? resolvedDevice.makeCommandQueue() else {
            throw Scene3DMetalError.noCommandQueue
        }
        self.device = resolvedDevice
        self.commandQueue = queue
        let samples = resolvedDevice.supportsTextureSampleCount(4) ? 4 : 1
        sampleCount = samples
        let colorFormat = MTLPixelFormat.bgra8Unorm
        let depthFormat = MTLPixelFormat.depth32Float

        let initialDials = dials ?? Self.defaultDials
        self.dials = initialDials
        style = Scene3DStyle.resolve(theme: theme ?? Self.defaultTheme, dials: initialDials, grayscale: grayscale)
        let preset = style.camera
        yaw = preset.yaw
        pitch = preset.pitch
        distance = preset.distance

        // Pipelines
        let library: MTLLibrary
        do {
            library = try resolvedDevice.makeLibrary(source: Self.shaderSource, options: nil)
        } catch {
            throw Scene3DMetalError.shaderCompilation(error.localizedDescription)
        }
        guard let vertexFunction = library.makeFunction(name: "sceneVertex"),
              let fragmentFunction = library.makeFunction(name: "sceneFragment")
        else {
            throw Scene3DMetalError.shaderCompilation("missing sceneVertex/sceneFragment entry points")
        }
        let vertexDescriptor = MTLVertexDescriptor()
        vertexDescriptor.attributes[0].format = .float3
        vertexDescriptor.attributes[0].offset = MemoryLayout<Scene3DVertex>.offset(of: \.position) ?? 0
        vertexDescriptor.attributes[0].bufferIndex = 0
        vertexDescriptor.attributes[1].format = .float3
        vertexDescriptor.attributes[1].offset = MemoryLayout<Scene3DVertex>.offset(of: \.normal) ?? 16
        vertexDescriptor.attributes[1].bufferIndex = 0
        vertexDescriptor.layouts[0].stride = MemoryLayout<Scene3DVertex>.stride

        func makePipeline(blended: Bool) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = vertexFunction
            d.fragmentFunction = fragmentFunction
            d.vertexDescriptor = vertexDescriptor
            d.rasterSampleCount = samples
            d.colorAttachments[0].pixelFormat = colorFormat
            d.depthAttachmentPixelFormat = depthFormat
            if blended {
                let a = d.colorAttachments[0]!
                a.isBlendingEnabled = true
                a.rgbBlendOperation = .add
                a.alphaBlendOperation = .add
                a.sourceRGBBlendFactor = .sourceAlpha
                a.destinationRGBBlendFactor = .oneMinusSourceAlpha
                a.sourceAlphaBlendFactor = .zero
                a.destinationAlphaBlendFactor = .one
            }
            do {
                return try resolvedDevice.makeRenderPipelineState(descriptor: d)
            } catch {
                throw Scene3DMetalError.pipeline(error.localizedDescription)
            }
        }
        opaquePipeline = try makePipeline(blended: false)
        glassPipeline = try makePipeline(blended: true)

        func makeDepth(_ compare: MTLCompareFunction, write: Bool) throws -> MTLDepthStencilState {
            let d = MTLDepthStencilDescriptor()
            d.depthCompareFunction = compare
            d.isDepthWriteEnabled = write
            guard let state = resolvedDevice.makeDepthStencilState(descriptor: d) else {
                throw Scene3DMetalError.pipeline("depth state")
            }
            return state
        }
        depthWrite = try makeDepth(.less, write: true)
        depthNoWrite = try makeDepth(.less, write: false)
        depthLessEqual = try makeDepth(.lessEqual, write: false)

        // Geometry
        var mesh = Scene3DMesh()
        var built: [Part] = []
        func add(_ role: Role, _ part: Scene3DMesh, center: SIMD3<Float> = .zero) {
            let range = mesh.append(part)
            built.append(Part(role: role, indexStart: range.start, indexCount: range.count, localCenter: center))
        }
        add(.ground, Scene3DMeshBuilder.groundDisc(radius: 6))
        add(.plinth, Scene3DMeshBuilder.roundedCylinder(radius: 1.35, height: Self.plinthHeight, bevel: 0.06))
        add(.monolith, Scene3DMeshBuilder.facetedPrism(bottomRadius: 0.38, topRadius: 0.30, height: Self.monolithHeight),
            center: SIMD3(0, Self.monolithHeight / 2, 0))
        add(.ring, Scene3DMeshBuilder.torus(majorRadius: 0.85, minorRadius: 0.045))
        for (index, sphere) in Self.spherePlacements.enumerated() {
            add(.sphere(index), Scene3DMeshBuilder.sphere(radius: sphere.radius))
        }
        parts = built
        guard let vb = resolvedDevice.makeBuffer(
            bytes: mesh.vertices, length: mesh.vertices.count * MemoryLayout<Scene3DVertex>.stride, options: .storageModeShared
        ), let ib = resolvedDevice.makeBuffer(
            bytes: mesh.indices, length: mesh.indices.count * MemoryLayout<UInt32>.stride, options: .storageModeShared
        ) else {
            throw Scene3DMetalError.textureAllocation
        }
        vertexBuffer = vb
        indexBuffer = ib
    }

    // MARK: Public state

    func configure(theme: ResolvedStudioTheme, dials: Scene3DDials, grayscale: Bool) {
        let perspectiveChanged = dials.cameraPerspective != self.dials.cameraPerspective
        self.dials = dials
        style = Scene3DStyle.resolve(theme: theme, dials: dials, grayscale: grayscale)
        if perspectiveChanged { resetCamera() }
    }

    func resetCamera() {
        let preset = style.camera
        yaw = preset.yaw
        pitch = preset.pitch
        distance = preset.distance
    }

    func orbit(deltaYaw: Float, deltaPitch: Float) {
        yaw += deltaYaw
        if yaw > .pi { yaw -= 2 * .pi } else if yaw < -.pi { yaw += 2 * .pi }
        pitch = min(max(pitch + deltaPitch, Self.pitchRange.lowerBound), Self.pitchRange.upperBound)
    }

    func zoom(scale: Float) {
        let preset = style.camera
        distance = min(max(distance * scale, preset.minDistance), preset.maxDistance)
    }

    /// True when the dials ask for continuous animation (the view still gates on reduced motion / visibility).
    var wantsContinuousAnimation: Bool { dials.motionBudget == .interactive60fpsFallback }

    func advance(deltaTime: Double) {
        turntableAngle += Self.turntableSpeed * Float(deltaTime)
        if turntableAngle > 2 * .pi { turntableAngle -= 2 * .pi }
    }

    // MARK: Frame construction

    private var cameraPosition: SIMD3<Float> {
        Self.target + distance * SIMD3(cosf(pitch) * sinf(yaw), sinf(pitch), cosf(pitch) * cosf(yaw))
    }

    func frameUniforms(aspect: Float) -> Scene3DFrameUniforms {
        let preset = style.camera
        let eye = cameraPosition
        let view = Scene3DMath.lookAt(eye: eye, target: Self.target, up: SIMD3(0, 1, 0))
        let projection: float4x4
        if preset.orthographic {
            let hh = preset.orthoHalfHeight * (distance / preset.distance)
            projection = Scene3DMath.orthographic(halfHeight: aspect < 1 ? hh / aspect : hh, aspect: aspect, near: 0.1, far: 60)
        } else {
            let fov = preset.fovDegrees * .pi / 180
            let effective = aspect < 1 ? 2 * atanf(tanf(fov / 2) / aspect) : fov
            projection = Scene3DMath.perspective(fovY: effective, aspect: aspect, near: 0.1, far: 60)
        }
        let s = style
        func v4(_ v: SIMD3<Float>, _ w: Float = 0) -> SIMD4<Float> { SIMD4(v.x, v.y, v.z, w) }
        var u = Scene3DFrameUniforms()
        u.viewProj = projection * view
        u.cameraPos = v4(eye, 1)
        u.viewDir = v4(simd_normalize(eye - Self.target), preset.orthographic ? 1 : 0)
        u.keyDir = v4(s.keyDirection)
        u.keyColor = v4(s.keyColor)
        u.fillDir = v4(s.fillDirection)
        u.fillColor = v4(s.fillColor)
        u.rimDir = v4(s.rimDirection)
        u.rimColor = v4(s.rimColor)
        u.skyColor = v4(s.skyColor)
        u.groundColor = v4(s.groundColor)
        u.bgColor = v4(s.background)
        u.gridColor = v4(s.gridLine)
        u.params = SIMD4(s.grayscale ? 1 : 0, s.gridStrength, s.shadowStrength, 0)
        return u
    }

    private func modelMatrix(for part: Part) -> float4x4 {
        let turn = Scene3DMath.rotationY(turntableAngle)
        switch part.role {
        case .ground, .plinth:
            return matrix_identity_float4x4
        case .monolith:
            return turn * Scene3DMath.translation(SIMD3(-0.35, Self.plinthHeight, 0)) * Scene3DMath.rotationY(0.3)
        case .ring:
            return turn * Scene3DMath.translation(Self.ringCenter)
                * Scene3DMath.rotationX(.pi / 3) * Scene3DMath.rotationY(turntableAngle * 1.6)
        case let .sphere(index):
            return turn * Scene3DMath.translation(Self.spherePlacements[index].position)
        }
    }

    private func drawUniforms(for part: Part) -> (Scene3DDrawUniforms, Scene3DSurface?) {
        var u = Scene3DDrawUniforms()
        u.model = modelMatrix(for: part)
        func rgba(_ c: SIMD3<Float>) -> SIMD4<Float> { SIMD4(c.x, c.y, c.z, 1) }
        func apply(_ surface: Scene3DSurface, color: SIMD3<Float>) {
            var tint = color
            if surface.clay { tint = color + (SIMD3<Float>(repeating: Scene3DStyle.luminance(color) * 0.6 + 0.3) - color) * 0.45 }
            u.baseColor = rgba(tint)
            u.material = SIMD4(surface.roughness, surface.metallic, surface.specular, surface.rim)
            u.extra = SIMD4(surface.alpha, 0, surface.clay ? 1 : 0, 0)
        }
        switch part.role {
        case .ground:
            u.baseColor = rgba(style.surface)
            u.extra = SIMD4(1, 1, 0, 0)
            return (u, nil)
        case .plinth:
            let surface = style.plinthSurface()
            apply(surface, color: style.surfaceElevated)
            return (u, surface)
        case .monolith:
            let surface = style.heroSurface(accentSlot: false)
            apply(surface, color: style.baseMaterial)
            return (u, surface)
        case .ring:
            let surface = style.heroSurface(accentSlot: true)
            apply(surface, color: style.accent)
            return (u, surface)
        case let .sphere(index):
            let accent = Self.spherePlacements[index].accent
            let surface = style.heroSurface(accentSlot: accent)
            apply(surface, color: accent ? style.accent : style.baseMaterial)
            return (u, surface)
        }
    }

    private func ensureTargets(width: Int, height: Int) throws {
        if targetSize == (width, height), depthTexture != nil { return }
        let depth = MTLTextureDescriptor()
        depth.pixelFormat = depthPixelFormat
        depth.width = width
        depth.height = height
        depth.usage = .renderTarget
        depth.storageMode = .private
        depth.textureType = sampleCount > 1 ? .type2DMultisample : .type2D
        depth.sampleCount = sampleCount
        guard let depthTex = device.makeTexture(descriptor: depth) else { throw Scene3DMetalError.textureAllocation }

        var colorTex: MTLTexture?
        if sampleCount > 1 {
            let color = MTLTextureDescriptor()
            color.pixelFormat = colorPixelFormat
            color.width = width
            color.height = height
            color.usage = .renderTarget
            color.storageMode = .private
            color.textureType = .type2DMultisample
            color.sampleCount = sampleCount
            guard let tex = device.makeTexture(descriptor: color) else { throw Scene3DMetalError.textureAllocation }
            colorTex = tex
        }
        depthTexture = depthTex
        msaaColor = colorTex
        targetSize = (width, height)
    }

    /// Encodes a full frame into `resolveTexture` (single-sample, `colorPixelFormat`).
    private func encodeScene(commandBuffer: MTLCommandBuffer, resolveTexture: MTLTexture) throws {
        let width = resolveTexture.width, height = resolveTexture.height
        try ensureTargets(width: width, height: height)
        guard let depthTexture else { throw Scene3DMetalError.textureAllocation }

        let pass = MTLRenderPassDescriptor()
        let clear = style.clearColorEncoded
        let color = pass.colorAttachments[0]!
        color.loadAction = .clear
        color.clearColor = MTLClearColor(red: Double(clear.x), green: Double(clear.y), blue: Double(clear.z), alpha: 1)
        if let msaaColor {
            color.texture = msaaColor
            color.resolveTexture = resolveTexture
            color.storeAction = .multisampleResolve
        } else {
            color.texture = resolveTexture
            color.storeAction = .store
        }
        let depth = pass.depthAttachment!
        depth.texture = depthTexture
        depth.loadAction = .clear
        depth.clearDepth = 1
        depth.storeAction = .dontCare

        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
            throw Scene3DMetalError.commandFailed("render encoder")
        }
        encoder.label = "Scene3D"
        encoder.setFrontFacing(.counterClockwise)
        encoder.setVertexBuffer(vertexBuffer, offset: 0, index: 0)
        var frame = frameUniforms(aspect: Float(width) / Float(max(height, 1)))
        encoder.setVertexBytes(&frame, length: MemoryLayout<Scene3DFrameUniforms>.stride, index: 1)
        encoder.setFragmentBytes(&frame, length: MemoryLayout<Scene3DFrameUniforms>.stride, index: 1)

        func draw(_ part: Part, _ uniforms: Scene3DDrawUniforms) {
            var u = uniforms
            encoder.setVertexBytes(&u, length: MemoryLayout<Scene3DDrawUniforms>.stride, index: 2)
            encoder.setFragmentBytes(&u, length: MemoryLayout<Scene3DDrawUniforms>.stride, index: 2)
            encoder.drawIndexedPrimitives(
                type: .triangle, indexCount: part.indexCount, indexType: .uint32,
                indexBuffer: indexBuffer, indexBufferOffset: part.indexStart * MemoryLayout<UInt32>.stride
            )
        }

        // Opaque pass: ground first, then solid parts.
        encoder.setRenderPipelineState(opaquePipeline)
        encoder.setDepthStencilState(depthWrite)
        encoder.setCullMode(.none)
        var glass: [(part: Part, uniforms: Scene3DDrawUniforms, depth: Float)] = []
        var solid: [(Part, Scene3DDrawUniforms)] = []
        let eye = cameraPosition
        for part in parts {
            let (uniforms, surface) = drawUniforms(for: part)
            if case .ground = part.role {
                draw(part, uniforms)
            } else if surface?.translucent == true {
                let center = uniforms.model * SIMD4(part.localCenter.x, part.localCenter.y, part.localCenter.z, 1)
                glass.append((part, uniforms, simd_distance(SIMD3(center.x, center.y, center.z), eye)))
            } else {
                solid.append((part, uniforms))
            }
        }
        encoder.setCullMode(.back)
        for (part, uniforms) in solid { draw(part, uniforms) }

        // CAD wire overlay (hidden-line via depth test, nudged along normals in the shader).
        if style.wireframe {
            encoder.setDepthStencilState(depthLessEqual)
            encoder.setTriangleFillMode(.lines)
            for (part, uniforms) in solid {
                var wire = uniforms
                wire.baseColor = SIMD4(style.wireLine.x, style.wireLine.y, style.wireLine.z, 1)
                wire.extra = SIMD4(1, 2, 0, 0)
                draw(part, wire)
            }
            encoder.setTriangleFillMode(.fill)
        }

        // Translucent parts: far to near, back faces then front faces, no depth writes.
        if !glass.isEmpty {
            encoder.setRenderPipelineState(glassPipeline)
            encoder.setDepthStencilState(depthNoWrite)
            for item in glass.sorted(by: { $0.depth > $1.depth }) {
                encoder.setCullMode(.front)
                draw(item.part, item.uniforms)
                encoder.setCullMode(.back)
                draw(item.part, item.uniforms)
            }
        }
        encoder.endEncoding()
    }

    // MARK: Presentation

    /// Renders into a `CAMetalLayer` drawable and presents it.
    func render(to drawable: CAMetalDrawable) throws {
        guard let commandBuffer = commandQueue.makeCommandBuffer() else {
            throw Scene3DMetalError.commandFailed("command buffer")
        }
        commandBuffer.label = "Scene3D frame"
        try encodeScene(commandBuffer: commandBuffer, resolveTexture: drawable.texture)
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    /// Headless render returning tightly packed BGRA8 bytes (row-major, top row first).
    func renderOffscreenBGRA(width: Int, height: Int) throws -> [UInt8] {
        guard (1 ... 16384).contains(width), (1 ... 16384).contains(height) else {
            throw Scene3DMetalError.invalidSize(width: width, height: height)
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: colorPixelFormat, width: width, height: height, mipmapped: false
        )
        descriptor.usage = .renderTarget
        descriptor.storageMode = device.hasUnifiedMemory ? .shared : .managed
        guard let texture = device.makeTexture(descriptor: descriptor),
              let commandBuffer = commandQueue.makeCommandBuffer()
        else {
            throw Scene3DMetalError.textureAllocation
        }
        try encodeScene(commandBuffer: commandBuffer, resolveTexture: texture)
        if !device.hasUnifiedMemory, let blit = commandBuffer.makeBlitCommandEncoder() {
            blit.synchronize(resource: texture)
            blit.endEncoding()
        }
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        if commandBuffer.status != .completed {
            throw Scene3DMetalError.commandFailed(commandBuffer.error?.localizedDescription ?? "status \(commandBuffer.status.rawValue)")
        }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        texture.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        return bytes
    }

    func renderOffscreen(width: Int, height: Int) throws -> CGImage {
        let bytes = try renderOffscreenBGRA(width: width, height: height)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(
                  width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                  space: space,
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
              )
        else {
            throw Scene3DMetalError.imageEncoding
        }
        return image
    }

    // MARK: Defaults (used only when the caller does not supply a theme/dials)

    static let defaultDials = Scene3DDials(
        lightingMood: .studioSoftbox, materialFeel: .matteCeramic, cameraPerspective: .productHero,
        motionBudget: .staticLowPower, baseMaterialColor: "#D9D5CC", accentMaterialColor: "#3B6FE0",
        backdropLight: "#F2F0EB", backdropDark: "#15171B"
    )

    static let defaultTheme: ResolvedStudioTheme = {
        let scheme = SemanticColorScheme(
            canvas: "#15171B", surface: "#1E2126", surfaceElevated: "#2A2E35", textPrimary: "#F2F3F5",
            textSecondary: "#A4A9B3", border: "#33373F", borderStrong: "#555B66", accent: "#3B6FE0",
            accentForeground: "#FFFFFF", danger: "#E5484D", success: "#30A46C", warning: "#F5A524"
        )
        return ResolvedStudioTheme(
            scheme: scheme, spacingXS: 4, spacingSM: 8, spacingMD: 14, spacingLG: 20, panelPadding: 18, rowGap: 10,
            radiusSM: 5, radiusMD: 9, radiusLG: 14, borderWidth: 1.5, strongBorderWidth: 2, springResponse: 0.33,
            springDamping: 0.75, densityScale: 1, warmthDelta: 0, borderClarityFactor: 0.5, durationFastMs: 130,
            durationBaseMs: 230, durationSlowMs: 350, motionEasing: "cubic-bezier(0.22, 1, 0.36, 1)",
            captionSize: 11, bodySize: 14, calloutSize: 16, headlineSize: 18, titleSize: 22, displaySize: 28,
            fontDesign: .default
        )
    }()

    // MARK: Shader

    static let shaderSource = #"""
    #include <metal_stdlib>
    using namespace metal;

    struct VertexIn {
        float3 position [[attribute(0)]];
        float3 normal   [[attribute(1)]];
    };

    struct FrameUniforms {
        float4x4 viewProj;
        float4 cameraPos;
        float4 viewDir;
        float4 keyDir;    float4 keyColor;
        float4 fillDir;   float4 fillColor;
        float4 rimDir;    float4 rimColor;
        float4 skyColor;  float4 groundColor;
        float4 bgColor;   float4 gridColor;
        float4 params;
    };

    struct DrawUniforms {
        float4x4 model;
        float4 baseColor;
        float4 material;
        float4 extra;
    };

    struct VertexOut {
        float4 position [[position]];
        float3 worldPos;
        float3 normal;
    };

    vertex VertexOut sceneVertex(VertexIn in [[stage_in]],
                                 constant FrameUniforms& frame [[buffer(1)]],
                                 constant DrawUniforms& draw [[buffer(2)]]) {
        float4 wp = draw.model * float4(in.position, 1.0);
        float3 n = normalize((draw.model * float4(in.normal, 0.0)).xyz);
        if (int(draw.extra.y + 0.5) == 2) { wp.xyz += n * 0.003; } // wire overlay nudge
        VertexOut o;
        o.position = frame.viewProj * wp;
        o.worldPos = wp.xyz;
        o.normal = n;
        return o;
    }

    constant float kPi = 3.14159265;

    float3 srgbEncode(float3 c) {
        c = saturate(c);
        float3 lo = c * 12.92;
        float3 hi = 1.055 * pow(c, float3(1.0 / 2.4)) - 0.055;
        return select(hi, lo, c <= 0.0031308);
    }

    float3 shoulder(float3 c) {
        float3 over = max(c - 0.8, float3(0.0));
        return min(c, float3(0.8)) + 0.2 * tanh(over / 0.2);
    }

    float lum(float3 c) { return dot(c, float3(0.2126, 0.7152, 0.0722)); }

    float distributionGGX(float NdH, float a) {
        float a2 = a * a;
        float d = NdH * NdH * (a2 - 1.0) + 1.0;
        return a2 / max(kPi * d * d, 1e-4);
    }

    float visibilitySmith(float NdL, float NdV, float rough) {
        float k = (rough + 1.0) * (rough + 1.0) / 8.0;
        float gl = NdL / (NdL * (1.0 - k) + k);
        float gv = NdV / (NdV * (1.0 - k) + k);
        return gl * gv / max(4.0 * NdL * NdV, 1e-4);
    }

    float3 evalLight(float3 N, float3 V, float3 L, float3 radiance, float3 diffuseColor, float3 F0,
                     float rough, float specular, bool clay) {
        float NdL = saturate(dot(N, L));
        if (NdL <= 0.0) { return float3(0.0); }
        float3 diffuse = diffuseColor * NdL * radiance;
        if (clay) { return diffuse; }
        float3 H = normalize(L + V);
        float NdV = max(dot(N, V), 1e-3);
        float NdH = saturate(dot(N, H));
        float VdH = saturate(dot(V, H));
        float r = max(rough, 0.18);
        float3 F = F0 + (1.0 - F0) * pow(1.0 - VdH, 5.0);
        float3 spec = distributionGGX(NdH, r * r) * visibilitySmith(NdL, NdV, r) * F * NdL * radiance * specular;
        return diffuse * (1.0 - F) + spec;
    }

    float3 environment(float3 dir, constant FrameUniforms& f, float rough) {
        float t = smoothstep(-0.25, 0.65, dir.y);
        float3 base = mix(f.groundColor.rgb, f.skyColor.rgb, t);
        float band = exp(-pow((dir.y - 0.28) * 3.5, 2.0));
        float strips = 0.5 + 0.5 * cos(atan2(dir.x, dir.z) * 2.0 + 0.6);
        float3 soft = f.keyColor.rgb * 0.22 * band * strips;
        float3 avg = mix(f.groundColor.rgb, f.skyColor.rgb, 0.5);
        return mix(base + soft, avg, saturate(rough * rough * 1.2));
    }

    float4 shadeObject(VertexOut in, bool frontFacing, constant FrameUniforms& f, constant DrawUniforms& d) {
        float3 N = normalize(in.normal);
        if (!frontFacing) { N = -N; }
        float3 V = f.viewDir.w > 0.5 ? normalize(f.viewDir.xyz) : normalize(f.cameraPos.xyz - in.worldPos);
        float NdV = saturate(dot(N, V));
        float3 base = d.baseColor.rgb;
        float rough = clamp(d.material.x, 0.04, 1.0);
        float metal = d.material.y;
        float specular = d.material.z;
        bool clay = d.extra.z > 0.5;

        float3 F0 = mix(float3(0.04), base, metal);
        float3 diffuseColor = base * (1.0 - metal);
        float ao = mix(0.6, 1.0, smoothstep(0.0, 0.45, in.worldPos.y));
        float3 hemi = mix(f.groundColor.rgb, f.skyColor.rgb, N.y * 0.5 + 0.5);

        float3 color = hemi * diffuseColor * ao;
        color += evalLight(N, V, normalize(f.keyDir.xyz), f.keyColor.rgb, diffuseColor, F0, rough, specular, clay);
        color += evalLight(N, V, normalize(f.fillDir.xyz), f.fillColor.rgb, diffuseColor, F0, rough, specular, clay);
        color += evalLight(N, V, normalize(f.rimDir.xyz), f.rimColor.rgb, diffuseColor, F0, rough, specular, clay);

        float alpha = 1.0;
        if (!clay) {
            float3 R = reflect(-V, N);
            float3 Fe = F0 + (max(float3(1.0 - rough), F0) - F0) * pow(1.0 - NdV, 5.0);
            float3 envSpec = environment(R, f, rough) * Fe * specular * ao;
            color += envSpec;
            float fres = pow(1.0 - NdV, 3.0);
            float rimFacing = 0.3 + 0.7 * saturate(dot(N, normalize(f.rimDir.xyz)));
            color += fres * d.material.w * (f.rimColor.rgb * rimFacing + 0.15 * f.skyColor.rgb);
            if (d.extra.x < 0.999) {
                alpha = saturate(d.extra.x + (1.0 - d.extra.x) * fres * 0.9 + lum(envSpec) * 0.5);
            }
        }
        return float4(color, alpha);
    }

    float3 shadeGround(VertexOut in, constant FrameUniforms& f, constant DrawUniforms& d) {
        float2 p = in.worldPos.xz;
        float r = length(p);
        float3 key = normalize(f.keyDir.xyz);
        float3 col = d.baseColor.rgb * (f.skyColor.rgb * 0.55 + f.keyColor.rgb * max(key.y, 0.0) * 0.4 + f.fillColor.rgb * 0.1);

        float2 cell = p / 0.5;
        float2 w = max(fwidth(cell), float2(1e-4));
        float2 g = abs(fract(cell - 0.5) - 0.5) / w;
        float gridLine = 1.0 - min(min(g.x, g.y), 1.0);
        float gridMask = gridLine * (1.0 - smoothstep(1.4, 4.4, r)) * f.params.y;
        col = mix(col, f.gridColor.rgb, saturate(gridMask * 0.6));

        float d2 = length(p + key.xz * 0.55);
        float shadow = 0.55 * (1.0 - smoothstep(1.1, 2.5, d2)) + 0.4 * (1.0 - smoothstep(1.3, 1.8, r));
        col *= 1.0 - saturate(shadow * f.params.z);

        float fade = smoothstep(2.8, 5.8, r);
        return mix(col, f.bgColor.rgb, fade);
    }

    fragment float4 sceneFragment(VertexOut in [[stage_in]], bool frontFacing [[front_facing]],
                                  constant FrameUniforms& f [[buffer(1)]],
                                  constant DrawUniforms& d [[buffer(2)]]) {
        int kind = int(d.extra.y + 0.5);
        float3 color;
        float alpha = 1.0;
        if (kind == 1) {
            color = shadeGround(in, f, d);
        } else if (kind == 2) {
            color = d.baseColor.rgb;
        } else {
            float4 shaded = shadeObject(in, frontFacing, f, d);
            color = shoulder(shaded.rgb);
            alpha = shaded.a;
        }
        if (f.params.x > 0.5) { color = float3(lum(color)); }
        return float4(srgbEncode(color), alpha);
    }
    """#
}

// MARK: - Frame policy (pure)

enum Scene3DFramePolicy {
    /// Continuous frames are only produced when the dial asks for them, the user has not requested
    /// reduced motion and the window is actually visible. Everything else renders on demand (0 fps idle).
    static func animates(budget: MotionBudget3D, reduceMotion: Bool, windowVisible: Bool) -> Bool {
        budget == .interactive60fpsFallback && !reduceMotion && windowVisible
    }

    static let frameRate = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
}

// MARK: - View

@MainActor
final class Scene3DMetalView: NSView {
    static let accessibilityIdentifierValue = "design-studio.stage.scene3d-metal"

    private(set) var renderer: Scene3DMetalRenderer?
    private(set) var rendererError: Error?

    private var displayLink: CADisplayLink?
    private var lastTickTimestamp: CFTimeInterval?
    private var needsRedraw = false
    private var dragLocation: NSPoint?

    /// Test/override hook; `nil` follows System Settings > Accessibility > Reduce Motion.
    var reduceMotionOverride: Bool?

    private var metalLayer: CAMetalLayer { layer as! CAMetalLayer } // swiftlint:disable:this force_cast

    private var reduceMotion: Bool {
        reduceMotionOverride ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private var windowVisible: Bool {
        guard let window else { return false }
        return window.occlusionState.contains(.visible) && !window.isMiniaturized
    }

    /// True while the display link would keep producing frames on its own.
    var isAnimating: Bool {
        guard let renderer else { return false }
        return Scene3DFramePolicy.animates(
            budget: renderer.dials.motionBudget, reduceMotion: reduceMotion, windowVisible: windowVisible
        )
    }

    /// True when no display link exists or it is paused (nothing is ticking).
    var isFrameDriverIdle: Bool { displayLink?.isPaused ?? true }

    init(frame: NSRect = .zero, device: MTLDevice? = nil, commandQueue: MTLCommandQueue? = nil) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        do {
            let renderer = try Scene3DMetalRenderer(device: device, commandQueue: commandQueue)
            self.renderer = renderer
            metalLayer.device = renderer.device
        } catch {
            rendererError = error
        }
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.framebufferOnly = true
        metalLayer.isOpaque = true
        metalLayer.maximumDrawableCount = 3
        metalLayer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        refreshAccessibility()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    // MARK: Layer

    override func makeBackingLayer() -> CALayer { CAMetalLayer() }
    override var wantsUpdateLayer: Bool { true }
    override var isOpaque: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateLayer() { drawFrame() }

    override func layout() {
        super.layout()
        updateDrawableSize()
        drawFrame()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateDrawableSize()
        needsDisplay = true
    }

    private func updateDrawableSize() {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        metalLayer.contentsScale = scale
        let size = CGSize(width: max(1, (bounds.width * scale).rounded()), height: max(1, (bounds.height * scale).rounded()))
        if metalLayer.drawableSize != size { metalLayer.drawableSize = size }
    }

    // MARK: Public API

    func update(theme: ResolvedStudioTheme, dials: Scene3DDials, grayscale: Bool) {
        guard let renderer else { return }
        renderer.configure(theme: theme, dials: dials, grayscale: grayscale)
        refreshAccessibility()
        drawFrame()
        refreshFrameDriver()
    }

    func resetCamera() {
        renderer?.resetCamera()
        requestRedraw()
    }

    func orbit(deltaYaw: Float, deltaPitch: Float) {
        renderer?.orbit(deltaYaw: deltaYaw, deltaPitch: deltaPitch)
        requestRedraw()
    }

    func zoom(scale: Float) {
        renderer?.zoom(scale: scale)
        requestRedraw()
    }

    private func refreshAccessibility() {
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityIdentifier(Self.accessibilityIdentifierValue)
        if let dials = renderer?.dials {
            setAccessibilityLabel("3D specimen scene, \(dials.lightingMood.title) lighting, \(dials.materialFeel.title), \(dials.cameraPerspective.title) camera")
        } else {
            setAccessibilityLabel("3D specimen scene (GPU unavailable)")
        }
        setAccessibilityHelp("Drag to orbit, scroll to zoom, double-click to reset the camera.")
    }

    // MARK: Interaction

    override func mouseDown(with event: NSEvent) {
        if event.clickCount >= 2 {
            resetCamera()
            dragLocation = nil
            return
        }
        dragLocation = convert(event.locationInWindow, from: nil)
    }

    override func mouseDragged(with event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)
        defer { dragLocation = location }
        guard let previous = dragLocation else { return }
        let dx = Float(location.x - previous.x), dy = Float(location.y - previous.y)
        orbit(deltaYaw: -dx * 0.008, deltaPitch: -dy * 0.008)
    }

    override func mouseUp(with event: NSEvent) { dragLocation = nil }

    override func scrollWheel(with event: NSEvent) {
        let delta = Float(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 0.004 : 0.05)
        guard delta != 0 else { return }
        zoom(scale: expf(-delta))
    }

    override func magnify(with event: NSEvent) {
        zoom(scale: 1 / max(0.1, 1 + Float(event.magnification)))
    }

    // MARK: Frame driver

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        tearDownFrameDriver()
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        updateDrawableSize()
        let link = displayLink(target: self, selector: #selector(displayLinkTick(_:)))
        link.preferredFrameRateRange = Scene3DFramePolicy.frameRate
        link.add(to: .main, forMode: .common)
        link.isPaused = true
        displayLink = link

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(visibilityChanged), name: NSWindow.didChangeOcclusionStateNotification, object: window)
        center.addObserver(self, selector: #selector(visibilityChanged), name: NSWindow.didMiniaturizeNotification, object: window)
        center.addObserver(self, selector: #selector(visibilityChanged), name: NSWindow.didDeminiaturizeNotification, object: window)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(visibilityChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil
        )
        needsRedraw = true
        refreshFrameDriver()
    }

    private func tearDownFrameDriver() {
        displayLink?.invalidate()
        displayLink = nil
        lastTickTimestamp = nil
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    @objc private func visibilityChanged() {
        needsRedraw = true
        refreshFrameDriver()
    }

    /// Unpauses the link only when there is something to draw; otherwise leaves it paused (0 fps).
    private func refreshFrameDriver() {
        guard let link = displayLink else { return }
        let shouldRun = isAnimating || needsRedraw
        if link.isPaused != !shouldRun {
            link.isPaused = !shouldRun
            lastTickTimestamp = nil
        }
    }

    /// Coalesces redraws onto the display link; draws synchronously when there is no window/link yet.
    private func requestRedraw() {
        needsRedraw = true
        if displayLink != nil {
            refreshFrameDriver()
        } else {
            needsRedraw = false
            drawFrame()
        }
    }

    @objc private func displayLinkTick(_ link: CADisplayLink) {
        let animating = isAnimating
        if animating, let last = lastTickTimestamp {
            renderer?.advance(deltaTime: min(0.1, max(0, link.timestamp - last)))
        }
        lastTickTimestamp = link.timestamp
        needsRedraw = false
        drawFrame()
        if !animating {
            link.isPaused = true
            lastTickTimestamp = nil
        }
    }

    func drawFrame() {
        guard let renderer, bounds.width >= 1, bounds.height >= 1 else { return }
        if metalLayer.drawableSize.width < 1 { updateDrawableSize() }
        guard let drawable = metalLayer.nextDrawable() else { return }
        do {
            try renderer.render(to: drawable)
        } catch {
            rendererError = error
        }
    }
}
#endif

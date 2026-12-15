#if os(iOS)
import SceneKit
import SwiftUI

#if os(macOS)
private typealias PlatformColor = NSColor
#else
private typealias PlatformColor = UIColor
#endif

struct Scene3DCanvasView: View {
    let dials3D: Dial3DSettings
    let subject: SceneSubjectSpec?
    let isDark: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(subject?.name ?? "3D Subject Assembly")
                        .font(.headline)
                    if let caption = subject?.caption {
                        Text(caption)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                HStack(spacing: 6) {
                    Label(dials3D.lightingMood.title, systemImage: "sun.max")
                    Label(dials3D.materialFeel.title, systemImage: "cube")
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal)
            .padding(.top, 8)

            SceneKitCanvasRepresentable(dials3D: dials3D, presetKind: subject?.presetKind ?? "hardware-synth", isDark: isDark)
                .frame(minHeight: 360, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .strokeBorder(.quaternary, lineWidth: 1)
                )
                .padding([.horizontal, .bottom])
        }
    }
}

private enum SceneBuilder {
    static func color(from hex: String) -> PlatformColor {
        guard let rgb = StudioTokenMath.parseHex(hex) else {
            return PlatformColor.gray
        }
        return PlatformColor(
            red: rgb.red / 255.0,
            green: rgb.green / 255.0,
            blue: rgb.blue / 255.0,
            alpha: 1.0
        )
    }

    static func configure(
        scene: SCNScene,
        dials3D: Dial3DSettings,
        presetKind: String,
        isDark: Bool
    ) {
        scene.rootNode.childNodes.forEach { $0.removeFromParentNode() }
        scene.background.contents = color(from: isDark ? dials3D.backdropDark : dials3D.backdropLight)

        let subjectRoot = SCNNode()
        subjectRoot.name = "subject"

        let baseMat = makeMaterial(hex: dials3D.baseMaterialColor, feel: dials3D.materialFeel)
        let accentMat = makeMaterial(hex: dials3D.accentMaterialColor, feel: dials3D.materialFeel)

        switch presetKind {
        case "spatial-instrument":
            let ring = SCNTorus(ringRadius: 1.0, pipeRadius: 0.16)
            ring.materials = [baseMat]
            let ringNode = SCNNode(geometry: ring)
            ringNode.eulerAngles = SCNVector3(Float.pi / 3, 0, 0)
            subjectRoot.addChildNode(ringNode)

            let core = SCNSphere(radius: 0.42)
            core.materials = [accentMat]
            subjectRoot.addChildNode(SCNNode(geometry: core))

        case "architectural-object":
            let slab = SCNBox(width: 1.9, height: 0.18, length: 1.3, chamferRadius: 0.04)
            slab.materials = [baseMat]
            let slabNode = SCNNode(geometry: slab)
            slabNode.position = SCNVector3(0, -0.35, 0)
            subjectRoot.addChildNode(slabNode)

            let monolith = SCNBox(width: 0.72, height: 1.3, length: 0.36, chamferRadius: 0.03)
            monolith.materials = [baseMat]
            let monolithNode = SCNNode(geometry: monolith)
            monolithNode.position = SCNVector3(-0.22, 0.3, 0)
            subjectRoot.addChildNode(monolithNode)

            let accentBlade = SCNBox(width: 0.14, height: 0.92, length: 0.72, chamferRadius: 0.02)
            accentBlade.materials = [accentMat]
            let bladeNode = SCNNode(geometry: accentBlade)
            bladeNode.position = SCNVector3(0.44, 0.14, 0.12)
            subjectRoot.addChildNode(bladeNode)

        default:
            let chassis = SCNBox(width: 2.1, height: 0.28, length: 1.35, chamferRadius: 0.08)
            chassis.materials = [baseMat]
            subjectRoot.addChildNode(SCNNode(geometry: chassis))

            for index in -1...1 {
                let knob = SCNCylinder(radius: 0.16, height: 0.24)
                knob.materials = [index == 1 ? accentMat : baseMat]
                let node = SCNNode(geometry: knob)
                node.position = SCNVector3(Float(index) * 0.56, 0.24, -0.26)
                subjectRoot.addChildNode(node)
            }

            let screen = SCNBox(width: 1.5, height: 0.04, length: 0.45, chamferRadius: 0.02)
            screen.materials = [accentMat]
            let screenNode = SCNNode(geometry: screen)
            screenNode.position = SCNVector3(0, 0.16, 0.32)
            subjectRoot.addChildNode(screenNode)
        }

        if dials3D.motionBudget == .interactive60fpsFallback {
            let spin = SCNAction.repeatForever(
                SCNAction.rotateBy(x: 0, y: CGFloat.pi * 2, z: 0, duration: 18)
            )
            subjectRoot.runAction(spin)
        }
        scene.rootNode.addChildNode(subjectRoot)

        addLights(to: scene.rootNode, mood: dials3D.lightingMood)
        addCamera(to: scene.rootNode, perspective: dials3D.cameraPerspective)
    }

    private static func makeMaterial(hex: String, feel: MaterialFeel) -> SCNMaterial {
        let mat = SCNMaterial()
        mat.diffuse.contents = color(from: hex)
        switch feel {
        case .matteCeramic:
            mat.lightingModel = .physicallyBased
            mat.roughness.contents = 0.82
            mat.metalness.contents = 0.04
        case .brushedMetal:
            mat.lightingModel = .physicallyBased
            mat.roughness.contents = 0.28
            mat.metalness.contents = 0.88
        case .translucentGlass:
            mat.lightingModel = .physicallyBased
            mat.roughness.contents = 0.12
            mat.metalness.contents = 0.06
            mat.transparency = 0.72
        case .cadClayWire:
            mat.lightingModel = .lambert
            mat.fillMode = .lines
        }
        return mat
    }

    private static func addLights(to root: SCNNode, mood: LightingMood) {
        let key = SCNLight()
        key.type = .directional
        key.castsShadow = true
        let fill = SCNLight()
        fill.type = .ambient

        switch mood {
        case .studioSoftbox:
            key.intensity = 1050
            key.temperature = 5800
            fill.intensity = 340
        case .naturalDaylight:
            key.intensity = 1250
            key.temperature = 6500
            fill.intensity = 420
        case .highKeyMinimal:
            key.intensity = 1150
            key.temperature = 6200
            fill.intensity = 650
        case .dramaticRim:
            key.intensity = 1450
            key.temperature = 4900
            fill.intensity = 150
        }

        let keyNode = SCNNode()
        keyNode.light = key
        keyNode.eulerAngles = SCNVector3(-Float.pi / 4, Float.pi / 5, 0)
        root.addChildNode(keyNode)

        let fillNode = SCNNode()
        fillNode.light = fill
        root.addChildNode(fillNode)
    }

    private static func addCamera(to root: SCNNode, perspective: CameraPerspective) {
        let camera = SCNCamera()
        let cameraNode = SCNNode()
        cameraNode.camera = camera

        switch perspective {
        case .isometricPrecision:
            camera.usesOrthographicProjection = true
            camera.orthographicScale = 1.85
            cameraNode.position = SCNVector3(3.2, 2.8, 3.2)
        case .productHero:
            camera.fieldOfView = 38
            cameraNode.position = SCNVector3(2.4, 1.5, 3.3)
        case .spatialPerspective:
            camera.fieldOfView = 50
            cameraNode.position = SCNVector3(1.8, 1.15, 2.9)
        }

        cameraNode.look(at: SCNVector3(0, 0.08, 0))
        root.addChildNode(cameraNode)
    }
}

#if os(macOS)
private struct SceneKitCanvasRepresentable: NSViewRepresentable {
    let dials3D: Dial3DSettings
    let presetKind: String
    let isDark: Bool

    func makeNSView(context: Context) -> SCNView {
        let view = SCNView()
        view.scene = SCNScene()
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = false
        view.antialiasingMode = .multisampling4X
        if let scene = view.scene {
            SceneBuilder.configure(scene: scene, dials3D: dials3D, presetKind: presetKind, isDark: isDark)
        }
        return view
    }

    func updateNSView(_ view: SCNView, context: Context) {
        if let scene = view.scene {
            SceneBuilder.configure(scene: scene, dials3D: dials3D, presetKind: presetKind, isDark: isDark)
        }
    }
}
#else
private struct SceneKitCanvasRepresentable: UIViewRepresentable {
    let dials3D: Dial3DSettings
    let presetKind: String
    let isDark: Bool

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.scene = SCNScene()
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = false
        view.antialiasingMode = .multisampling4X
        if let scene = view.scene {
            SceneBuilder.configure(scene: scene, dials3D: dials3D, presetKind: presetKind, isDark: isDark)
        }
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        if let scene = view.scene {
            SceneBuilder.configure(scene: scene, dials3D: dials3D, presetKind: presetKind, isDark: isDark)
        }
    }
}
#endif
#endif

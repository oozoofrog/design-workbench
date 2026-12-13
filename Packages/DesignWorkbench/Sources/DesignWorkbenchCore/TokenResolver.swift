import Foundation

/// Deterministic token resolution with numeric parity to `src/tokens/resolve.ts`.
public enum TokenResolver {
    public static let dtcgSchemaURL = "https://tr.designtokens.org/format/"

    static func clamp(_ n: Double, _ lo: Double, _ hi: Double) -> Double {
        Swift.max(lo, Swift.min(hi, n))
    }

    static func round(_ n: Double, _ decimals: Int = 2) -> Double {
        let f = pow(10.0, Double(decimals))
        return jsRound(n * f) / f
    }

    public static func hexToRgb(_ hex: String) -> (Double, Double, Double) {
        let clean = hex.replacingOccurrences(of: "#", with: "", options: [], range: hex.range(of: "#"))
        func channel(_ start: Int) -> Double {
            let chars = Array(clean)
            guard chars.count >= start + 2 else { return .nan }
            return Double(Int(String(chars[start..<(start + 2)]), radix: 16) ?? 0)
        }
        return (channel(0), channel(2), channel(4))
    }

    public static func rgbToHex(_ r: Double, _ g: Double, _ b: Double) -> String {
        func toByte(_ v: Double) -> String {
            let byte = Int(clamp(jsRound(v), 0, 255))
            let hex = String(byte, radix: 16).uppercased()
            return hex.count == 1 ? "0" + hex : hex
        }
        return "#\(toByte(r))\(toByte(g))\(toByte(b))"
    }

    public static func mixHex(_ hexA: String, _ hexB: String, _ weightB: Double) -> String {
        let w = clamp(weightB, 0, 1)
        let (ar, ag, ab) = hexToRgb(hexA)
        let (br, bg, bb) = hexToRgb(hexB)
        return rgbToHex(ar + (br - ar) * w, ag + (bg - ag) * w, ab + (bb - ab) * w)
    }

    static func applyDialAdjustments(
        _ base: SemanticColorScheme, _ dials: DialSettings, isDark: Bool
    ) -> SemanticColorScheme {
        let warmthDelta = (clamp(dials.warmth, 0, 100) - 50) / 50
        let shiftStrength = abs(warmthDelta) * 0.22
        let targetTint =
            warmthDelta >= 0
            ? (isDark ? "#2D2116" : "#F5E6CE")
            : (isDark ? "#0D1829" : "#DCE8F7")

        let borderFactor = clamp(dials.borderClarity, 0, 100) / 100
        let mixedBorder = mixHex(base.surface, base.borderStrong, 0.08 + borderFactor * 0.92)
        let adjustedBorder = mixHex(mixedBorder, targetTint, shiftStrength * 0.5)
        let adjustedBorderStrong = mixHex(base.borderStrong, base.textPrimary, borderFactor * 0.55)

        return SemanticColorScheme(
            canvas: mixHex(base.canvas, targetTint, shiftStrength),
            surface: mixHex(base.surface, targetTint, shiftStrength * 0.78),
            surfaceElevated: mixHex(base.surfaceElevated, targetTint, shiftStrength * 0.55),
            textPrimary: base.textPrimary.uppercased(),
            textSecondary: base.textSecondary.uppercased(),
            border: adjustedBorder,
            borderStrong: adjustedBorderStrong,
            accent: base.accent.uppercased(),
            accentForeground: base.accentForeground.uppercased(),
            danger: base.danger.uppercased(),
            success: base.success.uppercased(),
            warning: base.warning.uppercased()
        )
    }

    static func buildHighContrast(
        _ adjusted: SemanticColorScheme, _ overrides: PartialSemanticColorScheme?, isDark: Bool
    ) -> SemanticColorScheme {
        var scheme: SemanticColorScheme =
            isDark
            ? SemanticColorScheme(
                canvas: "#050608", surface: "#0E1014", surfaceElevated: "#181C22",
                textPrimary: "#FFFFFF", textSecondary: "#E2E6EC", border: "#8E96A4",
                borderStrong: "#FFFFFF", accent: mixHex(adjusted.accent, "#FFFFFF", 0.24),
                accentForeground: "#050608", danger: "#FF6B6B", success: "#4ADE80", warning: "#FACC15")
            : SemanticColorScheme(
                canvas: "#FFFFFF", surface: "#F5F6F8", surfaceElevated: "#FFFFFF",
                textPrimary: "#0A0A0B", textSecondary: "#272A30", border: "#4A4F59",
                borderStrong: "#0A0A0B", accent: mixHex(adjusted.accent, "#000000", 0.24),
                accentForeground: "#FFFFFF", danger: "#991B1B", success: "#14532D", warning: "#854D0E")
        if let overrides {
            for key in SemanticColorKey.allCases {
                if let v = overrides[key] { scheme[key] = v }
            }
        }
        return scheme
    }

    static let colorDescriptions: [SemanticColorKey: String] = [
        .canvas: "Primary application canvas background",
        .surface: "Standard panel and container surface",
        .surfaceElevated: "Elevated popover or active surface",
        .textPrimary: "Primary body and headline ink",
        .textSecondary: "Muted labels, metadata, and helper copy",
        .border: "Default divider and control border",
        .borderStrong: "High-emphasis rule or active frame border",
        .accent: "Primary interactive emphasis color",
        .accentForeground: "Ink rendered on top of accent fills",
        .danger: "Destructive action and error state color",
        .success: "Healthy, active, or completed state color",
        .warning: "Caution or degraded signal state color",
    ]

    static func schemeToDtcg(_ s: SemanticColorScheme) -> DtcgColorScheme {
        func leaf(_ key: SemanticColorKey) -> StringLeaf {
            StringLeaf(s[key].uppercased(), "color", colorDescriptions[key])
        }
        return DtcgColorScheme(
            canvas: leaf(.canvas), surface: leaf(.surface), surfaceElevated: leaf(.surfaceElevated),
            textPrimary: leaf(.textPrimary), textSecondary: leaf(.textSecondary), border: leaf(.border),
            borderStrong: leaf(.borderStrong), accent: leaf(.accent),
            accentForeground: leaf(.accentForeground), danger: leaf(.danger), success: leaf(.success),
            warning: leaf(.warning))
    }

    public static func resolveDtcgTokens(_ decisions: DecisionsSpec) -> DtcgTokens {
        resolveDtcgTokens(
            project: decisions.project, selectedCandidate: decisions.selectedCandidate, dials: decisions.dials)
    }

    public static func resolveDtcgTokens(
        project: SessionProjectInfo, selectedCandidate candidate: CandidateDirection, dials: DialSettings
    ) -> DtcgTokens {
        let light = applyDialAdjustments(candidate.palette.light, dials, isDark: false)
        let dark = applyDialAdjustments(candidate.palette.dark, dials, isDark: true)
        let hcLight = buildHighContrast(light, candidate.palette.highContrastLight, isDark: false)
        let hcDark = buildHighContrast(dark, candidate.palette.highContrastDark, isDark: true)

        let densityScale = 1.40 - (clamp(dials.density, 0, 100) / 100) * 0.75
        func px(_ base: Double) -> String {
            "\(cleanNumber(Swift.max(2, jsRound(base * densityScale))))px"
        }

        let rFactor = clamp(dials.roundness, 0, 100) / 100
        let radiusSm = "\(cleanNumber(jsRound(rFactor * 10)))px"
        let radiusMd = "\(cleanNumber(jsRound(rFactor * 18)))px"
        let radiusLg = "\(cleanNumber(jsRound(rFactor * 28)))px"

        let bFactor = clamp(dials.borderClarity, 0, 100) / 100
        let borderWidth = "\(cleanNumber(((0.5 + bFactor * 2.0) * 4).rounded() / 4))px"
        let strongWidth = "\(cleanNumber(((1.0 + bFactor * 2.0) * 4).rounded() / 4))px"

        let mFactor = clamp(dials.motion, 0, 100) / 100
        let fastMs = jsRound(60 + mFactor * 140)
        let baseMs = jsRound(100 + mFactor * 260)
        let slowMs = jsRound(160 + mFactor * 380)
        let easing =
            mFactor < 0.35
            ? "cubic-bezier(0.2, 0, 0, 1)"
            : (mFactor < 0.7 ? "cubic-bezier(0.22, 1, 0.36, 1)" : "cubic-bezier(0.34, 1.35, 0.64, 1)")
        let springResponse = round(0.08 + mFactor * 0.50, 2)
        let springDamping = round(0.98 - mFactor * 0.46, 2)

        let base = candidate.typography.baseSizePx
        let ratio = candidate.typography.scaleRatio
        let captionPx = Swift.max(11, jsRound(base / ratio.squareRoot()))
        let calloutPx = jsRound(base * pow(ratio, 0.5))
        let headlinePx = jsRound(base * ratio)
        let titlePx = jsRound(base * ratio * ratio)
        let displayPx = jsRound(base * ratio * ratio * ratio)

        return DtcgTokens(
            schema: dtcgSchemaURL,
            meta: .init(
                project: project.name, slug: project.slug, directionId: candidate.id,
                directionName: candidate.name, platforms: project.platforms),
            color: .init(light: schemeToDtcg(light), dark: schemeToDtcg(dark),
                highContrastLight: schemeToDtcg(hcLight), highContrastDark: schemeToDtcg(hcDark)),
            typography: .init(
                fontFamily: .init(
                    display: StringLeaf(candidate.typography.displayFont, "fontFamily"),
                    body: StringLeaf(candidate.typography.bodyFont, "fontFamily"),
                    mono: StringLeaf(candidate.typography.monoFont, "fontFamily")),
                appleDesign: StringLeaf(candidate.typography.appleFontDesign.rawValue, "other", "SwiftUI Font.Design mapping"),
                size: .init(
                    caption: StringLeaf("\(cleanNumber(captionPx))px", "dimension"),
                    body: StringLeaf("\(cleanNumber(base))px", "dimension"),
                    callout: StringLeaf("\(cleanNumber(calloutPx))px", "dimension"),
                    headline: StringLeaf("\(cleanNumber(headlinePx))px", "dimension"),
                    title: StringLeaf("\(cleanNumber(titlePx))px", "dimension"),
                    display: StringLeaf("\(cleanNumber(displayPx))px", "dimension")),
                lineHeight: .init(
                    tight: NumberLeaf(1.18, "number"),
                    normal: NumberLeaf(1.48, "number"),
                    relaxed: NumberLeaf(1.65, "number"))),
            spacing: .init(
                xs: StringLeaf(px(4), "dimension"), sm: StringLeaf(px(8), "dimension"),
                md: StringLeaf(px(14), "dimension"), lg: StringLeaf(px(20), "dimension"),
                xl: StringLeaf(px(28), "dimension"), xxl: StringLeaf(px(40), "dimension"),
                panelPadding: StringLeaf(px(18), "dimension"), rowGap: StringLeaf(px(10), "dimension")),
            radius: .init(
                none: StringLeaf("0px", "dimension"), sm: StringLeaf(radiusSm, "dimension"),
                md: StringLeaf(radiusMd, "dimension"), lg: StringLeaf(radiusLg, "dimension"),
                pill: StringLeaf("999px", "dimension")),
            border: .init(
                width: StringLeaf(borderWidth, "dimension"),
                strongWidth: StringLeaf(strongWidth, "dimension"),
                focusRingWidth: StringLeaf("2px", "dimension")),
            motion: .init(
                durationFast: StringLeaf("\(cleanNumber(fastMs))ms", "duration"),
                durationBase: StringLeaf("\(cleanNumber(baseMs))ms", "duration"),
                durationSlow: StringLeaf("\(cleanNumber(slowMs))ms", "duration"),
                easing: StringLeaf(easing, "cubicBezier"),
                springResponse: NumberLeaf(springResponse, "number", "SwiftUI spring response (seconds)"),
                springDamping: NumberLeaf(springDamping, "number", "SwiftUI spring dampingFraction"),
                reducedMotionPolicy: StringLeaf(
                    "respect-system-instant-fade", "other",
                    "Mandatory non-spatial fallback when prefers-reduced-motion or accessibilityReduceMotion is enabled"
                ))
        )
    }

    // MARK: 3D presets

    struct LightPreset {
        let color: String
        let intensity: Double
        let pos: [Double]
    }

    struct LightingPreset {
        let ambient: Double
        let envMap: Double
        let key: LightPreset
        let fill: LightPreset
        let rim: LightPreset
    }

    struct MaterialPreset {
        let roughness, metalness, ior, envIntensity, transmission, clearcoat: Double
        let wireframe: Bool
        let secondaryRoughness, secondaryMetalness: Double
    }

    struct CameraPreset {
        let projection: String
        let fovDeg, near, far: Double
        let position, target: [Double]
    }

    struct BudgetPreset {
        let targetFps, idleFps, maxDrawCalls, maxTriangles, maxTextureMemoryMb: Double
        let reducedMotionFallback: String
    }

    static func lightingPreset(_ mood: LightingMood) -> LightingPreset {
        switch mood {
        case .studioSoftbox:
            LightingPreset(
                ambient: 0.42, envMap: 0.9,
                key: .init(color: "#FFF8F0", intensity: 1.85, pos: [4.5, 6.0, 5.2]),
                fill: .init(color: "#DCE8F7", intensity: 0.78, pos: [-5.0, 3.2, 3.5]),
                rim: .init(color: "#EEF2F7", intensity: 0.65, pos: [-2.5, 4.5, -5.5]))
        case .naturalDaylight:
            LightingPreset(
                ambient: 0.55, envMap: 1.05,
                key: .init(color: "#FFFDF6", intensity: 2.1, pos: [6.0, 8.5, 4.0]),
                fill: .init(color: "#CBE0F5", intensity: 0.9, pos: [-4.5, 4.0, 4.5]),
                rim: .init(color: "#F6EFE4", intensity: 0.45, pos: [0.0, 3.5, -6.0]))
        case .highKeyMinimal:
            LightingPreset(
                ambient: 0.72, envMap: 0.8,
                key: .init(color: "#FFFFFF", intensity: 1.55, pos: [3.5, 7.0, 4.5]),
                fill: .init(color: "#F2F5FA", intensity: 1.05, pos: [-4.0, 5.0, 4.0]),
                rim: .init(color: "#E8ECF2", intensity: 0.4, pos: [0.0, 4.0, -5.0]))
        case .dramaticRim:
            LightingPreset(
                ambient: 0.24, envMap: 0.65,
                key: .init(color: "#F5EDE4", intensity: 2.15, pos: [5.5, 4.5, 3.8]),
                fill: .init(color: "#8BA3BF", intensity: 0.42, pos: [-5.2, 2.2, 3.0]),
                rim: .init(color: "#D6E4F0", intensity: 1.35, pos: [-3.0, 4.8, -5.2]))
        }
    }

    static func materialPreset(_ feel: MaterialFeel) -> MaterialPreset {
        switch feel {
        case .matteCeramic:
            MaterialPreset(
                roughness: 0.72, metalness: 0.04, ior: 1.5, envIntensity: 0.75, transmission: 0.0,
                clearcoat: 0.12, wireframe: false, secondaryRoughness: 0.52, secondaryMetalness: 0.15)
        case .brushedMetal:
            MaterialPreset(
                roughness: 0.28, metalness: 0.88, ior: 1.5, envIntensity: 1.15, transmission: 0.0,
                clearcoat: 0.08, wireframe: false, secondaryRoughness: 0.44, secondaryMetalness: 0.65)
        case .translucentGlass:
            MaterialPreset(
                roughness: 0.14, metalness: 0.02, ior: 1.52, envIntensity: 1.2, transmission: 0.76,
                clearcoat: 0.6, wireframe: false, secondaryRoughness: 0.36, secondaryMetalness: 0.4)
        case .cadClayWire:
            MaterialPreset(
                roughness: 0.86, metalness: 0.0, ior: 1.45, envIntensity: 0.45, transmission: 0.0,
                clearcoat: 0.0, wireframe: true, secondaryRoughness: 0.82, secondaryMetalness: 0.0)
        }
    }

    static func cameraPreset(_ perspective: CameraPerspective) -> CameraPreset {
        switch perspective {
        case .isometricPrecision:
            CameraPreset(projection: "orthographic", fovDeg: 28, near: 0.1, far: 120, position: [6.4, 5.4, 6.4], target: [0, 0.2, 0])
        case .productHero:
            CameraPreset(projection: "perspective", fovDeg: 36, near: 0.1, far: 100, position: [4.2, 3.1, 5.4], target: [0, 0.25, 0])
        case .spatialPerspective:
            CameraPreset(projection: "perspective", fovDeg: 46, near: 0.1, far: 160, position: [3.8, 2.4, 6.0], target: [0, 0.35, 0])
        }
    }

    static func budgetPreset(_ budget: MotionBudget3D) -> BudgetPreset {
        switch budget {
        case .staticLowPower:
            BudgetPreset(targetFps: 30, idleFps: 0, maxDrawCalls: 32, maxTriangles: 45000, maxTextureMemoryMb: 48, reducedMotionFallback: "static-keyframe")
        case .interactive60fpsFallback:
            BudgetPreset(targetFps: 60, idleFps: 0, maxDrawCalls: 64, maxTriangles: 95000, maxTextureMemoryMb: 96, reducedMotionFallback: "static-keyframe")
        }
    }

    static func material(
        color: String, roughness: Double, metalness: Double, ior: Double, envIntensity: Double,
        transmission: Double, clearcoat: Double, wireframe: Bool, emissive: String,
        emissiveIntensity: NumberLeaf
    ) -> PbrMaterialToken {
        PbrMaterialToken(
            color: StringLeaf(color, "color"),
            roughness: NumberLeaf(roughness, "number"),
            metalness: NumberLeaf(metalness, "number"),
            ior: NumberLeaf(ior, "number"),
            envIntensity: NumberLeaf(envIntensity, "number"),
            transmission: NumberLeaf(transmission, "number"),
            clearcoat: NumberLeaf(clearcoat, "number"),
            wireframe: BoolLeaf(wireframe, "boolean"),
            emissive: StringLeaf(emissive, "color"),
            emissiveIntensity: emissiveIntensity)
    }

    static func lightRig(_ p: LightPreset, castShadow: Bool) -> LightRigToken {
        LightRigToken(
            color: StringLeaf(p.color, "color"),
            intensity: NumberLeaf(p.intensity, "number"),
            position: Vec3Leaf(p.pos, "other"),
            castShadow: BoolLeaf(castShadow, "boolean"))
    }

    public static func resolveTokens3D(_ decisions: DecisionsSpec) -> Tokens3D? {
        resolveTokens3D(
            project: decisions.project, selectedCandidate: decisions.selectedCandidate,
            dials3D: decisions.dials3D)
    }

    public static func resolveTokens3D(
        project: SessionProjectInfo, selectedCandidate: CandidateDirection, dials3D: Dial3DSettings?
    ) -> Tokens3D? {
        guard project.platforms.contains(.threeD) else { return nil }
        guard let d3 = dials3D ?? selectedCandidate.default3D else { return nil }

        let lp = lightingPreset(d3.lightingMood)
        let mp = materialPreset(d3.materialFeel)
        let cp = cameraPreset(d3.cameraPerspective)
        let bp = budgetPreset(d3.motionBudget)

        let primaryHex = d3.baseMaterialColor.uppercased()
        let secondaryHex = mixHex(primaryHex, "#1F242B", 0.38)
        let accentHex = d3.accentMaterialColor.uppercased()
        let groundHex = mixHex(d3.backdropLight, "#9AA3AE", 0.18)

        return Tokens3D(
            schema: dtcgSchemaURL,
            meta: .init(
                project: project.name, slug: project.slug, directionId: selectedCandidate.id,
                lightingMood: d3.lightingMood, materialFeel: d3.materialFeel,
                cameraPerspective: d3.cameraPerspective, motionBudget: d3.motionBudget),
            lighting: .init(
                ambientIntensity: NumberLeaf(lp.ambient, "number"),
                envMapIntensity: NumberLeaf(lp.envMap, "number"),
                maxShadowCastingLights: NumberLeaf(1, "number", "Hard cap <= 2 shadow-casting lights"),
                key: lightRig(lp.key, castShadow: true),
                fill: lightRig(lp.fill, castShadow: false),
                rim: lightRig(lp.rim, castShadow: false)),
            materials: .init(
                primary: material(
                    color: primaryHex, roughness: mp.roughness, metalness: mp.metalness, ior: mp.ior,
                    envIntensity: mp.envIntensity, transmission: mp.transmission, clearcoat: mp.clearcoat,
                    wireframe: mp.wireframe, emissive: "#000000", emissiveIntensity: NumberLeaf(0, "number")),
                secondary: material(
                    color: secondaryHex, roughness: mp.secondaryRoughness, metalness: mp.secondaryMetalness,
                    ior: 1.5, envIntensity: round(mp.envIntensity * 0.85, 2), transmission: 0, clearcoat: 0.05,
                    wireframe: false, emissive: "#000000", emissiveIntensity: NumberLeaf(0, "number")),
                accent: material(
                    color: accentHex, roughness: clamp(mp.roughness - 0.14, 0.15, 0.75),
                    metalness: clamp(mp.metalness + 0.1, 0, 0.9), ior: 1.5, envIntensity: mp.envIntensity,
                    transmission: 0, clearcoat: 0.2, wireframe: false, emissive: accentHex,
                    emissiveIntensity: NumberLeaf(0.18, "number", "Restrained physical indicator glow (never > 0.35)")),
                ground: material(
                    color: groundHex, roughness: 0.92, metalness: 0.0, ior: 1.45, envIntensity: 0.35,
                    transmission: 0, clearcoat: 0, wireframe: false, emissive: "#000000",
                    emissiveIntensity: NumberLeaf(0, "number"))),
            camera: .init(
                projection: StringLeaf(cp.projection, "other"),
                fovDeg: NumberLeaf(cp.fovDeg, "number"),
                near: NumberLeaf(cp.near, "number"),
                far: NumberLeaf(cp.far, "number"),
                position: Vec3Leaf(cp.position, "other"),
                target: Vec3Leaf(cp.target, "other")),
            environment: .init(
                backdropLight: StringLeaf(d3.backdropLight.uppercased(), "color"),
                backdropDark: StringLeaf(d3.backdropDark.uppercased(), "color"),
                fogEnabled: BoolLeaf(d3.lightingMood == .dramaticRim || d3.cameraPerspective == .spatialPerspective, "boolean"),
                fogNear: NumberLeaf(12, "number"),
                fogFar: NumberLeaf(42, "number"),
                groundGridVisible: BoolLeaf(d3.materialFeel == .cadClayWire || d3.cameraPerspective == .isometricPrecision, "boolean")),
            budgets: .init(
                targetFps: NumberLeaf(bp.targetFps, "number"),
                idleFps: NumberLeaf(bp.idleFps, "number", "Render on demand (0 FPS when idle) to protect battery"),
                maxDrawCalls: NumberLeaf(bp.maxDrawCalls, "number"),
                maxTriangles: NumberLeaf(bp.maxTriangles, "number"),
                maxTextureMemoryMb: NumberLeaf(bp.maxTextureMemoryMb, "number"),
                reducedMotionFallback: StringLeaf(bp.reducedMotionFallback, "other"))
        )
    }
}

import Foundation

/// `DESIGN.md` / `PRODUCT.md` emission (`src/compiler/emit-docs.ts`).
public enum EmitDocs {
    public static let tokensStartMarker = "<!-- design-workbench:tokens:start -->"
    public static let tokensEndMarker = "<!-- design-workbench:tokens:end -->"

    public static func designTokenBlock(_ tokens: DtcgTokens, _ tokens3d: Tokens3D?) -> String {
        let t = tokens
        let colorRows = SemanticColorKey.allCases.map { k in
            "| `color.\(k.rawValue)` | `\(t.color.light[k].value)` | `\(t.color.dark[k].value)` | `\(t.color.highContrastLight[k].value)` | `\(t.color.highContrastDark[k].value)` |"
        }.joined(separator: "\n")

        var lines: [String] = [
            tokensStartMarker,
            "> Single Source of Truth synced from `.design-env/tokens.json`\(tokens3d != nil ? " and `.design-env/tokens.3d.json`" : "").",
            "",
            "### Semantic Color Tokens",
            "",
            "| Token | Light | Dark | High-Contrast Light | High-Contrast Dark |",
            "| --- | --- | --- | --- | --- |",
            colorRows,
            "",
            "### Typography, Spacing, Radius & Motion",
            "",
            "| Category | Token | Value |",
            "| --- | --- | --- |",
            "| Typography | `displayFont` | `\(t.typography.fontFamily.display.value)` |",
            "| Typography | `bodyFont` | `\(t.typography.fontFamily.body.value)` |",
            "| Typography | `monoFont` | `\(t.typography.fontFamily.mono.value)` |",
            "| Typography | `appleDesign` | `\(t.typography.appleDesign.value)` |",
            "| Typography | `size.body / title / display` | `\(t.typography.size.body.value) / \(t.typography.size.title.value) / \(t.typography.size.display.value)` |",
            "| Spacing | `xs / sm / md / lg / xl / panelPadding` | `\(t.spacing.xs.value) / \(t.spacing.sm.value) / \(t.spacing.md.value) / \(t.spacing.lg.value) / \(t.spacing.xl.value) / \(t.spacing.panelPadding.value)` |",
            "| Radius | `sm / md / lg / pill` | `\(t.radius.sm.value) / \(t.radius.md.value) / \(t.radius.lg.value) / \(t.radius.pill.value)` |",
            "| Border | `width / strongWidth / focusRingWidth` | `\(t.border.width.value) / \(t.border.strongWidth.value) / \(t.border.focusRingWidth.value)` |",
            "| Motion | `durationFast / Base / Slow` | `\(t.motion.durationFast.value) / \(t.motion.durationBase.value) / \(t.motion.durationSlow.value)` |",
            "| Motion | `easing / spring` | `\(t.motion.easing.value)` (response `\(cleanNumber(t.motion.springResponse.value))`, damping `\(cleanNumber(t.motion.springDamping.value))`) |",
            "| Motion | `reducedMotionPolicy` | `\(t.motion.reducedMotionPolicy.value)` |",
        ]

        if let t3 = tokens3d {
            func n(_ leaf: NumberLeaf) -> String { cleanNumber(leaf.value) }
            lines += [
                "",
                "### 3D Scene Tokens",
                "",
                "| Domain | Token | Value |",
                "| --- | --- | --- |",
                "| Lighting | `mood / ambient / envMap` | `\(t3.meta.lightingMood.rawValue)` / `\(n(t3.lighting.ambientIntensity))` / `\(n(t3.lighting.envMapIntensity))` |",
                "| Lighting | `key / fill / rim` | `\(t3.lighting.key.color.value) (\(n(t3.lighting.key.intensity)))` / `\(t3.lighting.fill.color.value) (\(n(t3.lighting.fill.intensity)))` / `\(t3.lighting.rim.color.value) (\(n(t3.lighting.rim.intensity)))` |",
                "| Lighting | `maxShadowCastingLights` | `\(n(t3.lighting.maxShadowCastingLights))` |",
                "| Material | `primary` | `\(t3.materials.primary.color.value)` (roughness `\(n(t3.materials.primary.roughness))`, metalness `\(n(t3.materials.primary.metalness))`, ior `\(n(t3.materials.primary.ior))`) |",
                "| Material | `accent` | `\(t3.materials.accent.color.value)` (emissive `\(n(t3.materials.accent.emissiveIntensity))`) |",
                "| Camera | `projection / fov / near..far` | `\(t3.camera.projection.value)` / `\(n(t3.camera.fovDeg))deg` / `\(n(t3.camera.near))..\(n(t3.camera.far))` |",
                "| Budgets | `targetFps / idleFps / drawCalls / triangles` | `\(n(t3.budgets.targetFps))` / `\(n(t3.budgets.idleFps))` / `\(n(t3.budgets.maxDrawCalls))` / `\(n(t3.budgets.maxTriangles))` |",
                "| Budgets | `reducedMotionFallback` | `\(t3.budgets.reducedMotionFallback.value)` |",
            ]
        }

        lines.append(tokensEndMarker)
        return lines.joined(separator: "\n")
    }

    public static func productMd(_ decisions: DecisionsSpec) -> String {
        let project = decisions.project
        let rc = decisions.realContent
        let refs = project.references.isEmpty
            ? "- (No external references recorded)"
            : project.references.map { "- \($0)" }.joined(separator: "\n")
        let constraints = project.constraints.isEmpty
            ? "- (No explicit constraints recorded)"
            : project.constraints.map { "- \($0)" }.joined(separator: "\n")

        return """
            # \(project.name) — Product Specification

            > Compiled by `design-workbench` on \(decisions.lockedAt).

            ## 30-Second Value Proposition
            \(project.oneLiner)

            ## Target Audience & Platforms
            - **Audience**: \(project.audience)
            - **Platforms**: \(project.platforms.map(\.rawValue).joined(separator: ", "))
            - **Slug**: `\(project.slug)`

            ## Everyday Feel References
            \(refs)

            ## Non-Negotiable Product Constraints
            \(constraints)

            ## Real Domain Copy & Stress Cases
            - **Primary Action**: \(rc.primaryAction)
            - **Secondary Action**: \(rc.secondaryAction)
            - **Navigation**: \(rc.navItems.joined(separator: " · "))
            - **Long String Stress Test**: `\(rc.longStringSample)`
            - **Empty State**: \(rc.emptyState.title) — \(rc.emptyState.body)
            - **Error State**: \(rc.errorState.title) — \(rc.errorState.body)

            """
    }

    /// Byte range of the token block (`start marker` ... `end marker`) using UTF-16 offsets
    /// (`String.prototype.indexOf` parity).
    static func tokenBlockRange(in content: String) -> (start: Int, end: Int)? {
        let ns = content as NSString
        let startRange = ns.range(of: tokensStartMarker)
        let endRange = ns.range(of: tokensEndMarker)
        guard startRange.location != NSNotFound, endRange.location != NSNotFound,
              endRange.location > startRange.location
        else { return nil }
        return (startRange.location, endRange.location + endRange.length)
    }

    public static func designMd(
        _ decisions: DecisionsSpec, _ tokens: DtcgTokens, _ tokens3d: Tokens3D?, existing: String? = nil
    ) -> String {
        let tokenBlock = designTokenBlock(tokens, tokens3d)

        if let existing, !existing.isEmpty, let range = tokenBlockRange(in: existing) {
            let ns = existing as NSString
            let before = ns.substring(to: range.start)
            let after = ns.substring(from: range.end)
            return before + tokenBlock + after
        }

        let rejects = decisions.rejectedPatterns.isEmpty
            ? "- None explicitly tagged"
            : decisions.rejectedPatterns.map { "- `\($0)`" }.joined(separator: "\n")

        var artifacts: [String] = []
        let platforms = decisions.project.platforms
        if platforms.contains(.web) {
            artifacts += [
                "- Web CSS: `.design-env/generated/web/tokens.css`",
                "- Tailwind v4 `@theme`: `.design-env/generated/web/tailwind-theme.css`",
            ]
        }
        if platforms.contains(.apple) {
            artifacts += [
                "- SwiftUI Tokens: `.design-env/generated/apple/DesignTokens.swift`",
                "- Xcode Color Sets: `.design-env/generated/apple/Assets.xcassets/`",
            ]
        }
        if platforms.contains(.threeD) {
            artifacts += [
                "- Web 3D (Three.js/R3F): `.design-env/generated/3d/scene-tokens.ts`",
                "- Apple 3D (RealityKit/SceneKit): `.design-env/generated/3d/RealitySceneTokens.swift`",
            ]
        }

        let trimmedNotes = jsTrim(decisions.notes)
        let notesSection = trimmedNotes.isEmpty ? "" : "\n## Owner Co-Design Notes\n\(trimmedNotes)\n"
        let c = decisions.selectedCandidate
        let d = decisions.dials
        let layoutSection: String
        if let lp = c.layoutProfile {
            layoutSection = """

                ## Structural Layout Profile
                - **Navigation**: `\(lp.navigation.rawValue)`
                - **Surface Treatment**: `\(lp.surfaceTreatment.rawValue)`
                - **Content Layout**: `\(lp.contentLayout.rawValue)`
                - **Viewport Focus**: `\(lp.viewportFocus.rawValue)`
                """
        } else {
            layoutSection = ""
        }

        return """
            # \(decisions.project.name) — Design Environment

            ## Chosen Direction: \(c.name) (`\(c.id)`)
            - **Tagline**: \(c.tagline)
            - **Reference Metaphor**: \(c.referenceMetaphor)
            - **Rationale**: \(c.rationale)
            \(layoutSection)
            ## Plain-Language Dial Summary
            - **Density**: \(cleanNumber(d.density))/100
            - **Warmth**: \(cleanNumber(d.warmth))/100
            - **Border Clarity**: \(cleanNumber(d.borderClarity))/100
            - **Roundness**: \(cleanNumber(d.roundness))/100
            - **Motion**: \(cleanNumber(d.motion))/100
            \(notesSection)
            ## Explicitly Rejected Patterns
            \(rejects)

            ## Generated Platform Artifacts
            \(artifacts.joined(separator: "\n"))

            ## Locked Design Tokens

            \(tokenBlock)

            ## Verification Commands
            - Drift check: `design-workbench sync-check --project .`
            - Deterministic lint: `design-workbench lint --project .`

            """
    }
}

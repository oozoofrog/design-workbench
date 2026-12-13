import Foundation

/// Project-specific compiled design skill emission (`src/compiler/emit-skill.ts`).
public enum EmitSkill {
    public static func projectDesignSkillMd(
        _ decisions: DecisionsSpec, _ tokens: DtcgTokens, _ tokens3d: Tokens3D?
    ) -> String {
        let project = decisions.project
        let c = decisions.selectedCandidate
        let skillName = "\(project.slug)-design"

        var imports: [String] = []
        if project.platforms.contains(.web) {
            imports.append(
                "- **Web**: Import `.design-env/generated/web/tokens.css` (and `tailwind-theme.css` when using Tailwind v4). Never hardcode hex values or `transition: all`."
            )
        }
        if project.platforms.contains(.apple) {
            imports.append(
                "- **Apple Native**: Use `DesignTokens.Colors`, `DesignTokens.Typography` (Dynamic Type), `DesignTokens.Spacing`, and `DesignTokens.Motion.standard(reduceMotion:)`. Load colors from `.design-env/generated/apple/Assets.xcassets`. Never hardcode `Color(hex:)`, `.font(.system(size:))`, or magic fixed `.frame(width:height:)`."
            )
        }
        if project.platforms.contains(.threeD), let t3 = tokens3d {
            imports.append(
                "- **3D (\(t3.meta.lightingMood.rawValue) / \(t3.meta.materialFeel.rawValue))**: Consume `sceneTokens` from `.design-env/generated/3d/scene-tokens.ts` (Web) or `RealitySceneTokens` from `.design-env/generated/3d/RealitySceneTokens.swift` (Apple). Enforce `maxShadowCastingLights <= \(cleanNumber(t3.lighting.maxShadowCastingLights.value))`, `idleFps = \(cleanNumber(t3.budgets.idleFps.value))`, and mandatory reduced-motion static fallback."
            )
        }

        let rejects = decisions.rejectedPatterns.isEmpty
            ? "- Avoid generic AI SaaS clichés (purple hero gradients, unrequested cream/terracotta combos, decorative 01/02/03 badges)."
            : decisions.rejectedPatterns.map { "- Do NOT introduce `\($0)`." }.joined(separator: "\n")

        let layoutLine: String
        if let lp = c.layoutProfile {
            layoutLine = "\n- **Layout Architecture**: `\(lp.navigation.rawValue)` · `\(lp.contentLayout.rawValue)` · `\(lp.surfaceTreatment.rawValue)` · `\(lp.viewportFocus.rawValue)`"
        } else {
            layoutLine = ""
        }

        return """
            ---
            name: \(skillName)
            description: Apply the locked \(project.name) (\(c.name)) design environment tokens, anti-slop guardrails, and platform contracts when building or modifying UI and 3D scenes in this repository.
            ---

            # \(project.name) Design Environment Skill

            Use this project-specific design environment for every UI or 3D change in **\(project.name)**.

            ## Locked Identity
            - **Direction**: \(c.name) (`\(c.id)`)
            - **Metaphor**: \(c.referenceMetaphor)\(layoutLine)
            - **Key Accent**: `\(tokens.color.light.accent.value)` (Light) / `\(tokens.color.dark.accent.value)` (Dark)
            - **Source of Truth**: `.design-env/tokens.json`\(tokens3d != nil ? " + `.design-env/tokens.3d.json`" : "") + `DESIGN.md`

            ## Platform Consumption Rules
            \(imports.joined(separator: "\n"))

            ## Explicitly Rejected Patterns
            \(rejects)

            ## Mandatory Verification Before Finishing UI/3D Changes
            1. Run `design-workbench sync-check --project .` to verify `DESIGN.md` matches `.design-env/tokens.json`.
            2. Run `design-workbench lint --project .` and resolve all hard-blocking errors.
            3. If a legitimate exception is required, record `{ "ruleId", "path", "reason" }` in `.design-env/allowlist.json` and prune unused entries.

            """
    }
}

import type { DecisionsSpec, DtcgTokens, Tokens3D } from "../schema.js";

export function emitProjectDesignSkillMd(
  decisions: DecisionsSpec,
  tokens: DtcgTokens,
  tokens3d: Tokens3D | null,
): string {
  const { project, selectedCandidate, rejectedPatterns } = decisions;
  const skillName = `${project.slug}-design`;

  const imports: string[] = [];
  if (project.platforms.includes("web")) {
    imports.push(
      "- **Web**: Import `.design-env/generated/web/tokens.css` (and `tailwind-theme.css` when using Tailwind v4). Never hardcode hex values or `transition: all`.",
    );
  }
  if (project.platforms.includes("apple")) {
    imports.push(
      "- **Apple Native**: Use `DesignTokens.Colors`, `DesignTokens.Typography` (Dynamic Type), `DesignTokens.Spacing`, and `DesignTokens.Motion.standard(reduceMotion:)`. Load colors from `.design-env/generated/apple/Assets.xcassets`. Never hardcode `Color(hex:)`, `.font(.system(size:))`, or magic fixed `.frame(width:height:)`.",
    );
  }
  if (project.platforms.includes("3d") && tokens3d) {
    imports.push(
      `- **3D (${tokens3d.meta.lightingMood} / ${tokens3d.meta.materialFeel})**: Consume \`sceneTokens\` from \`.design-env/generated/3d/scene-tokens.ts\` (Web) or \`RealitySceneTokens\` from \`.design-env/generated/3d/RealitySceneTokens.swift\` (Apple). Enforce \`maxShadowCastingLights <= ${tokens3d.lighting.maxShadowCastingLights.$value}\`, \`idleFps = ${tokens3d.budgets.idleFps.$value}\`, and mandatory reduced-motion static fallback.`,
    );
  }

  const rejectsList =
    rejectedPatterns.length > 0
      ? rejectedPatterns.map((r) => `- Do NOT introduce \`${r}\`.`).join("\n")
      : "- Avoid generic AI SaaS clichés (purple hero gradients, unrequested cream/terracotta combos, decorative 01/02/03 badges).";

  return `---
name: ${skillName}
description: Apply the locked ${project.name} (${selectedCandidate.name}) design environment tokens, anti-slop guardrails, and platform contracts when building or modifying UI and 3D scenes in this repository.
---

# ${project.name} Design Environment Skill

Use this project-specific design environment for every UI or 3D change in **${project.name}**.

## Locked Identity
- **Direction**: ${selectedCandidate.name} (\`${selectedCandidate.id}\`)
- **Metaphor**: ${selectedCandidate.referenceMetaphor}
- **Key Accent**: \`${tokens.color.light.accent.$value}\` (Light) / \`${tokens.color.dark.accent.$value}\` (Dark)
- **Source of Truth**: \`.design-env/tokens.json\`${tokens3d ? " + `.design-env/tokens.3d.json`" : ""} + \`DESIGN.md\`

## Platform Consumption Rules
${imports.join("\n")}

## Explicitly Rejected Patterns
${rejectsList}

## Mandatory Verification Before Finishing UI/3D Changes
1. Run \`design-workbench sync-check --project .\` to verify \`DESIGN.md\` matches \`.design-env/tokens.json\`.
2. Run \`design-workbench lint --project .\` and resolve all hard-blocking errors.
3. If a legitimate exception is required, record \`{ "ruleId", "path", "reason" }\` in \`.design-env/allowlist.json\` and prune unused entries.
`;
}

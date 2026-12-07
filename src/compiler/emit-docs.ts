import type {
  DecisionsSpec,
  DtcgTokens,
  SemanticColorScheme,
  Tokens3D,
} from "../schema.js";

export const TOKENS_START_MARKER = "<!-- design-workbench:tokens:start -->";
export const TOKENS_END_MARKER = "<!-- design-workbench:tokens:end -->";

const COLOR_KEYS: ReadonlyArray<keyof SemanticColorScheme> = [
  "canvas",
  "surface",
  "surfaceElevated",
  "textPrimary",
  "textSecondary",
  "border",
  "borderStrong",
  "accent",
  "accentForeground",
  "danger",
  "success",
  "warning",
];

export function renderDesignTokenBlock(
  tokens: DtcgTokens,
  tokens3d: Tokens3D | null,
): string {
  const colorRows = COLOR_KEYS.map(
    (k) =>
      `| \`color.${k}\` | \`${tokens.color.light[k].$value}\` | \`${tokens.color.dark[k].$value}\` | \`${tokens.color.highContrastLight[k].$value}\` | \`${tokens.color.highContrastDark[k].$value}\` |`,
  ).join("\n");

  const lines: string[] = [
    TOKENS_START_MARKER,
    `> Single Source of Truth synced from \`.design-env/tokens.json\`${tokens3d ? " and `.design-env/tokens.3d.json`" : ""}.`,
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
    `| Typography | \`displayFont\` | \`${tokens.typography.fontFamily.display.$value}\` |`,
    `| Typography | \`bodyFont\` | \`${tokens.typography.fontFamily.body.$value}\` |`,
    `| Typography | \`monoFont\` | \`${tokens.typography.fontFamily.mono.$value}\` |`,
    `| Typography | \`appleDesign\` | \`${tokens.typography.appleDesign.$value}\` |`,
    `| Typography | \`size.body / title / display\` | \`${tokens.typography.size.body.$value} / ${tokens.typography.size.title.$value} / ${tokens.typography.size.display.$value}\` |`,
    `| Spacing | \`xs / sm / md / lg / xl / panelPadding\` | \`${tokens.spacing.xs.$value} / ${tokens.spacing.sm.$value} / ${tokens.spacing.md.$value} / ${tokens.spacing.lg.$value} / ${tokens.spacing.xl.$value} / ${tokens.spacing.panelPadding.$value}\` |`,
    `| Radius | \`sm / md / lg / pill\` | \`${tokens.radius.sm.$value} / ${tokens.radius.md.$value} / ${tokens.radius.lg.$value} / ${tokens.radius.pill.$value}\` |`,
    `| Border | \`width / strongWidth / focusRingWidth\` | \`${tokens.border.width.$value} / ${tokens.border.strongWidth.$value} / ${tokens.border.focusRingWidth.$value}\` |`,
    `| Motion | \`durationFast / Base / Slow\` | \`${tokens.motion.durationFast.$value} / ${tokens.motion.durationBase.$value} / ${tokens.motion.durationSlow.$value}\` |`,
    `| Motion | \`easing / spring\` | \`${tokens.motion.easing.$value}\` (response \`${tokens.motion.springResponse.$value}\`, damping \`${tokens3d ? tokens.motion.springDamping.$value : tokens.motion.springDamping.$value}\`) |`,
    `| Motion | \`reducedMotionPolicy\` | \`${tokens.motion.reducedMotionPolicy.$value}\` |`,
  ];

  if (tokens3d) {
    lines.push(
      "",
      "### 3D Scene Tokens",
      "",
      "| Domain | Token | Value |",
      "| --- | --- | --- |",
      `| Lighting | \`mood / ambient / envMap\` | \`${tokens3d.meta.lightingMood}\` / \`${tokens3d.lighting.ambientIntensity.$value}\` / \`${tokens3d.lighting.envMapIntensity.$value}\` |`,
      `| Lighting | \`key / fill / rim\` | \`${tokens3d.lighting.key.color.$value} (${tokens3d.lighting.key.intensity.$value})\` / \`${tokens3d.lighting.fill.color.$value} (${tokens3d.lighting.fill.intensity.$value})\` / \`${tokens3d.lighting.rim.color.$value} (${tokens3d.lighting.rim.intensity.$value})\` |`,
      `| Lighting | \`maxShadowCastingLights\` | \`${tokens3d.lighting.maxShadowCastingLights.$value}\` |`,
      `| Material | \`primary\` | \`${tokens3d.materials.primary.color.$value}\` (roughness \`${tokens3d.materials.primary.roughness.$value}\`, metalness \`${tokens3d.materials.primary.metalness.$value}\`, ior \`${tokens3d.materials.primary.ior.$value}\`) |`,
      `| Material | \`accent\` | \`${tokens3d.materials.accent.color.$value}\` (emissive \`${tokens3d.materials.accent.emissiveIntensity.$value}\`) |`,
      `| Camera | \`projection / fov / near..far\` | \`${tokens3d.camera.projection.$value}\` / \`${tokens3d.camera.fovDeg.$value}deg\` / \`${tokens3d.camera.near.$value}..${tokens3d.camera.far.$value}\` |`,
      `| Budgets | \`targetFps / idleFps / drawCalls / triangles\` | \`${tokens3d.budgets.targetFps.$value}\` / \`${tokens3d.budgets.idleFps.$value}\` / \`${tokens3d.budgets.maxDrawCalls.$value}\` / \`${tokens3d.budgets.maxTriangles.$value}\` |`,
      `| Budgets | \`reducedMotionFallback\` | \`${tokens3d.budgets.reducedMotionFallback.$value}\` |`,
    );
  }

  lines.push(TOKENS_END_MARKER);
  return lines.join("\n");
}

export function emitProductMd(decisions: DecisionsSpec): string {
  const { project, realContent } = decisions;
  const refs = project.references.length
    ? project.references.map((r) => `- ${r}`).join("\n")
    : "- (No external references recorded)";
  const constraints = project.constraints.length
    ? project.constraints.map((c) => `- ${c}`).join("\n")
    : "- (No explicit constraints recorded)";

  return `# ${project.name} — Product Specification

> Compiled by \`design-workbench\` on ${decisions.lockedAt}.

## 30-Second Value Proposition
${project.oneLiner}

## Target Audience & Platforms
- **Audience**: ${project.audience}
- **Platforms**: ${project.platforms.join(", ")}
- **Slug**: \`${project.slug}\`

## Everyday Feel References
${refs}

## Non-Negotiable Product Constraints
${constraints}

## Real Domain Copy & Stress Cases
- **Primary Action**: ${realContent.primaryAction}
- **Secondary Action**: ${realContent.secondaryAction}
- **Navigation**: ${realContent.navItems.join(" · ")}
- **Long String Stress Test**: \`${realContent.longStringSample}\`
- **Empty State**: ${realContent.emptyState.title} — ${realContent.emptyState.body}
- **Error State**: ${realContent.errorState.title} — ${realContent.errorState.body}
`;
}

export function emitDesignMd(
  decisions: DecisionsSpec,
  tokens: DtcgTokens,
  tokens3d: Tokens3D | null,
  existingContent?: string,
): string {
  const tokenBlock = renderDesignTokenBlock(tokens, tokens3d);

  if (existingContent) {
    const startIdx = existingContent.indexOf(TOKENS_START_MARKER);
    const endIdx = existingContent.indexOf(TOKENS_END_MARKER);
    if (startIdx !== -1 && endIdx !== -1 && endIdx > startIdx) {
      const before = existingContent.slice(0, startIdx);
      const after = existingContent.slice(endIdx + TOKENS_END_MARKER.length);
      return `${before}${tokenBlock}${after}`;
    }
  }

  const rejects = decisions.rejectedPatterns.length
    ? decisions.rejectedPatterns.map((r) => `- \`${r}\``).join("\n")
    : "- None explicitly tagged";

  const platformArtifacts: string[] = [];
  if (decisions.project.platforms.includes("web")) {
    platformArtifacts.push(
      "- Web CSS: `.design-env/generated/web/tokens.css`",
      "- Tailwind v4 `@theme`: `.design-env/generated/web/tailwind-theme.css`",
    );
  }
  if (decisions.project.platforms.includes("apple")) {
    platformArtifacts.push(
      "- SwiftUI Tokens: `.design-env/generated/apple/DesignTokens.swift`",
      "- Xcode Color Sets: `.design-env/generated/apple/Assets.xcassets/`",
    );
  }
  if (decisions.project.platforms.includes("3d")) {
    platformArtifacts.push(
      "- Web 3D (Three.js/R3F): `.design-env/generated/3d/scene-tokens.ts`",
      "- Apple 3D (RealityKit/SceneKit): `.design-env/generated/3d/RealitySceneTokens.swift`",
    );
  }

  return `# ${decisions.project.name} — Design Environment

## Chosen Direction: ${decisions.selectedCandidate.name} (\`${decisions.selectedCandidate.id}\`)
- **Tagline**: ${decisions.selectedCandidate.tagline}
- **Reference Metaphor**: ${decisions.selectedCandidate.referenceMetaphor}
- **Rationale**: ${decisions.selectedCandidate.rationale}

## Plain-Language Dial Summary
- **Density**: ${decisions.dials.density}/100
- **Warmth**: ${decisions.dials.warmth}/100
- **Border Clarity**: ${decisions.dials.borderClarity}/100
- **Roundness**: ${decisions.dials.roundness}/100
- **Motion**: ${decisions.dials.motion}/100
${decisions.notes.trim() ? `\n## Owner Co-Design Notes\n${decisions.notes.trim()}\n` : ""}
## Explicitly Rejected Patterns
${rejects}

## Generated Platform Artifacts
${platformArtifacts.join("\n")}

## Locked Design Tokens

${tokenBlock}

## Verification Commands
- Drift check: \`design-workbench sync-check --project .\`
- Deterministic lint: \`design-workbench lint --project .\`
`;
}

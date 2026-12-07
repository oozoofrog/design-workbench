# Compiled Design Environment Handoff

Once `design-workbench compile --project <dir>` completes, the repository owns a self-contained, version-controlled Design Environment. Subsequent coding agents should consume it directly without re-running co-design.

## Generated Artifact Map

| Path | Role | Editable Directly? |
| --- | --- | --- |
| `PRODUCT.md` | 30-second product intent, audience, references, real copy & stress states | Yes (human/agent prose) |
| `DESIGN.md` | Design direction narrative + deterministic token table inside `<!-- design-workbench:tokens:start/end -->` | Prose outside markers: Yes. Block inside markers: **No** (synced from JSON) |
| `.design-env/decisions.json` | Locked co-design choices (candidate, dials, 3D dials, rejects, notes) | Update via Studio or deliberate edit + re-compile |
| `.design-env/tokens.json` | Canonical W3C DTCG 2D design tokens | Generated from `decisions.json` |
| `.design-env/tokens.3d.json` | Canonical W3C-style 3D lighting/PBR/camera/budget tokens (when `3d` enabled) | Generated from `decisions.json` |
| `.design-env/generated/web/tokens.css` | CSS custom properties (Light, Dark, High-Contrast, Reduced-Motion) | **No** (regenerated) |
| `.design-env/generated/web/tailwind-theme.css` | Tailwind v4 `@theme` mapping | **No** (regenerated) |
| `.design-env/generated/apple/DesignTokens.swift` | SwiftUI semantic Colors, Dynamic Type Typography, Spacing, Radius, ReduceMotion helpers | **No** (regenerated) |
| `.design-env/generated/apple/Assets.xcassets/` | Universal Light / Dark / High-Contrast color sets | **No** (regenerated) |
| `.design-env/generated/3d/scene-tokens.ts` | Three.js / R3F typed lighting, PBR materials, camera, budgets, `prefersReducedMotion3D()` | **No** (regenerated) |
| `.design-env/generated/3d/RealitySceneTokens.swift` | RealityKit / SceneKit `PhysicallyBasedMaterial` specs, lighting, camera, frame budgets | **No** (regenerated) |
| `.design-env/allowlist.json` | Explicit documented lint waivers (`ruleId`, `path`, `reason`) | Yes (keep pruned) |
| `.agents/skills/<slug>-design/SKILL.md` | Compact project-specific skill loaded by downstream coding agents | Regenerated on compile |

## Downstream Agent Verification Loop
Before concluding any UI or 3D PR/task in a compiled repository:

```sh
design-workbench sync-check --project .
design-workbench lint --project .
```

- **Hard blocking errors (`exit 1`)** MUST be fixed before handoff (or explicitly justified in `.design-env/allowlist.json` if genuinely unavoidable).
- **Soft advisory warnings (`exit 0`)** highlight common AI slop tells for human judgment without breaking CI (pass `--strict-advisory` to promote them to errors).
- **Unused allowlist entries** are flagged automatically so stale waivers do not rot in the repo.

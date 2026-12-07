# 3D Anti-Slop Design Contract

When `platforms` includes `"3d"`, every proposed candidate and compiled 3D scene MUST honor these physical and performance invariants.

## 1. No Unmotivated 3D AI Slop
- **No dark-void neon blobs**: Do not default to pitch-black backgrounds with glowing purple/cyan floating spheres or gratuitous `<Bloom intensity={2.5} />`.
- **Restrained emissive accents**: Use emissive channels only for physically meaningful indicators (status LEDs, OLED readouts, active selection rings) with `emissiveIntensity <= 0.35`.
- **Real physical references**: Anchor every material preset in measurable PBR properties (`roughness`, `metalness`, `ior`, `envIntensity`, `clearcoat`).

## 2. Deterministic Lighting & Shadow Cap
- Define lighting exclusively via `.design-env/tokens.3d.json` (`sceneTokens.lighting` in Three.js/R3F or `RealitySceneTokens.Lighting` in RealityKit/SceneKit).
- **Hard cap**: At most **2 shadow-casting lights** (`maxShadowCastingLights <= 2`, default `1` key light). Fill and rim lights MUST keep `castShadow = false`.
- Never hardcode raw hex color literals (`0x...` or `"#..."`) inside 3D scene components or Swift RealityKit setup code.

## 3. Mandatory Reduced-Motion & Power Budget
- **Idle-zero rendering**: Default `idleFps` to `0` (render on pointer/state change) rather than spinning a 60fps loop on a static viewport.
- **Reduced motion fallback**: Any file containing `useFrame`, `requestAnimationFrame`, `Timer.publish`, or `CADisplayLink` MUST branch on `prefersReducedMotion3D()` / `prefers-reduced-motion` / `accessibilityReduceMotion` / `RealitySceneTokens.Budgets.shouldAnimateContinuously(reduceMotion:)` and fall back to a crisp static keyframe (`reducedMotionFallback: "static-keyframe"`).
- **Explicit scene budgets**: Respect `maxDrawCalls`, `maxTriangles`, and `maxTextureMemoryMb` from `tokens.3d.json`.

## 4. Cross-Platform Parity (Web 3D ↔ Apple 3D)
- Both `.design-env/generated/3d/scene-tokens.ts` (Three.js / React Three Fiber) and `.design-env/generated/3d/RealitySceneTokens.swift` (RealityKit / SceneKit) are generated from the exact same `.design-env/tokens.3d.json`.
- Never tweak colors, roughness, FOV, or lighting ratios in one platform file without re-compiling from `.design-env/decisions.json`.

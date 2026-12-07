import type {
  CandidateDirection,
  DecisionsSpec,
  Dial3DSettings,
  DialSettings,
  DtcgTokenLeaf,
  DtcgTokens,
  SemanticColorScheme,
  Tokens3D,
} from "../schema.js";

function clamp(n: number, min: number, max: number): number {
  return Math.max(min, Math.min(max, n));
}

function round(n: number, decimals = 2): number {
  const f = 10 ** decimals;
  return Math.round(n * f) / f;
}

export function hexToRgb(hex: string): [number, number, number] {
  const clean = hex.replace("#", "");
  const r = Number.parseInt(clean.slice(0, 2), 16);
  const g = Number.parseInt(clean.slice(2, 4), 16);
  const b = Number.parseInt(clean.slice(4, 6), 16);
  return [r, g, b];
}

export function rgbToHex(r: number, g: number, b: number): string {
  const toByte = (v: number) =>
    clamp(Math.round(v), 0, 255).toString(16).padStart(2, "0").toUpperCase();
  return `#${toByte(r)}${toByte(g)}${toByte(b)}`;
}

export function mixHex(hexA: string, hexB: string, weightB: number): string {
  const w = clamp(weightB, 0, 1);
  const [ar, ag, ab] = hexToRgb(hexA);
  const [br, bg, bb] = hexToRgb(hexB);
  return rgbToHex(
    ar + (br - ar) * w,
    ag + (bg - ag) * w,
    ab + (bb - ab) * w,
  );
}

function leaf<T>(value: T, type: string, description?: string): DtcgTokenLeaf<T> {
  return description
    ? { $value: value, $type: type, $description: description }
    : { $value: value, $type: type };
}

function applyDialAdjustmentsToScheme(
  base: SemanticColorScheme,
  dials: DialSettings,
  isDark: boolean,
): SemanticColorScheme {
  // Warmth shifts neutral surfaces subtly without distorting brand hues.
  const warmthDelta = (clamp(dials.warmth, 0, 100) - 50) / 50; // -1..+1
  const shiftStrength = Math.abs(warmthDelta) * 0.055;
  const targetTint =
    warmthDelta >= 0
      ? isDark
        ? "#29231D"
        : "#F7F3EC"
      : isDark
        ? "#111722"
        : "#EDF2F8";

  const borderFactor = clamp(dials.borderClarity, 0, 100) / 100;
  const adjustedBorder = mixHex(
    base.surface,
    base.borderStrong,
    0.22 + borderFactor * 0.56,
  );
  const adjustedBorderStrong = mixHex(
    base.borderStrong,
    base.textPrimary,
    borderFactor * 0.25,
  );

  return {
    canvas: mixHex(base.canvas, targetTint, shiftStrength),
    surface: mixHex(base.surface, targetTint, shiftStrength * 0.8),
    surfaceElevated: mixHex(base.surfaceElevated, targetTint, shiftStrength * 0.6),
    textPrimary: base.textPrimary.toUpperCase(),
    textSecondary: base.textSecondary.toUpperCase(),
    border: adjustedBorder,
    borderStrong: adjustedBorderStrong,
    accent: base.accent.toUpperCase(),
    accentForeground: base.accentForeground.toUpperCase(),
    danger: base.danger.toUpperCase(),
    success: base.success.toUpperCase(),
    warning: base.warning.toUpperCase(),
  };
}

function buildHighContrastScheme(
  adjusted: SemanticColorScheme,
  overrides: Partial<SemanticColorScheme> | undefined,
  isDark: boolean,
): SemanticColorScheme {
  const defaults: SemanticColorScheme = isDark
    ? {
        canvas: "#050608",
        surface: "#0E1014",
        surfaceElevated: "#181C22",
        textPrimary: "#FFFFFF",
        textSecondary: "#E2E6EC",
        border: "#8E96A4",
        borderStrong: "#FFFFFF",
        accent: mixHex(adjusted.accent, "#FFFFFF", 0.24),
        accentForeground: "#050608",
        danger: "#FF6B6B",
        success: "#4ADE80",
        warning: "#FACC15",
      }
    : {
        canvas: "#FFFFFF",
        surface: "#F5F6F8",
        surfaceElevated: "#FFFFFF",
        textPrimary: "#0A0A0B",
        textSecondary: "#272A30",
        border: "#4A4F59",
        borderStrong: "#0A0A0B",
        accent: mixHex(adjusted.accent, "#000000", 0.24),
        accentForeground: "#FFFFFF",
        danger: "#991B1B",
        success: "#14532D",
        warning: "#854D0E",
      };

  return {
    ...defaults,
    ...(overrides ?? {}),
  };
}

function schemeToDtcg(
  scheme: SemanticColorScheme,
): Record<keyof SemanticColorScheme, DtcgTokenLeaf<string>> {
  return {
    canvas: leaf(scheme.canvas.toUpperCase(), "color", "Primary application canvas background"),
    surface: leaf(scheme.surface.toUpperCase(), "color", "Standard panel and container surface"),
    surfaceElevated: leaf(scheme.surfaceElevated.toUpperCase(), "color", "Elevated popover or active surface"),
    textPrimary: leaf(scheme.textPrimary.toUpperCase(), "color", "Primary body and headline ink"),
    textSecondary: leaf(scheme.textSecondary.toUpperCase(), "color", "Muted labels, metadata, and helper copy"),
    border: leaf(scheme.border.toUpperCase(), "color", "Default divider and control border"),
    borderStrong: leaf(scheme.borderStrong.toUpperCase(), "color", "High-emphasis rule or active frame border"),
    accent: leaf(scheme.accent.toUpperCase(), "color", "Primary interactive emphasis color"),
    accentForeground: leaf(scheme.accentForeground.toUpperCase(), "color", "Ink rendered on top of accent fills"),
    danger: leaf(scheme.danger.toUpperCase(), "color", "Destructive action and error state color"),
    success: leaf(scheme.success.toUpperCase(), "color", "Healthy, active, or completed state color"),
    warning: leaf(scheme.warning.toUpperCase(), "color", "Caution or degraded signal state color"),
  };
}

export function resolveDtcgTokens(
  decisions: Pick<
    DecisionsSpec,
    "project" | "selectedCandidate" | "dials"
  >,
): DtcgTokens {
  const candidate: CandidateDirection = decisions.selectedCandidate;
  const dials = decisions.dials;

  const light = applyDialAdjustmentsToScheme(candidate.palette.light, dials, false);
  const dark = applyDialAdjustmentsToScheme(candidate.palette.dark, dials, true);
  const highContrastLight = buildHighContrastScheme(
    light,
    candidate.palette.highContrastLight,
    false,
  );
  const highContrastDark = buildHighContrastScheme(
    dark,
    candidate.palette.highContrastDark,
    true,
  );

  // Spacing derived from density dial (0 = spacious, 100 = dense)
  const densityScale = 1.25 - (clamp(dials.density, 0, 100) / 100) * 0.45; // 1.25 -> 0.80
  const px = (base: number) => `${Math.max(2, Math.round(base * densityScale))}px`;

  // Radii derived from roundness dial (0 = sharp architectural, 100 = soft pill)
  const rFactor = clamp(dials.roundness, 0, 100) / 100;
  const radiusSm = `${Math.round(rFactor * 8)}px`;
  const radiusMd = `${Math.round(rFactor * 14)}px`;
  const radiusLg = `${Math.round(rFactor * 22)}px`;

  // Border widths derived from borderClarity dial
  const bFactor = clamp(dials.borderClarity, 0, 100) / 100;
  const borderWidth = bFactor >= 0.7 ? "1.5px" : "1px";
  const strongWidth = bFactor >= 0.5 ? "2px" : "1.5px";

  // Motion derived from motion dial (0 = immediate crisp, 100 = tactile spring)
  const mFactor = clamp(dials.motion, 0, 100) / 100;
  const fastMs = Math.round(70 + mFactor * 90);
  const baseMs = Math.round(120 + mFactor * 160);
  const slowMs = Math.round(200 + mFactor * 240);
  const easing =
    mFactor < 0.35
      ? "cubic-bezier(0.2, 0, 0, 1)"
      : mFactor < 0.7
        ? "cubic-bezier(0.22, 1, 0.36, 1)"
        : "cubic-bezier(0.34, 1.35, 0.64, 1)";
  const springResponse = round(0.18 + mFactor * 0.28, 2);
  const springDamping = round(0.95 - mFactor * 0.25, 2);

  // Type scale derived from baseSizePx & scaleRatio
  const base = candidate.typography.baseSizePx;
  const ratio = candidate.typography.scaleRatio;
  const captionPx = Math.max(11, Math.round(base / Math.sqrt(ratio)));
  const calloutPx = Math.round(base * Math.pow(ratio, 0.5));
  const headlinePx = Math.round(base * ratio);
  const titlePx = Math.round(base * ratio * ratio);
  const displayPx = Math.round(base * ratio * ratio * ratio);

  return {
    $schema: "https://tr.designtokens.org/format/",
    meta: {
      project: decisions.project.name,
      slug: decisions.project.slug,
      directionId: candidate.id,
      directionName: candidate.name,
      platforms: decisions.project.platforms,
    },
    color: {
      light: schemeToDtcg(light),
      dark: schemeToDtcg(dark),
      highContrastLight: schemeToDtcg(highContrastLight),
      highContrastDark: schemeToDtcg(highContrastDark),
    },
    typography: {
      fontFamily: {
        display: leaf(candidate.typography.displayFont, "fontFamily"),
        body: leaf(candidate.typography.bodyFont, "fontFamily"),
        mono: leaf(candidate.typography.monoFont, "fontFamily"),
      },
      appleDesign: leaf(
        candidate.typography.appleFontDesign,
        "other",
        "SwiftUI Font.Design mapping",
      ),
      size: {
        caption: leaf(`${captionPx}px`, "dimension"),
        body: leaf(`${base}px`, "dimension"),
        callout: leaf(`${calloutPx}px`, "dimension"),
        headline: leaf(`${headlinePx}px`, "dimension"),
        title: leaf(`${titlePx}px`, "dimension"),
        display: leaf(`${displayPx}px`, "dimension"),
      },
      lineHeight: {
        tight: leaf(1.18, "number"),
        normal: leaf(1.48, "number"),
        relaxed: leaf(1.65, "number"),
      },
    },
    spacing: {
      xs: leaf(px(4), "dimension"),
      sm: leaf(px(8), "dimension"),
      md: leaf(px(14), "dimension"),
      lg: leaf(px(20), "dimension"),
      xl: leaf(px(28), "dimension"),
      xxl: leaf(px(40), "dimension"),
      panelPadding: leaf(px(18), "dimension"),
      rowGap: leaf(px(10), "dimension"),
    },
    radius: {
      none: leaf("0px", "dimension"),
      sm: leaf(radiusSm, "dimension"),
      md: leaf(radiusMd, "dimension"),
      lg: leaf(radiusLg, "dimension"),
      pill: leaf("999px", "dimension"),
    },
    border: {
      width: leaf(borderWidth, "dimension"),
      strongWidth: leaf(strongWidth, "dimension"),
      focusRingWidth: leaf("2px", "dimension"),
    },
    motion: {
      durationFast: leaf(`${fastMs}ms`, "duration"),
      durationBase: leaf(`${baseMs}ms`, "duration"),
      durationSlow: leaf(`${slowMs}ms`, "duration"),
      easing: leaf(easing, "cubicBezier"),
      springResponse: leaf(springResponse, "number", "SwiftUI spring response (seconds)"),
      springDamping: leaf(springDamping, "number", "SwiftUI spring dampingFraction"),
      reducedMotionPolicy: leaf(
        "respect-system-instant-fade",
        "other",
        "Mandatory non-spatial fallback when prefers-reduced-motion or accessibilityReduceMotion is enabled",
      ),
    },
  };
}

export function resolveTokens3D(
  decisions: Pick<
    DecisionsSpec,
    "project" | "selectedCandidate" | "dials3D"
  >,
): Tokens3D | null {
  if (!decisions.project.platforms.includes("3d")) {
    return null;
  }
  const d3: Dial3DSettings | undefined =
    decisions.dials3D ?? decisions.selectedCandidate.default3D;
  if (!d3) {
    return null;
  }

  // Lighting presets grounded in physical photographic/studio rigs (maxShadowCastingLights <= 2)
  const lightingPresets: Record<
    Dial3DSettings["lightingMood"],
    {
      ambient: number;
      envMap: number;
      key: { color: string; intensity: number; pos: [number, number, number] };
      fill: { color: string; intensity: number; pos: [number, number, number] };
      rim: { color: string; intensity: number; pos: [number, number, number] };
    }
  > = {
    "studio-softbox": {
      ambient: 0.42,
      envMap: 0.9,
      key: { color: "#FFF8F0", intensity: 1.85, pos: [4.5, 6.0, 5.2] },
      fill: { color: "#DCE8F7", intensity: 0.78, pos: [-5.0, 3.2, 3.5] },
      rim: { color: "#EEF2F7", intensity: 0.65, pos: [-2.5, 4.5, -5.5] },
    },
    "natural-daylight": {
      ambient: 0.55,
      envMap: 1.05,
      key: { color: "#FFFDF6", intensity: 2.1, pos: [6.0, 8.5, 4.0] },
      fill: { color: "#CBE0F5", intensity: 0.9, pos: [-4.5, 4.0, 4.5] },
      rim: { color: "#F6EFE4", intensity: 0.45, pos: [0.0, 3.5, -6.0] },
    },
    "high-key-minimal": {
      ambient: 0.72,
      envMap: 0.8,
      key: { color: "#FFFFFF", intensity: 1.55, pos: [3.5, 7.0, 4.5] },
      fill: { color: "#F2F5FA", intensity: 1.05, pos: [-4.0, 5.0, 4.0] },
      rim: { color: "#E8ECF2", intensity: 0.4, pos: [0.0, 4.0, -5.0] },
    },
    "dramatic-rim": {
      ambient: 0.24,
      envMap: 0.65,
      key: { color: "#F5EDE4", intensity: 2.15, pos: [5.5, 4.5, 3.8] },
      fill: { color: "#8BA3BF", intensity: 0.42, pos: [-5.2, 2.2, 3.0] },
      rim: { color: "#D6E4F0", intensity: 1.35, pos: [-3.0, 4.8, -5.2] },
    },
  };

  const materialPresets: Record<
    Dial3DSettings["materialFeel"],
    {
      roughness: number;
      metalness: number;
      ior: number;
      envIntensity: number;
      transmission: number;
      clearcoat: number;
      wireframe: boolean;
      secondaryRoughness: number;
      secondaryMetalness: number;
    }
  > = {
    "matte-ceramic": {
      roughness: 0.72,
      metalness: 0.04,
      ior: 1.5,
      envIntensity: 0.75,
      transmission: 0.0,
      clearcoat: 0.12,
      wireframe: false,
      secondaryRoughness: 0.52,
      secondaryMetalness: 0.15,
    },
    "brushed-metal": {
      roughness: 0.28,
      metalness: 0.88,
      ior: 1.5,
      envIntensity: 1.15,
      transmission: 0.0,
      clearcoat: 0.08,
      wireframe: false,
      secondaryRoughness: 0.44,
      secondaryMetalness: 0.65,
    },
    "translucent-glass": {
      roughness: 0.14,
      metalness: 0.02,
      ior: 1.52,
      envIntensity: 1.2,
      transmission: 0.76,
      clearcoat: 0.6,
      wireframe: false,
      secondaryRoughness: 0.36,
      secondaryMetalness: 0.4,
    },
    "cad-clay-wire": {
      roughness: 0.86,
      metalness: 0.0,
      ior: 1.45,
      envIntensity: 0.45,
      transmission: 0.0,
      clearcoat: 0.0,
      wireframe: true,
      secondaryRoughness: 0.82,
      secondaryMetalness: 0.0,
    },
  };

  const cameraPresets: Record<
    Dial3DSettings["cameraPerspective"],
    {
      projection: "perspective" | "orthographic";
      fovDeg: number;
      near: number;
      far: number;
      position: [number, number, number];
      target: [number, number, number];
    }
  > = {
    "isometric-precision": {
      projection: "orthographic",
      fovDeg: 28,
      near: 0.1,
      far: 120,
      position: [6.4, 5.4, 6.4],
      target: [0, 0.2, 0],
    },
    "product-hero": {
      projection: "perspective",
      fovDeg: 36,
      near: 0.1,
      far: 100,
      position: [4.2, 3.1, 5.4],
      target: [0, 0.25, 0],
    },
    "spatial-perspective": {
      projection: "perspective",
      fovDeg: 46,
      near: 0.1,
      far: 160,
      position: [3.8, 2.4, 6.0],
      target: [0, 0.35, 0],
    },
  };

  const budgetPresets: Record<
    Dial3DSettings["motionBudget"],
    {
      targetFps: number;
      idleFps: number;
      maxDrawCalls: number;
      maxTriangles: number;
      maxTextureMemoryMb: number;
      reducedMotionFallback: "static-keyframe" | "instant-snap";
    }
  > = {
    "static-low-power": {
      targetFps: 30,
      idleFps: 0,
      maxDrawCalls: 32,
      maxTriangles: 45000,
      maxTextureMemoryMb: 48,
      reducedMotionFallback: "static-keyframe",
    },
    "interactive-60fps-fallback": {
      targetFps: 60,
      idleFps: 0,
      maxDrawCalls: 64,
      maxTriangles: 95000,
      maxTextureMemoryMb: 96,
      reducedMotionFallback: "static-keyframe",
    },
  };

  const lp = lightingPresets[d3.lightingMood];
  const mp = materialPresets[d3.materialFeel];
  const cp = cameraPresets[d3.cameraPerspective];
  const bp = budgetPresets[d3.motionBudget];

  const primaryHex = d3.baseMaterialColor.toUpperCase();
  const secondaryHex = mixHex(primaryHex, "#1F242B", 0.38);
  const accentHex = d3.accentMaterialColor.toUpperCase();
  const groundHex = mixHex(d3.backdropLight, "#9AA3AE", 0.18);

  return {
    $schema: "https://tr.designtokens.org/format/",
    meta: {
      project: decisions.project.name,
      slug: decisions.project.slug,
      directionId: decisions.selectedCandidate.id,
      lightingMood: d3.lightingMood,
      materialFeel: d3.materialFeel,
      cameraPerspective: d3.cameraPerspective,
      motionBudget: d3.motionBudget,
    },
    lighting: {
      ambientIntensity: leaf(lp.ambient, "number"),
      envMapIntensity: leaf(lp.envMap, "number"),
      maxShadowCastingLights: leaf(1, "number", "Hard cap <= 2 shadow-casting lights"),
      key: {
        color: leaf(lp.key.color, "color"),
        intensity: leaf(lp.key.intensity, "number"),
        position: leaf(lp.key.pos, "other"),
        castShadow: leaf(true, "boolean"),
      },
      fill: {
        color: leaf(lp.fill.color, "color"),
        intensity: leaf(lp.fill.intensity, "number"),
        position: leaf(lp.fill.pos, "other"),
        castShadow: leaf(false, "boolean"),
      },
      rim: {
        color: leaf(lp.rim.color, "color"),
        intensity: leaf(lp.rim.intensity, "number"),
        position: leaf(lp.rim.pos, "other"),
        castShadow: leaf(false, "boolean"),
      },
    },
    materials: {
      primary: {
        color: leaf(primaryHex, "color"),
        roughness: leaf(mp.roughness, "number"),
        metalness: leaf(mp.metalness, "number"),
        ior: leaf(mp.ior, "number"),
        envIntensity: leaf(mp.envIntensity, "number"),
        transmission: leaf(mp.transmission, "number"),
        clearcoat: leaf(mp.clearcoat, "number"),
        wireframe: leaf(mp.wireframe, "boolean"),
        emissive: leaf("#000000", "color"),
        emissiveIntensity: leaf(0, "number"),
      },
      secondary: {
        color: leaf(secondaryHex, "color"),
        roughness: leaf(mp.secondaryRoughness, "number"),
        metalness: leaf(mp.secondaryMetalness, "number"),
        ior: leaf(1.5, "number"),
        envIntensity: leaf(round(mp.envIntensity * 0.85, 2), "number"),
        transmission: leaf(0, "number"),
        clearcoat: leaf(0.05, "number"),
        wireframe: leaf(false, "boolean"),
        emissive: leaf("#000000", "color"),
        emissiveIntensity: leaf(0, "number"),
      },
      accent: {
        color: leaf(accentHex, "color"),
        roughness: leaf(clamp(mp.roughness - 0.14, 0.15, 0.75), "number"),
        metalness: leaf(clamp(mp.metalness + 0.1, 0, 0.9), "number"),
        ior: leaf(1.5, "number"),
        envIntensity: leaf(mp.envIntensity, "number"),
        transmission: leaf(0, "number"),
        clearcoat: leaf(0.2, "number"),
        wireframe: leaf(false, "boolean"),
        emissive: leaf(accentHex, "color"),
        emissiveIntensity: leaf(0.18, "number", "Restrained physical indicator glow (never > 0.35)"),
      },
      ground: {
        color: leaf(groundHex, "color"),
        roughness: leaf(0.92, "number"),
        metalness: leaf(0.0, "number"),
        ior: leaf(1.45, "number"),
        envIntensity: leaf(0.35, "number"),
        transmission: leaf(0, "number"),
        clearcoat: leaf(0, "number"),
        wireframe: leaf(false, "boolean"),
        emissive: leaf("#000000", "color"),
        emissiveIntensity: leaf(0, "number"),
      },
    },
    camera: {
      projection: leaf(cp.projection, "other"),
      fovDeg: leaf(cp.fovDeg, "number"),
      near: leaf(cp.near, "number"),
      far: leaf(cp.far, "number"),
      position: leaf(cp.position, "other"),
      target: leaf(cp.target, "other"),
    },
    environment: {
      backdropLight: leaf(d3.backdropLight.toUpperCase(), "color"),
      backdropDark: leaf(d3.backdropDark.toUpperCase(), "color"),
      fogEnabled: leaf(d3.lightingMood === "dramatic-rim" || d3.cameraPerspective === "spatial-perspective", "boolean"),
      fogNear: leaf(12, "number"),
      fogFar: leaf(42, "number"),
      groundGridVisible: leaf(d3.materialFeel === "cad-clay-wire" || d3.cameraPerspective === "isometric-precision", "boolean"),
    },
    budgets: {
      targetFps: leaf(bp.targetFps, "number"),
      idleFps: leaf(bp.idleFps, "number", "Render on demand (0 FPS when idle) to protect battery"),
      maxDrawCalls: leaf(bp.maxDrawCalls, "number"),
      maxTriangles: leaf(bp.maxTriangles, "number"),
      maxTextureMemoryMb: leaf(bp.maxTextureMemoryMb, "number"),
      reducedMotionFallback: leaf(bp.reducedMotionFallback, "other"),
    },
  };
}

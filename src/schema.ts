export type PlatformTarget = "web" | "apple" | "3d";

export type AppleFontDesign = "default" | "rounded" | "monospaced" | "serif";

export type LightingMood =
  | "studio-softbox"
  | "natural-daylight"
  | "high-key-minimal"
  | "dramatic-rim";

export type MaterialFeel =
  | "matte-ceramic"
  | "brushed-metal"
  | "translucent-glass"
  | "cad-clay-wire";

export type CameraPerspective =
  | "isometric-precision"
  | "product-hero"
  | "spatial-perspective";

export type MotionBudget3D =
  | "static-low-power"
  | "interactive-60fps-fallback";

export interface SemanticColorScheme {
  canvas: string;
  surface: string;
  surfaceElevated: string;
  textPrimary: string;
  textSecondary: string;
  border: string;
  borderStrong: string;
  accent: string;
  accentForeground: string;
  danger: string;
  success: string;
  warning: string;
}

export interface DialSettings {
  /** 0 = spacious, 100 = dense */
  density: number;
  /** 0 = crisp/cool precision, 100 = warm/soft */
  warmth: number;
  /** 0 = soft tonal separation, 100 = crisp explicit rules */
  borderClarity: number;
  /** 0 = crisp corners, 100 = rounded tactile */
  roundness: number;
  /** 0 = immediate/crisp, 100 = spring physics */
  motion: number;
}

export interface Dial3DSettings {
  lightingMood: LightingMood;
  materialFeel: MaterialFeel;
  cameraPerspective: CameraPerspective;
  motionBudget: MotionBudget3D;
  baseMaterialColor: string;
  accentMaterialColor: string;
  backdropLight: string;
  backdropDark: string;
}

export interface TypographySpec {
  displayFont: string;
  bodyFont: string;
  monoFont: string;
  appleFontDesign: AppleFontDesign;
  baseSizePx: number;
  scaleRatio: number;
}

export interface CandidateDirection {
  id: string;
  name: string;
  tagline: string;
  rationale: string;
  referenceMetaphor: string;
  palette: {
    light: SemanticColorScheme;
    dark: SemanticColorScheme;
    highContrastLight?: Partial<SemanticColorScheme>;
    highContrastDark?: Partial<SemanticColorScheme>;
  };
  typography: TypographySpec;
  defaultDials: DialSettings;
  default3D?: Dial3DSettings;
  appleNotes?: string;
  sceneNotes?: string;
}

export interface RealServiceContent {
  appTitle: string;
  primaryAction: string;
  secondaryAction: string;
  navItems: string[];
  metrics: Array<{
    label: string;
    value: string;
    delta?: string;
  }>;
  workspaceTitle: string;
  workspaceItems: Array<{
    title: string;
    subtitle: string;
    status: string;
    meta: string;
  }>;
  longStringSample: string;
  emptyState: {
    title: string;
    body: string;
    action: string;
  };
  errorState: {
    title: string;
    body: string;
    retryLabel: string;
  };
  sceneSubject?: {
    name: string;
    caption: string;
    presetKind: "hardware-synth" | "spatial-instrument" | "architectural-object";
  };
}

export interface SessionProjectInfo {
  name: string;
  slug: string;
  oneLiner: string;
  audience: string;
  platforms: PlatformTarget[];
  references: string[];
  constraints: string[];
}

export interface SessionDraftSpec {
  id: string;
  label: string;
  /** Project-relative path to an HTML file or static bundle directory */
  path: string;
  /** Optional candidate ID associated with this draft */
  candidateId?: string;
  /** Optional entry HTML relative path when `path` points to a directory */
  entryPoint?: string;
}

export interface SessionSpec {
  version: 1;
  round: number;
  project: SessionProjectInfo;
  realContent: RealServiceContent;
  candidates: CandidateDirection[];
  drafts?: SessionDraftSpec[];
}

export type FeedbackDecisionIntent = "revise" | "reject" | "hold";

export interface FeedbackSpec {
  version: 1;
  round: number;
  timestamp: string;
  selectedCandidateId: string;
  dials: DialSettings;
  dials3D?: Dial3DSettings;
  rejectedPatterns: string[];
  notes: string;
  decision?: FeedbackDecisionIntent;
}

export interface DecisionsSpec {
  version: 1;
  lockedAt: string;
  project: SessionProjectInfo;
  selectedCandidate: CandidateDirection;
  dials: DialSettings;
  dials3D?: Dial3DSettings;
  rejectedPatterns: string[];
  notes: string;
  realContent: RealServiceContent;
}

export interface DtcgTokenLeaf<T = string | number> {
  $value: T;
  $type: string;
  $description?: string;
}

export interface DtcgTokens {
  $schema?: string;
  meta: {
    project: string;
    slug: string;
    directionId: string;
    directionName: string;
    platforms: PlatformTarget[];
  };
  color: {
    light: Record<keyof SemanticColorScheme, DtcgTokenLeaf<string>>;
    dark: Record<keyof SemanticColorScheme, DtcgTokenLeaf<string>>;
    highContrastLight: Record<keyof SemanticColorScheme, DtcgTokenLeaf<string>>;
    highContrastDark: Record<keyof SemanticColorScheme, DtcgTokenLeaf<string>>;
  };
  typography: {
    fontFamily: {
      display: DtcgTokenLeaf<string>;
      body: DtcgTokenLeaf<string>;
      mono: DtcgTokenLeaf<string>;
    };
    appleDesign: DtcgTokenLeaf<AppleFontDesign>;
    size: {
      caption: DtcgTokenLeaf<string>;
      body: DtcgTokenLeaf<string>;
      callout: DtcgTokenLeaf<string>;
      headline: DtcgTokenLeaf<string>;
      title: DtcgTokenLeaf<string>;
      display: DtcgTokenLeaf<string>;
    };
    lineHeight: {
      tight: DtcgTokenLeaf<number>;
      normal: DtcgTokenLeaf<number>;
      relaxed: DtcgTokenLeaf<number>;
    };
  };
  spacing: {
    xs: DtcgTokenLeaf<string>;
    sm: DtcgTokenLeaf<string>;
    md: DtcgTokenLeaf<string>;
    lg: DtcgTokenLeaf<string>;
    xl: DtcgTokenLeaf<string>;
    xxl: DtcgTokenLeaf<string>;
    panelPadding: DtcgTokenLeaf<string>;
    rowGap: DtcgTokenLeaf<string>;
  };
  radius: {
    none: DtcgTokenLeaf<string>;
    sm: DtcgTokenLeaf<string>;
    md: DtcgTokenLeaf<string>;
    lg: DtcgTokenLeaf<string>;
    pill: DtcgTokenLeaf<string>;
  };
  border: {
    width: DtcgTokenLeaf<string>;
    strongWidth: DtcgTokenLeaf<string>;
    focusRingWidth: DtcgTokenLeaf<string>;
  };
  motion: {
    durationFast: DtcgTokenLeaf<string>;
    durationBase: DtcgTokenLeaf<string>;
    durationSlow: DtcgTokenLeaf<string>;
    easing: DtcgTokenLeaf<string>;
    springResponse: DtcgTokenLeaf<number>;
    springDamping: DtcgTokenLeaf<number>;
    reducedMotionPolicy: DtcgTokenLeaf<string>;
  };
}

export interface PbrMaterialToken {
  color: DtcgTokenLeaf<string>;
  roughness: DtcgTokenLeaf<number>;
  metalness: DtcgTokenLeaf<number>;
  ior: DtcgTokenLeaf<number>;
  envIntensity: DtcgTokenLeaf<number>;
  transmission: DtcgTokenLeaf<number>;
  clearcoat: DtcgTokenLeaf<number>;
  wireframe: DtcgTokenLeaf<boolean>;
  emissive: DtcgTokenLeaf<string>;
  emissiveIntensity: DtcgTokenLeaf<number>;
}

export interface LightRigToken {
  color: DtcgTokenLeaf<string>;
  intensity: DtcgTokenLeaf<number>;
  position: DtcgTokenLeaf<[number, number, number]>;
  castShadow: DtcgTokenLeaf<boolean>;
}

export interface Tokens3D {
  $schema?: string;
  meta: {
    project: string;
    slug: string;
    directionId: string;
    lightingMood: LightingMood;
    materialFeel: MaterialFeel;
    cameraPerspective: CameraPerspective;
    motionBudget: MotionBudget3D;
  };
  lighting: {
    ambientIntensity: DtcgTokenLeaf<number>;
    envMapIntensity: DtcgTokenLeaf<number>;
    maxShadowCastingLights: DtcgTokenLeaf<number>;
    key: LightRigToken;
    fill: LightRigToken;
    rim: LightRigToken;
  };
  materials: {
    primary: PbrMaterialToken;
    secondary: PbrMaterialToken;
    accent: PbrMaterialToken;
    ground: PbrMaterialToken;
  };
  camera: {
    projection: DtcgTokenLeaf<"perspective" | "orthographic">;
    fovDeg: DtcgTokenLeaf<number>;
    near: DtcgTokenLeaf<number>;
    far: DtcgTokenLeaf<number>;
    position: DtcgTokenLeaf<[number, number, number]>;
    target: DtcgTokenLeaf<[number, number, number]>;
  };
  environment: {
    backdropLight: DtcgTokenLeaf<string>;
    backdropDark: DtcgTokenLeaf<string>;
    fogEnabled: DtcgTokenLeaf<boolean>;
    fogNear: DtcgTokenLeaf<number>;
    fogFar: DtcgTokenLeaf<number>;
    groundGridVisible: DtcgTokenLeaf<boolean>;
  };
  budgets: {
    targetFps: DtcgTokenLeaf<number>;
    idleFps: DtcgTokenLeaf<number>;
    maxDrawCalls: DtcgTokenLeaf<number>;
    maxTriangles: DtcgTokenLeaf<number>;
    maxTextureMemoryMb: DtcgTokenLeaf<number>;
    reducedMotionFallback: DtcgTokenLeaf<"static-keyframe" | "instant-snap">;
  };
}

export interface AllowlistEntry {
  ruleId: string;
  path: string;
  reason: string;
}

export interface AllowlistSpec {
  version: 1;
  entries: AllowlistEntry[];
}

export type ValidationResult<T> =
  | { ok: true; value: T }
  | { ok: false; errors: string[] };

const HEX_COLOR_RE = /^#[0-9a-fA-F]{6}$/;
const SLUG_RE = /^[a-z0-9]+(?:-[a-z0-9]+)*$/;
const PLATFORMS: ReadonlySet<string> = new Set(["web", "apple", "3d"]);
const APPLE_FONT_DESIGNS: ReadonlySet<string> = new Set([
  "default",
  "rounded",
  "monospaced",
  "serif",
]);
const LIGHTING_MOODS: ReadonlySet<string> = new Set([
  "studio-softbox",
  "natural-daylight",
  "high-key-minimal",
  "dramatic-rim",
]);
const MATERIAL_FEELS: ReadonlySet<string> = new Set([
  "matte-ceramic",
  "brushed-metal",
  "translucent-glass",
  "cad-clay-wire",
]);
const CAMERA_PERSPECTIVES: ReadonlySet<string> = new Set([
  "isometric-precision",
  "product-hero",
  "spatial-perspective",
]);
const MOTION_BUDGETS: ReadonlySet<string> = new Set([
  "static-low-power",
  "interactive-60fps-fallback",
]);
const SCENE_PRESETS: ReadonlySet<string> = new Set([
  "hardware-synth",
  "spatial-instrument",
  "architectural-object",
]);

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

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function checkNonEmptyString(
  val: unknown,
  path: string,
  errors: string[],
): void {
  if (typeof val !== "string" || val.trim().length === 0) {
    errors.push(`${path} must be a non-empty string`);
  }
}

function checkHexColor(val: unknown, path: string, errors: string[]): void {
  if (typeof val !== "string" || !HEX_COLOR_RE.test(val)) {
    errors.push(`${path} must be a 6-digit hex color (#RRGGBB)`);
  }
}

function checkNumberRange(
  val: unknown,
  min: number,
  max: number,
  path: string,
  errors: string[],
): void {
  if (typeof val !== "number" || Number.isNaN(val) || val < min || val > max) {
    errors.push(`${path} must be a number between ${min} and ${max}`);
  }
}

function checkStringArray(
  val: unknown,
  path: string,
  errors: string[],
  minLen = 0,
): void {
  if (!Array.isArray(val)) {
    errors.push(`${path} must be an array of strings`);
    return;
  }
  if (val.length < minLen) {
    errors.push(`${path} must contain at least ${minLen} item(s)`);
  }
  val.forEach((item, idx) => {
    if (typeof item !== "string" || item.trim().length === 0) {
      errors.push(`${path}[${idx}] must be a non-empty string`);
    }
  });
}

function validateColorScheme(
  val: unknown,
  path: string,
  errors: string[],
  partial = false,
): void {
  if (!isRecord(val)) {
    errors.push(`${path} must be an object`);
    return;
  }
  for (const key of COLOR_KEYS) {
    if (val[key] === undefined) {
      if (!partial) {
        errors.push(`${path}.${key} is required`);
      }
    } else {
      checkHexColor(val[key], `${path}.${key}`, errors);
    }
  }
}

function validateDials(val: unknown, path: string, errors: string[]): void {
  if (!isRecord(val)) {
    errors.push(`${path} must be an object`);
    return;
  }
  checkNumberRange(val.density, 0, 100, `${path}.density`, errors);
  checkNumberRange(val.warmth, 0, 100, `${path}.warmth`, errors);
  checkNumberRange(val.borderClarity, 0, 100, `${path}.borderClarity`, errors);
  checkNumberRange(val.roundness, 0, 100, `${path}.roundness`, errors);
  checkNumberRange(val.motion, 0, 100, `${path}.motion`, errors);
}

function validateDials3D(val: unknown, path: string, errors: string[]): void {
  if (!isRecord(val)) {
    errors.push(`${path} must be an object`);
    return;
  }
  if (
    typeof val.lightingMood !== "string" ||
    !LIGHTING_MOODS.has(val.lightingMood)
  ) {
    errors.push(`${path}.lightingMood is invalid`);
  }
  if (
    typeof val.materialFeel !== "string" ||
    !MATERIAL_FEELS.has(val.materialFeel)
  ) {
    errors.push(`${path}.materialFeel is invalid`);
  }
  if (
    typeof val.cameraPerspective !== "string" ||
    !CAMERA_PERSPECTIVES.has(val.cameraPerspective)
  ) {
    errors.push(`${path}.cameraPerspective is invalid`);
  }
  if (
    typeof val.motionBudget !== "string" ||
    !MOTION_BUDGETS.has(val.motionBudget)
  ) {
    errors.push(`${path}.motionBudget is invalid`);
  }
  checkHexColor(val.baseMaterialColor, `${path}.baseMaterialColor`, errors);
  checkHexColor(val.accentMaterialColor, `${path}.accentMaterialColor`, errors);
  checkHexColor(val.backdropLight, `${path}.backdropLight`, errors);
  checkHexColor(val.backdropDark, `${path}.backdropDark`, errors);
}

function validateProjectInfo(
  val: unknown,
  path: string,
  errors: string[],
): boolean {
  if (!isRecord(val)) {
    errors.push(`${path} must be an object`);
    return false;
  }
  checkNonEmptyString(val.name, `${path}.name`, errors);
  if (typeof val.slug !== "string" || !SLUG_RE.test(val.slug)) {
    errors.push(`${path}.slug must be kebab-case (e.g. harmonic-field)`);
  }
  checkNonEmptyString(val.oneLiner, `${path}.oneLiner`, errors);
  checkNonEmptyString(val.audience, `${path}.audience`, errors);

  let has3d = false;
  if (!Array.isArray(val.platforms) || val.platforms.length === 0) {
    errors.push(`${path}.platforms must be a non-empty array`);
  } else {
    val.platforms.forEach((p, i) => {
      if (typeof p !== "string" || !PLATFORMS.has(p)) {
        errors.push(`${path}.platforms[${i}] must be one of web, apple, 3d`);
      } else if (p === "3d") {
        has3d = true;
      }
    });
  }
  checkStringArray(val.references, `${path}.references`, errors, 0);
  checkStringArray(val.constraints, `${path}.constraints`, errors, 0);
  return has3d;
}

function validateRealContent(
  val: unknown,
  path: string,
  errors: string[],
): void {
  if (!isRecord(val)) {
    errors.push(`${path} must be an object`);
    return;
  }
  checkNonEmptyString(val.appTitle, `${path}.appTitle`, errors);
  checkNonEmptyString(val.primaryAction, `${path}.primaryAction`, errors);
  checkNonEmptyString(val.secondaryAction, `${path}.secondaryAction`, errors);
  checkStringArray(val.navItems, `${path}.navItems`, errors, 1);

  if (!Array.isArray(val.metrics) || val.metrics.length === 0) {
    errors.push(`${path}.metrics must be a non-empty array`);
  } else {
    val.metrics.forEach((m, i) => {
      if (!isRecord(m)) {
        errors.push(`${path}.metrics[${i}] must be an object`);
        return;
      }
      checkNonEmptyString(m.label, `${path}.metrics[${i}].label`, errors);
      checkNonEmptyString(m.value, `${path}.metrics[${i}].value`, errors);
      if (m.delta !== undefined && typeof m.delta !== "string") {
        errors.push(`${path}.metrics[${i}].delta must be a string`);
      }
    });
  }

  checkNonEmptyString(val.workspaceTitle, `${path}.workspaceTitle`, errors);
  if (!Array.isArray(val.workspaceItems) || val.workspaceItems.length === 0) {
    errors.push(`${path}.workspaceItems must be a non-empty array`);
  } else {
    val.workspaceItems.forEach((item, i) => {
      if (!isRecord(item)) {
        errors.push(`${path}.workspaceItems[${i}] must be an object`);
        return;
      }
      checkNonEmptyString(
        item.title,
        `${path}.workspaceItems[${i}].title`,
        errors,
      );
      checkNonEmptyString(
        item.subtitle,
        `${path}.workspaceItems[${i}].subtitle`,
        errors,
      );
      checkNonEmptyString(
        item.status,
        `${path}.workspaceItems[${i}].status`,
        errors,
      );
      checkNonEmptyString(
        item.meta,
        `${path}.workspaceItems[${i}].meta`,
        errors,
      );
    });
  }

  checkNonEmptyString(val.longStringSample, `${path}.longStringSample`, errors);

  if (!isRecord(val.emptyState)) {
    errors.push(`${path}.emptyState must be an object`);
  } else {
    checkNonEmptyString(val.emptyState.title, `${path}.emptyState.title`, errors);
    checkNonEmptyString(val.emptyState.body, `${path}.emptyState.body`, errors);
    checkNonEmptyString(
      val.emptyState.action,
      `${path}.emptyState.action`,
      errors,
    );
  }

  if (!isRecord(val.errorState)) {
    errors.push(`${path}.errorState must be an object`);
  } else {
    checkNonEmptyString(val.errorState.title, `${path}.errorState.title`, errors);
    checkNonEmptyString(val.errorState.body, `${path}.errorState.body`, errors);
    checkNonEmptyString(
      val.errorState.retryLabel,
      `${path}.errorState.retryLabel`,
      errors,
    );
  }

  if (val.sceneSubject !== undefined) {
    if (!isRecord(val.sceneSubject)) {
      errors.push(`${path}.sceneSubject must be an object`);
    } else {
      checkNonEmptyString(
        val.sceneSubject.name,
        `${path}.sceneSubject.name`,
        errors,
      );
      checkNonEmptyString(
        val.sceneSubject.caption,
        `${path}.sceneSubject.caption`,
        errors,
      );
      if (
        typeof val.sceneSubject.presetKind !== "string" ||
        !SCENE_PRESETS.has(val.sceneSubject.presetKind)
      ) {
        errors.push(`${path}.sceneSubject.presetKind is invalid`);
      }
    }
  }
}

function validateCandidate(
  val: unknown,
  path: string,
  has3d: boolean,
  errors: string[],
): void {
  if (!isRecord(val)) {
    errors.push(`${path} must be an object`);
    return;
  }
  checkNonEmptyString(val.id, `${path}.id`, errors);
  checkNonEmptyString(val.name, `${path}.name`, errors);
  checkNonEmptyString(val.tagline, `${path}.tagline`, errors);
  checkNonEmptyString(val.rationale, `${path}.rationale`, errors);
  checkNonEmptyString(val.referenceMetaphor, `${path}.referenceMetaphor`, errors);

  if (!isRecord(val.palette)) {
    errors.push(`${path}.palette must be an object`);
  } else {
    validateColorScheme(val.palette.light, `${path}.palette.light`, errors);
    validateColorScheme(val.palette.dark, `${path}.palette.dark`, errors);
    if (val.palette.highContrastLight !== undefined) {
      validateColorScheme(
        val.palette.highContrastLight,
        `${path}.palette.highContrastLight`,
        errors,
        true,
      );
    }
    if (val.palette.highContrastDark !== undefined) {
      validateColorScheme(
        val.palette.highContrastDark,
        `${path}.palette.highContrastDark`,
        errors,
        true,
      );
    }
  }

  if (!isRecord(val.typography)) {
    errors.push(`${path}.typography must be an object`);
  } else {
    checkNonEmptyString(
      val.typography.displayFont,
      `${path}.typography.displayFont`,
      errors,
    );
    checkNonEmptyString(
      val.typography.bodyFont,
      `${path}.typography.bodyFont`,
      errors,
    );
    checkNonEmptyString(
      val.typography.monoFont,
      `${path}.typography.monoFont`,
      errors,
    );
    if (
      typeof val.typography.appleFontDesign !== "string" ||
      !APPLE_FONT_DESIGNS.has(val.typography.appleFontDesign)
    ) {
      errors.push(`${path}.typography.appleFontDesign is invalid`);
    }
    checkNumberRange(
      val.typography.baseSizePx,
      12,
      20,
      `${path}.typography.baseSizePx`,
      errors,
    );
    checkNumberRange(
      val.typography.scaleRatio,
      1.1,
      1.5,
      `${path}.typography.scaleRatio`,
      errors,
    );
  }

  validateDials(val.defaultDials, `${path}.defaultDials`, errors);

  if (has3d) {
    if (val.default3D === undefined) {
      errors.push(`${path}.default3D is required when platform "3d" is enabled`);
    } else {
      validateDials3D(val.default3D, `${path}.default3D`, errors);
    }
  } else if (val.default3D !== undefined) {
    validateDials3D(val.default3D, `${path}.default3D`, errors);
  }
}

const DRAFT_ID_RE = /^[a-zA-Z0-9][a-zA-Z0-9._-]*$/;

function validateRelativeSafePath(
  val: unknown,
  fieldPath: string,
  errors: string[],
): void {
  if (typeof val !== "string" || val.trim().length === 0) {
    errors.push(`${fieldPath} must be a non-empty string`);
    return;
  }
  if (val.includes("\0")) {
    errors.push(`${fieldPath} must not contain null bytes`);
    return;
  }
  if (val.startsWith("/") || val.startsWith("\\") || /^[a-zA-Z]:/.test(val)) {
    errors.push(`${fieldPath} must be a project-relative path`);
    return;
  }
  const segments = val.split(/[\\/]/);
  if (segments.some((seg) => seg === "..")) {
    errors.push(`${fieldPath} must not escape project directory with '..'`);
  }
}

function validateSessionDrafts(
  val: unknown,
  errors: string[],
): void {
  if (!Array.isArray(val)) {
    errors.push("drafts must be an array");
    return;
  }
  if (val.length > 16) {
    errors.push("drafts must contain at most 16 items");
  }
  const seenIds = new Set<string>();
  val.forEach((d, idx) => {
    const p = `drafts[${idx}]`;
    if (!isRecord(d)) {
      errors.push(`${p} must be an object`);
      return;
    }
    if (typeof d.id !== "string" || !DRAFT_ID_RE.test(d.id)) {
      errors.push(`${p}.id must match ${DRAFT_ID_RE.source}`);
    } else if (seenIds.has(d.id)) {
      errors.push(`${p}.id "${d.id}" is duplicated`);
    } else {
      seenIds.add(d.id);
    }
    checkNonEmptyString(d.label, `${p}.label`, errors);
    validateRelativeSafePath(d.path, `${p}.path`, errors);
    if (d.candidateId !== undefined) {
      checkNonEmptyString(d.candidateId, `${p}.candidateId`, errors);
    }
    if (d.entryPoint !== undefined) {
      validateRelativeSafePath(d.entryPoint, `${p}.entryPoint`, errors);
    }
  });
}

export function validateSessionSpec(raw: unknown): ValidationResult<SessionSpec> {
  const errors: string[] = [];
  if (!isRecord(raw)) {
    return { ok: false, errors: ["Session root must be an object"] };
  }
  if (raw.version !== 1) {
    errors.push("version must be 1");
  }
  if (typeof raw.round !== "number" || !Number.isInteger(raw.round) || raw.round < 1) {
    errors.push("round must be a positive integer");
  }
  const has3d = validateProjectInfo(raw.project, "project", errors);
  validateRealContent(raw.realContent, "realContent", errors);

  if (!Array.isArray(raw.candidates) || raw.candidates.length < 2 || raw.candidates.length > 3) {
    errors.push("candidates must contain 2 or 3 contrasting directions");
  } else {
    const seenIds = new Set<string>();
    raw.candidates.forEach((c, idx) => {
      validateCandidate(c, `candidates[${idx}]`, has3d, errors);
      if (isRecord(c) && typeof c.id === "string") {
        if (seenIds.has(c.id)) {
          errors.push(`candidates[${idx}].id "${c.id}" is duplicated`);
        }
        seenIds.add(c.id);
      }
    });
  }

  if (raw.drafts !== undefined) {
    validateSessionDrafts(raw.drafts, errors);
  }

  if (errors.length > 0) {
    return { ok: false, errors };
  }
  return { ok: true, value: raw as unknown as SessionSpec };
}

export function validateFeedbackSpec(raw: unknown): ValidationResult<FeedbackSpec> {
  const errors: string[] = [];
  if (!isRecord(raw)) {
    return { ok: false, errors: ["Feedback root must be an object"] };
  }
  if (raw.version !== 1) {
    errors.push("version must be 1");
  }
  if (typeof raw.round !== "number" || !Number.isInteger(raw.round) || raw.round < 1) {
    errors.push("round must be a positive integer");
  }
  checkNonEmptyString(raw.timestamp, "timestamp", errors);
  checkNonEmptyString(raw.selectedCandidateId, "selectedCandidateId", errors);
  validateDials(raw.dials, "dials", errors);
  if (raw.dials3D !== undefined) {
    validateDials3D(raw.dials3D, "dials3D", errors);
  }
  if (!Array.isArray(raw.rejectedPatterns)) {
    errors.push("rejectedPatterns must be an array");
  } else {
    raw.rejectedPatterns.forEach((r, idx) => {
      if (typeof r !== "string") {
        errors.push(`rejectedPatterns[${idx}] must be a string`);
      }
    });
  }
  if (typeof raw.notes !== "string") {
    errors.push("notes must be a string");
  }
  if (
    raw.decision !== undefined &&
    raw.decision !== "revise" &&
    raw.decision !== "reject" &&
    raw.decision !== "hold"
  ) {
    errors.push('decision must be "revise", "reject", or "hold"');
  }

  if (errors.length > 0) {
    return { ok: false, errors };
  }
  return { ok: true, value: raw as unknown as FeedbackSpec };
}

export function validateDecisionsSpec(raw: unknown): ValidationResult<DecisionsSpec> {
  const errors: string[] = [];
  if (!isRecord(raw)) {
    return { ok: false, errors: ["Decisions root must be an object"] };
  }
  if (raw.version !== 1) {
    errors.push("version must be 1");
  }
  checkNonEmptyString(raw.lockedAt, "lockedAt", errors);
  const has3d = validateProjectInfo(raw.project, "project", errors);
  validateCandidate(raw.selectedCandidate, "selectedCandidate", has3d, errors);
  validateDials(raw.dials, "dials", errors);
  if (has3d) {
    if (raw.dials3D === undefined) {
      errors.push('dials3D is required when platform "3d" is enabled');
    } else {
      validateDials3D(raw.dials3D, "dials3D", errors);
    }
  } else if (raw.dials3D !== undefined) {
    validateDials3D(raw.dials3D, "dials3D", errors);
  }
  if (!Array.isArray(raw.rejectedPatterns)) {
    errors.push("rejectedPatterns must be an array");
  }
  if (typeof raw.notes !== "string") {
    errors.push("notes must be a string");
  }
  if (
    raw.decision !== undefined &&
    raw.decision !== "revise" &&
    raw.decision !== "reject" &&
    raw.decision !== "hold"
  ) {
    errors.push('decision must be "revise", "reject", or "hold"');
  }
  validateRealContent(raw.realContent, "realContent", errors);

  if (errors.length > 0) {
    return { ok: false, errors };
  }
  return { ok: true, value: raw as unknown as DecisionsSpec };
}

function validateDtcgLeaf(
  val: unknown,
  expectedValueType: "string" | "number" | "boolean" | "vec3",
  path: string,
  errors: string[],
): void {
  if (!isRecord(val)) {
    errors.push(`${path} must be a DTCG token object`);
    return;
  }
  if (typeof val.$type !== "string" || val.$type.trim().length === 0) {
    errors.push(`${path}.$type must be a non-empty string`);
  }
  if (expectedValueType === "vec3") {
    if (
      !Array.isArray(val.$value) ||
      val.$value.length !== 3 ||
      val.$value.some((n) => typeof n !== "number" || Number.isNaN(n))
    ) {
      errors.push(`${path}.$value must be a 3-number tuple`);
    }
  } else if (typeof val.$value !== expectedValueType) {
    errors.push(`${path}.$value must be of type ${expectedValueType}`);
  }
}

export function validateDtcgTokens(raw: unknown): ValidationResult<DtcgTokens> {
  const errors: string[] = [];
  if (!isRecord(raw)) {
    return { ok: false, errors: ["tokens.json root must be an object"] };
  }
  if (!isRecord(raw.meta)) {
    errors.push("meta must be an object");
  } else {
    checkNonEmptyString(raw.meta.project, "meta.project", errors);
    checkNonEmptyString(raw.meta.slug, "meta.slug", errors);
    checkNonEmptyString(raw.meta.directionId, "meta.directionId", errors);
    checkNonEmptyString(raw.meta.directionName, "meta.directionName", errors);
  }

  if (!isRecord(raw.color)) {
    errors.push("color must be an object");
  } else {
    for (const mode of ["light", "dark", "highContrastLight", "highContrastDark"]) {
      const scheme = raw.color[mode];
      if (!isRecord(scheme)) {
        errors.push(`color.${mode} must be an object`);
        continue;
      }
      for (const key of COLOR_KEYS) {
        const leaf = scheme[key];
        validateDtcgLeaf(leaf, "string", `color.${mode}.${key}`, errors);
        if (isRecord(leaf)) {
          checkHexColor(leaf.$value, `color.${mode}.${key}.$value`, errors);
        }
      }
    }
  }

  if (!isRecord(raw.typography)) {
    errors.push("typography must be an object");
  } else {
    if (!isRecord(raw.typography.fontFamily)) {
      errors.push("typography.fontFamily must be an object");
    } else {
      validateDtcgLeaf(raw.typography.fontFamily.display, "string", "typography.fontFamily.display", errors);
      validateDtcgLeaf(raw.typography.fontFamily.body, "string", "typography.fontFamily.body", errors);
      validateDtcgLeaf(raw.typography.fontFamily.mono, "string", "typography.fontFamily.mono", errors);
    }
    validateDtcgLeaf(raw.typography.appleDesign, "string", "typography.appleDesign", errors);
    if (!isRecord(raw.typography.size)) {
      errors.push("typography.size must be an object");
    } else {
      for (const k of ["caption", "body", "callout", "headline", "title", "display"]) {
        validateDtcgLeaf(raw.typography.size[k], "string", `typography.size.${k}`, errors);
      }
    }
    if (!isRecord(raw.typography.lineHeight)) {
      errors.push("typography.lineHeight must be an object");
    } else {
      for (const k of ["tight", "normal", "relaxed"]) {
        validateDtcgLeaf(raw.typography.lineHeight[k], "number", `typography.lineHeight.${k}`, errors);
      }
    }
  }

  if (!isRecord(raw.spacing)) {
    errors.push("spacing must be an object");
  } else {
    for (const k of ["xs", "sm", "md", "lg", "xl", "xxl", "panelPadding", "rowGap"]) {
      validateDtcgLeaf(raw.spacing[k], "string", `spacing.${k}`, errors);
    }
  }

  if (!isRecord(raw.radius)) {
    errors.push("radius must be an object");
  } else {
    for (const k of ["none", "sm", "md", "lg", "pill"]) {
      validateDtcgLeaf(raw.radius[k], "string", `radius.${k}`, errors);
    }
  }

  if (!isRecord(raw.border)) {
    errors.push("border must be an object");
  } else {
    for (const k of ["width", "strongWidth", "focusRingWidth"]) {
      validateDtcgLeaf(raw.border[k], "string", `border.${k}`, errors);
    }
  }

  if (!isRecord(raw.motion)) {
    errors.push("motion must be an object");
  } else {
    validateDtcgLeaf(raw.motion.durationFast, "string", "motion.durationFast", errors);
    validateDtcgLeaf(raw.motion.durationBase, "string", "motion.durationBase", errors);
    validateDtcgLeaf(raw.motion.durationSlow, "string", "motion.durationSlow", errors);
    validateDtcgLeaf(raw.motion.easing, "string", "motion.easing", errors);
    validateDtcgLeaf(raw.motion.springResponse, "number", "motion.springResponse", errors);
    validateDtcgLeaf(raw.motion.springDamping, "number", "motion.springDamping", errors);
    validateDtcgLeaf(raw.motion.reducedMotionPolicy, "string", "motion.reducedMotionPolicy", errors);
  }

  if (errors.length > 0) {
    return { ok: false, errors };
  }
  return { ok: true, value: raw as unknown as DtcgTokens };
}

function validateLightRig(val: unknown, path: string, errors: string[]): void {
  if (!isRecord(val)) {
    errors.push(`${path} must be an object`);
    return;
  }
  validateDtcgLeaf(val.color, "string", `${path}.color`, errors);
  if (isRecord(val.color)) {
    checkHexColor(val.color.$value, `${path}.color.$value`, errors);
  }
  validateDtcgLeaf(val.intensity, "number", `${path}.intensity`, errors);
  validateDtcgLeaf(val.position, "vec3", `${path}.position`, errors);
  validateDtcgLeaf(val.castShadow, "boolean", `${path}.castShadow`, errors);
}

function validatePbrMaterial(val: unknown, path: string, errors: string[]): void {
  if (!isRecord(val)) {
    errors.push(`${path} must be an object`);
    return;
  }
  validateDtcgLeaf(val.color, "string", `${path}.color`, errors);
  if (isRecord(val.color)) {
    checkHexColor(val.color.$value, `${path}.color.$value`, errors);
  }
  validateDtcgLeaf(val.roughness, "number", `${path}.roughness`, errors);
  validateDtcgLeaf(val.metalness, "number", `${path}.metalness`, errors);
  validateDtcgLeaf(val.ior, "number", `${path}.ior`, errors);
  validateDtcgLeaf(val.envIntensity, "number", `${path}.envIntensity`, errors);
  validateDtcgLeaf(val.transmission, "number", `${path}.transmission`, errors);
  validateDtcgLeaf(val.clearcoat, "number", `${path}.clearcoat`, errors);
  validateDtcgLeaf(val.wireframe, "boolean", `${path}.wireframe`, errors);
  validateDtcgLeaf(val.emissive, "string", `${path}.emissive`, errors);
  if (isRecord(val.emissive)) {
    checkHexColor(val.emissive.$value, `${path}.emissive.$value`, errors);
  }
  validateDtcgLeaf(val.emissiveIntensity, "number", `${path}.emissiveIntensity`, errors);
}

export function validateTokens3D(raw: unknown): ValidationResult<Tokens3D> {
  const errors: string[] = [];
  if (!isRecord(raw)) {
    return { ok: false, errors: ["tokens.3d.json root must be an object"] };
  }
  if (!isRecord(raw.meta)) {
    errors.push("meta must be an object");
  } else {
    checkNonEmptyString(raw.meta.project, "meta.project", errors);
    checkNonEmptyString(raw.meta.slug, "meta.slug", errors);
    checkNonEmptyString(raw.meta.directionId, "meta.directionId", errors);
    if (typeof raw.meta.lightingMood !== "string" || !LIGHTING_MOODS.has(raw.meta.lightingMood)) {
      errors.push("meta.lightingMood is invalid");
    }
    if (typeof raw.meta.materialFeel !== "string" || !MATERIAL_FEELS.has(raw.meta.materialFeel)) {
      errors.push("meta.materialFeel is invalid");
    }
    if (typeof raw.meta.cameraPerspective !== "string" || !CAMERA_PERSPECTIVES.has(raw.meta.cameraPerspective)) {
      errors.push("meta.cameraPerspective is invalid");
    }
    if (typeof raw.meta.motionBudget !== "string" || !MOTION_BUDGETS.has(raw.meta.motionBudget)) {
      errors.push("meta.motionBudget is invalid");
    }
  }

  if (!isRecord(raw.lighting)) {
    errors.push("lighting must be an object");
  } else {
    validateDtcgLeaf(raw.lighting.ambientIntensity, "number", "lighting.ambientIntensity", errors);
    validateDtcgLeaf(raw.lighting.envMapIntensity, "number", "lighting.envMapIntensity", errors);
    validateDtcgLeaf(raw.lighting.maxShadowCastingLights, "number", "lighting.maxShadowCastingLights", errors);
    if (
      isRecord(raw.lighting.maxShadowCastingLights) &&
      typeof raw.lighting.maxShadowCastingLights.$value === "number" &&
      raw.lighting.maxShadowCastingLights.$value > 2
    ) {
      errors.push("lighting.maxShadowCastingLights.$value must be <= 2");
    }
    validateLightRig(raw.lighting.key, "lighting.key", errors);
    validateLightRig(raw.lighting.fill, "lighting.fill", errors);
    validateLightRig(raw.lighting.rim, "lighting.rim", errors);
  }

  if (!isRecord(raw.materials)) {
    errors.push("materials must be an object");
  } else {
    for (const key of ["primary", "secondary", "accent", "ground"]) {
      validatePbrMaterial(raw.materials[key], `materials.${key}`, errors);
    }
  }

  if (!isRecord(raw.camera)) {
    errors.push("camera must be an object");
  } else {
    validateDtcgLeaf(raw.camera.projection, "string", "camera.projection", errors);
    validateDtcgLeaf(raw.camera.fovDeg, "number", "camera.fovDeg", errors);
    validateDtcgLeaf(raw.camera.near, "number", "camera.near", errors);
    validateDtcgLeaf(raw.camera.far, "number", "camera.far", errors);
    validateDtcgLeaf(raw.camera.position, "vec3", "camera.position", errors);
    validateDtcgLeaf(raw.camera.target, "vec3", "camera.target", errors);
  }

  if (!isRecord(raw.environment)) {
    errors.push("environment must be an object");
  } else {
    validateDtcgLeaf(raw.environment.backdropLight, "string", "environment.backdropLight", errors);
    validateDtcgLeaf(raw.environment.backdropDark, "string", "environment.backdropDark", errors);
    validateDtcgLeaf(raw.environment.fogEnabled, "boolean", "environment.fogEnabled", errors);
    validateDtcgLeaf(raw.environment.fogNear, "number", "environment.fogNear", errors);
    validateDtcgLeaf(raw.environment.fogFar, "number", "environment.fogFar", errors);
    validateDtcgLeaf(raw.environment.groundGridVisible, "boolean", "environment.groundGridVisible", errors);
  }

  if (!isRecord(raw.budgets)) {
    errors.push("budgets must be an object");
  } else {
    validateDtcgLeaf(raw.budgets.targetFps, "number", "budgets.targetFps", errors);
    validateDtcgLeaf(raw.budgets.idleFps, "number", "budgets.idleFps", errors);
    validateDtcgLeaf(raw.budgets.maxDrawCalls, "number", "budgets.maxDrawCalls", errors);
    validateDtcgLeaf(raw.budgets.maxTriangles, "number", "budgets.maxTriangles", errors);
    validateDtcgLeaf(raw.budgets.maxTextureMemoryMb, "number", "budgets.maxTextureMemoryMb", errors);
    validateDtcgLeaf(raw.budgets.reducedMotionFallback, "string", "budgets.reducedMotionFallback", errors);
  }

  if (errors.length > 0) {
    return { ok: false, errors };
  }
  return { ok: true, value: raw as unknown as Tokens3D };
}

export function validateAllowlistSpec(raw: unknown): ValidationResult<AllowlistSpec> {
  const errors: string[] = [];
  if (!isRecord(raw)) {
    return { ok: false, errors: ["allowlist.json root must be an object"] };
  }
  if (raw.version !== 1) {
    errors.push("version must be 1");
  }
  if (!Array.isArray(raw.entries)) {
    errors.push("entries must be an array");
  } else {
    raw.entries.forEach((entry, idx) => {
      if (!isRecord(entry)) {
        errors.push(`entries[${idx}] must be an object`);
        return;
      }
      checkNonEmptyString(entry.ruleId, `entries[${idx}].ruleId`, errors);
      checkNonEmptyString(entry.path, `entries[${idx}].path`, errors);
      checkNonEmptyString(entry.reason, `entries[${idx}].reason`, errors);
    });
  }
  if (errors.length > 0) {
    return { ok: false, errors };
  }
  return { ok: true, value: raw as unknown as AllowlistSpec };
}

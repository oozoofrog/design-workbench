import fs from "node:fs";
import path from "node:path";
import {
  type AllowlistEntry,
  validateAllowlistSpec,
} from "../schema.js";
import { checkDesignSync } from "./sync-check.js";

export type FindingSeverity = "error" | "advisory";

export interface LintFinding {
  ruleId: string;
  severity: FindingSeverity;
  file: string;
  line: number;
  message: string;
  snippet?: string;
}

export interface LintReport {
  projectDir: string;
  scannedFiles: number;
  errors: LintFinding[];
  advisories: LintFinding[];
  suppressed: Array<{ finding: LintFinding; allowlist: AllowlistEntry }>;
  unusedAllowlist: AllowlistEntry[];
  exitCode: number;
}

export interface LintOptions {
  projectDir: string;
  targets?: string[];
  strictAdvisory?: boolean;
}

const IGNORED_DIRS = new Set([
  "node_modules",
  ".git",
  "dist",
  "build",
  ".build",
  ".next",
  ".nuxt",
  ".svelte-kit",
  ".design-env",
  ".agents",
  "DerivedData",
  "coverage",
]);

const WEB_EXTS = new Set([".css", ".scss", ".less", ".tsx", ".jsx", ".html"]);
const SWIFT_EXTS = new Set([".swift"]);
const SCENE_CANDIDATE_EXTS = new Set([".ts", ".tsx", ".js", ".jsx", ".swift"]);

const SCENE_3D_MARKER_RE =
  /\b(?:three|@react-three\/fiber|@react-three\/drei|useFrame|MeshStandardMaterial|MeshPhysicalMaterial|meshStandardMaterial|meshPhysicalMaterial|directionalLight|pointLight|spotLight|PhysicallyBasedMaterial|RealityView|SCNMaterial|SCNLight|RealityKit|SceneKit)\b/;

const CONTINUOUS_LOOP_RE =
  /\b(?:useFrame\s*\(|requestAnimationFrame\s*\(|Timer\.publish\b|CADisplayLink\b)/;

const REDUCED_MOTION_RE =
  /\b(?:reducedMotion|prefers-reduced-motion|prefersReducedMotion3D|accessibilityReduceMotion|reduceMotion|shouldAnimateContinuously)\b/i;

function normalizeRelPath(p: string): string {
  return p.split(path.sep).join("/");
}

function matchesAllowlistPath(fileRel: string, pattern: string): boolean {
  const normFile = normalizeRelPath(fileRel);
  const normPattern = normalizeRelPath(pattern);
  if (normPattern === "*" || normPattern === normFile) {
    return true;
  }
  if (normPattern.includes("*")) {
    const escaped = normPattern
      .replace(/[.+?^${}()|[\]\\]/g, "\\$&")
      .replace(/\*/g, ".*");
    return new RegExp(`^${escaped}$`).test(normFile);
  }
  return normFile.startsWith(normPattern.endsWith("/") ? normPattern : `${normPattern}/`);
}

function collectFiles(absRoot: string, targets?: string[]): string[] {
  const results: string[] = [];

  const walk = (dir: string) => {
    let entries: fs.Dirent[];
    try {
      entries = fs.readdirSync(dir, { withFileTypes: true });
    } catch {
      return;
    }
    for (const entry of entries) {
      if (entry.isDirectory()) {
        if (IGNORED_DIRS.has(entry.name)) {
          continue;
        }
        walk(path.join(dir, entry.name));
      } else if (entry.isFile()) {
        const ext = path.extname(entry.name).toLowerCase();
        if (
          WEB_EXTS.has(ext) ||
          SWIFT_EXTS.has(ext) ||
          SCENE_CANDIDATE_EXTS.has(ext)
        ) {
          results.push(path.join(dir, entry.name));
        }
      }
    }
  };

  if (targets && targets.length > 0) {
    for (const t of targets) {
      const absTarget = path.isAbsolute(t) ? t : path.resolve(absRoot, t);
      if (!fs.existsSync(absTarget)) {
        continue;
      }
      const stat = fs.statSync(absTarget);
      if (stat.isFile()) {
        results.push(absTarget);
      } else if (stat.isDirectory()) {
        walk(absTarget);
      }
    }
  } else {
    walk(absRoot);
  }

  return results.sort();
}

function loadAllowlist(absProject: string): AllowlistEntry[] {
  const p = path.join(absProject, ".design-env", "allowlist.json");
  if (!fs.existsSync(p)) {
    return [];
  }
  try {
    const parsed = JSON.parse(fs.readFileSync(p, "utf8")) as unknown;
    const check = validateAllowlistSpec(parsed);
    return check.ok ? check.value.entries : [];
  } catch {
    return [];
  }
}

function loadLockedTokenText(absProject: string): string {
  const p = path.join(absProject, ".design-env", "tokens.json");
  if (!fs.existsSync(p)) {
    return "";
  }
  try {
    return fs.readFileSync(p, "utf8").toUpperCase();
  } catch {
    return "";
  }
}

function isCommentLine(line: string): boolean {
  const trimmed = line.trim();
  return (
    trimmed.startsWith("//") ||
    trimmed.startsWith("/*") ||
    trimmed.startsWith("*") ||
    trimmed.startsWith("<!--")
  );
}

function lintWebFile(
  relPath: string,
  content: string,
  lines: string[],
  findings: LintFinding[],
  lockedTokensUpper: string,
): void {
  const hexInCodeRe =
    /(?<![A-Za-z0-9_#-])#(?:[0-9a-fA-F]{6}|[0-9a-fA-F]{3}|[0-9a-fA-F]{8})(?![0-9a-fA-F])/g;
  const hrefOrUrlHashRe = /(?:href|xlink:href|src)\s*=\s*["']#|url\(\s*['"]?#/i;

  lines.forEach((line, idx) => {
    if (isCommentLine(line)) {
      return;
    }
    const lineNo = idx + 1;

    // 1. Hard: raw hex colors outside generated tokens
    if (!hrefOrUrlHashRe.test(line)) {
      const hexMatches = line.match(hexInCodeRe);
      if (hexMatches && hexMatches.length > 0) {
        findings.push({
          ruleId: "web-raw-hex",
          severity: "error",
          file: relPath,
          line: lineNo,
          message: `Hardcoded raw hex color (${hexMatches.join(", ")}) found. Use semantic CSS variables from .design-env/generated/web/tokens.css.`,
          snippet: line.trim(),
        });
      }
    }

    // 2. Hard: transition: all / transition-all
    if (/\btransition\s*:\s*all\b/i.test(line) || /\btransition-all\b/.test(line)) {
      findings.push({
        ruleId: "web-transition-all",
        severity: "error",
        file: relPath,
        line: lineNo,
        message:
          "Avoid `transition: all` / `transition-all`; animate only explicit properties using design motion tokens.",
        snippet: line.trim(),
      });
    }

    // 3. Soft advisory: 1st-wave purple/indigo hero gradients
    if (
      /(?:from-indigo-\d+|from-purple-\d+|to-purple-\d+|to-violet-\d+)/i.test(line) ||
      (/gradient/i.test(line) &&
        /#(?:6366f1|7c3aed|8b5cf6|a855f7|4f46e5)/i.test(line))
    ) {
      findings.push({
        ruleId: "slop-purple-hero-gradient",
        severity: "advisory",
        file: relPath,
        line: lineNo,
        message:
          "Advisory: 1st-wave purple/indigo hero gradient detected. Confirm this is intentional for the product identity.",
        snippet: line.trim(),
      });
    }
  });

  // 4. Soft advisory: 2nd-wave warm-cream #F4F1EA + terracotta #D97757 cluster
  const upper = content.toUpperCase();
  if (
    upper.includes("#F4F1EA") &&
    upper.includes("#D97757") &&
    !(lockedTokensUpper.includes("#F4F1EA") && lockedTokensUpper.includes("#D97757"))
  ) {
    const lineIdx = lines.findIndex(
      (l) => l.toUpperCase().includes("#F4F1EA") || l.toUpperCase().includes("#D97757"),
    );
    findings.push({
      ruleId: "slop-warm-cream-terracotta",
      severity: "advisory",
      file: relPath,
      line: Math.max(1, lineIdx + 1),
      message:
        "Advisory: Unrequested warm-cream (#F4F1EA) + terracotta (#D97757) AI cliché palette cluster detected.",
    });
  }

  // 5. Soft advisory: 01 / 02 / 03 decorative step markers
  if (
    /(?:>|["'`\s])01(?:\s*\/\s*02|\s*<|["'`])/.test(content) &&
    /(?:>|["'`\s])02(?:\s*\/\s*03|\s*<|["'`])/.test(content) &&
    /(?:>|["'`\s])03(?:\s*<|["'`\s])/.test(content)
  ) {
    const lineIdx = lines.findIndex((l) => l.includes("01"));
    findings.push({
      ruleId: "slop-decorative-step-markers",
      severity: "advisory",
      file: relPath,
      line: Math.max(1, lineIdx + 1),
      message:
        "Advisory: Decorative `01 / 02 / 03` step badge sequence detected; replace with meaningful domain labels unless genuinely ordered.",
    });
  }
}

function lintSwiftFile(
  relPath: string,
  lines: string[],
  findings: LintFinding[],
): void {
  lines.forEach((line, idx) => {
    if (isCommentLine(line)) {
      return;
    }
    const lineNo = idx + 1;

    // 1. Hard: raw Color(hex:) / Color(red:) literals
    if (/\b(?:Color|NSColor|UIColor)\s*\(\s*(?:hex|red|srgbRed)\s*:/.test(line)) {
      findings.push({
        ruleId: "apple-raw-color",
        severity: "error",
        file: relPath,
        line: lineNo,
        message:
          "Raw SwiftUI/AppKit/UIKit color literal found. Use `DesignTokens.Colors` or generated Asset Catalog color sets.",
        snippet: line.trim(),
      });
    }

    // 2. Hard: fixed .font(.system(size: ...)) without Dynamic Type
    if (/\.font\(\s*\.system\(\s*size\s*:/.test(line)) {
      findings.push({
        ruleId: "apple-fixed-font-size",
        severity: "error",
        file: relPath,
        line: lineNo,
        message:
          "Fixed `.font(.system(size:))` breaks Dynamic Type. Use `DesignTokens.Typography` semantic text styles.",
        snippet: line.trim(),
      });
    }

    // 3. Hard: fixed .frame(width: <num>, height: <num>) magic geometry
    if (
      /\.frame\(\s*width\s*:\s*\d+(?:\.\d+)?\s*,\s*height\s*:\s*\d+(?:\.\d+)?\s*(?:,|\))/.test(
        line,
      )
    ) {
      findings.push({
        ruleId: "apple-magic-frame",
        severity: "error",
        file: relPath,
        line: lineNo,
        message:
          "Hardcoded `.frame(width:height:)` magic geometry found. Prefer flexible layout (`minWidth`/`maxWidth`) or semantic spacing tokens.",
        snippet: line.trim(),
      });
    }
  });
}

function lint3DSceneFile(
  relPath: string,
  content: string,
  lines: string[],
  findings: LintFinding[],
): void {
  if (!SCENE_3D_MARKER_RE.test(content)) {
    return;
  }

  let shadowLightCount = 0;
  let lastShadowLine = 1;

  lines.forEach((line, idx) => {
    if (isCommentLine(line)) {
      return;
    }
    const lineNo = idx + 1;

    // 1. Hard: hardcoded hex color in 3D material/light definitions
    const has3DHexLiteral =
      /\b0x[0-9a-fA-F]{6}\b/.test(line) ||
      /\b(?:color|emissive|groundColor|skyColor)\s*[:=]\s*["'`]#[0-9a-fA-F]{3,8}["'`]/i.test(
        line,
      );
    if (has3DHexLiteral) {
      findings.push({
        ruleId: "3d-raw-hex",
        severity: "error",
        file: relPath,
        line: lineNo,
        message:
          "Hardcoded hex color in 3D material/light. Reference `sceneTokens` or `RealitySceneTokens` instead.",
        snippet: line.trim(),
      });
    }

    // 2. Count shadow-casting lights
    if (
      /\bcasts?Shadow\s*=\s*\{?\s*true\s*\}?/.test(line) ||
      /<(?:directional|spot|point)Light\b[^>]*\bcastShadow(?:\s*=\s*\{?\s*true\s*\}?)?(?=[\s/>])/.test(
        line,
      )
    ) {
      shadowLightCount += 1;
      lastShadowLine = lineNo;
    }

    // 3. Soft advisory: unmotivated 3D neon bloom / emissive overload
    const emissiveMatch = line.match(/emissiveIntensity\s*[:=]\s*\{?\s*(\d+(?:\.\d+)?)/);
    const bloomMatch = line.match(/<Bloom\b[^>]*intensity\s*=\s*\{?\s*(\d+(?:\.\d+)?)/);
    if (
      (emissiveMatch && Number(emissiveMatch[1]) >= 1.5) ||
      (bloomMatch && Number(bloomMatch[1]) >= 1.2) ||
      (/emissive/i.test(line) && /(?:0x00ffff|0xff00ff|#00ffff|#ff00ff)/i.test(line))
    ) {
      findings.push({
        ruleId: "slop-3d-neon-bloom",
        severity: "advisory",
        file: relPath,
        line: lineNo,
        message:
          "Advisory: Unmotivated 3D neon bloom or high emissive intensity detected. Ground emissive accents in physical references (<= 0.35).",
        snippet: line.trim(),
      });
    }
  });

  // Hard: excessive shadow-casting lights (> 2)
  if (shadowLightCount > 2) {
    findings.push({
      ruleId: "3d-excessive-shadow-lights",
      severity: "error",
      file: relPath,
      line: lastShadowLine,
      message: `Found ${shadowLightCount} shadow-casting lights (hard cap is <= 2 to preserve frame budget).`,
    });
  }

  // Hard: missing reduced-motion check when continuous animation loop exists
  if (CONTINUOUS_LOOP_RE.test(content) && !REDUCED_MOTION_RE.test(content)) {
    const loopLine =
      lines.findIndex((l) => !isCommentLine(l) && CONTINUOUS_LOOP_RE.test(l)) + 1;
    findings.push({
      ruleId: "3d-missing-reduced-motion",
      severity: "error",
      file: relPath,
      line: Math.max(1, loopLine),
      message:
        "Continuous 3D animation loop detected without reduced-motion guard (`prefers-reduced-motion`, `prefersReducedMotion3D`, or `accessibilityReduceMotion`).",
    });
  }
}

export function lintProject(options: LintOptions): LintReport {
  const absProject = path.resolve(options.projectDir);
  const rawFindings: LintFinding[] = [];
  const allowlist = loadAllowlist(absProject);
  const lockedTokensUpper = loadLockedTokenText(absProject);

  // Check DESIGN.md vs tokens.json sync if tokens.json exists
  const tokensJsonPath = path.join(absProject, ".design-env", "tokens.json");
  if (fs.existsSync(tokensJsonPath)) {
    const syncRes = checkDesignSync(absProject);
    if (!syncRes.ok) {
      rawFindings.push({
        ruleId: "design-md-sync",
        severity: "error",
        file: "DESIGN.md",
        line: 1,
        message: syncRes.message,
      });
    }
  }

  const files = collectFiles(absProject, options.targets);
  for (const absFile of files) {
    const relPath = normalizeRelPath(path.relative(absProject, absFile));
    if (relPath.startsWith(".design-env/generated/")) {
      continue;
    }
    const content = fs.readFileSync(absFile, "utf8");
    const lines = content.split(/\r?\n/);
    const ext = path.extname(absFile).toLowerCase();

    if (WEB_EXTS.has(ext)) {
      lintWebFile(relPath, content, lines, rawFindings, lockedTokensUpper);
    }
    if (SWIFT_EXTS.has(ext)) {
      lintSwiftFile(relPath, lines, rawFindings);
    }
    if (SCENE_CANDIDATE_EXTS.has(ext)) {
      lint3DSceneFile(relPath, content, lines, rawFindings);
    }
  }

  const usedAllowlistIndices = new Set<number>();
  const errors: LintFinding[] = [];
  const advisories: LintFinding[] = [];
  const suppressed: Array<{ finding: LintFinding; allowlist: AllowlistEntry }> = [];

  for (const finding of rawFindings) {
    const matchIdx = allowlist.findIndex(
      (entry) =>
        entry.ruleId === finding.ruleId &&
        matchesAllowlistPath(finding.file, entry.path),
    );
    if (matchIdx !== -1) {
      usedAllowlistIndices.add(matchIdx);
      const entry = allowlist[matchIdx];
      if (entry) {
        suppressed.push({ finding, allowlist: entry });
      }
      continue;
    }

    if (finding.severity === "error") {
      errors.push(finding);
    } else {
      advisories.push(finding);
    }
  }

  const unusedAllowlist = allowlist.filter((_, idx) => !usedAllowlistIndices.has(idx));
  const shouldFail =
    errors.length > 0 || (Boolean(options.strictAdvisory) && advisories.length > 0);

  return {
    projectDir: absProject,
    scannedFiles: files.length,
    errors,
    advisories,
    suppressed,
    unusedAllowlist,
    exitCode: shouldFail ? 1 : 0,
  };
}

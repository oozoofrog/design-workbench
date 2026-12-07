import fs from "node:fs";
import path from "node:path";
import {
  type AllowlistSpec,
  type DecisionsSpec,
  type DtcgTokens,
  type Tokens3D,
  validateAllowlistSpec,
  validateDecisionsSpec,
  validateDtcgTokens,
  validateTokens3D,
} from "../schema.js";
import { resolveDtcgTokens, resolveTokens3D } from "../tokens/resolve.js";
import { emitAppleAssetCatalog, emitAppleDesignTokensSwift } from "./emit-apple.js";
import {
  emitAppleRealitySceneTokensSwift,
  emitWeb3DSceneTokensTs,
} from "./emit-3d.js";
import { emitDesignMd, emitProductMd } from "./emit-docs.js";
import { emitProjectDesignSkillMd } from "./emit-skill.js";
import { emitTailwindThemeCss, emitWebTokensCss } from "./emit-web.js";

export interface CompileResult {
  projectDir: string;
  writtenFiles: string[];
  tokens: DtcgTokens;
  tokens3d: Tokens3D | null;
}

function writeTextFile(filePath: string, content: string): void {
  fs.mkdirSync(path.dirname(filePath), { recursive: true });
  fs.writeFileSync(filePath, content, "utf8");
}

export function compileDesignEnvironment(
  projectDir: string,
  decisionsOverride?: DecisionsSpec,
): CompileResult {
  const absProject = path.resolve(projectDir);
  const envDir = path.join(absProject, ".design-env");
  const decisionsPath = path.join(envDir, "decisions.json");

  let decisions: DecisionsSpec;
  if (decisionsOverride) {
    const check = validateDecisionsSpec(decisionsOverride);
    if (!check.ok) {
      throw new Error(`Invalid decisions object:\n- ${check.errors.join("\n- ")}`);
    }
    decisions = check.value;
  } else {
    if (!fs.existsSync(decisionsPath)) {
      throw new Error(
        `Missing ${decisionsPath}. Complete co-design in Studio or write decisions.json first.`,
      );
    }
    const raw = JSON.parse(fs.readFileSync(decisionsPath, "utf8")) as unknown;
    const check = validateDecisionsSpec(raw);
    if (!check.ok) {
      throw new Error(
        `Invalid .design-env/decisions.json:\n- ${check.errors.join("\n- ")}`,
      );
    }
    decisions = check.value;
  }

  const tokens = resolveDtcgTokens(decisions);
  const tokensCheck = validateDtcgTokens(tokens);
  if (!tokensCheck.ok) {
    throw new Error(
      `Internal error: generated tokens.json invalid:\n- ${tokensCheck.errors.join("\n- ")}`,
    );
  }

  const tokens3d = resolveTokens3D(decisions);
  if (tokens3d) {
    const check3d = validateTokens3D(tokens3d);
    if (!check3d.ok) {
      throw new Error(
        `Internal error: generated tokens.3d.json invalid:\n- ${check3d.errors.join("\n- ")}`,
      );
    }
  }

  const written: string[] = [];
  const record = (p: string, content: string) => {
    writeTextFile(p, content);
    written.push(path.relative(absProject, p));
  };

  // 1. Canonical JSON tokens
  record(
    path.join(envDir, "tokens.json"),
    JSON.stringify(tokens, null, 2) + "\n",
  );
  if (tokens3d) {
    record(
      path.join(envDir, "tokens.3d.json"),
      JSON.stringify(tokens3d, null, 2) + "\n",
    );
  }

  // 2. Web platform code
  if (decisions.project.platforms.includes("web")) {
    const webDir = path.join(envDir, "generated", "web");
    record(path.join(webDir, "tokens.css"), emitWebTokensCss(tokens));
    record(
      path.join(webDir, "tailwind-theme.css"),
      emitTailwindThemeCss(tokens),
    );
  }

  // 3. Apple native platform code + Assets.xcassets
  if (decisions.project.platforms.includes("apple")) {
    const appleDir = path.join(envDir, "generated", "apple");
    record(
      path.join(appleDir, "DesignTokens.swift"),
      emitAppleDesignTokensSwift(tokens),
    );

    const catalog = emitAppleAssetCatalog(tokens);
    const catalogDir = path.join(appleDir, "Assets.xcassets");
    record(path.join(catalogDir, "Contents.json"), catalog.rootContentsJson);
    for (const colorSet of catalog.colorSets) {
      record(
        path.join(catalogDir, colorSet.folderName, "Contents.json"),
        colorSet.contentsJson,
      );
    }
  }

  // 4. 3D platform code (Web Three.js/R3F + Apple RealityKit/SceneKit)
  if (decisions.project.platforms.includes("3d") && tokens3d) {
    const dir3d = path.join(envDir, "generated", "3d");
    record(
      path.join(dir3d, "scene-tokens.ts"),
      emitWeb3DSceneTokensTs(tokens3d),
    );
    record(
      path.join(dir3d, "RealitySceneTokens.swift"),
      emitAppleRealitySceneTokensSwift(tokens3d),
    );
  }

  // 5. Root PRODUCT.md & DESIGN.md (preserving human prose outside markers)
  record(path.join(absProject, "PRODUCT.md"), emitProductMd(decisions));

  const designMdPath = path.join(absProject, "DESIGN.md");
  const existingDesignMd = fs.existsSync(designMdPath)
    ? fs.readFileSync(designMdPath, "utf8")
    : undefined;
  record(
    designMdPath,
    emitDesignMd(decisions, tokens, tokens3d, existingDesignMd),
  );

  // 6. Allowlist (create if missing; preserve existing valid allowlist)
  const allowlistPath = path.join(envDir, "allowlist.json");
  let preserveExisting = false;
  if (fs.existsSync(allowlistPath)) {
    try {
      const parsed = JSON.parse(fs.readFileSync(allowlistPath, "utf8")) as unknown;
      preserveExisting = validateAllowlistSpec(parsed).ok;
    } catch {
      preserveExisting = false;
    }
  }
  if (!preserveExisting) {
    const initialAllowlist: AllowlistSpec = { version: 1, entries: [] };
    record(allowlistPath, JSON.stringify(initialAllowlist, null, 2) + "\n");
  }

  // 7. Project-specific compiled design skill
  const skillPath = path.join(
    absProject,
    ".agents",
    "skills",
    `${decisions.project.slug}-design`,
    "SKILL.md",
  );
  record(skillPath, emitProjectDesignSkillMd(decisions, tokens, tokens3d));

  return {
    projectDir: absProject,
    writtenFiles: written,
    tokens,
    tokens3d,
  };
}

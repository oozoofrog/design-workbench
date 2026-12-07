import fs from "node:fs";
import path from "node:path";
import {
  renderDesignTokenBlock,
  TOKENS_END_MARKER,
  TOKENS_START_MARKER,
} from "../compiler/emit-docs.js";
import { validateDtcgTokens, validateTokens3D } from "../schema.js";

export interface SyncCheckResult {
  ok: boolean;
  message: string;
  details?: string[];
}

export function checkDesignSync(projectDir: string): SyncCheckResult {
  const absProject = path.resolve(projectDir);
  const envDir = path.join(absProject, ".design-env");
  const tokensPath = path.join(envDir, "tokens.json");
  const tokens3dPath = path.join(envDir, "tokens.3d.json");
  const designMdPath = path.join(absProject, "DESIGN.md");

  if (!fs.existsSync(tokensPath)) {
    return {
      ok: false,
      message: "Missing .design-env/tokens.json",
      details: ["Run `design-workbench compile` after locking decisions."],
    };
  }
  if (!fs.existsSync(designMdPath)) {
    return {
      ok: false,
      message: "Missing DESIGN.md at project root",
      details: ["Run `design-workbench compile` to generate DESIGN.md."],
    };
  }

  let rawTokens: unknown;
  try {
    rawTokens = JSON.parse(fs.readFileSync(tokensPath, "utf8"));
  } catch (err) {
    return {
      ok: false,
      message: "Failed to parse .design-env/tokens.json",
      details: [String(err)],
    };
  }

  const tokensValid = validateDtcgTokens(rawTokens);
  if (!tokensValid.ok) {
    return {
      ok: false,
      message: ".design-env/tokens.json failed schema validation",
      details: tokensValid.errors,
    };
  }

  let tokens3d = null;
  if (fs.existsSync(tokens3dPath)) {
    let raw3d: unknown;
    try {
      raw3d = JSON.parse(fs.readFileSync(tokens3dPath, "utf8"));
    } catch (err) {
      return {
        ok: false,
        message: "Failed to parse .design-env/tokens.3d.json",
        details: [String(err)],
      };
    }
    const valid3d = validateTokens3D(raw3d);
    if (!valid3d.ok) {
      return {
        ok: false,
        message: ".design-env/tokens.3d.json failed schema validation",
        details: valid3d.errors,
      };
    }
    tokens3d = valid3d.value;
  }

  const designMd = fs.readFileSync(designMdPath, "utf8");
  const startIdx = designMd.indexOf(TOKENS_START_MARKER);
  const endIdx = designMd.indexOf(TOKENS_END_MARKER);

  if (startIdx === -1 || endIdx === -1 || endIdx <= startIdx) {
    return {
      ok: false,
      message:
        "DESIGN.md is missing valid token sync markers (design-workbench:tokens:start/end)",
      details: [
        "Re-run `design-workbench compile` to restore the deterministic token block.",
      ],
    };
  }

  const actualBlock = designMd.slice(
    startIdx,
    endIdx + TOKENS_END_MARKER.length,
  );
  const expectedBlock = renderDesignTokenBlock(tokensValid.value, tokens3d);

  if (actualBlock !== expectedBlock) {
    const actualLines = actualBlock.split("\n");
    const expectedLines = expectedBlock.split("\n");
    const diffs: string[] = [];
    const maxLen = Math.max(actualLines.length, expectedLines.length);
    for (let i = 0; i < maxLen && diffs.length < 6; i++) {
      if (actualLines[i] !== expectedLines[i]) {
        diffs.push(
          `Line +${i + 1}: expected ${JSON.stringify(expectedLines[i] ?? "<EOF>")} but found ${JSON.stringify(actualLines[i] ?? "<EOF>")}`,
        );
      }
    }
    return {
      ok: false,
      message:
        "DESIGN.md token block drifted from .design-env/tokens.json" +
        (tokens3d ? " / tokens.3d.json" : ""),
      details: [
        ...diffs,
        "Run `design-workbench compile` to re-sync DESIGN.md.",
      ],
    };
  }

  return {
    ok: true,
    message:
      "DESIGN.md is in sync with .design-env/tokens.json" +
      (tokens3d ? " and .design-env/tokens.3d.json" : "") +
      ".",
  };
}

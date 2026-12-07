import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";
import { compileDesignEnvironment } from "../compiler/compile.js";
import { checkDesignSync } from "../lint/sync-check.js";
import type { DecisionsSpec, SessionSpec } from "../schema.js";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const examplePath = path.resolve(
  __dirname,
  "..",
  "..",
  "examples",
  "audio-synth-session.json",
);

function makeTempProject(): string {
  return fs.mkdtempSync(path.join(os.tmpdir(), "dw-compile-test-"));
}

test("compiler + sync-check: emits full Web, Apple, 3D, Docs, Skill artifacts and preserves custom prose", () => {
  const dir = makeTempProject();
  try {
    const session = JSON.parse(fs.readFileSync(examplePath, "utf8")) as SessionSpec;
    const candidate = session.candidates[0]!;
    const decisions: DecisionsSpec = {
      version: 1,
      lockedAt: "2026-12-07T02:30:00.000Z",
      project: session.project,
      selectedCandidate: candidate,
      dials: { density: 68, warmth: 40, borderClarity: 82, roundness: 20, motion: 24 },
      dials3D: candidate.default3D,
      rejectedPatterns: ["purple-gradients", "excessive-3d-neon-bloom"],
      notes: "Signal orange only for active knobs.",
      realContent: session.realContent,
    };

    fs.mkdirSync(path.join(dir, ".design-env"), { recursive: true });
    fs.writeFileSync(
      path.join(dir, ".design-env", "decisions.json"),
      JSON.stringify(decisions, null, 2),
      "utf8",
    );

    const result = compileDesignEnvironment(dir);
    assert.ok(result.writtenFiles.length >= 20);

    // Core expected outputs
    const expectedPaths = [
      "PRODUCT.md",
      "DESIGN.md",
      ".design-env/tokens.json",
      ".design-env/tokens.3d.json",
      ".design-env/allowlist.json",
      ".design-env/generated/web/tokens.css",
      ".design-env/generated/web/tailwind-theme.css",
      ".design-env/generated/apple/DesignTokens.swift",
      ".design-env/generated/apple/Assets.xcassets/Contents.json",
      ".design-env/generated/apple/Assets.xcassets/DWAccent.colorset/Contents.json",
      ".design-env/generated/3d/scene-tokens.ts",
      ".design-env/generated/3d/RealitySceneTokens.swift",
      ".agents/skills/harmonic-field-design/SKILL.md",
    ];
    for (const rel of expectedPaths) {
      assert.equal(
        fs.existsSync(path.join(dir, rel)),
        true,
        `Expected generated file missing: ${rel}`,
      );
    }

    // Verify Apple colorset has Light, Dark, High-Contrast Light, High-Contrast Dark
    const accentColorset = JSON.parse(
      fs.readFileSync(
        path.join(
          dir,
          ".design-env/generated/apple/Assets.xcassets/DWAccent.colorset/Contents.json",
        ),
        "utf8",
      ),
    ) as { colors: Array<{ appearances?: Array<{ appearance: string; value: string }> }> };
    assert.equal(accentColorset.colors.length, 4);
    assert.ok(
      accentColorset.colors.some((c) =>
        c.appearances?.some((a) => a.appearance === "contrast" && a.value === "high"),
      ),
    );

    // Verify Tailwind v4 @theme & Web CSS
    const tailwindCss = fs.readFileSync(
      path.join(dir, ".design-env/generated/web/tailwind-theme.css"),
      "utf8",
    );
    assert.ok(tailwindCss.includes("@theme {"));
    assert.ok(tailwindCss.includes("--color-accent: var(--dw-color-accent);"));

    // Verify SwiftUI tokens use Dynamic Type & ReduceMotion
    const swiftTokens = fs.readFileSync(
      path.join(dir, ".design-env/generated/apple/DesignTokens.swift"),
      "utf8",
    );
    assert.ok(swiftTokens.includes(".system(.body, design: design)"));
    assert.ok(swiftTokens.includes("accessibilityReduceMotion"));

    // Verify 3D tokens for Web & Apple
    const web3d = fs.readFileSync(
      path.join(dir, ".design-env/generated/3d/scene-tokens.ts"),
      "utf8",
    );
    assert.ok(web3d.includes("prefersReducedMotion3D"));
    assert.ok(web3d.includes("maxShadowCastingLights: 1"));

    const apple3d = fs.readFileSync(
      path.join(dir, ".design-env/generated/3d/RealitySceneTokens.swift"),
      "utf8",
    );
    assert.ok(apple3d.includes("PhysicallyBasedMaterial"));
    assert.ok(apple3d.includes("shouldAnimateContinuously"));

    // Verify sync-check passes immediately
    const syncOk = checkDesignSync(dir);
    assert.equal(syncOk.ok, true, syncOk.message);

    // Add custom human prose outside markers & re-compile: prose MUST survive
    const designMdPath = path.join(dir, "DESIGN.md");
    const customNote = "\n## Team Audio Hardware Notes\nKeep meters readable at 2m distance.\n";
    fs.appendFileSync(designMdPath, customNote, "utf8");
    compileDesignEnvironment(dir);
    const recompiledDesignMd = fs.readFileSync(designMdPath, "utf8");
    assert.ok(recompiledDesignMd.includes("Team Audio Hardware Notes"));
    assert.equal(checkDesignSync(dir).ok, true);

    // Tamper with token value inside DESIGN.md -> sync-check MUST fail
    const tampered = recompiledDesignMd.replace("#C84B11", "#000001");
    fs.writeFileSync(designMdPath, tampered, "utf8");
    const syncDrift = checkDesignSync(dir);
    assert.equal(syncDrift.ok, false);
    assert.ok(syncDrift.message.includes("drifted"));
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

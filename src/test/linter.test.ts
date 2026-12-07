import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";
import { compileDesignEnvironment } from "../compiler/compile.js";
import { lintProject } from "../lint/linter.js";
import type { DecisionsSpec, SessionSpec } from "../schema.js";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const examplePath = path.resolve(
  __dirname,
  "..",
  "..",
  "examples",
  "audio-synth-session.json",
);

function setupCompiledProject(): string {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "dw-lint-test-"));
  const session = JSON.parse(fs.readFileSync(examplePath, "utf8")) as SessionSpec;
  const candidate = session.candidates[0]!;
  const decisions: DecisionsSpec = {
    version: 1,
    lockedAt: "2026-12-07T03:00:00.000Z",
    project: session.project,
    selectedCandidate: candidate,
    dials: candidate.defaultDials,
    dials3D: candidate.default3D,
    rejectedPatterns: ["purple-gradients"],
    notes: "",
    realContent: session.realContent,
  };
  fs.mkdirSync(path.join(dir, ".design-env"), { recursive: true });
  fs.writeFileSync(
    path.join(dir, ".design-env", "decisions.json"),
    JSON.stringify(decisions, null, 2),
    "utf8",
  );
  compileDesignEnvironment(dir);
  return dir;
}

test("linter: hard-fails on Web, Apple, 3D, and DESIGN.md drift invariants", () => {
  const dir = setupCompiledProject();
  try {
    fs.mkdirSync(path.join(dir, "src"), { recursive: true });

    // Violating Web CSS
    fs.writeFileSync(
      path.join(dir, "src/panel.css"),
      `.card { background: #FF00AA; transition: all 200ms ease; }\n`,
      "utf8",
    );

    // Violating Apple SwiftUI
    fs.writeFileSync(
      path.join(dir, "src/SynthView.swift"),
      `import SwiftUI
struct SynthView: View {
  var body: some View {
    Text("Gain")
      .foregroundStyle(Color(hex: "#112233"))
      .font(.system(size: 16))
      .frame(width: 240, height: 120)
  }
}
`,
      "utf8",
    );

    // Violating 3D Three.js / R3F scene (raw hex, missing reduced-motion, >2 shadow lights)
    fs.writeFileSync(
      path.join(dir, "src/Stage3D.tsx"),
      `import { useFrame } from "@react-three/fiber";
export function Stage3D() {
  useFrame((state) => { state.scene.rotation.y += 0.01; });
  return (
    <>
      <directionalLight castShadow position={[1, 2, 3]} />
      <spotLight castShadow position={[-2, 3, 1]} />
      <pointLight castShadow position={[0, 4, -2]} />
      <mesh>
        <meshStandardMaterial color="#ff0099" />
      </mesh>
    </>
  );
}
`,
      "utf8",
    );

    // Tamper DESIGN.md
    const designPath = path.join(dir, "DESIGN.md");
    fs.writeFileSync(
      designPath,
      fs.readFileSync(designPath, "utf8").replace("#C84B11", "#DEAD00"),
      "utf8",
    );

    const report = lintProject({ projectDir: dir });
    assert.equal(report.exitCode, 1);

    const errorRuleIds = new Set(report.errors.map((e) => e.ruleId));
    const expectedHardRules = [
      "design-md-sync",
      "web-raw-hex",
      "web-transition-all",
      "apple-raw-color",
      "apple-fixed-font-size",
      "apple-magic-frame",
      "3d-raw-hex",
      "3d-missing-reduced-motion",
      "3d-excessive-shadow-lights",
    ];
    for (const r of expectedHardRules) {
      assert.ok(errorRuleIds.has(r), `Expected hard error rule ${r} to fire`);
    }
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("linter: clean fixtures pass with soft advisories, allowlist suppression, and unused-allowlist reporting", () => {
  const dir = setupCompiledProject();
  try {
    fs.mkdirSync(path.join(dir, "src"), { recursive: true });

    // Clean Web component using CSS vars + one advisory slop warning (01 / 02 / 03 + purple gradient utility)
    fs.writeFileSync(
      path.join(dir, "src/Hero.tsx"),
      `export function Hero() {
  return (
    <section className="from-indigo-500 to-purple-600" style={{ background: "var(--dw-color-canvas)" }}>
      <span>01</span><span>02</span><span>03</span>
    </section>
  );
}
`,
      "utf8",
    );

    // Clean SwiftUI component consuming DesignTokens
    fs.writeFileSync(
      path.join(dir, "src/CleanSynthView.swift"),
      `import SwiftUI
struct CleanSynthView: View {
  var body: some View {
    Text("Gain")
      .foregroundStyle(DesignTokens.Colors.textPrimary)
      .font(DesignTokens.Typography.body)
      .padding(DesignTokens.Spacing.md)
  }
}
`,
      "utf8",
    );

    // Clean 3D scene consuming sceneTokens + reduced motion check + 1 shadow light + soft neon bloom advisory
    fs.writeFileSync(
      path.join(dir, "src/CleanStage.tsx"),
      `import { useFrame } from "@react-three/fiber";
import { sceneTokens, prefersReducedMotion3D } from "../.design-env/generated/3d/scene-tokens";
export function CleanStage() {
  const reducedMotion = prefersReducedMotion3D();
  useFrame((state) => {
    if (!reducedMotion) state.scene.rotation.y += 0.002;
  });
  return (
    <>
      <directionalLight castShadow color={sceneTokens.lighting.key.color} />
      <meshStandardMaterial color={sceneTokens.materials.primary.color} emissiveIntensity={2.2} />
    </>
  );
}
`,
      "utf8",
    );

    // One allowlisted error in a legacy CSS file + one stale unused allowlist entry
    fs.writeFileSync(
      path.join(dir, "src/legacy.css"),
      `.meter-needle { color: #CC3300; }\n`,
      "utf8",
    );
    fs.writeFileSync(
      path.join(dir, ".design-env/allowlist.json"),
      JSON.stringify(
        {
          version: 1,
          entries: [
            {
              ruleId: "web-raw-hex",
              path: "src/legacy.css",
              reason: "Hardware VU meter calibration color",
            },
            {
              ruleId: "apple-raw-color",
              path: "src/deleted-file.swift",
              reason: "Old waiver that should now be reported unused",
            },
          ],
        },
        null,
        2,
      ),
      "utf8",
    );

    const report = lintProject({ projectDir: dir });
    assert.equal(report.exitCode, 0, JSON.stringify(report.errors));
    assert.equal(report.errors.length, 0);
    assert.equal(report.suppressed.length, 1);
    assert.equal(report.suppressed[0]!.finding.ruleId, "web-raw-hex");
    assert.equal(report.unusedAllowlist.length, 1);
    assert.equal(report.unusedAllowlist[0]!.path, "src/deleted-file.swift");

    const advisoryIds = new Set(report.advisories.map((a) => a.ruleId));
    assert.ok(advisoryIds.has("slop-purple-hero-gradient"));
    assert.ok(advisoryIds.has("slop-decorative-step-markers"));
    assert.ok(advisoryIds.has("slop-3d-neon-bloom"));

    // With --strict-advisory, soft advisories escalate to exitCode 1
    const strictReport = lintProject({ projectDir: dir, strictAdvisory: true });
    assert.equal(strictReport.exitCode, 1);

    // 2nd-wave warm-cream + terracotta advisory + --target scoping
    fs.writeFileSync(
      path.join(dir, "src/cliche.css"),
      `/* #F4F1EA and #D97757 reference */\n.page { background: var(--dw-color-canvas); }\n`,
      "utf8",
    );
    const scoped = lintProject({ projectDir: dir, targets: ["src/cliche.css"] });
    assert.equal(scoped.errors.length, 0);
    assert.ok(scoped.advisories.some((a) => a.ruleId === "slop-warm-cream-terracotta"));

    // Swift 3D RealityKit loop without accessibilityReduceMotion
    fs.writeFileSync(
      path.join(dir, "src/BadRealityStage.swift"),
      `import RealityKit
import Combine
struct BadRealityStage {
  let timer = Timer.publish(every: 0.016, on: .main, in: .common)
  func makeMat() -> PhysicallyBasedMaterial { PhysicallyBasedMaterial() }
}
`,
      "utf8",
    );
    const swift3d = lintProject({ projectDir: dir, targets: ["src/BadRealityStage.swift"] });
    assert.equal(swift3d.exitCode, 1);
    assert.ok(swift3d.errors.some((e) => e.ruleId === "3d-missing-reduced-motion"));
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

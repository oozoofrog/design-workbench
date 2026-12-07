import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";
import {
  type DecisionsSpec,
  type SessionSpec,
  validateAllowlistSpec,
  validateDecisionsSpec,
  validateDtcgTokens,
  validateSessionSpec,
  validateTokens3D,
} from "../schema.js";
import { resolveDtcgTokens, resolveTokens3D } from "../tokens/resolve.js";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const examplePath = path.resolve(
  __dirname,
  "..",
  "..",
  "examples",
  "audio-synth-session.json",
);

function loadExampleSession(): SessionSpec {
  return JSON.parse(fs.readFileSync(examplePath, "utf8")) as SessionSpec;
}

test("schema: example multi-platform session passes validation", () => {
  const raw = loadExampleSession();
  const res = validateSessionSpec(raw);
  assert.equal(res.ok, true, res.ok ? "" : res.errors.join("\n"));
});

test("schema: invalid session cases are rejected", () => {
  const broken = structuredClone(loadExampleSession());
  broken.candidates = [broken.candidates[0]!]; // needs 2-3 candidates
  const res1 = validateSessionSpec(broken);
  assert.equal(res1.ok, false);
  assert.ok(res1.errors.some((e) => e.includes("2 or 3")));

  const missing3d = structuredClone(loadExampleSession());
  delete missing3d.candidates[0]!.default3D;
  const res2 = validateSessionSpec(missing3d);
  assert.equal(res2.ok, false);
  assert.ok(res2.errors.some((e) => e.includes("default3D")));

  const badHex = structuredClone(loadExampleSession());
  badHex.candidates[0]!.palette.light.accent = "not-a-hex";
  const res3 = validateSessionSpec(badHex);
  assert.equal(res3.ok, false);
  assert.ok(res3.errors.some((e) => e.includes("#RRGGBB")));
});

test("schema: decisions, DTCG tokens, and 3D tokens validate cleanly and reject violations", () => {
  const session = loadExampleSession();
  const candidate = session.candidates[0]!;
  const decisions: DecisionsSpec = {
    version: 1,
    lockedAt: "2026-12-07T00:00:00.000Z",
    project: session.project,
    selectedCandidate: candidate,
    dials: candidate.defaultDials,
    dials3D: candidate.default3D,
    rejectedPatterns: ["purple-gradients"],
    notes: "Keep it crisp.",
    realContent: session.realContent,
  };

  assert.equal(validateDecisionsSpec(decisions).ok, true);

  const tokens = resolveDtcgTokens(decisions);
  assert.equal(validateDtcgTokens(tokens).ok, true);

  const tokens3d = resolveTokens3D(decisions);
  assert.ok(tokens3d !== null);
  assert.equal(validateTokens3D(tokens3d).ok, true);

  // Break 3D shadow light cap
  const invalid3d = structuredClone(tokens3d);
  invalid3d.lighting.maxShadowCastingLights.$value = 4;
  const res3d = validateTokens3D(invalid3d);
  assert.equal(res3d.ok, false);
  assert.ok(res3d.errors.some((e) => e.includes("<= 2")));

  // Break DTCG token hex
  const invalidTokens = structuredClone(tokens);
  invalidTokens.color.light.accent.$value = "blue";
  assert.equal(validateDtcgTokens(invalidTokens).ok, false);

  // Allowlist valid & invalid
  assert.equal(
    validateAllowlistSpec({
      version: 1,
      entries: [{ ruleId: "web-raw-hex", path: "src/legacy.css", reason: "Legacy chart palette" }],
    }).ok,
    true,
  );
  assert.equal(
    validateAllowlistSpec({
      version: 1,
      entries: [{ ruleId: "web-raw-hex", path: "", reason: "" }],
    }).ok,
    false,
  );
});

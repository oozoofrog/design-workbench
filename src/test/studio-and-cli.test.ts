import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";
import { startStudioServer } from "../studio/server.js";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const cliBin = path.resolve(__dirname, "..", "cli.js");

test("Studio HTTP E2E + CLI init, sync-check, and lint", async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "dw-studio-e2e-"));
  let handle: Awaited<ReturnType<typeof startStudioServer>> | null = null;

  try {
    // 1. CLI init --example
    const initRun = spawnSync(
      process.execPath,
      [cliBin, "init", "--project", dir, "--example"],
      { encoding: "utf8" },
    );
    assert.equal(initRun.status, 0, initRun.stderr);
    assert.equal(
      fs.existsSync(path.join(dir, ".design-env", "session.json")),
      true,
    );

    // 2. Boot local Studio server on ephemeral 127.0.0.1 port
    handle = await startStudioServer({ projectDir: dir, port: 0, host: "127.0.0.1" });
    assert.ok(handle.url.startsWith("http://127.0.0.1:"));

    // GET /
    const htmlRes = await fetch(`${handle.url}/`);
    assert.equal(htmlRes.status, 200);
    const html = await htmlRes.text();
    assert.ok(html.includes("design-workbench"));
    assert.ok(html.includes('id="scene3d"'));

    // GET /api/health
    const healthRes = await fetch(`${handle.url}/api/health`);
    assert.equal(healthRes.status, 200);
    const health = (await healthRes.json()) as { ok: boolean };
    assert.equal(health.ok, true);

    // GET /api/session
    const sessRes = await fetch(`${handle.url}/api/session`);
    assert.equal(sessRes.status, 200);
    const sessBody = (await sessRes.json()) as {
      session: { project: { slug: string }; candidates: Array<{ id: string; defaultDials: unknown; default3D: unknown }> };
      feedback: unknown;
    };
    assert.equal(sessBody.session.project.slug, "harmonic-field");
    assert.equal(sessBody.feedback, null);

    // POST /api/feedback
    const chosen = sessBody.session.candidates[1]!;
    const fbRes = await fetch(`${handle.url}/api/feedback`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        selectedCandidateId: chosen.id,
        dials: chosen.defaultDials,
        dials3D: chosen.default3D,
        rejectedPatterns: ["purple-gradients", "nested-cards"],
        notes: "Make primary CTA slightly higher contrast.",
      }),
    });
    assert.equal(fbRes.status, 200);
    const fbData = (await fbRes.json()) as { ok: boolean; savedPath: string };
    assert.equal(fbData.ok, true);
    assert.equal(fbData.savedPath, ".design-env/feedback.json");
    assert.equal(
      fs.existsSync(path.join(dir, ".design-env", "feedback.json")),
      true,
    );

    // POST /api/finalize -> writes decisions.json + compiles full Design Environment
    const finRes = await fetch(`${handle.url}/api/finalize`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        selectedCandidateId: chosen.id,
        dials: chosen.defaultDials,
        dials3D: chosen.default3D,
        rejectedPatterns: ["purple-gradients", "excessive-3d-neon-bloom"],
        notes: "Locked Cobalt CAD Acoustic direction.",
      }),
    });
    assert.equal(finRes.status, 200);
    const finData = (await finRes.json()) as { ok: boolean; writtenFiles: string[] };
    assert.equal(finData.ok, true);
    assert.ok(finData.writtenFiles.includes(".design-env/decisions.json"));
    assert.ok(finData.writtenFiles.includes("DESIGN.md"));
    assert.ok(finData.writtenFiles.includes(".design-env/tokens.json"));
    assert.ok(finData.writtenFiles.includes(".design-env/tokens.3d.json"));
    assert.ok(finData.writtenFiles.includes(".design-env/generated/3d/scene-tokens.ts"));
    assert.ok(finData.writtenFiles.includes(".design-env/generated/3d/RealitySceneTokens.swift"));

    // 3. CLI sync-check passes (exit 0)
    const syncRun = spawnSync(
      process.execPath,
      [cliBin, "sync-check", "--project", dir],
      { encoding: "utf8" },
    );
    assert.equal(syncRun.status, 0, syncRun.stderr);

    // 4. CLI lint --json passes (exit 0)
    const lintRun = spawnSync(
      process.execPath,
      [cliBin, "lint", "--project", dir, "--json"],
      { encoding: "utf8" },
    );
    assert.equal(lintRun.status, 0, lintRun.stderr);
    const parsedLint = JSON.parse(lintRun.stdout) as { errors: unknown[]; exitCode: number };
    assert.equal(parsedLint.errors.length, 0);
    assert.equal(parsedLint.exitCode, 0);

    // 5. CLI init without --example scaffolds a valid starter session
    const starterDir = fs.mkdtempSync(path.join(os.tmpdir(), "dw-starter-"));
    try {
      const starterInit = spawnSync(
        process.execPath,
        [cliBin, "init", "--project", starterDir],
        { encoding: "utf8" },
      );
      assert.equal(starterInit.status, 0, starterInit.stderr);
      const starterSession = JSON.parse(
        fs.readFileSync(path.join(starterDir, ".design-env", "session.json"), "utf8"),
      ) as { candidates: unknown[] };
      assert.equal(starterSession.candidates.length, 2);
    } finally {
      fs.rmSync(starterDir, { recursive: true, force: true });
    }
  } finally {
    if (handle) {
      await handle.close();
    }
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

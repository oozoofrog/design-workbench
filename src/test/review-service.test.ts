import assert from "node:assert/strict";
import { spawn, spawnSync } from "node:child_process";
import fs from "node:fs";
import http from "node:http";
import os from "node:os";
import path from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";
import { type SessionSpec, validateSessionSpec } from "../schema.js";
import {
  listKcSecretHostGates,
  requestKcSecretHostGate,
  validateHostGateFolder,
} from "../kc-secret-gate.js";
import { resolveMountedDrafts } from "../studio/drafts.js";
import {
  computeHubProjectId,
  readPersistedHubProjects,
  upsertPersistedHubProject,
} from "../studio/hub-client.js";
import { truncateUtf8Bytes } from "../studio/remotedebug.js";
import {
  extractCloudflaredUrl,
  extractSwiftailUrl,
  parseSwiftailBridgeLine,
  startReviewService,
} from "../studio/review-service.js";
import { startStudioServer } from "../studio/server.js";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const cliBin = path.resolve(__dirname, "..", "cli.js");

function initTempProject(prefix = "dw-review-"): string {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), prefix));
  const initRun = spawnSync(
    process.execPath,
    [cliBin, "init", "--project", dir, "--example"],
    { encoding: "utf8" },
  );
  assert.equal(initRun.status, 0, initRun.stderr);
  return dir;
}

test("schema + drafts: validates session.drafts and blocks path/symlink escapes", () => {
  const dir = initTempProject("dw-draft-sandbox-");
  const outsideDir = fs.mkdtempSync(path.join(os.tmpdir(), "dw-outside-"));

  try {
    const sessionPath = path.join(dir, ".design-env", "session.json");
    const session = JSON.parse(
      fs.readFileSync(sessionPath, "utf8"),
    ) as SessionSpec;

    const draftFile = path.join(dir, "docs", "design", "ipad-draft.html");
    fs.mkdirSync(path.dirname(draftFile), { recursive: true });
    fs.writeFileSync(draftFile, "<!doctype html><h1>Draft</h1>", "utf8");

    const validSession: SessionSpec = {
      ...session,
      drafts: [
        {
          id: "ipad-draft",
          label: "iPad Draft",
          path: "docs/design/ipad-draft.html",
          candidateId: session.candidates[0]!.id,
        },
      ],
    };
    assert.equal(validateSessionSpec(validSession).ok, true);

    const escapingSession = structuredClone(validSession);
    escapingSession.drafts![0]!.path = "../secret.html";
    assert.equal(validateSessionSpec(escapingSession).ok, false);

    const absSession = structuredClone(validSession);
    absSession.drafts![0]!.path = "/etc/passwd";
    assert.equal(validateSessionSpec(absSession).ok, false);

    // Outside CLI path fails upfront
    const outsideFile = path.join(outsideDir, "secret.html");
    fs.writeFileSync(outsideFile, "<h1>Secret</h1>", "utf8");
    assert.throws(
      () => resolveMountedDrafts(dir, undefined, [outsideFile]),
      /escapes project directory/i,
    );

    // Symlink pointing outside projectDir fails upfront
    const symlinkPath = path.join(dir, "docs", "design", "escape-link.html");
    fs.symlinkSync(outsideFile, symlinkPath);
    assert.throws(
      () =>
        resolveMountedDrafts(dir, undefined, ["docs/design/escape-link.html"]),
      /escapes project directory/i,
    );

    // Valid label=path syntax and directory bundle mounting
    const bundleDir = path.join(dir, "docs", "bundle");
    fs.mkdirSync(bundleDir, { recursive: true });
    fs.writeFileSync(path.join(bundleDir, "index.html"), "<h1>Bundle</h1>", "utf8");
    fs.writeFileSync(path.join(bundleDir, "app.js"), "console.log(1);", "utf8");

    const mounted = resolveMountedDrafts(dir, validSession.drafts, [
      "Interactive Bundle=docs/bundle",
    ]);
    assert.equal(mounted.length, 2);
    assert.equal(mounted[0]!.id, "ipad-draft");
    assert.equal(mounted[1]!.label, "Interactive Bundle");
    assert.equal(mounted[1]!.isDirectory, true);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
    fs.rmSync(outsideDir, { recursive: true, force: true });
  }
});

test("review server: enforces token auth, cookie redirect, security headers, and draft sandboxing", async () => {
  const dir = initTempProject("dw-auth-");
  const draftDir = path.join(dir, "docs", "design");
  fs.mkdirSync(draftDir, { recursive: true });
  fs.writeFileSync(
    path.join(draftDir, "ipad-design-draft.html"),
    "<!doctype html><html><body><h1>Ribbonpage Draft</h1></body></html>",
    "utf8",
  );
  fs.writeFileSync(
    path.join(dir, "secret.txt"),
    "MUST_NOT_LEAK_VIA_DRAFT_SUBPATH",
    "utf8",
  );

  const bundleDir = path.join(dir, "docs", "proto");
  fs.mkdirSync(bundleDir, { recursive: true });
  fs.writeFileSync(
    path.join(bundleDir, "index.html"),
    "<!doctype html><script src='./app.js'></script>",
    "utf8",
  );
  fs.writeFileSync(path.join(bundleDir, "app.js"), "window.__OK = true;", "utf8");

  const handle = await startStudioServer({
    projectDir: dir,
    port: 0,
    host: "127.0.0.1",
    requireAuth: true,
    drafts: [
      "iPad Prototype=docs/design/ipad-design-draft.html",
      "docs/proto",
    ],
  });

  try {
    assert.equal(handle.authEnabled, true);
    assert.ok(handle.authToken && handle.authToken.length >= 32);

    // 1. Unauthorized requests return 401 + no-store headers
    const unauthPage = await fetch(`${handle.url}/`);
    assert.equal(unauthPage.status, 401);
    assert.equal(unauthPage.headers.get("cache-control"), "no-store");
    assert.equal(unauthPage.headers.get("x-robots-tag"), "noindex, nofollow");
    assert.equal(unauthPage.headers.get("referrer-policy"), "no-referrer");

    const unauthApi = await fetch(`${handle.url}/api/session`);
    assert.equal(unauthApi.status, 401);

    const unauthDraft = await fetch(`${handle.url}/drafts/ipad-design-draft`);
    assert.equal(unauthDraft.status, 401);

    // 2. Initial ?t=<token> issues HttpOnly cookie and strips t from Location
    const loginRes = await fetch(
      `${handle.url}/?t=${encodeURIComponent(handle.authToken!)}&keep=1`,
      {
        redirect: "manual",
        headers: { "X-Forwarded-Proto": "https" },
      },
    );
    assert.equal(loginRes.status, 302);
    assert.equal(loginRes.headers.get("location"), "/?keep=1");
    const setCookie = loginRes.headers.get("set-cookie") ?? "";
    assert.ok(setCookie.includes("dw_review_token="));
    assert.ok(setCookie.includes("HttpOnly"));
    assert.ok(setCookie.includes("SameSite=Lax"));
    assert.ok(setCookie.includes("Secure"));

    const cookiePair = setCookie.split(";")[0]!;

    // 3. Authenticated via Cookie works for UI, API, and mounted drafts
    const studioRes = await fetch(`${handle.url}/`, {
      headers: { Cookie: cookiePair },
    });
    assert.equal(studioRes.status, 200);
    const studioHtml = await studioRes.text();
    assert.ok(studioHtml.includes('id="draftFrame"'));
    assert.ok(studioHtml.includes('id="viewDraftBtn"'));
    assert.ok(studioHtml.includes('id="draftOpenFullLink"'));
    assert.ok(studioHtml.includes("@media (max-width: 960px)"));

    const sessRes = await fetch(`${handle.url}/api/session`, {
      headers: { Authorization: `Bearer ${handle.authToken!}` },
    });
    assert.equal(sessRes.status, 200);
    const sessJson = (await sessRes.json()) as {
      drafts: Array<{ id: string; label: string; url: string }>;
    };
    assert.equal(sessJson.drafts.length, 2);
    assert.equal(sessJson.drafts[0]!.label, "iPad Prototype");

    const draftRes = await fetch(`${handle.url}${sessJson.drafts[0]!.url}`, {
      headers: { "X-Review-Token": handle.authToken! },
    });
    assert.equal(draftRes.status, 200);
    assert.ok((await draftRes.text()).includes("Ribbonpage Draft"));

    // Directory bundle redirects /drafts/proto -> /drafts/proto/ and serves relative asset
    const dirRedirect = await fetch(`${handle.url}/drafts/proto`, {
      redirect: "manual",
      headers: { Cookie: cookiePair },
    });
    assert.equal(dirRedirect.status, 302);
    assert.equal(dirRedirect.headers.get("location"), "/drafts/proto/");

    const assetRes = await fetch(`${handle.url}/drafts/proto/app.js`, {
      headers: { Cookie: cookiePair },
    });
    assert.equal(assetRes.status, 200);
    assert.ok((await assetRes.text()).includes("window.__OK = true"));

    // 4. Traversal / escaping paths blocked with 403/404
    const trav1 = await fetch(`${handle.url}/drafts/..%2fsecret.txt`, {
      headers: { Cookie: cookiePair },
    });
    assert.equal(trav1.status, 403);

    const trav2 = await fetch(`${handle.url}/drafts/proto/%2e%2e%2f%2e%2e%2fsecret.txt`, {
      headers: { Cookie: cookiePair },
    });
    assert.equal(trav2.status, 403);

    const travNormalized = await fetch(`${handle.url}/drafts/proto/../../secret.txt`, {
      headers: { Cookie: cookiePair },
    });
    assert.equal(travNormalized.status, 404);

    const rawTravStatus = await new Promise<number>((resolve, reject) => {
      const req = http.request(
        {
          hostname: "127.0.0.1",
          port: handle.port,
          path: "/drafts/proto/../../secret.txt",
          method: "GET",
          headers: { Cookie: cookiePair },
        },
        (res) => {
          res.resume();
          resolve(res.statusCode ?? 0);
        },
      );
      req.on("error", reject);
      req.end();
    });
    assert.equal(rawTravStatus, 403);

    const trav3 = await fetch(
      `${handle.url}/drafts/ipad-design-draft/sibling.html`,
      { headers: { Cookie: cookiePair } },
    );
    assert.equal(trav3.status, 404);
  } finally {
    await handle.close();
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("cloudflared parser + mocked cloudflared tunnel lifecycle", async () => {
  assert.equal(
    extractCloudflaredUrl(
      "2026-12-07T04:00:00Z INF +  https://calm-tide-42.trycloudflare.com  |",
    ),
    "https://calm-tide-42.trycloudflare.com",
  );
  assert.equal(extractCloudflaredUrl("no url here"), null);

  const dir = initTempProject("dw-cf-");
  const mockBinDir = fs.mkdtempSync(path.join(os.tmpdir(), "dw-mock-cf-"));
  const pidFile = path.join(mockBinDir, "cf.pid");
  const mockCf = path.join(mockBinDir, "cloudflared");

  fs.writeFileSync(
    mockCf,
    `#!/bin/sh
exec "${process.execPath}" -e '
const fs = require("node:fs");
fs.writeFileSync(${JSON.stringify(pidFile)}, String(process.pid));
process.stderr.write("INF Requesting new quick Tunnel...\\n");
setTimeout(() => {
  process.stderr.write("INF +  https://ribbon-test-99.trycloudflare.com  |\\n");
}, 40);
process.on("SIGTERM", () => process.exit(0));
setInterval(() => {}, 1000);
' "$@"
`,
    { mode: 0o755 },
  );

  let service: Awaited<ReturnType<typeof startReviewService>> | null = null;
  try {
    service = await startReviewService({
      projectDir: dir,
      transport: "cloudflared",
      cloudflaredBin: mockCf,
      tunnelTimeoutMs: 5000,
    });

    assert.equal(service.transport, "cloudflared");
    assert.ok(
      service.remoteUrl.startsWith(
        "https://ribbon-test-99.trycloudflare.com/?t=",
      ),
    );
    assert.ok(fs.existsSync(pidFile));
    const cfPid = Number.parseInt(fs.readFileSync(pidFile, "utf8"), 10);
    await service.close();
    service = null;

    // Give OS a brief tick to reap child process
    await new Promise((r) => setTimeout(r, 80));
    let stillAlive = true;
    try {
      process.kill(cfPid, 0);
    } catch {
      stillAlive = false;
    }
    assert.equal(stillAlive, false, "cloudflared child should be terminated on close()");
  } finally {
    if (service) {
      await service.close();
    }
    fs.rmSync(dir, { recursive: true, force: true });
    fs.rmSync(mockBinDir, { recursive: true, force: true });
  }
});

test("RemoteDebug bridge: submits review JSON and maps revise/approve callbacks", async () => {
  const dir = initTempProject("dw-rd-");
  const mockBinDir = fs.mkdtempSync(path.join(os.tmpdir(), "dw-mock-rd-"));
  const capturedPayloadPath = path.join(mockBinDir, "captured-review.json");
  const mockRd = path.join(mockBinDir, "rd");

  const draftPath = path.join(dir, "docs", "design", "ipad-design-draft.html");
  fs.mkdirSync(path.dirname(draftPath), { recursive: true });
  fs.writeFileSync(draftPath, "<!doctype html><h1>Draft</h1>", "utf8");

  // Validate UTF-8 byte truncation helper for Korean titles
  const longKoreanTitle = "가".repeat(90); // 270 UTF-8 bytes
  assert.ok(
    Buffer.byteLength(truncateUtf8Bytes(longKoreanTitle, 190), "utf8") <= 190,
  );

  fs.writeFileSync(
    mockRd,
    `#!/bin/sh
exec "${process.execPath}" -e '
const fs = require("node:fs");
const [cmd, arg] = process.argv.slice(1);
if (cmd === "status") {
  console.log(JSON.stringify({
    ok: true,
    projects: [{ name: "HarmonicField", container: ${JSON.stringify(path.join(dir, "HarmonicField.xcodeproj"))} }]
  }));
  process.exit(0);
}
if (cmd === "review") {
  const payload = JSON.parse(fs.readFileSync(arg, "utf8"));
  fs.writeFileSync(${JSON.stringify(capturedPayloadPath)}, JSON.stringify(payload, null, 2));
  console.log(JSON.stringify({
    ok: true,
    review: { id: "rv_test_123", itemId: payload.item_id, revision: 1 },
    deliveryGuidance: "auto-paseo"
  }));
  process.exit(0);
}
console.log(JSON.stringify({ ok: false, error: "unknown cmd" }));
process.exit(1);
' "$@"
`,
    { mode: 0o755 },
  );

  // Create dummy xcodeproj inside projectDir so inferRemoteDebugProject matches it
  fs.mkdirSync(path.join(dir, "HarmonicField.xcodeproj"), { recursive: true });

  const service = await startReviewService({
    projectDir: dir,
    transport: "local",
    drafts: ["docs/design/ipad-design-draft.html"],
    remotedebug: true,
    rdBin: mockRd,
  });

  try {
    assert.ok(service.remotedebug);
    assert.equal(service.remotedebug.reviewId, "rv_test_123");
    assert.ok(fs.existsSync(capturedPayloadPath));

    const submitted = JSON.parse(
      fs.readFileSync(capturedPayloadPath, "utf8"),
    ) as {
      title: string;
      review_url: string;
      project: string;
      callback_url: string;
      callback_token: string;
      media: Array<{ file_path: string }>;
      option_groups: Array<{ id: string; options: Array<{ id: string }> }>;
    };
    assert.ok(Buffer.byteLength(submitted.title, "utf8") <= 200);
    assert.equal(submitted.review_url, service.remoteUrl);
    assert.equal(
      submitted.project,
      path.join(dir, "HarmonicField.xcodeproj"),
    );
    assert.equal(submitted.media.length, 1);
    assert.equal(submitted.option_groups[0]!.id, "candidate");
    assert.equal(submitted.option_groups[0]!.options.length, 3);

    // Ensure review-session.json NEVER leaks authToken or callbackToken
    const sessionMeta = fs.readFileSync(
      path.join(dir, ".design-env", "review-session.json"),
      "utf8",
    );
    assert.equal(sessionMeta.includes(service.authToken), false);
    assert.equal(sessionMeta.includes(submitted.callback_token), false);

    // 1. Callback rejects bad token (401) and forwarded proxy headers (403)
    const badAuth = await fetch(submitted.callback_url, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: "Bearer wrong-token",
      },
      body: JSON.stringify({ decision: "approve" }),
    });
    assert.equal(badAuth.status, 401);

    const proxied = await fetch(submitted.callback_url, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${submitted.callback_token}`,
        "X-Forwarded-For": "203.0.113.10",
      },
      body: JSON.stringify({ decision: "approve" }),
    });
    assert.equal(proxied.status, 403);

    const proxiedTailscale = await fetch(submitted.callback_url, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${submitted.callback_token}`,
        "Tailscale-User-Login": "owner@example.com",
      },
      body: JSON.stringify({ decision: "approve" }),
    });
    assert.equal(proxiedTailscale.status, 403);

    const proxiedProto = await fetch(submitted.callback_url, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${submitted.callback_token}`,
        "X-Forwarded-Proto": "https",
      },
      body: JSON.stringify({ decision: "approve" }),
    });
    assert.equal(proxiedProto.status, 403);

    // 2. Callback decision = revise -> writes feedback.json & updates status
    const chosenId = submitted.option_groups[0]!.options[1]!.id;
    const reviseRes = await fetch(submitted.callback_url, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${submitted.callback_token}`,
      },
      body: JSON.stringify({
        type: "rd.review.decision",
        version: 1,
        decision: "revise",
        selections: { candidate: [chosenId] },
        note: "Need slightly larger reading margins on iPad portrait.",
      }),
    });
    assert.equal(reviseRes.status, 200);
    const reviseData = (await reviseRes.json()) as {
      ok: boolean;
      action: string;
      selectedCandidateId: string;
    };
    assert.equal(reviseData.ok, true);
    assert.equal(reviseData.action, "feedback_saved");
    assert.equal(reviseData.selectedCandidateId, chosenId);
    assert.equal(
      fs.existsSync(path.join(dir, ".design-env", "feedback.json")),
      true,
    );

    const statusRes1 = await fetch(
      `http://127.0.0.1:${service.port}/api/review/status`,
      { headers: { "X-Review-Token": service.authToken } },
    );
    assert.equal(statusRes1.status, 200);
    const statusJson1 = (await statusRes1.json()) as { status: string };
    assert.equal(statusJson1.status, "feedback_received");

    // 3. Callback decision = approve -> writes decisions.json + compiles artifacts
    const approveRes = await fetch(submitted.callback_url, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${submitted.callback_token}`,
      },
      body: JSON.stringify({
        type: "rd.review.decision",
        version: 1,
        decision: "approve",
        selections: { candidate: [chosenId] },
        note: "Approved from RemoteDebug iPad inbox.",
      }),
    });
    assert.equal(approveRes.status, 200);
    const approveData = (await approveRes.json()) as {
      ok: boolean;
      action: string;
      writtenFiles: string[];
    };
    assert.equal(approveData.ok, true);
    assert.equal(approveData.action, "finalized");
    assert.ok(approveData.writtenFiles.includes(".design-env/decisions.json"));
    assert.ok(approveData.writtenFiles.includes("DESIGN.md"));
    assert.equal(fs.existsSync(path.join(dir, "DESIGN.md")), true);

    const statusRes2 = await fetch(
      `http://127.0.0.1:${service.port}/api/review/status`,
      { headers: { "X-Review-Token": service.authToken } },
    );
    const statusJson2 = (await statusRes2.json()) as { status: string };
    assert.equal(statusJson2.status, "finalized");
  } finally {
    await service.close();
    fs.rmSync(dir, { recursive: true, force: true });
    fs.rmSync(mockBinDir, { recursive: true, force: true });
  }
});

test("review service: TTL expiry closes server and resolves waitForDecision", async () => {
  const dir = initTempProject("dw-ttl-");
  const service = await startReviewService({
    projectDir: dir,
    transport: "local",
    ttlMinutes: 0.003, // ~180ms
  });

  try {
    const outcome = await service.waitForDecision();
    assert.equal(outcome.status, "expired");
    assert.equal(outcome.source, "ttl");
  } finally {
    await service.close();
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("CLI review --transport local --draft --wait --json exits cleanly with valid JSON on decision", async () => {
  const dir = initTempProject("dw-cli-wait-");
  const draftPath = path.join(dir, "docs", "draft.html");
  fs.mkdirSync(path.dirname(draftPath), { recursive: true });
  fs.writeFileSync(draftPath, "<!doctype html><h1>CLI Wait Draft</h1>", "utf8");

  const token = "cli-test-capability-token-0123456789";

  try {
    const child = spawn(
      process.execPath,
      [
        cliBin,
        "review",
        "--project",
        dir,
        "--transport",
        "local",
        "--draft",
        "docs/draft.html",
        "--token",
        token,
        "--wait",
        "--json",
      ],
      { stdio: ["ignore", "pipe", "pipe"] },
    );

    let stdout = "";
    let stderr = "";
    child.stdout.on("data", (d: Buffer) => {
      stdout += d.toString("utf8");
    });
    child.stderr.on("data", (d: Buffer) => {
      stderr += d.toString("utf8");
    });

    // Wait until stderr announces Local URL
    const localUrl = await new Promise<string>((resolve, reject) => {
      const deadline = setTimeout(
        () => reject(new Error(`CLI review timed out. stderr=${stderr}`)),
        8000,
      );
      const check = () => {
        const m = stderr.match(/Local URL:\s+(http:\/\/127\.0\.0\.1:\d+\/\?t=\S+)/);
        if (m) {
          clearTimeout(deadline);
          resolve(m[1]!);
        }
      };
      child.stderr.on("data", check);
      child.once("exit", (code) => {
        clearTimeout(deadline);
        reject(new Error(`CLI exited early (${code}): ${stderr}`));
      });
    });

    const origin = new URL(localUrl).origin;
    const sessRes = await fetch(`${origin}/api/session`, {
      headers: { Authorization: `Bearer ${token}` },
    });
    assert.equal(sessRes.status, 200);
    const sessJson = (await sessRes.json()) as {
      session: {
        candidates: Array<{ id: string; defaultDials: unknown; default3D: unknown }>;
      };
    };
    const cand = sessJson.session.candidates[0]!;

    const fbRes = await fetch(`${origin}/api/feedback`, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${token}`,
      },
      body: JSON.stringify({
        selectedCandidateId: cand.id,
        dials: cand.defaultDials,
        dials3D: cand.default3D,
        rejectedPatterns: [],
        notes: "Looks good for Round 2.",
      }),
    });
    assert.equal(fbRes.status, 200);

    const exitCode = await new Promise<number | null>((resolve) => {
      child.once("exit", resolve);
    });
    assert.equal(exitCode, 0, stderr);

    const result = JSON.parse(stdout) as {
      ok: boolean;
      status: string;
      transport: string;
      outcome: { status: string; source: string };
    };
    assert.equal(result.ok, true);
    assert.equal(result.status, "feedback_received");
    assert.equal(result.transport, "local");
    assert.equal(result.outcome.source, "studio");
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("swiftail parser + mocked swiftail bridge adapter lifecycle", async () => {
  assert.equal(
    extractSwiftailUrl("ready at https://dw-mac.tail0001.ts.net/path"),
    "https://dw-mac.tail0001.ts.net",
  );
  assert.deepEqual(
    parseSwiftailBridgeLine(
      JSON.stringify({
        event: "needs_login",
        loginUrl: "https://login.tailscale.com/a/example",
      }),
    ),
    { event: "needs_login", loginUrl: "https://login.tailscale.com/a/example" },
  );
  assert.deepEqual(
    parseSwiftailBridgeLine(
      JSON.stringify({
        event: "waiting_certificate",
        domain: "dw-mac.tail0001.ts.net",
      }),
    ),
    { event: "waiting_certificate", domain: "dw-mac.tail0001.ts.net" },
  );
  assert.deepEqual(
    parseSwiftailBridgeLine(
      JSON.stringify({
        event: "ready",
        url: "https://dw-mac.tail0001.ts.net/",
        owner: "owner@example.com",
      }),
    ),
    {
      event: "ready",
      url: "https://dw-mac.tail0001.ts.net",
      owner: "owner@example.com",
    },
  );

  const dir = initTempProject("dw-sw-");
  const mockBinDir = fs.mkdtempSync(path.join(os.tmpdir(), "dw-mock-sw-"));
  const pidFile = path.join(mockBinDir, "sw.pid");
  const argsFile = path.join(mockBinDir, "sw.args.json");
  const mockSw = path.join(mockBinDir, "design-workbench-swiftail");

  fs.writeFileSync(
    mockSw,
    `#!/bin/sh
exec "${process.execPath}" -e '
const fs = require("node:fs");
fs.writeFileSync(${JSON.stringify(pidFile)}, String(process.pid));
fs.writeFileSync(${JSON.stringify(argsFile)}, JSON.stringify(process.argv.slice(1)));
console.log(JSON.stringify({ event: "needs_login", loginUrl: "https://login.tailscale.com/a/mock" }));
setTimeout(() => {
  console.log(JSON.stringify({ event: "waiting_certificate", domain: "custom-dw.tail0001.ts.net" }));
}, 25);
setTimeout(() => {
  console.log(JSON.stringify({ event: "ready", url: "https://custom-dw.tail0001.ts.net", owner: "owner@example.com" }));
}, 50);
process.on("SIGTERM", () => process.exit(0));
setInterval(() => {}, 1000);
' -- "$@"
`,
    { mode: 0o755 },
  );

  let service: Awaited<ReturnType<typeof startReviewService>> | null = null;
  const seenEvents: string[] = [];
  try {
    service = await startReviewService({
      projectDir: dir,
      transport: "swiftail",
      swiftailBin: mockSw,
      swiftailHostname: "custom-dw",
      swiftailTimeoutMs: 5000,
      onSwiftailEvent: (ev) => seenEvents.push(ev.event),
    });

    assert.equal(service.transport, "swiftail");
    assert.ok(
      service.remoteUrl.startsWith("https://custom-dw.tail0001.ts.net/?t="),
    );
    assert.deepEqual(seenEvents, [
      "needs_login",
      "waiting_certificate",
      "ready",
    ]);

    const passedArgs = JSON.parse(fs.readFileSync(argsFile, "utf8")) as string[];
    assert.deepEqual(passedArgs, [
      "--upstream",
      `http://127.0.0.1:${service.port}`,
      "--hostname",
      "custom-dw",
    ]);

    const statusRes = await fetch(
      `http://127.0.0.1:${service.port}/api/review/status`,
      { headers: { "X-Review-Token": service.authToken } },
    );
    assert.equal(statusRes.status, 200);
    const statusJson = (await statusRes.json()) as {
      transport: string;
      swiftail: { url?: string; owner?: string } | null;
    };
    assert.equal(statusJson.transport, "swiftail");
    assert.equal(statusJson.swiftail?.owner, "owner@example.com");

    const persisted = fs.readFileSync(
      path.join(dir, ".design-env", "review-session.json"),
      "utf8",
    );
    assert.equal(persisted.includes(service.authToken), false);

    const swPid = Number.parseInt(fs.readFileSync(pidFile, "utf8"), 10);
    await service.close();
    service = null;

    await new Promise((r) => setTimeout(r, 80));
    let alive = true;
    try {
      process.kill(swPid, 0);
    } catch {
      alive = false;
    }
    assert.equal(alive, false, "swiftail helper should be terminated on close()");
  } finally {
    if (service) {
      await service.close();
    }
    fs.rmSync(dir, { recursive: true, force: true });
    fs.rmSync(mockBinDir, { recursive: true, force: true });
  }
});

test("realtime SSE: streams snapshot, live_state, draft_updated, and builds appUrl + pushAppLink", async () => {
  const dir = initTempProject("dw-sse-");
  const draftPath = path.join(dir, "docs", "design", "live-draft.html");
  fs.mkdirSync(path.dirname(draftPath), { recursive: true });
  fs.writeFileSync(draftPath, "<!doctype html><h1>v1</h1>", "utf8");

  const mockBinDir = fs.mkdtempSync(path.join(os.tmpdir(), "dw-mock-link-"));
  const capturedLinkPath = path.join(mockBinDir, "captured-link.json");
  const mockRd = path.join(mockBinDir, "rd");
  fs.writeFileSync(
    mockRd,
    `#!/bin/sh
exec "${process.execPath}" -e '
const fs = require("node:fs");
const [cmd, ...rest] = process.argv.slice(1);
if (cmd === "status") {
  console.log(JSON.stringify({ ok: true, projects: [] }));
  process.exit(0);
}
if (cmd === "link") {
  fs.writeFileSync(${JSON.stringify(capturedLinkPath)}, JSON.stringify(rest));
  console.log(JSON.stringify({ ok: true }));
  process.exit(0);
}
console.log(JSON.stringify({ ok: false, error: "unsupported" }));
process.exit(1);
' -- "$@"
`,
    { mode: 0o755 },
  );

  let service: Awaited<ReturnType<typeof startReviewService>> | null = null;
  const abortCtrl = new AbortController();

  try {
    service = await startReviewService({
      projectDir: dir,
      transport: "local",
      drafts: ["docs/design/live-draft.html"],
      pushAppLink: true,
      rdBin: mockRd,
    });

    const expectedAppUrl = `design-workbench://connect?url=${encodeURIComponent(service.remoteUrl)}`;
    assert.equal(service.appUrl, expectedAppUrl);
    assert.ok(service.pushedLink?.ok);
    const linkArgs = JSON.parse(fs.readFileSync(capturedLinkPath, "utf8")) as string[];
    assert.equal(linkArgs[0], expectedAppUrl);

    const sseRes = await fetch(
      `http://127.0.0.1:${service.port}/api/events`,
      {
        headers: { "X-Review-Token": service.authToken },
        signal: abortCtrl.signal,
      },
    );
    assert.equal(sseRes.status, 200);
    assert.ok(
      (sseRes.headers.get("content-type") ?? "").includes("text/event-stream"),
    );

    const reader = sseRes.body!.getReader();
    const decoder = new TextDecoder();
    let buffer = "";
    const events: Array<{ event: string; data: Record<string, unknown> }> = [];

    const waitForEvent = async (
      name: string,
      timeoutMs = 5000,
    ): Promise<Record<string, unknown>> => {
      const deadline = Date.now() + timeoutMs;
      while (Date.now() < deadline) {
        const idx = events.findIndex((e) => e.event === name);
        if (idx !== -1) {
          return events.splice(idx, 1)[0]!.data;
        }
        const chunk = await Promise.race([
          reader.read(),
          new Promise<never>((_, rej) =>
            setTimeout(() => rej(new Error(`Timed out waiting for SSE ${name}`)), 3000),
          ),
        ]);
        if (chunk.done) {
          break;
        }
        buffer += decoder.decode(chunk.value, { stream: true });
        let sep: number;
        while ((sep = buffer.indexOf("\n\n")) !== -1) {
          const block = buffer.slice(0, sep);
          buffer = buffer.slice(sep + 2);
          let evName = "message";
          const dataLines: string[] = [];
          for (const line of block.split(/\r?\n/)) {
            if (line.startsWith("event:")) {
              evName = line.slice(6).trim();
            } else if (line.startsWith("data:")) {
              dataLines.push(line.slice(5).trim());
            }
          }
          if (dataLines.length > 0) {
            events.push({
              event: evName,
              data: JSON.parse(dataLines.join("\n")) as Record<string, unknown>,
            });
          }
        }
      }
      throw new Error(`Missing SSE event: ${name}`);
    };

    // 1. Snapshot arrives immediately
    const snap = await waitForEvent("snapshot");
    const sessObj = snap.session as {
      candidates: Array<{ id: string; defaultDials: Record<string, number>; default3D: unknown }>;
    };
    const cand = sessObj.candidates[1]!;

    // 2. POST /api/live-state broadcasts live_state over SSE
    const postRes = await fetch(
      `http://127.0.0.1:${service.port}/api/live-state`,
      {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          Authorization: `Bearer ${service.authToken}`,
        },
        body: JSON.stringify({
          selectedCandidateId: cand.id,
          dials: { ...cand.defaultDials, density: 77 },
          dials3D: cand.default3D,
          rejectedPatterns: ["nested-cards"],
          notes: "Synced live from iPad",
          clientId: "ipad-client-1",
        }),
      },
    );
    assert.equal(postRes.status, 200);
    const liveEvent = await waitForEvent("live_state");
    const liveState = liveEvent.liveState as {
      selectedCandidateId: string;
      dials: { density: number };
      notes: string;
      clientId: string;
    };
    assert.equal(liveState.selectedCandidateId, cand.id);
    assert.equal(liveState.dials.density, 77);
    assert.equal(liveState.notes, "Synced live from iPad");
    assert.equal(liveState.clientId, "ipad-client-1");

    // 3. Modifying mounted draft file triggers draft_updated over SSE
    fs.writeFileSync(draftPath, "<!doctype html><h1>v2</h1>", "utf8");
    const draftEvent = await waitForEvent("draft_updated");
    assert.equal(draftEvent.draftId, "live-draft");
  } finally {
    abortCtrl.abort();
    if (service) {
      await service.close();
    }
    fs.rmSync(dir, { recursive: true, force: true });
    fs.rmSync(mockBinDir, { recursive: true, force: true });
  }
});

test("security hardening + kc-secret host-gate bridge: enforces Host guard, callback Origin/Sec-Fetch-Site block, POST /api/auth/exchange, and mocked kc-secret gate", async () => {
  const dir = initTempProject("dw-hardening-");
  const mockBinDir = fs.mkdtempSync(path.join(os.tmpdir(), "dw-mock-kc-"));
  const appsDir = path.join(dir, "Apps");
  fs.mkdirSync(appsDir, { recursive: true });
  const mockKc = path.join(mockBinDir, "kc-secret");
  const invokedArgsPath = path.join(mockBinDir, "kc-args.json");

  fs.writeFileSync(
    mockKc,
    `#!/bin/sh
exec "${process.execPath}" -e '
const fs = require("node:fs");
const args = process.argv.slice(1);
fs.writeFileSync(${JSON.stringify(invokedArgsPath)}, JSON.stringify(args));
if (args[0] === "gate" && args[1] === "list") {
  console.log(JSON.stringify({ ok: true, pending_count: 0, pending_gates: [], status: { permission_state: "enabled", is_enabled: true } }));
  process.exit(0);
}
if (args[0] === "gate" && args[1] === "request") {
  const pIdx = args.indexOf("--path");
  console.log(JSON.stringify({
    ok: true,
    action: args[args.indexOf("--action") + 1],
    canonical_folder_path: pIdx >= 0 ? args[pIdx + 1] : null,
    executed: true,
    verified: true
  }));
  process.exit(0);
}
console.error("unexpected args");
process.exit(2);
' -- "$@"
`,
    { mode: 0o755 },
  );

  // 1. Unauthenticated local loopback server rejects DNS-rebinding Host headers (403)
  const localHandle = await startStudioServer({
    projectDir: dir,
    host: "127.0.0.1",
  });
  // 2. Authenticated server enforces CSRF Origin/Sec-Fetch-Site checks and supports POST /api/auth/exchange
  const expiresAt = new Date(Date.now() + 15 * 60 * 1000).toISOString();
  const callbackSecret = "cb_secret_hardening_123";
  const authHandle = await startStudioServer({
    projectDir: dir,
    host: "127.0.0.1",
    requireAuth: true,
    callbackToken: callbackSecret,
    expiresAt,
  });

  try {
    const evilHostStatus = await new Promise<number>((resolve, reject) => {
      const req = http.request(
        {
          hostname: "127.0.0.1",
          port: localHandle.port,
          path: "/api/health",
          method: "GET",
          headers: { Host: "evil.attacker:4120" },
        },
        (res) => {
          res.resume();
          resolve(res.statusCode ?? 0);
        },
      );
      req.on("error", reject);
      req.end();
    });
    assert.equal(evilHostStatus, 403);

    const okHostRes = await fetch(`${localHandle.url}/api/health`);
    assert.equal(okHostRes.status, 200);

    // Callback with Origin header or Sec-Fetch-Site: cross-site is rejected 403 even with valid callbackToken
    const originBlocked = await fetch(`${authHandle.url}/api/remotedebug-callback`, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${callbackSecret}`,
        Origin: "https://evil.example",
      },
      body: JSON.stringify({ decision: "hold", option_id: "calm-atelier" }),
    });
    assert.equal(originBlocked.status, 403);

    const secFetchBlocked = await fetch(`${authHandle.url}/api/remotedebug-callback`, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${callbackSecret}`,
        "Sec-Fetch-Site": "cross-site",
      },
      body: JSON.stringify({ decision: "hold", option_id: "calm-atelier" }),
    });
    assert.equal(secFetchBlocked.status, 403);

    // 401 HTML body contains #t= fragment exchange fallback without putting token in query string
    const unauthPage = await fetch(`${authHandle.url}/`);
    assert.equal(unauthPage.status, 401);
    const unauthHtml = await unauthPage.text();
    assert.ok(unauthHtml.includes("/api/auth/exchange"));

    // POST /api/auth/exchange sets HttpOnly cookie with bounded Max-Age
    const exchangeBad = await fetch(`${authHandle.url}/api/auth/exchange`, {
      method: "POST",
      headers: { "X-Review-Token": "wrong-token" },
    });
    assert.equal(exchangeBad.status, 401);

    const exchangeOk = await fetch(`${authHandle.url}/api/auth/exchange`, {
      method: "POST",
      headers: { "X-Review-Token": authHandle.authToken! },
    });
    assert.equal(exchangeOk.status, 200);
    const cookieHeader = exchangeOk.headers.get("set-cookie") ?? "";
    assert.ok(cookieHeader.includes("dw_review_token="));
    assert.ok(cookieHeader.includes("HttpOnly"));
    assert.ok(cookieHeader.includes("Max-Age="));

    const cookiePair = cookieHeader.split(";")[0]!;
    const sessionAfterExchange = await fetch(`${authHandle.url}/api/session`, {
      headers: { Cookie: cookiePair },
    });
    assert.equal(sessionAfterExchange.status, 200);

    // 3. Host gate validation & mocked kc-secret bridge
    assert.throws(() => validateHostGateFolder("relative/Apps"), /absolute/);
    assert.throws(() => validateHostGateFolder("/System"), /protected/i);
    assert.throws(() => validateHostGateFolder("/Library/Preferences"), /protected/i);

    const listed = await listKcSecretHostGates({ kcSecretBin: mockKc });
    assert.equal(listed.ok, true);

    const approved = await requestKcSecretHostGate({
      action: "xcode-mcp-allow-folder",
      folderPath: appsDir,
      reason: "Unit test gate",
      remote: true,
      timeoutSeconds: 60,
      kcSecretBin: mockKc,
    });
    assert.equal(approved.ok, true);
    assert.equal(approved.verified, true);
    assert.equal(approved.canonical_folder_path, fs.realpathSync(appsDir));

    const argsUsed = JSON.parse(fs.readFileSync(invokedArgsPath, "utf8")) as string[];
    assert.ok(argsUsed.includes("xcode-mcp-allow-folder"));
    assert.ok(argsUsed.includes("--remote"));
  } finally {
    await localHandle.close();
    await authHandle.close();
    fs.rmSync(dir, { recursive: true, force: true });
    fs.rmSync(mockBinDir, { recursive: true, force: true });
  }
});

test("resilient --push-app-link, --app-review-url, Web Studio connect-info/QR SVG, and Swiftail needs_login timeout extension", async () => {
  const dir = initTempProject("dw-resilient-");
  const mockBinDir = fs.mkdtempSync(path.join(os.tmpdir(), "dw-mock-resilient-"));
  const capturedReviewPath = path.join(mockBinDir, "review-payload.json");
  const mockRd = path.join(mockBinDir, "rd");
  const mockSw = path.join(mockBinDir, "design-workbench-swiftail");

  fs.writeFileSync(
    mockRd,
    `#!/bin/sh
exec "${process.execPath}" -e '
const fs = require("node:fs");
const args = process.argv.slice(1);
if (args[0] === "status") {
  console.log(JSON.stringify({ ok: true, sharing: true, projects: [{ name: "Audio Synth", container: ${JSON.stringify(dir)} }] }));
  process.exit(0);
} else if (args[0] === "review") {
  fs.copyFileSync(args[1], ${JSON.stringify(capturedReviewPath)});
  console.log(JSON.stringify({ ok: true, reviewId: "rev_resilient_1", itemId: "audio-synth-round-1", revision: 1 }));
  process.exit(0);
} else if (args[0] === "link") {
  setTimeout(() => { process.exit(0); }, 2000);
} else {
  process.exit(1);
}
' -- "$@"
`,
    { mode: 0o755 },
  );

  fs.writeFileSync(
    mockSw,
    `#!/bin/sh
exec "${process.execPath}" -e '
console.log(JSON.stringify({ event: "needs_login", loginUrl: "https://login.tailscale.com/a/mock-login" }));
setTimeout(() => {
  console.log(JSON.stringify({ event: "ready", url: "https://dw-resilient.tail0001.ts.net", owner: "owner@example.com" }));
}, 1500);
process.on("SIGTERM", () => process.exit(0));
setInterval(() => {}, 1000);
' -- "$@"
`,
    { mode: 0o755 },
  );

  let service: Awaited<ReturnType<typeof startReviewService>> | null = null;
  const warnings: string[] = [];
  const swiftailEvents: string[] = [];
  try {
    service = await startReviewService({
      projectDir: dir,
      transport: "swiftail",
      swiftailBin: mockSw,
      swiftailTimeoutMs: 1200,
      swiftailLoginTimeoutMs: 4000,
      onSwiftailEvent: (ev) => swiftailEvents.push(ev.event),
      remotedebug: true,
      pushAppLink: true,
      useAppReviewUrl: true,
      linkTimeoutMs: 250,
      rdBin: mockRd,
      onWarning: (msg) => warnings.push(msg),
    });

    assert.deepEqual(swiftailEvents, ["needs_login", "ready"]);
    assert.equal(service.transport, "swiftail");
    assert.ok(service.remoteUrl.startsWith("https://dw-resilient.tail0001.ts.net/?t="));
    assert.ok(service.appUrl.startsWith("design-workbench://connect?url="));
    assert.equal(service.pushedLink?.ok, false);
    assert.ok(warnings.some((w) => w.includes("--push-app-link skipped")));

    const submitted = JSON.parse(fs.readFileSync(capturedReviewPath, "utf8")) as {
      review_url: string;
      summary: string;
    };
    assert.equal(submitted.review_url, service.appUrl);
    assert.ok(submitted.summary.includes("design-workbench://connect?url="));

    const jsonOut = service.toJsonPayload();
    assert.equal(jsonOut.ok, true);
    assert.equal((jsonOut.pushedLink as { ok: boolean }).ok, false);

    // Web Studio connect-info, QR SVG, and HTML launcher UI
    const infoRes = await fetch(`http://127.0.0.1:${service.port}/api/review/connect-info`, {
      headers: { Authorization: `Bearer ${service.authToken}` },
    });
    assert.equal(infoRes.status, 200);
    const infoJson = (await infoRes.json()) as {
      ok: boolean;
      remoteUrl: string;
      appUrl: string;
    };
    assert.equal(infoJson.ok, true);
    assert.equal(infoJson.remoteUrl, service.remoteUrl);
    assert.equal(infoJson.appUrl, service.appUrl);

    const qrRes = await fetch(`http://127.0.0.1:${service.port}/api/review/qr.svg`, {
      headers: { Authorization: `Bearer ${service.authToken}` },
    });
    assert.equal(qrRes.status, 200);
    assert.ok((qrRes.headers.get("content-type") ?? "").includes("image/svg+xml"));
    const svg = await qrRes.text();
    assert.ok(svg.includes("<svg") && svg.includes("<path d=\"M"));

    const htmlRes = await fetch(`http://127.0.0.1:${service.port}/`, {
      headers: { "X-Review-Token": service.authToken },
    });
    assert.equal(htmlRes.status, 200);
    const html = await htmlRes.text();
    assert.ok(html.includes('id="openStudioAppTrigger"'));
    assert.ok(html.includes('id="openStudioAppDirectLink"'));
    assert.ok(html.includes('id="studioAppQrImg"'));
  } finally {
    if (service) {
      await service.close();
    }
    fs.rmSync(dir, { recursive: true, force: true });
    fs.rmSync(mockBinDir, { recursive: true, force: true });
  }
});

test("transport auto falls back from unauthenticated swiftail (needs_login) to cloudflared HTTPS tunnel", async () => {
  const dir = initTempProject("dw-auto-fallback-");
  const mockBinDir = fs.mkdtempSync(path.join(os.tmpdir(), "dw-mock-fallback-"));
  const mockSw = path.join(mockBinDir, "design-workbench-swiftail");
  const mockCf = path.join(mockBinDir, "cloudflared");

  fs.writeFileSync(
    mockSw,
    `#!/bin/sh
exec "${process.execPath}" -e '
console.log(JSON.stringify({ event: "needs_login", loginUrl: "https://login.tailscale.com/a/mock-unauth" }));
process.on("SIGTERM", () => process.exit(0));
setInterval(() => {}, 1000);
' -- "$@"
`,
    { mode: 0o755 },
  );

  fs.writeFileSync(
    mockCf,
    `#!/bin/sh
exec "${process.execPath}" -e '
console.error("INF +--------------------------------------------------------------------------------------------+");
console.error("INF |  https://fallback-tunnel.trycloudflare.com                                                 |");
process.on("SIGTERM", () => process.exit(0));
setInterval(() => {}, 1000);
' -- "$@"
`,
    { mode: 0o755 },
  );

  let service: Awaited<ReturnType<typeof startReviewService>> | null = null;
  const warnings: string[] = [];
  try {
    service = await startReviewService({
      projectDir: dir,
      transport: "auto",
      swiftailBin: mockSw,
      cloudflaredBin: mockCf,
      tunnelTimeoutMs: 5000,
      onWarning: (msg) => warnings.push(msg),
    });

    assert.equal(service.transport, "cloudflared");
    assert.ok(service.remoteUrl.startsWith("https://fallback-tunnel.trycloudflare.com/?t="));
    assert.equal(service.getStatus().transport, "cloudflared");
    assert.ok(warnings.some((w) => w.includes("falling back to cloudflared")));
  } finally {
    if (service) {
      await service.close();
    }
    fs.rmSync(dir, { recursive: true, force: true });
    fs.rmSync(mockBinDir, { recursive: true, force: true });
  }
});

test("cloudflared quick tunnel retries transient HTTP 429 Tunnelstore errors and succeeds", async () => {
  const dir = initTempProject("dw-cf-retry-");
  const mockBinDir = fs.mkdtempSync(path.join(os.tmpdir(), "dw-mock-cf-retry-"));
  const counterFile = path.join(mockBinDir, "attempts.txt");
  const mockCfTransient = path.join(mockBinDir, "cloudflared");

  fs.writeFileSync(
    mockCfTransient,
    `#!/bin/sh
exec "${process.execPath}" -e '
const fs = require("node:fs");
const file = ${JSON.stringify(counterFile)};
const count = fs.existsSync(file) ? Number(fs.readFileSync(file, "utf8").trim()) + 1 : 1;
fs.writeFileSync(file, String(count), "utf8");
if (count === 1) {
  console.error("ERR failed to request quick Tunnel: quick tunnel provisioning failed with status 429: [10000] Tunnelstore request failed");
  process.exit(1);
}
console.error("INF |  https://retry-recovered.trycloudflare.com  |");
process.on("SIGTERM", () => process.exit(0));
setInterval(() => {}, 1000);
' -- "$@"
`,
    { mode: 0o755 },
  );

  let service: Awaited<ReturnType<typeof startReviewService>> | null = null;
  const warnings: string[] = [];
  try {
    service = await startReviewService({
      projectDir: dir,
      transport: "cloudflared",
      cloudflaredBin: mockCfTransient,
      tunnelTimeoutMs: 5000,
      cloudflaredRetryDelayMs: 40,
      onWarning: (msg) => warnings.push(msg),
    });

    assert.equal(service.transport, "cloudflared");
    assert.ok(
      service.remoteUrl.startsWith("https://retry-recovered.trycloudflare.com/?t="),
    );
    assert.equal(fs.readFileSync(counterFile, "utf8").trim(), "2");
    assert.ok(warnings.some((w) => w.includes("[cloudflared]")));

    const nonTransientCounterFile = path.join(mockBinDir, "non-transient-attempts.txt");
    const mockCfFatal = path.join(mockBinDir, "cloudflared-fatal");
    fs.writeFileSync(
      mockCfFatal,
      `#!/bin/sh
exec "${process.execPath}" -e '
const fs = require("node:fs");
const file = ${JSON.stringify(nonTransientCounterFile)};
const count = fs.existsSync(file) ? Number(fs.readFileSync(file, "utf8").trim()) + 1 : 1;
fs.writeFileSync(file, String(count), "utf8");
console.error("ERR unknown flag --bad");
process.exit(1);
' -- "$@"
`,
      { mode: 0o755 },
    );

    await assert.rejects(
      () =>
        startReviewService({
          projectDir: dir,
          transport: "cloudflared",
          cloudflaredBin: mockCfFatal,
          tunnelTimeoutMs: 5000,
          cloudflaredRetryDelayMs: 40,
        }),
      /ERR unknown flag --bad/,
    );
    assert.equal(fs.readFileSync(nonTransientCounterFile, "utf8").trim(), "1");
  } finally {
    if (service) {
      await service.close();
    }
    fs.rmSync(dir, { recursive: true, force: true });
    fs.rmSync(mockBinDir, { recursive: true, force: true });
  }
});

async function startMockMacHubServer(opts: {
  pairedPeerCount: number;
  nodeState?: string;
}): Promise<{
  hubStateDir: string;
  registrations: Array<Record<string, unknown>>;
  unregistrations: Array<Record<string, unknown>>;
  getReloadCount: () => number;
  getWokenProjectIds: () => string[];
  close: () => Promise<void>;
}> {
  const hubStateDir = fs.mkdtempSync(path.join(os.tmpdir(), "dw-mock-hub-"));
  const hubToken = "mock-hub-secret-token";
  const registrations: Array<Record<string, unknown>> = [];
  const unregistrations: Array<Record<string, unknown>> = [];
  const activeRegistrations = new Map<string, Record<string, unknown>>();
  let reloadCount = 0;
  const wokenProjectIds: string[] = [];

  const statusPayload = {
    version: 1,
    pid: process.pid,
    port: 0,
    hubToken: "",
    hostId: "host_mock_mac",
    hostName: "Mock Studio Mac",
    fqdn: "mock-mac.example.ts.net",
    nodeState: opts.nodeState ?? "running",
    pairedPeerCount: opts.pairedPeerCount,
    updatedAt: new Date().toISOString(),
  };

  const server = http.createServer(async (req, res) => {
    assert.equal(req.headers.origin, undefined);
    assert.equal(req.headers.authorization, `Bearer ${hubToken}`);

    const chunks: Buffer[] = [];
    for await (const chunk of req) {
      chunks.push(Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk));
    }
    const rawBody = Buffer.concat(chunks).toString("utf8");
    const parsedBody = rawBody
      ? (JSON.parse(rawBody) as Record<string, unknown>)
      : {};

    if (req.method === "GET" && req.url === "/v1/local/status") {
      res.writeHead(200, { "Content-Type": "application/json" });
      res.end(JSON.stringify(statusPayload));
      return;
    }
    if (req.method === "GET" && req.url === "/v1/local/projects") {
      const projects = Array.from(activeRegistrations.values()).map((r) => ({
        projectId: r.projectId,
        activity: "live",
        localPort: r.port,
      }));
      res.writeHead(200, { "Content-Type": "application/json" });
      res.end(JSON.stringify({ ok: true, projects }));
      return;
    }
    if (req.method === "POST" && req.url === "/v1/local/sessions") {
      registrations.push(parsedBody);
      if (typeof parsedBody.projectId === "string") {
        activeRegistrations.set(parsedBody.projectId, parsedBody);
      }
      res.writeHead(200, { "Content-Type": "application/json" });
      res.end(JSON.stringify({ ok: true, projectId: parsedBody.projectId }));
      return;
    }
    if (req.method === "POST" && req.url === "/v1/local/sessions/unregister") {
      unregistrations.push(parsedBody);
      if (typeof parsedBody.projectId === "string") {
        activeRegistrations.delete(parsedBody.projectId);
      }
      res.writeHead(200, { "Content-Type": "application/json" });
      res.end(JSON.stringify({ ok: true }));
      return;
    }
    if (req.method === "POST" && req.url === "/v1/local/projects/reload") {
      reloadCount += 1;
      res.writeHead(200, { "Content-Type": "application/json" });
      res.end(JSON.stringify({ ok: true }));
      return;
    }
    if (req.method === "POST" && req.url === "/v1/local/projects/wake") {
      const pid = typeof parsedBody.projectId === "string" ? parsedBody.projectId : "";
      wokenProjectIds.push(pid);
      res.writeHead(200, { "Content-Type": "application/json" });
      res.end(JSON.stringify({ ok: true, projectId: pid, port: 49999 }));
      return;
    }
    res.writeHead(404);
    res.end();
  });

  await new Promise<void>((resolve) => {
    server.listen(0, "127.0.0.1", () => resolve());
  });
  const addr = server.address();
  assert.ok(addr && typeof addr !== "string");
  statusPayload.port = addr.port;

  fs.writeFileSync(
    path.join(hubStateDir, "hub.json"),
    JSON.stringify({
      ...statusPayload,
      hubToken,
    }),
    { mode: 0o600 },
  );

  return {
    hubStateDir,
    registrations,
    unregistrations,
    getReloadCount: () => reloadCount,
    getWokenProjectIds: () => [...wokenProjectIds],
    close: async () => {
      await new Promise<void>((resolve) => server.close(() => resolve()));
      fs.rmSync(hubStateDir, { recursive: true, force: true });
    },
  };
}

test("startReviewService auto-selects 'hub' transport when Mac Hub is running with paired peers and hands off final snapshot on close", async () => {
  const dir = initTempProject("dw-hub-auto-");
  const mockHub = await startMockMacHubServer({ pairedPeerCount: 1 });
  let service: Awaited<ReturnType<typeof startReviewService>> | null = null;
  const expectedProjectId = computeHubProjectId(dir);

  try {
    service = await startReviewService({
      projectDir: dir,
      transport: "auto",
      hubStateDir: mockHub.hubStateDir,
      autoLaunchHub: false,
      swiftailBin: "/nonexistent/swiftail",
      cloudflaredBin: "/nonexistent/cloudflared",
    });

    assert.equal(service.transport, "hub");
    assert.equal(
      service.appUrl,
      `design-workbench://session?project=${encodeURIComponent(expectedProjectId)}`,
    );
    assert.equal(service.getStatus().transport, "hub");
    assert.equal(service.hub?.projectId, expectedProjectId);
    assert.equal(service.hub?.pairedPeerCount, 1);
    assert.equal(mockHub.registrations.length, 1);
    assert.equal(mockHub.registrations[0]?.projectId, expectedProjectId);

    const payload = service.toJsonPayload();
    assert.equal(payload.transport, "hub");

    await service.close();
    service = null;

    assert.equal(mockHub.unregistrations.length, 1);
    const unreg = mockHub.unregistrations[0]!;
    assert.equal(unreg.projectId, expectedProjectId);
    const lastSnap = unreg.lastSessionSnapshot as {
      session?: { project?: { slug?: string } };
    };
    assert.ok(lastSnap?.session?.project?.slug);
  } finally {
    if (service) {
      await service.close();
    }
    await mockHub.close();
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("startReviewService with unpaired Mac Hub registers session locally while falling back to cloudflared for remote transport", async () => {
  const dir = initTempProject("dw-hub-unpaired-");
  const mockHub = await startMockMacHubServer({ pairedPeerCount: 0 });
  const mockBinDir = fs.mkdtempSync(path.join(os.tmpdir(), "dw-mock-cf-hub-"));
  const mockCf = path.join(mockBinDir, "cloudflared");

  fs.writeFileSync(
    mockCf,
    `#!/bin/sh
exec "${process.execPath}" -e '
console.error("INF |  https://unpaired-fallback.trycloudflare.com  |");
process.on("SIGTERM", () => process.exit(0));
setInterval(() => {}, 1000);
'
`,
    { mode: 0o755 },
  );

  let service: Awaited<ReturnType<typeof startReviewService>> | null = null;
  const expectedProjectId = computeHubProjectId(dir);

  try {
    service = await startReviewService({
      projectDir: dir,
      transport: "auto",
      hubStateDir: mockHub.hubStateDir,
      autoLaunchHub: false,
      swiftailBin: "/nonexistent/swiftail",
      cloudflaredBin: mockCf,
      tunnelTimeoutMs: 5000,
    });

    assert.equal(service.transport, "cloudflared");
    assert.ok(
      service.remoteUrl.startsWith(
        "https://unpaired-fallback.trycloudflare.com/?t=",
      ),
    );
    assert.ok(service.appUrl.startsWith("design-workbench://connect?url="));
    assert.equal(mockHub.registrations.length, 1);
    assert.equal(mockHub.registrations[0]?.projectId, expectedProjectId);
    assert.equal(mockHub.registrations[0]?.transport, "cloudflared");
  } finally {
    if (service) {
      await service.close();
    }
    await mockHub.close();
    fs.rmSync(dir, { recursive: true, force: true });
    fs.rmSync(mockBinDir, { recursive: true, force: true });
  }
});

test("decision endpoints: /api/hold keeps waitForDecision open while /api/reject records rejected feedback and resolves waitForDecision", async () => {
  const dir = initTempProject("dw-decision-hold-reject-");
  let service: Awaited<ReturnType<typeof startReviewService>> | null = null;

  try {
    service = await startReviewService({
      projectDir: dir,
      transport: "local",
    });

    const parsed = new URL(service.localUrl);
    const origin = parsed.origin;
    const token = service.authToken;

    const sessRes = await fetch(`${origin}/api/session`, {
      headers: { Authorization: `Bearer ${token}` },
    });
    assert.equal(sessRes.status, 200);
    const sessJson = (await sessRes.json()) as {
      session: {
        candidates: Array<{ id: string; defaultDials: unknown; default3D: unknown }>;
      };
    };
    const cand = sessJson.session.candidates[0]!;

    let decisionResolved = false;
    const waitPromise = service.waitForDecision().then((outcome) => {
      decisionResolved = true;
      return outcome;
    });

    const holdRes = await fetch(`${origin}/api/hold`, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${token}`,
      },
      body: JSON.stringify({
        selectedCandidateId: cand.id,
        dials: cand.defaultDials,
        dials3D: cand.default3D,
        rejectedPatterns: [],
        notes: "잠시 보류합니다.",
      }),
    });
    assert.equal(holdRes.status, 200);
    const holdJson = (await holdRes.json()) as {
      ok: boolean;
      status: string;
      decision: string;
      feedback: { decision?: string; notes: string };
    };
    assert.equal(holdJson.ok, true);
    assert.equal(holdJson.status, "held");
    assert.equal(holdJson.decision, "hold");
    assert.equal(holdJson.feedback.decision, "hold");
    assert.equal(service.getStatus().status, "held");

    await new Promise((r) => setTimeout(r, 30));
    assert.equal(decisionResolved, false);

    const rejectRes = await fetch(`${origin}/api/reject`, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${token}`,
      },
      body: JSON.stringify({
        selectedCandidateId: cand.id,
        dials: cand.defaultDials,
        dials3D: cand.default3D,
        rejectedPatterns: ["ambiguous-comparison"],
        notes: "대칭성과 비교 기준 재설계 필요",
      }),
    });
    assert.equal(rejectRes.status, 200);
    const rejectJson = (await rejectRes.json()) as {
      ok: boolean;
      status: string;
      decision: string;
      feedback: { decision?: string; notes: string };
    };
    assert.equal(rejectJson.ok, true);
    assert.equal(rejectJson.status, "rejected");
    assert.equal(rejectJson.decision, "reject");
    assert.equal(rejectJson.feedback.decision, "reject");

    const outcome = await waitPromise;
    assert.equal(outcome.status, "rejected");
    assert.equal(outcome.decision, "reject");
    assert.equal(service.getStatus().status, "rejected");
  } finally {
    if (service) {
      await service.close();
    }
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("hub catalog: upsertPersistedHubProject and CLI hub register write 0600 projects.json and notify Mac Hub reload", async () => {
  const dir = initTempProject("dw-hub-catalog-");
  const mockHub = await startMockMacHubServer({ pairedPeerCount: 1 });
  const expectedProjectId = computeHubProjectId(dir);
  let spawnedPid: number | null = null;

  const runHubRegisterWake = () =>
    new Promise<{
      status: number | null;
      stdout: string;
      stderr: string;
    }>((resolve, reject) => {
      const child = spawn(
        process.execPath,
        [cliBin, "hub", "register", "--project", dir, "--wake", "--json"],
        {
          env: {
            ...process.env,
            DESIGN_WORKBENCH_HUB_DIR: mockHub.hubStateDir,
            DESIGN_WORKBENCH_NO_AUTO_HUB: "1",
          },
        },
      );
      let stdout = "";
      let stderr = "";
      child.stdout.on("data", (d: Buffer | string) => {
        stdout += d.toString();
      });
      child.stderr.on("data", (d: Buffer | string) => {
        stderr += d.toString();
      });
      child.on("error", reject);
      child.on("close", (status) => resolve({ status, stdout, stderr }));
    });

  try {
    const cliRun = await runHubRegisterWake();
    assert.equal(cliRun.status, 0, cliRun.stderr);

    const parsedOut = JSON.parse(cliRun.stdout) as {
      ok: boolean;
      reloaded: boolean;
      wokePort: number | null;
      wokePid: number | null;
      alreadyLive: boolean;
      project: { projectId: string; projectSlug: string; round: number };
      hub: { hostName: string } | null;
    };
    spawnedPid = parsedOut.wokePid;
    assert.equal(parsedOut.ok, true);
    assert.equal(parsedOut.reloaded, true);
    assert.ok(typeof parsedOut.wokePort === "number" && parsedOut.wokePort > 0);
    assert.ok(typeof parsedOut.wokePid === "number" && parsedOut.wokePid > 0);
    assert.equal(parsedOut.alreadyLive, false);
    assert.equal(parsedOut.project.projectId, expectedProjectId);
    assert.equal(parsedOut.hub?.hostName, "Mock Studio Mac");
    assert.equal(mockHub.getReloadCount(), 1);

    const healthUnauth = await fetch(`http://127.0.0.1:${parsedOut.wokePort}/api/health`);
    assert.equal(healthUnauth.status, 401);
    const regToken = mockHub.registrations[0]?.authToken;
    assert.ok(typeof regToken === "string" && regToken.length > 0);
    const healthRes = await fetch(`http://127.0.0.1:${parsedOut.wokePort}/api/health`, {
      headers: { Authorization: `Bearer ${regToken}` },
    });
    assert.equal(healthRes.status, 200);

    const secondRun = await runHubRegisterWake();
    assert.equal(secondRun.status, 0, secondRun.stderr);
    const secondOut = JSON.parse(secondRun.stdout) as {
      ok: boolean;
      wokePort: number | null;
      wokePid: number | null;
      alreadyLive: boolean;
    };
    assert.equal(secondOut.ok, true);
    assert.equal(secondOut.alreadyLive, true);
    assert.equal(secondOut.wokePort, parsedOut.wokePort);
    assert.equal(secondOut.wokePid, null);

    const projectsPath = path.join(mockHub.hubStateDir, "projects.json");
    assert.ok(fs.existsSync(projectsPath));
    const stat = fs.statSync(projectsPath);
    assert.equal(stat.mode & 0o777, 0o600);

    const entries = readPersistedHubProjects(mockHub.hubStateDir);
    assert.equal(entries.length, 1);
    assert.equal(entries[0]?.projectId, expectedProjectId);

    const updated = upsertPersistedHubProject({
      projectDir: dir,
      stateDir: mockHub.hubStateDir,
      status: "rejected",
    });
    assert.equal(updated?.status, "rejected");
    assert.equal(readPersistedHubProjects(mockHub.hubStateDir).length, 1);
  } finally {
    if (spawnedPid !== null) {
      try {
        process.kill(spawnedPid, "SIGTERM");
      } catch {
        // Ignore already-exited daemon process.
      }
      await new Promise((r) => setTimeout(r, 100));
    }
    await mockHub.close();
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

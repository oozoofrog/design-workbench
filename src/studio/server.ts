import crypto from "node:crypto";
import fs from "node:fs";
import http from "node:http";
import type { AddressInfo } from "node:net";
import path from "node:path";
import { compileDesignEnvironment } from "../compiler/compile.js";
import {
  type DecisionsSpec,
  type Dial3DSettings,
  type DialSettings,
  type FeedbackDecisionIntent,
  type FeedbackSpec,
  type SessionSpec,
  validateDecisionsSpec,
  validateFeedbackSpec,
  validateSessionSpec,
} from "../schema.js";
import {
  type MountedDraft,
  resolveDraftAssetRequest,
  resolveMountedDrafts,
} from "./drafts.js";
import { renderQrSvg } from "./qr.js";
import { renderStudioHtml } from "./ui.js";

export type ReviewStatus =
  | "pending"
  | "feedback_received"
  | "rejected"
  | "finalized"
  | "held"
  | "expired";

export type ReviewTransport = "hub" | "swiftail" | "cloudflared" | "lan" | "local";

export interface SwiftailMeta {
  url?: string;
  owner?: string;
}

export interface ReviewDecisionOutcome {
  status: "feedback_received" | "rejected" | "finalized" | "held" | "expired";
  decision?: "approve" | "revise" | "reject" | "hold";
  source: "studio" | "remotedebug" | "ttl";
  selectedCandidateId?: string;
  savedPath?: string;
  decisionsPath?: string;
  writtenFiles?: string[];
  note?: string;
  at: string;
}

export interface RemoteDebugMeta {
  reviewId?: string;
  itemId?: string;
  project?: string;
}

export interface StudioLiveState {
  revision: number;
  updatedAt: string;
  selectedCandidateId: string;
  dials: DialSettings;
  dials3D?: Dial3DSettings;
  rejectedPatterns: string[];
  notes: string;
  activeDraftId?: string;
  clientId?: string;
}

export interface ReviewStatusSnapshot {
  version: 1;
  status: ReviewStatus;
  round: number;
  projectSlug: string;
  transport: ReviewTransport;
  startedAt: string;
  expiresAt?: string;
  closedAt: string | null;
  drafts: Array<{
    id: string;
    label: string;
    relativePath: string;
    url: string;
    candidateId?: string;
  }>;
  remotedebug: RemoteDebugMeta | null;
  swiftail: SwiftailMeta | null;
  lastEvent: ReviewDecisionOutcome | null;
}

export interface StudioServerOptions {
  projectDir: string;
  port?: number;
  host?: string;
  drafts?: string[];
  authToken?: string;
  requireAuth?: boolean;
  callbackToken?: string;
  expiresAt?: string;
  transport?: ReviewTransport;
  remotedebugMeta?: RemoteDebugMeta | null;
  swiftailMeta?: SwiftailMeta | null;
  persistReviewSession?: boolean;
  onDecision?: (outcome: ReviewDecisionOutcome) => void;
}

export interface StudioServerHandle {
  url: string;
  port: number;
  host: string;
  authEnabled: boolean;
  authToken?: string;
  drafts: MountedDraft[];
  getStatus: () => ReviewStatusSnapshot;
  getSessionSnapshot: () => Record<string, unknown>;
  setRemoteDebugMeta: (meta: RemoteDebugMeta | null) => void;
  setSwiftailMeta: (meta: SwiftailMeta | null) => void;
  setTransport: (transport: ReviewTransport) => void;
  setConnectUrls: (urls: { remoteUrl: string; appUrl: string }) => void;
  markExpired: () => void;
  close: () => Promise<void>;
}

const COOKIE_NAME = "dw_review_token";

const SECURITY_HEADERS: Record<string, string> = {
  "Cache-Control": "no-store",
  "X-Robots-Tag": "noindex, nofollow",
  "Referrer-Policy": "no-referrer",
  "X-Content-Type-Options": "nosniff",
  "X-Frame-Options": "SAMEORIGIN",
};

function isLoopbackHost(host: string): boolean {
  const h = host.trim().toLowerCase();
  return h === "127.0.0.1" || h === "localhost" || h === "::1";
}

function extractHostHeaderName(rawHost: string | undefined): string | null {
  if (!rawHost) {
    return null;
  }
  const trimmed = rawHost.trim().toLowerCase();
  if (!trimmed) {
    return null;
  }
  if (trimmed.startsWith("[")) {
    const endIdx = trimmed.indexOf("]");
    if (endIdx === -1) {
      return null;
    }
    return trimmed.slice(0, endIdx + 1);
  }
  const colonIdx = trimmed.indexOf(":");
  return colonIdx === -1 ? trimmed : trimmed.slice(0, colonIdx);
}

function isAllowedLoopbackRequestHost(rawHost: string | undefined): boolean {
  const hostname = extractHostHeaderName(rawHost);
  if (!hostname) {
    return false;
  }
  return (
    hostname === "127.0.0.1" ||
    hostname === "localhost" ||
    hostname === "::1" ||
    hostname === "[::1]"
  );
}

function buildAuthCookieHeader(
  req: http.IncomingMessage,
  authToken: string,
  expiresAt?: string,
): string {
  const cookieParts = [
    `${COOKIE_NAME}=${encodeURIComponent(authToken)}`,
    "HttpOnly",
    "SameSite=Lax",
    "Path=/",
  ];
  if (expiresAt) {
    const expMs = Date.parse(expiresAt);
    if (Number.isFinite(expMs)) {
      const ttlSeconds = Math.max(1, Math.floor((expMs - Date.now()) / 1000));
      cookieParts.push(`Max-Age=${ttlSeconds}`);
    }
  }
  if (isHttpsRequest(req)) {
    cookieParts.push("Secure");
  }
  return cookieParts.join("; ");
}

function constantTimeEqual(a: string, b: string): boolean {
  const ha = crypto.createHash("sha256").update(a, "utf8").digest();
  const hb = crypto.createHash("sha256").update(b, "utf8").digest();
  return crypto.timingSafeEqual(ha, hb);
}

function parseCookies(header: string | undefined): Record<string, string> {
  const out: Record<string, string> = {};
  if (!header) {
    return out;
  }
  for (const part of header.split(";")) {
    const eq = part.indexOf("=");
    if (eq === -1) {
      continue;
    }
    const key = part.slice(0, eq).trim();
    const rawVal = part.slice(eq + 1).trim();
    if (!key) {
      continue;
    }
    try {
      out[key] = decodeURIComponent(rawVal);
    } catch {
      out[key] = rawVal;
    }
  }
  return out;
}

function isHttpsRequest(req: http.IncomingMessage): boolean {
  const forwardedProto = String(req.headers["x-forwarded-proto"] ?? "")
    .split(",")[0]
    ?.trim()
    .toLowerCase();
  if (forwardedProto === "https") {
    return true;
  }
  const cfVisitor = String(req.headers["cf-visitor"] ?? "");
  return cfVisitor.includes('"https"');
}

function isLocalLoopbackSocket(req: http.IncomingMessage): boolean {
  const hasProxyHeaders =
    req.headers["cf-connecting-ip"] !== undefined ||
    req.headers["x-forwarded-for"] !== undefined ||
    req.headers["x-forwarded-proto"] !== undefined ||
    req.headers["x-forwarded-host"] !== undefined ||
    req.headers["x-real-ip"] !== undefined ||
    req.headers["forwarded"] !== undefined ||
    req.headers["tailscale-user-login"] !== undefined;
  if (hasProxyHeaders) {
    return false;
  }
  const remoteAddr = req.socket.remoteAddress ?? "";
  return (
    remoteAddr === "127.0.0.1" ||
    remoteAddr === "::1" ||
    remoteAddr === "::ffff:127.0.0.1"
  );
}

function sendJson(
  res: http.ServerResponse,
  statusCode: number,
  body: unknown,
  extraHeaders?: Record<string, string>,
): void {
  const payload = JSON.stringify(body, null, 2);
  res.writeHead(statusCode, {
    ...SECURITY_HEADERS,
    "Content-Type": "application/json; charset=utf-8",
    ...(extraHeaders ?? {}),
  });
  res.end(payload);
}

function sendUnauthorized(
  req: http.IncomingMessage,
  res: http.ServerResponse,
  message = "Unauthorized: valid review token required",
): void {
  const urlPath = (req.url ?? "/").split("?")[0] ?? "/";
  const accept = String(req.headers.accept ?? "");
  if (urlPath.startsWith("/api/") || accept.includes("application/json")) {
    sendJson(res, 401, { error: message });
    return;
  }
  res.writeHead(401, {
    ...SECURITY_HEADERS,
    "Content-Type": "text/html; charset=utf-8",
  });
  res.end(`<!doctype html>
<html lang="ko">
<head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>401 Unauthorized · design-workbench</title></head>
<body style="font-family:-apple-system,sans-serif;max-width:520px;margin:64px auto;padding:0 20px;color:#141517;line-height:1.5">
  <h1 style="font-size:18px;margin-bottom:8px">401 Unauthorized</h1>
  <p style="color:#596068">유효한 원격 검토 토큰(<code>?t=...</code> 또는 <code>#t=...</code>)이 필요합니다. 링크를 다시 확인해 주세요.</p>
  <script>
    (function(){
      var h = window.location.hash || "";
      var m = h.match(/(?:^#|&)(?:t|token)=([^&]+)/);
      if (!m) return;
      try {
        var tok = decodeURIComponent(m[1]);
        fetch("/api/auth/exchange", { method: "POST", headers: { "X-Review-Token": tok } })
          .then(function(r){
            if (r.ok) {
              window.history.replaceState(null, "", window.location.pathname + window.location.search);
              window.location.reload();
            }
          }).catch(function(){});
      } catch (e) {}
    })();
  </script>
</body>
</html>`);
}

function readJsonBody(req: http.IncomingMessage): Promise<unknown> {
  return new Promise((resolve, reject) => {
    const chunks: Buffer[] = [];
    let total = 0;
    const maxBytes = 1024 * 1024; // 1MB safety cap
    req.on("data", (chunk: Buffer) => {
      total += chunk.length;
      if (total > maxBytes) {
        reject(new Error("Request body exceeds 1MB limit"));
        req.destroy();
        return;
      }
      chunks.push(chunk);
    });
    req.on("end", () => {
      try {
        const text = Buffer.concat(chunks).toString("utf8");
        resolve(text.length > 0 ? JSON.parse(text) : {});
      } catch (err) {
        reject(err);
      }
    });
    req.on("error", reject);
  });
}

function loadSession(absProject: string): SessionSpec {
  const sessionPath = path.join(absProject, ".design-env", "session.json");
  if (!fs.existsSync(sessionPath)) {
    throw new Error(
      `Missing ${sessionPath}. Run \`design-workbench init --project ${absProject} --example\` or have your agent generate .design-env/session.json first.`,
    );
  }
  const parsed = JSON.parse(fs.readFileSync(sessionPath, "utf8")) as unknown;
  const check = validateSessionSpec(parsed);
  if (!check.ok) {
    throw new Error(`Invalid session.json:\n- ${check.errors.join("\n- ")}`);
  }
  return check.value;
}

function loadOptionalFeedback(absProject: string): FeedbackSpec | null {
  const feedbackPath = path.join(absProject, ".design-env", "feedback.json");
  if (!fs.existsSync(feedbackPath)) {
    return null;
  }
  try {
    const parsed = JSON.parse(fs.readFileSync(feedbackPath, "utf8")) as unknown;
    const check = validateFeedbackSpec(parsed);
    return check.ok ? check.value : null;
  } catch {
    return null;
  }
}

function extractCallbackCandidateId(
  body: Record<string, unknown>,
  session: SessionSpec,
  existingFeedback: FeedbackSpec | null,
): { ok: true; candidateId: string } | { ok: false; error: string } {
  const candidateIds = new Set(session.candidates.map((c) => c.id));
  let explicitId: string | undefined;

  if (typeof body.selections === "object" && body.selections !== null) {
    const selObj = body.selections as Record<string, unknown>;
    const candidateSel = selObj.candidate;
    if (Array.isArray(candidateSel) && typeof candidateSel[0] === "string") {
      explicitId = candidateSel[0];
    } else if (typeof candidateSel === "string") {
      explicitId = candidateSel;
    } else {
      for (const val of Object.values(selObj)) {
        if (Array.isArray(val) && typeof val[0] === "string" && candidateIds.has(val[0])) {
          explicitId = val[0];
          break;
        }
        if (typeof val === "string" && candidateIds.has(val)) {
          explicitId = val;
          break;
        }
      }
    }
  }

  if (!explicitId) {
    const direct =
      body.selectedCandidateId ?? body.selectedOptionId ?? body.optionId;
    if (typeof direct === "string" && direct.trim().length > 0) {
      explicitId = direct.trim();
    }
  }

  if (explicitId !== undefined) {
    if (!candidateIds.has(explicitId)) {
      return {
        ok: false,
        error: `Unknown selected candidate "${explicitId}"`,
      };
    }
    return { ok: true, candidateId: explicitId };
  }

  if (
    existingFeedback &&
    candidateIds.has(existingFeedback.selectedCandidateId)
  ) {
    return { ok: true, candidateId: existingFeedback.selectedCandidateId };
  }

  return { ok: true, candidateId: session.candidates[0]!.id };
}

function extractCallbackNote(body: Record<string, unknown>): string {
  const base =
    typeof body.note === "string"
      ? body.note
      : typeof body.comment === "string"
        ? body.comment
        : typeof body.notes === "string"
          ? body.notes
          : "";

  const extraAnnotations: string[] = [];
  if (Array.isArray(body.annotations)) {
    for (const item of body.annotations) {
      if (typeof item === "object" && item !== null) {
        const rec = item as Record<string, unknown>;
        const txt =
          typeof rec.text === "string"
            ? rec.text
            : typeof rec.note === "string"
              ? rec.note
              : typeof rec.comment === "string"
                ? rec.comment
                : "";
        if (txt.trim().length > 0) {
          extraAnnotations.push(txt.trim());
        }
      } else if (typeof item === "string" && item.trim().length > 0) {
        extraAnnotations.push(item.trim());
      }
    }
  }

  if (extraAnnotations.length === 0) {
    return base;
  }
  return [base.trim(), ...extraAnnotations].filter(Boolean).join("\n");
}

function extractCallbackDecision(body: Record<string, unknown>): string {
  if (typeof body.decision === "string") {
    return body.decision.trim().toLowerCase();
  }
  if (
    typeof body.decision === "object" &&
    body.decision !== null &&
    typeof (body.decision as Record<string, unknown>).decision === "string"
  ) {
    return String((body.decision as Record<string, unknown>).decision)
      .trim()
      .toLowerCase();
  }
  return "";
}

export async function startStudioServer(
  options: StudioServerOptions,
): Promise<StudioServerHandle> {
  const absProject = path.resolve(options.projectDir);
  const host = options.host ?? "127.0.0.1";
  const requestedPort = options.port ?? 0;

  // Validate session & drafts upfront so errors fail fast
  const initialSession = loadSession(absProject);
  const mountedDrafts = resolveMountedDrafts(
    absProject,
    initialSession.drafts,
    options.drafts,
  );

  const authEnabled = Boolean(
    options.requireAuth || options.authToken || !isLoopbackHost(host),
  );
  const authToken = authEnabled
    ? (options.authToken ?? crypto.randomBytes(32).toString("base64url"))
    : undefined;
  const callbackToken = options.callbackToken;

  const startedAt = new Date().toISOString();
  const statusSnapshot: ReviewStatusSnapshot = {
    version: 1,
    status: "pending",
    round: initialSession.round,
    projectSlug: initialSession.project.slug,
    transport: options.transport ?? (isLoopbackHost(host) ? "local" : "lan"),
    startedAt,
    ...(options.expiresAt ? { expiresAt: options.expiresAt } : {}),
    closedAt: null,
    drafts: mountedDrafts.map((d) => ({
      id: d.id,
      label: d.label,
      relativePath: d.relativePath,
      url: `/drafts/${encodeURIComponent(d.id)}`,
      ...(d.candidateId ? { candidateId: d.candidateId } : {}),
    })),
    remotedebug: options.remotedebugMeta ?? null,
    swiftail: options.swiftailMeta ?? null,
    lastEvent: null,
  };

  const shouldPersistStatus = Boolean(
    options.persistReviewSession ||
      authEnabled ||
      options.remotedebugMeta ||
      options.swiftailMeta,
  );

  const initialFeedback = loadOptionalFeedback(absProject);
  const initialCandidate =
    (initialFeedback &&
      initialSession.candidates.find(
        (c) => c.id === initialFeedback.selectedCandidateId,
      )) ??
    initialSession.candidates[0]!;

  let liveState: StudioLiveState = {
    revision: 1,
    updatedAt: startedAt,
    selectedCandidateId: initialCandidate.id,
    dials: initialFeedback?.dials
      ? { ...initialFeedback.dials }
      : { ...initialCandidate.defaultDials },
    ...(initialFeedback?.dials3D
      ? { dials3D: { ...initialFeedback.dials3D } }
      : initialCandidate.default3D
        ? { dials3D: { ...initialCandidate.default3D } }
        : {}),
    rejectedPatterns: Array.isArray(initialFeedback?.rejectedPatterns)
      ? [...initialFeedback.rejectedPatterns]
      : [],
    notes: initialFeedback?.notes ?? "",
    ...(mountedDrafts[0] ? { activeDraftId: mountedDrafts[0].id } : {}),
  };

  const sseClients = new Set<http.ServerResponse>();

  const broadcastSse = (eventName: string, payload: unknown) => {
    if (sseClients.size === 0) {
      return;
    }
    const frame = `event: ${eventName}\ndata: ${JSON.stringify(payload)}\n\n`;
    for (const client of sseClients) {
      try {
        client.write(frame);
      } catch {
        sseClients.delete(client);
      }
    }
  };

  const sseKeepalive = setInterval(() => {
    for (const client of sseClients) {
      try {
        client.write(": keepalive\n\n");
      } catch {
        sseClients.delete(client);
      }
    }
  }, 15_000);
  sseKeepalive.unref();

  const persistStatus = () => {
    if (!shouldPersistStatus) {
      return;
    }
    try {
      const envDir = path.join(absProject, ".design-env");
      fs.mkdirSync(envDir, { recursive: true });
      fs.writeFileSync(
        path.join(envDir, "review-session.json"),
        JSON.stringify(statusSnapshot, null, 2) + "\n",
        "utf8",
      );
    } catch {
      // Non-fatal metadata write failure
    }
  };

  const buildSessionSnapshot = (): Record<string, unknown> => {
    const session = loadSession(absProject);
    const feedback = loadOptionalFeedback(absProject);
    const currentDrafts = resolveMountedDrafts(
      absProject,
      session.drafts,
      options.drafts,
    );
    return {
      session,
      feedback,
      drafts: currentDrafts.map((d) => ({
        id: d.id,
        label: d.label,
        url: `/drafts/${encodeURIComponent(d.id)}`,
        relativePath: d.relativePath,
        ...(d.candidateId ? { candidateId: d.candidateId } : {}),
      })),
      reviewStatus: structuredClone(statusSnapshot),
      liveState: structuredClone(liveState),
    };
  };

  const recordOutcome = (outcome: ReviewDecisionOutcome) => {
    statusSnapshot.status = outcome.status;
    statusSnapshot.lastEvent = outcome;
    persistStatus();
    broadcastSse("decision", {
      reviewStatus: statusSnapshot,
      outcome,
      liveState,
    });
    options.onDecision?.(outcome);
  };

  persistStatus();

  const watchers: fs.FSWatcher[] = [];
  const debounceTimers = new Map<string, NodeJS.Timeout>();
  let draftWatchers: fs.FSWatcher[] = [];

  const scheduleDebounced = (key: string, fn: () => void) => {
    const existing = debounceTimers.get(key);
    if (existing) {
      clearTimeout(existing);
    }
    const timer = setTimeout(() => {
      debounceTimers.delete(key);
      fn();
    }, 120);
    timer.unref();
    debounceTimers.set(key, timer);
  };

  const syncDraftWatchers = (draftsToWatch: MountedDraft[]) => {
    for (const w of draftWatchers) {
      try {
        w.close();
      } catch {
        // ignore
      }
    }
    draftWatchers = [];

    const byDir = new Map<string, MountedDraft[]>();
    for (const d of draftsToWatch) {
      const targetDir = d.isDirectory ? d.absPath : path.dirname(d.absPath);
      const list = byDir.get(targetDir) ?? [];
      list.push(d);
      byDir.set(targetDir, list);
    }

    for (const [watchDir, dirDrafts] of byDir.entries()) {
      try {
        const watcher = fs.watch(watchDir, (_eventType, filename) => {
          const changedName = filename ? filename.toString() : "";
          for (const d of dirDrafts) {
            if (d.isDirectory || !changedName || changedName === path.basename(d.absPath)) {
              scheduleDebounced(`draft:${d.id}`, () => {
                broadcastSse("draft_updated", {
                  draftId: d.id,
                  updatedAt: new Date().toISOString(),
                });
              });
            }
          }
        });
        watcher.on("error", () => {
          // ignore watcher errors
        });
        draftWatchers.push(watcher);
      } catch {
        // non-fatal if directory cannot be watched
      }
    }
  };

  syncDraftWatchers(mountedDrafts);

  try {
    const envDir = path.join(absProject, ".design-env");
    if (fs.existsSync(envDir)) {
      const envWatcher = fs.watch(envDir, (_eventType, filename) => {
        const name = filename ? filename.toString() : "";
        if (name && name !== "session.json" && name !== "feedback.json") {
          return;
        }
        scheduleDebounced("env-session", () => {
          try {
            const nextSession = loadSession(absProject);
            const nextFeedback = loadOptionalFeedback(absProject);
            const nextDrafts = resolveMountedDrafts(
              absProject,
              nextSession.drafts,
              options.drafts,
            );
            statusSnapshot.round = nextSession.round;
            statusSnapshot.drafts = nextDrafts.map((d) => ({
              id: d.id,
              label: d.label,
              relativePath: d.relativePath,
              url: `/drafts/${encodeURIComponent(d.id)}`,
              ...(d.candidateId ? { candidateId: d.candidateId } : {}),
            }));

            const candStillExists = nextSession.candidates.some(
              (c) => c.id === liveState.selectedCandidateId,
            );
            if (!candStillExists) {
              const fallbackCand = nextSession.candidates[0]!;
              liveState = {
                ...liveState,
                selectedCandidateId: fallbackCand.id,
                dials: { ...fallbackCand.defaultDials },
                ...(fallbackCand.default3D
                  ? { dials3D: { ...fallbackCand.default3D } }
                  : {}),
              };
            }
            liveState = {
              ...liveState,
              revision: liveState.revision + 1,
              updatedAt: new Date().toISOString(),
            };
            syncDraftWatchers(nextDrafts);
            broadcastSse("session_updated", {
              session: nextSession,
              feedback: nextFeedback,
              drafts: statusSnapshot.drafts,
              reviewStatus: statusSnapshot,
              liveState,
            });
          } catch {
            // ignore transient invalid JSON mid-write
          }
        });
      });
      envWatcher.on("error", () => {
        // ignore watcher errors
      });
      watchers.push(envWatcher);
    }
  } catch {
    // non-fatal
  }

  let connectUrls: { remoteUrl: string; appUrl: string } | null = null;
  const resolveConnectUrls = (): { remoteUrl: string; appUrl: string } => {
    if (connectUrls) {
      return connectUrls;
    }
    const base = `http://${host}:${requestedPort || 0}`;
    const defaultRemote = authToken
      ? `${base}/?t=${encodeURIComponent(authToken)}`
      : base;
    return {
      remoteUrl: defaultRemote,
      appUrl: `design-workbench://connect?url=${encodeURIComponent(defaultRemote)}`,
    };
  };

  const html = renderStudioHtml();

  const server = http.createServer(async (req, res) => {
    const rawReqUrl = req.url ?? "/";
    let parsedUrl: URL;
    try {
      parsedUrl = new URL(rawReqUrl, "http://127.0.0.1");
    } catch {
      sendJson(res, 400, { error: "Malformed request URL" });
      return;
    }

    const urlPath = parsedUrl.pathname;
    const rawPathPart = rawReqUrl.split("?")[0] ?? "/";
    const method = req.method ?? "GET";

    try {
      // 0. Guard unauthenticated local loopback listener against DNS rebinding
      if (!authEnabled && isLoopbackHost(host) && !isAllowedLoopbackRequestHost(req.headers.host)) {
        sendJson(res, 403, { error: "Forbidden Host header on loopback listener" });
        return;
      }

      // 1. RemoteDebug local-only Bearer callback (independent from browser authToken)
      if (method === "POST" && urlPath === "/api/remotedebug-callback") {
        if (!callbackToken) {
          sendJson(res, 404, { error: "RemoteDebug callback is not enabled" });
          return;
        }
        if (!isLocalLoopbackSocket(req)) {
          sendJson(res, 403, {
            error: "RemoteDebug callback is restricted to local loopback requests",
          });
          return;
        }
        const secFetchSite = String(req.headers["sec-fetch-site"] ?? "").toLowerCase();
        if (req.headers.origin !== undefined || secFetchSite === "cross-site") {
          sendJson(res, 403, {
            error: "Cross-site browser requests are forbidden on callback endpoint",
          });
          return;
        }
        const authHeader = String(req.headers.authorization ?? "");
        const bearerMatch = authHeader.match(/^Bearer\s+(.+)$/i);
        const presented = bearerMatch?.[1]?.trim() ?? "";
        if (!presented || !constantTimeEqual(presented, callbackToken)) {
          sendJson(res, 401, { error: "Unauthorized callback token" });
          return;
        }

        const rawBody = (await readJsonBody(req)) as Record<string, unknown>;
        const session = loadSession(absProject);
        const existingFeedback = loadOptionalFeedback(absProject);

        const decision = extractCallbackDecision(rawBody);
        const candCheck = extractCallbackCandidateId(
          rawBody,
          session,
          existingFeedback,
        );
        if (!candCheck.ok) {
          sendJson(res, 400, { error: candCheck.error });
          return;
        }
        const selectedCandidate = session.candidates.find(
          (c) => c.id === candCheck.candidateId,
        )!;
        const note = extractCallbackNote(rawBody);
        const baseDials =
          existingFeedback &&
          existingFeedback.selectedCandidateId === selectedCandidate.id
            ? existingFeedback.dials
            : selectedCandidate.defaultDials;
        const baseDials3D =
          existingFeedback &&
          existingFeedback.selectedCandidateId === selectedCandidate.id &&
          existingFeedback.dials3D
            ? existingFeedback.dials3D
            : selectedCandidate.default3D;
        const rejectedPatterns = existingFeedback?.rejectedPatterns ?? [];
        const at = new Date().toISOString();

        if (
          decision === "revise" ||
          decision === "request_changes" ||
          decision === "reject"
        ) {
          const intent: FeedbackDecisionIntent =
            decision === "reject" ? "reject" : "revise";
          const outcomeStatus =
            intent === "reject" ? "rejected" : "feedback_received";
          const actionLabel = intent === "reject" ? "rejected" : "feedback_saved";
          const feedbackCandidate: unknown = {
            version: 1,
            round: session.round,
            timestamp: at,
            selectedCandidateId: selectedCandidate.id,
            dials: baseDials,
            dials3D: baseDials3D,
            rejectedPatterns,
            notes: note,
            decision: intent,
          };
          const fbCheck = validateFeedbackSpec(feedbackCandidate);
          if (!fbCheck.ok) {
            sendJson(res, 400, { error: fbCheck.errors.join("; ") });
            return;
          }
          const feedbackPath = path.join(
            absProject,
            ".design-env",
            "feedback.json",
          );
          fs.mkdirSync(path.dirname(feedbackPath), { recursive: true });
          fs.writeFileSync(
            feedbackPath,
            JSON.stringify(fbCheck.value, null, 2) + "\n",
            "utf8",
          );
          const savedPath = path
            .relative(absProject, feedbackPath)
            .split(path.sep)
            .join("/");
          recordOutcome({
            status: outcomeStatus,
            decision: intent,
            source: "remotedebug",
            selectedCandidateId: selectedCandidate.id,
            savedPath,
            note,
            at,
          });
          sendJson(res, 200, {
            ok: true,
            action: actionLabel,
            status: outcomeStatus,
            decision: intent,
            savedPath,
            selectedCandidateId: selectedCandidate.id,
            feedback: fbCheck.value,
          });
          return;
        }

        if (decision === "approve") {
          const decisions: DecisionsSpec = {
            version: 1,
            lockedAt: at,
            project: session.project,
            selectedCandidate,
            dials: baseDials,
            ...(baseDials3D !== undefined ? { dials3D: baseDials3D } : {}),
            rejectedPatterns,
            notes: note,
            realContent: session.realContent,
          };
          const compiled = compileDesignEnvironment(absProject, decisions);
          const envDir = path.join(absProject, ".design-env");
          const decisionsPath = path.join(envDir, "decisions.json");
          fs.mkdirSync(envDir, { recursive: true });
          fs.writeFileSync(
            decisionsPath,
            JSON.stringify(decisions, null, 2) + "\n",
            "utf8",
          );
          const relDecisions = path
            .relative(absProject, decisionsPath)
            .split(path.sep)
            .join("/");
          const writtenFiles = [relDecisions, ...compiled.writtenFiles];
          recordOutcome({
            status: "finalized",
            decision: "approve",
            source: "remotedebug",
            selectedCandidateId: selectedCandidate.id,
            decisionsPath: relDecisions,
            writtenFiles,
            note,
            at,
          });
          sendJson(res, 200, {
            ok: true,
            action: "finalized",
            decisionsPath: relDecisions,
            selectedCandidateId: selectedCandidate.id,
            writtenFiles,
          });
          return;
        }

        if (decision === "hold") {
          recordOutcome({
            status: "held",
            decision: "hold",
            source: "remotedebug",
            selectedCandidateId: selectedCandidate.id,
            note,
            at,
          });
          sendJson(res, 200, {
            ok: true,
            action: "held",
            selectedCandidateId: selectedCandidate.id,
          });
          return;
        }

        sendJson(res, 400, {
          error: `Unsupported RemoteDebug decision "${decision || "(empty)"}"`,
        });
        return;
      }

      // 2. Capability token authentication for all other routes when enabled
      if (authEnabled && authToken && method === "POST" && urlPath === "/api/auth/exchange") {
        const authHeader = String(req.headers.authorization ?? "");
        const bearerMatch = authHeader.match(/^Bearer\s+(.+)$/i);
        const bearerToken = bearerMatch?.[1]?.trim();
        const headerToken =
          typeof req.headers["x-review-token"] === "string"
            ? req.headers["x-review-token"].trim()
            : undefined;
        const presented = bearerToken ?? headerToken;
        if (!presented || !constantTimeEqual(presented, authToken)) {
          sendJson(res, 401, { error: "Unauthorized: valid review token required" });
          return;
        }
        sendJson(
          res,
          200,
          { ok: true },
          {
            "Set-Cookie": buildAuthCookieHeader(req, authToken, options.expiresAt),
          },
        );
        return;
      }

      if (authEnabled && authToken) {
        const queryToken = parsedUrl.searchParams.get("t");
        if (
          (method === "GET" || method === "HEAD") &&
          queryToken !== null &&
          constantTimeEqual(queryToken, authToken)
        ) {
          const cleanParams = new URLSearchParams(parsedUrl.searchParams);
          cleanParams.delete("t");
          const cleanSearch = cleanParams.toString();
          const cleanLocation =
            urlPath + (cleanSearch.length > 0 ? `?${cleanSearch}` : "");
          res.writeHead(302, {
            ...SECURITY_HEADERS,
            Location: cleanLocation,
            "Set-Cookie": buildAuthCookieHeader(req, authToken, options.expiresAt),
          });
          res.end();
          return;
        }

        const cookies = parseCookies(req.headers.cookie);
        const cookieToken = cookies[COOKIE_NAME];
        const authHeader = String(req.headers.authorization ?? "");
        const bearerMatch = authHeader.match(/^Bearer\s+(.+)$/i);
        const bearerToken = bearerMatch?.[1]?.trim();
        const headerToken =
          typeof req.headers["x-review-token"] === "string"
            ? req.headers["x-review-token"].trim()
            : undefined;

        const presented = cookieToken ?? bearerToken ?? headerToken;
        if (!presented || !constantTimeEqual(presented, authToken)) {
          sendUnauthorized(req, res);
          return;
        }
      }

      // 3. Studio UI HTML
      if (method === "GET" && urlPath === "/") {
        res.writeHead(200, {
          ...SECURITY_HEADERS,
          "Content-Type": "text/html; charset=utf-8",
        });
        res.end(html);
        return;
      }

      // 4. Sandboxed draft prototype serving
      if (
        (method === "GET" || method === "HEAD") &&
        rawPathPart.startsWith("/drafts/")
      ) {
        const currentSession = loadSession(absProject);
        const activeDrafts = resolveMountedDrafts(
          absProject,
          currentSession.drafts,
          options.drafts,
        );
        const resolution = resolveDraftAssetRequest(
          rawPathPart,
          parsedUrl.search,
          activeDrafts,
        );

        if (resolution.kind === "redirect") {
          res.writeHead(302, {
            ...SECURITY_HEADERS,
            Location: resolution.location,
          });
          res.end();
          return;
        }

        if (resolution.kind === "error") {
          sendJson(res, resolution.statusCode, { error: resolution.message });
          return;
        }

        const content = fs.readFileSync(resolution.absPath);
        res.writeHead(200, {
          ...SECURITY_HEADERS,
          "Content-Type": resolution.contentType,
          "Content-Length": String(content.byteLength),
        });
        res.end(method === "HEAD" ? undefined : content);
        return;
      }

      // 5. Health & Review Status endpoints
      if (method === "GET" && urlPath === "/api/health") {
        sendJson(res, 200, {
          ok: true,
          projectDir: absProject,
          authEnabled,
        });
        return;
      }

      if (method === "GET" && urlPath === "/api/review/status") {
        sendJson(res, 200, {
          ok: true,
          ...statusSnapshot,
        });
        return;
      }

      if (method === "GET" && urlPath === "/api/review/connect-info") {
        const urls = resolveConnectUrls();
        sendJson(res, 200, {
          ok: true,
          remoteUrl: urls.remoteUrl,
          appUrl: urls.appUrl,
          transport: statusSnapshot.transport,
          expiresAt: statusSnapshot.expiresAt ?? null,
        });
        return;
      }

      if (method === "GET" && urlPath === "/api/review/qr.svg") {
        const urls = resolveConnectUrls();
        const svg = renderQrSvg(urls.appUrl, 220);
        res.writeHead(200, {
          ...SECURITY_HEADERS,
          "Content-Type": "image/svg+xml; charset=utf-8",
          "Content-Length": String(Buffer.byteLength(svg, "utf8")),
        });
        res.end(svg);
        return;
      }

      if (method === "GET" && urlPath === "/api/events") {
        const session = loadSession(absProject);
        const feedback = loadOptionalFeedback(absProject);
        const currentDrafts = resolveMountedDrafts(
          absProject,
          session.drafts,
          options.drafts,
        );
        const draftList = currentDrafts.map((d) => ({
          id: d.id,
          label: d.label,
          url: `/drafts/${encodeURIComponent(d.id)}`,
          relativePath: d.relativePath,
          ...(d.candidateId ? { candidateId: d.candidateId } : {}),
        }));
        res.writeHead(200, {
          ...SECURITY_HEADERS,
          "Content-Type": "text/event-stream; charset=utf-8",
          Connection: "keep-alive",
          "X-Accel-Buffering": "no",
        });
        res.flushHeaders?.();
        const snapshotPayload = {
          session,
          feedback,
          drafts: draftList,
          reviewStatus: statusSnapshot,
          liveState,
        };
        res.write(`event: snapshot\ndata: ${JSON.stringify(snapshotPayload)}\n\n`);
        sseClients.add(res);
        req.on("close", () => {
          sseClients.delete(res);
        });
        res.on("error", () => {
          sseClients.delete(res);
        });
        return;
      }

      if (method === "GET" && urlPath === "/api/live-state") {
        sendJson(res, 200, { ok: true, liveState });
        return;
      }

      if (method === "POST" && urlPath === "/api/live-state") {
        const session = loadSession(absProject);
        const body = (await readJsonBody(req)) as Record<string, unknown>;
        const at = new Date().toISOString();
        const checkCandidate: unknown = {
          version: 1,
          round: session.round,
          timestamp: at,
          selectedCandidateId: body.selectedCandidateId,
          dials: body.dials,
          dials3D: body.dials3D,
          rejectedPatterns: Array.isArray(body.rejectedPatterns)
            ? body.rejectedPatterns
            : [],
          notes: typeof body.notes === "string" ? body.notes : "",
        };

        const check = validateFeedbackSpec(checkCandidate);
        if (!check.ok) {
          sendJson(res, 400, { error: check.errors.join("; ") });
          return;
        }
        const exists = session.candidates.some(
          (c) => c.id === check.value.selectedCandidateId,
        );
        if (!exists) {
          sendJson(res, 400, {
            error: `Unknown selectedCandidateId "${check.value.selectedCandidateId}"`,
          });
          return;
        }

        const activeDraftId =
          typeof body.activeDraftId === "string" &&
          body.activeDraftId.trim().length > 0
            ? body.activeDraftId.trim()
            : undefined;
        const clientId =
          typeof body.clientId === "string" && body.clientId.trim().length > 0
            ? body.clientId.trim()
            : undefined;

        liveState = {
          revision: liveState.revision + 1,
          updatedAt: at,
          selectedCandidateId: check.value.selectedCandidateId,
          dials: check.value.dials,
          ...(check.value.dials3D ? { dials3D: check.value.dials3D } : {}),
          rejectedPatterns: check.value.rejectedPatterns,
          notes: check.value.notes,
          ...(activeDraftId ? { activeDraftId } : {}),
          ...(clientId ? { clientId } : {}),
        };

        broadcastSse("live_state", { liveState });
        sendJson(res, 200, { ok: true, liveState });
        return;
      }

      // 6. Session read
      if (method === "GET" && urlPath === "/api/session") {
        sendJson(res, 200, buildSessionSnapshot());
        return;
      }

      // 7. Non-approve decisions: Revise (/api/feedback), Reject (/api/reject), Hold (/api/hold)
      if (
        method === "POST" &&
        (urlPath === "/api/feedback" ||
          urlPath === "/api/reject" ||
          urlPath === "/api/hold")
      ) {
        const session = loadSession(absProject);
        const body = (await readJsonBody(req)) as Record<string, unknown>;
        let intent: FeedbackDecisionIntent;
        if (urlPath === "/api/reject") {
          intent = "reject";
        } else if (urlPath === "/api/hold") {
          intent = "hold";
        } else if (body.decision === undefined) {
          intent = "revise";
        } else if (
          body.decision === "revise" ||
          body.decision === "reject" ||
          body.decision === "hold"
        ) {
          intent = body.decision;
        } else {
          sendJson(res, 400, {
            error: 'Invalid decision (expected "revise", "reject", or "hold")',
          });
          return;
        }

        const at = new Date().toISOString();
        const feedbackCandidate: unknown = {
          version: 1,
          round: session.round,
          timestamp: at,
          selectedCandidateId: body.selectedCandidateId,
          dials: body.dials,
          dials3D: body.dials3D,
          rejectedPatterns: Array.isArray(body.rejectedPatterns)
            ? body.rejectedPatterns
            : [],
          notes: typeof body.notes === "string" ? body.notes : "",
          decision: intent,
        };

        const check = validateFeedbackSpec(feedbackCandidate);
        if (!check.ok) {
          sendJson(res, 400, { error: check.errors.join("; ") });
          return;
        }
        const exists = session.candidates.some(
          (c) => c.id === check.value.selectedCandidateId,
        );
        if (!exists) {
          sendJson(res, 400, {
            error: `Unknown selectedCandidateId "${check.value.selectedCandidateId}"`,
          });
          return;
        }

        const feedbackPath = path.join(absProject, ".design-env", "feedback.json");
        fs.mkdirSync(path.dirname(feedbackPath), { recursive: true });
        fs.writeFileSync(
          feedbackPath,
          JSON.stringify(check.value, null, 2) + "\n",
          "utf8",
        );

        const savedPath = path
          .relative(absProject, feedbackPath)
          .split(path.sep)
          .join("/");

        liveState = {
          ...liveState,
          revision: liveState.revision + 1,
          updatedAt: at,
          selectedCandidateId: check.value.selectedCandidateId,
          dials: check.value.dials,
          ...(check.value.dials3D ? { dials3D: check.value.dials3D } : {}),
          rejectedPatterns: check.value.rejectedPatterns,
          notes: check.value.notes,
        };
        broadcastSse("live_state", { liveState });

        const outcomeStatus =
          intent === "reject"
            ? "rejected"
            : intent === "hold"
              ? "held"
              : "feedback_received";

        recordOutcome({
          status: outcomeStatus,
          decision: intent,
          source: "studio",
          selectedCandidateId: check.value.selectedCandidateId,
          savedPath,
          note: check.value.notes,
          at,
        });

        sendJson(res, 200, {
          ok: true,
          status: outcomeStatus,
          decision: intent,
          savedPath,
          feedback: check.value,
        });
        return;
      }

      // 8. Lock & Compile Design Environment
      if (method === "POST" && urlPath === "/api/finalize") {
        const session = loadSession(absProject);
        const body = (await readJsonBody(req)) as Record<string, unknown>;
        const selectedId =
          typeof body.selectedCandidateId === "string"
            ? body.selectedCandidateId
            : "";
        const selectedCandidate = session.candidates.find(
          (c) => c.id === selectedId,
        );
        if (!selectedCandidate) {
          sendJson(res, 400, {
            error: `Unknown selectedCandidateId "${selectedId}"`,
          });
          return;
        }

        const at = new Date().toISOString();
        const decisions: DecisionsSpec = {
          version: 1,
          lockedAt: at,
          project: session.project,
          selectedCandidate,
          dials: body.dials as DecisionsSpec["dials"],
          dials3D:
            (body.dials3D as DecisionsSpec["dials3D"]) ??
            selectedCandidate.default3D,
          rejectedPatterns: Array.isArray(body.rejectedPatterns)
            ? (body.rejectedPatterns as string[])
            : [],
          notes: typeof body.notes === "string" ? body.notes : "",
          realContent: session.realContent,
        };

        const check = validateDecisionsSpec(decisions);
        if (!check.ok) {
          sendJson(res, 400, { error: check.errors.join("; ") });
          return;
        }

        const envDir = path.join(absProject, ".design-env");
        const decisionsPath = path.join(envDir, "decisions.json");
        fs.mkdirSync(envDir, { recursive: true });

        // Compile validates DecisionsSpec strictly before writing compiled artifacts
        const compiled = compileDesignEnvironment(absProject, decisions);
        fs.writeFileSync(
          decisionsPath,
          JSON.stringify(decisions, null, 2) + "\n",
          "utf8",
        );

        const relDecisions = path
          .relative(absProject, decisionsPath)
          .split(path.sep)
          .join("/");
        const writtenFiles = [relDecisions, ...compiled.writtenFiles];

        liveState = {
          ...liveState,
          revision: liveState.revision + 1,
          updatedAt: at,
          selectedCandidateId: selectedCandidate.id,
          dials: decisions.dials,
          ...(decisions.dials3D ? { dials3D: decisions.dials3D } : {}),
          rejectedPatterns: decisions.rejectedPatterns,
          notes: decisions.notes,
        };
        broadcastSse("live_state", { liveState });

        recordOutcome({
          status: "finalized",
          decision: "approve",
          source: "studio",
          selectedCandidateId: selectedCandidate.id,
          decisionsPath: relDecisions,
          writtenFiles,
          note: decisions.notes,
          at,
        });

        sendJson(res, 200, {
          ok: true,
          decisionsPath: relDecisions,
          writtenFiles,
        });
        return;
      }

      sendJson(res, 404, { error: `Not found: ${method} ${urlPath}` });
    } catch (err) {
      sendJson(res, 500, {
        error: err instanceof Error ? err.message : String(err),
      });
    }
  });

  await new Promise<void>((resolve, reject) => {
    server.once("error", reject);
    server.listen(requestedPort, host, () => {
      server.off("error", reject);
      resolve();
    });
  });

  const addr = server.address() as AddressInfo;
  const url = `http://${host}:${addr.port}`;
  const defaultRemoteUrl = authToken
    ? `${url}/?t=${encodeURIComponent(authToken)}`
    : url;
  connectUrls = {
    remoteUrl: defaultRemoteUrl,
    appUrl: `design-workbench://connect?url=${encodeURIComponent(defaultRemoteUrl)}`,
  };
  let closed = false;

  return {
    url,
    port: addr.port,
    host,
    authEnabled,
    ...(authToken !== undefined ? { authToken } : {}),
    drafts: mountedDrafts,
    getStatus: () => structuredClone(statusSnapshot),
    getSessionSnapshot: buildSessionSnapshot,
    setRemoteDebugMeta: (meta: RemoteDebugMeta | null) => {
      statusSnapshot.remotedebug = meta;
      persistStatus();
    },
    setSwiftailMeta: (meta: SwiftailMeta | null) => {
      statusSnapshot.swiftail = meta;
      persistStatus();
    },
    setTransport: (nextTransport: ReviewTransport) => {
      statusSnapshot.transport = nextTransport;
      persistStatus();
    },
    setConnectUrls: (urls: { remoteUrl: string; appUrl: string }) => {
      connectUrls = urls;
    },
    markExpired: () => {
      if (statusSnapshot.status === "pending" || statusSnapshot.status === "held") {
        statusSnapshot.status = "expired";
        statusSnapshot.lastEvent = {
          status: "expired",
          source: "ttl",
          at: new Date().toISOString(),
        };
        persistStatus();
      }
    },
    close: async () => {
      if (closed) {
        return;
      }
      closed = true;
      clearInterval(sseKeepalive);
      for (const timer of debounceTimers.values()) {
        clearTimeout(timer);
      }
      debounceTimers.clear();
      for (const w of watchers) {
        try {
          w.close();
        } catch {
          // ignore
        }
      }
      for (const w of draftWatchers) {
        try {
          w.close();
        } catch {
          // ignore
        }
      }
      draftWatchers = [];
      for (const client of sseClients) {
        try {
          client.end();
        } catch {
          // ignore
        }
      }
      sseClients.clear();
      statusSnapshot.closedAt = new Date().toISOString();
      persistStatus();
      await new Promise<void>((resolve, reject) => {
        server.closeAllConnections?.();
        server.close((err) => (err ? reject(err) : resolve()));
      });
    },
  };
}

import { type ChildProcess, spawn } from "node:child_process";
import crypto from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { validateSessionSpec } from "../schema.js";
import type { MountedDraft } from "./drafts.js";
import {
  type RemoteDebugReviewSubmission,
  submitRemoteDebugReview,
} from "./remotedebug.js";
import {
  type ReviewDecisionOutcome,
  type ReviewStatusSnapshot,
  type ReviewTransport,
  startStudioServer,
} from "./server.js";

export type ReviewTransportOption = "auto" | ReviewTransport;

export interface StartReviewServiceOptions {
  projectDir: string;
  drafts?: string[];
  transport?: ReviewTransportOption;
  port?: number;
  ttlMinutes?: number;
  token?: string;
  remotedebug?: boolean;
  rdProject?: string;
  rdBin?: string;
  cloudflaredBin?: string;
  tunnelTimeoutMs?: number;
}

export interface ReviewServiceHandle {
  localUrl: string;
  remoteUrl: string;
  port: number;
  transport: ReviewTransport;
  authToken: string;
  expiresAt: string;
  drafts: MountedDraft[];
  remotedebug: RemoteDebugReviewSubmission | null;
  getStatus: () => ReviewStatusSnapshot;
  waitForDecision: () => Promise<ReviewDecisionOutcome>;
  close: () => Promise<void>;
  toJsonPayload: () => Record<string, unknown>;
}

const TRY_CLOUDFLARE_RE = /https:\/\/[a-z0-9-]+\.trycloudflare\.com\b/i;

export function extractCloudflaredUrl(text: string): string | null {
  const match = text.match(TRY_CLOUDFLARE_RE);
  return match ? match[0] : null;
}

export function resolveCloudflaredBinary(explicitBin?: string): string | null {
  const candidates = [
    explicitBin,
    process.env.CLOUDFLARED_BIN,
    "/opt/homebrew/bin/cloudflared",
    "/usr/local/bin/cloudflared",
  ].filter((c): c is string => typeof c === "string" && c.trim().length > 0);

  for (const bin of candidates) {
    if (!fs.existsSync(bin)) {
      continue;
    }
    try {
      fs.accessSync(bin, fs.constants.X_OK);
      return bin;
    } catch {
      // try next candidate
    }
  }
  return null;
}

export function detectLanIpv4(): string | null {
  const interfaces = os.networkInterfaces();
  const preferredOrder = ["en0", "en1"];
  const allEntries: Array<[string, os.NetworkInterfaceInfo[] | undefined]> = [];

  for (const name of preferredOrder) {
    if (interfaces[name]) {
      allEntries.push([name, interfaces[name]]);
    }
  }
  for (const [name, list] of Object.entries(interfaces)) {
    if (!preferredOrder.includes(name)) {
      allEntries.push([name, list]);
    }
  }

  for (const [, list] of allEntries) {
    if (!list) {
      continue;
    }
    for (const addr of list) {
      if (addr.family === "IPv4" && !addr.internal) {
        return addr.address;
      }
    }
  }
  return null;
}

function loadValidatedSession(absProject: string) {
  const sessionPath = path.join(absProject, ".design-env", "session.json");
  if (!fs.existsSync(sessionPath)) {
    throw new Error(
      `Missing ${sessionPath}. Run \`design-workbench init --project ${absProject} --example\` or create .design-env/session.json first.`,
    );
  }
  const raw = JSON.parse(fs.readFileSync(sessionPath, "utf8")) as unknown;
  const check = validateSessionSpec(raw);
  if (!check.ok) {
    throw new Error(`Invalid session.json:\n- ${check.errors.join("\n- ")}`);
  }
  return check.value;
}

async function spawnCloudflaredTunnel(
  bin: string,
  localOrigin: string,
  timeoutMs: number,
): Promise<{ child: ChildProcess; publicUrl: string }> {
  const child = spawn(
    bin,
    ["tunnel", "--no-autoupdate", "--url", localOrigin],
    {
      stdio: ["ignore", "pipe", "pipe"],
    },
  );

  return await new Promise<{ child: ChildProcess; publicUrl: string }>(
    (resolve, reject) => {
      let settled = false;
      let capturedLogs = "";

      const finishReject = (err: Error) => {
        if (settled) {
          return;
        }
        settled = true;
        clearTimeout(timer);
        try {
          child.kill("SIGTERM");
        } catch {
          // ignore
        }
        reject(err);
      };

      const finishResolve = (publicUrl: string) => {
        if (settled) {
          return;
        }
        settled = true;
        clearTimeout(timer);
        resolve({ child, publicUrl });
      };

      const onChunk = (chunk: Buffer) => {
        const text = chunk.toString("utf8");
        capturedLogs = (capturedLogs + text).slice(-4000);
        const found = extractCloudflaredUrl(text) ?? extractCloudflaredUrl(capturedLogs);
        if (found) {
          finishResolve(found);
        }
      };

      const timer = setTimeout(() => {
        finishReject(
          new Error(
            `Timed out waiting ${timeoutMs}ms for cloudflared tunnel URL. Logs:\n${capturedLogs}`,
          ),
        );
      }, timeoutMs);

      child.stdout?.on("data", onChunk);
      child.stderr?.on("data", onChunk);

      child.once("error", (err) => {
        finishReject(new Error(`cloudflared spawn failed: ${err.message}`));
      });

      child.once("exit", (code, signal) => {
        finishReject(
          new Error(
            `cloudflared exited before publishing tunnel URL (code=${code}, signal=${signal}). Logs:\n${capturedLogs}`,
          ),
        );
      });
    },
  );
}

async function stopChildProcess(child: ChildProcess | null): Promise<void> {
  if (!child || child.killed || child.exitCode !== null) {
    return;
  }
  await new Promise<void>((resolve) => {
    const forceTimer = setTimeout(() => {
      try {
        child.kill("SIGKILL");
      } catch {
        // ignore
      }
      resolve();
    }, 2000);

    child.once("exit", () => {
      clearTimeout(forceTimer);
      resolve();
    });

    try {
      child.kill("SIGTERM");
    } catch {
      clearTimeout(forceTimer);
      resolve();
    }
  });
}

export async function startReviewService(
  options: StartReviewServiceOptions,
): Promise<ReviewServiceHandle> {
  const absProject = path.resolve(options.projectDir);
  const ttlMinutes = options.ttlMinutes ?? 120;
  if (!Number.isFinite(ttlMinutes) || ttlMinutes <= 0) {
    throw new Error(`--ttl must be a positive number of minutes (got ${ttlMinutes})`);
  }

  const requestedTransport: ReviewTransportOption = options.transport ?? "auto";
  const cloudflaredBin = resolveCloudflaredBinary(options.cloudflaredBin);
  const lanIp = detectLanIpv4();

  let transport: ReviewTransport;
  if (requestedTransport === "auto") {
    transport = cloudflaredBin ? "cloudflared" : lanIp ? "lan" : "local";
  } else {
    transport = requestedTransport;
  }

  if (transport === "cloudflared" && !cloudflaredBin) {
    throw new Error(
      "Transport 'cloudflared' requested, but cloudflared binary was not found. Install cloudflared or use --transport lan / --transport local.",
    );
  }
  if (transport === "lan" && !lanIp) {
    throw new Error(
      "Transport 'lan' requested, but no active non-internal IPv4 interface was detected.",
    );
  }

  const authToken =
    options.token && options.token.trim().length > 0
      ? options.token.trim()
      : crypto.randomBytes(32).toString("base64url");
  const callbackToken = crypto.randomBytes(32).toString("base64url");
  const expiresAt = new Date(Date.now() + ttlMinutes * 60_000).toISOString();

  let resolveWait!: (outcome: ReviewDecisionOutcome) => void;
  let waitSettled = false;
  const decisionPromise = new Promise<ReviewDecisionOutcome>((resolve) => {
    resolveWait = (outcome: ReviewDecisionOutcome) => {
      if (!waitSettled) {
        waitSettled = true;
        resolve(outcome);
      }
    };
  });

  const bindHost = transport === "lan" ? "0.0.0.0" : "127.0.0.1";
  const serverHandle = await startStudioServer({
    projectDir: absProject,
    port: options.port ?? 0,
    host: bindHost,
    drafts: options.drafts,
    authToken,
    requireAuth: true,
    callbackToken,
    expiresAt,
    transport,
    persistReviewSession: true,
    onDecision: (outcome) => {
      if (
        outcome.status === "feedback_received" ||
        outcome.status === "finalized"
      ) {
        resolveWait(outcome);
      }
    },
  });

  let tunnelChild: ChildProcess | null = null;
  let ttlTimer: NodeJS.Timeout | null = null;
  let closed = false;

  const closeAll = async () => {
    if (closed) {
      return;
    }
    closed = true;
    if (ttlTimer) {
      clearTimeout(ttlTimer);
      ttlTimer = null;
    }
    await stopChildProcess(tunnelChild);
    tunnelChild = null;
    await serverHandle.close();
  };

  try {
    const localOrigin = `http://127.0.0.1:${serverHandle.port}`;
    const localUrl = `${localOrigin}/?t=${encodeURIComponent(authToken)}`;

    let remoteBaseUrl = localOrigin;
    if (transport === "cloudflared" && cloudflaredBin) {
      const tun = await spawnCloudflaredTunnel(
        cloudflaredBin,
        localOrigin,
        options.tunnelTimeoutMs ?? 15_000,
      );
      tunnelChild = tun.child;
      remoteBaseUrl = tun.publicUrl;
      tunnelChild.once("exit", () => {
        if (!closed) {
          // If tunnel drops unexpectedly while waiting, surface expiry/close only if not settled
          tunnelChild = null;
        }
      });
    } else if (transport === "lan" && lanIp) {
      remoteBaseUrl = `http://${lanIp}:${serverHandle.port}`;
    }

    const remoteUrl = `${remoteBaseUrl}/?t=${encodeURIComponent(authToken)}`;

    let remotedebug: RemoteDebugReviewSubmission | null = null;
    if (options.remotedebug) {
      const session = loadValidatedSession(absProject);
      remotedebug = submitRemoteDebugReview({
        projectDir: absProject,
        session,
        remoteUrl,
        localPort: serverHandle.port,
        callbackToken,
        drafts: serverHandle.drafts,
        rdBin: options.rdBin,
        rdProject: options.rdProject,
      });
      serverHandle.setRemoteDebugMeta({
        reviewId: remotedebug.reviewId,
        itemId: remotedebug.itemId,
        ...(remotedebug.project ? { project: remotedebug.project } : {}),
      });
    }

    ttlTimer = setTimeout(() => {
      serverHandle.markExpired();
      resolveWait({
        status: "expired",
        source: "ttl",
        at: new Date().toISOString(),
      });
      void closeAll();
    }, ttlMinutes * 60_000);
    ttlTimer.unref();

    const toJsonPayload = (): Record<string, unknown> => ({
      ok: true,
      localUrl,
      remoteUrl,
      port: serverHandle.port,
      transport,
      expiresAt,
      status: serverHandle.getStatus().status,
      drafts: serverHandle.drafts.map((d) => ({
        id: d.id,
        label: d.label,
        relativePath: d.relativePath,
        url: `${remoteBaseUrl}/drafts/${encodeURIComponent(d.id)}`,
        ...(d.candidateId ? { candidateId: d.candidateId } : {}),
      })),
      ...(remotedebug
        ? {
            reviewId: remotedebug.reviewId,
            remotedebug: {
              reviewId: remotedebug.reviewId,
              itemId: remotedebug.itemId,
              ...(remotedebug.revision !== undefined
                ? { revision: remotedebug.revision }
                : {}),
              ...(remotedebug.project ? { project: remotedebug.project } : {}),
              ...(remotedebug.waitCommand
                ? { waitCommand: remotedebug.waitCommand }
                : {}),
              ...(remotedebug.deliveryGuidance
                ? { deliveryGuidance: remotedebug.deliveryGuidance }
                : {}),
            },
          }
        : {}),
    });

    return {
      localUrl,
      remoteUrl,
      port: serverHandle.port,
      transport,
      authToken,
      expiresAt,
      drafts: serverHandle.drafts,
      remotedebug,
      getStatus: serverHandle.getStatus,
      waitForDecision: () => decisionPromise,
      close: closeAll,
      toJsonPayload,
    };
  } catch (err) {
    await closeAll();
    throw err;
  }
}

import { type ChildProcess, spawn } from "node:child_process";
import crypto from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { validateSessionSpec } from "../schema.js";
import type { MountedDraft } from "./drafts.js";
import {
  type HubRegistrationHandle,
  type MacHubConnection,
  computeHubProjectId,
  ensureMacHubRunning,
  probeMacHub,
  registerWithMacHub,
  upsertPersistedHubProject,
} from "./hub-client.js";
import {
  type RemoteDebugLinkResult,
  type RemoteDebugReviewSubmission,
  pushRemoteDebugLink,
  submitRemoteDebugReview,
} from "./remotedebug.js";
import {
  type ReviewDecisionOutcome,
  type ReviewStatusSnapshot,
  type ReviewTransport,
  type SwiftailMeta,
  startStudioServer,
} from "./server.js";

export type ReviewTransportOption = "auto" | ReviewTransport;

export type SwiftailBridgeEvent =
  | { event: "needs_login"; loginUrl: string }
  | { event: "needs_approval"; message?: string }
  | { event: "waiting_certificate"; domain?: string }
  | { event: "ready"; url: string; owner?: string }
  | { event: "error"; message: string };

export interface HubMeta {
  projectId: string;
  hostName: string;
  pairedPeerCount: number;
  nodeState: string;
}

export interface StartReviewServiceOptions {
  projectDir: string;
  drafts?: string[];
  transport?: ReviewTransportOption;
  port?: number;
  ttlMinutes?: number;
  token?: string;
  noHub?: boolean;
  hubStateDir?: string;
  autoLaunchHub?: boolean;
  remotedebug?: boolean;
  pushAppLink?: boolean;
  useAppReviewUrl?: boolean;
  linkTimeoutMs?: number;
  rdProject?: string;
  rdBin?: string;
  cloudflaredBin?: string;
  tunnelTimeoutMs?: number;
  cloudflaredMaxRetries?: number;
  cloudflaredRetryDelayMs?: number;
  swiftailBin?: string;
  swiftailHostname?: string;
  swiftailTimeoutMs?: number;
  swiftailLoginTimeoutMs?: number;
  onSwiftailEvent?: (event: SwiftailBridgeEvent) => void;
  onWarning?: (message: string) => void;
}

export interface ReviewServiceHandle {
  localUrl: string;
  remoteUrl: string;
  appUrl: string;
  port: number;
  transport: ReviewTransport;
  authToken: string;
  expiresAt: string;
  drafts: MountedDraft[];
  remotedebug: RemoteDebugReviewSubmission | null;
  pushedLink: RemoteDebugLinkResult | null;
  swiftail: SwiftailMeta | null;
  hub: HubMeta | null;
  getStatus: () => ReviewStatusSnapshot;
  waitForDecision: () => Promise<ReviewDecisionOutcome>;
  close: () => Promise<void>;
  toJsonPayload: () => Record<string, unknown>;
}

const TRY_CLOUDFLARE_RE = /https:\/\/[a-z0-9-]+\.trycloudflare\.com\b/i;
const TS_NET_RE = /https:\/\/[a-z0-9-]+(?:\.[a-z0-9-]+)+\.ts\.net\b/i;

export function extractCloudflaredUrl(text: string): string | null {
  const match = text.match(TRY_CLOUDFLARE_RE);
  return match ? match[0] : null;
}

export function extractSwiftailUrl(text: string): string | null {
  const match = text.match(TS_NET_RE);
  return match ? match[0] : null;
}

export function parseSwiftailBridgeLine(line: string): SwiftailBridgeEvent | null {
  const trimmed = line.trim();
  if (!trimmed) {
    return null;
  }

  if (trimmed.startsWith("{")) {
    try {
      const parsed = JSON.parse(trimmed) as Record<string, unknown>;
      switch (parsed.event) {
        case "needs_login":
          if (typeof parsed.loginUrl === "string" && parsed.loginUrl.length > 0) {
            return { event: "needs_login", loginUrl: parsed.loginUrl };
          }
          break;
        case "needs_approval":
          return {
            event: "needs_approval",
            ...(typeof parsed.message === "string"
              ? { message: parsed.message }
              : {}),
          };
        case "waiting_certificate":
          return {
            event: "waiting_certificate",
            ...(typeof parsed.domain === "string"
              ? { domain: parsed.domain }
              : {}),
          };
        case "ready":
          if (typeof parsed.url === "string" && parsed.url.length > 0) {
            return {
              event: "ready",
              url: parsed.url.replace(/\/+$/, ""),
              ...(typeof parsed.owner === "string" && parsed.owner.length > 0
                ? { owner: parsed.owner }
                : {}),
            };
          }
          break;
        case "error":
          return {
            event: "error",
            message:
              typeof parsed.message === "string" && parsed.message.length > 0
                ? parsed.message
                : "Unknown Swiftail bridge error",
          };
      }
    } catch {
      // Fall back to plain URL extraction below
    }
  }

  const plainUrl = extractSwiftailUrl(trimmed);
  if (plainUrl) {
    return { event: "ready", url: plainUrl.replace(/\/+$/, "") };
  }
  return null;
}

function findExecutable(candidates: Array<string | undefined>): string | null {
  for (const bin of candidates) {
    if (!bin || !bin.trim() || !fs.existsSync(bin)) {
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

export function resolveCloudflaredBinary(explicitBin?: string): string | null {
  return findExecutable([
    explicitBin,
    process.env.CLOUDFLARED_BIN,
    "/opt/homebrew/bin/cloudflared",
    "/usr/local/bin/cloudflared",
  ]);
}

export function resolveSwiftailBridgeBinary(explicitBin?: string): string | null {
  return findExecutable([
    explicitBin,
    process.env.SWIFTAIL_BRIDGE_BIN,
    path.join(os.homedir(), ".local", "bin", "design-workbench-swiftail"),
    "/usr/local/bin/design-workbench-swiftail",
  ]);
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

function isTransientCloudflaredError(message: string): boolean {
  return /\bstatus\s*(?:429|5\d\d)\b|Tunnelstore request failed|Too Many Requests|rate[- ]limit/i.test(
    message,
  );
}

async function spawnCloudflaredTunnelOnce(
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

async function spawnCloudflaredTunnel(
  bin: string,
  localOrigin: string,
  timeoutMs: number,
  retryOpts?: {
    maxRetries?: number;
    retryDelayMs?: number;
    onWarning?: (message: string) => void;
  },
): Promise<{ child: ChildProcess; publicUrl: string }> {
  const maxRetries = Math.max(0, retryOpts?.maxRetries ?? 2);
  const retryDelayMs = Math.max(10, retryOpts?.retryDelayMs ?? 1200);
  const totalAttempts = maxRetries + 1;

  for (let attempt = 0; attempt <= maxRetries; attempt++) {
    try {
      return await spawnCloudflaredTunnelOnce(bin, localOrigin, timeoutMs);
    } catch (err) {
      const message = err instanceof Error ? err.message : String(err);
      if (attempt < maxRetries && isTransientCloudflaredError(message)) {
        const delayMs = retryDelayMs * (attempt + 1);
        retryOpts?.onWarning?.(
          `[cloudflared] Quick tunnel provisioning hit transient error (attempt ${attempt + 1}/${totalAttempts}); retrying in ${delayMs}ms...`,
        );
        await new Promise((resolve) => setTimeout(resolve, delayMs));
        continue;
      }
      throw err;
    }
  }

  throw new Error("cloudflared tunnel retries exhausted");
}

class SwiftailLoginRequiredError extends Error {
  constructor(public readonly loginUrl: string) {
    super(`Swiftail login required: ${loginUrl}`);
  }
}

async function spawnSwiftailBridge(
  bin: string,
  localOrigin: string,
  hostname: string,
  timeoutMs: number,
  loginTimeoutMs: number,
  abortOnNeedsLogin: boolean,
  onEvent?: (event: SwiftailBridgeEvent) => void,
): Promise<{ child: ChildProcess; publicUrl: string; owner?: string }> {
  const child = spawn(
    bin,
    ["--upstream", localOrigin, "--hostname", hostname],
    {
      stdio: ["ignore", "pipe", "pipe"],
    },
  );

  return await new Promise<{
    child: ChildProcess;
    publicUrl: string;
    owner?: string;
  }>((resolve, reject) => {
    let settled = false;
    let capturedLogs = "";
    let stdoutBuf = "";
    let stderrBuf = "";
    let activeTimeoutMs = timeoutMs;
    let timer: NodeJS.Timeout;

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

    const finishResolve = (publicUrl: string, owner?: string) => {
      if (settled) {
        return;
      }
      settled = true;
      clearTimeout(timer);
      resolve({ child, publicUrl, ...(owner ? { owner } : {}) });
    };

    const armTimer = (nextMs: number) => {
      clearTimeout(timer);
      activeTimeoutMs = nextMs;
      timer = setTimeout(() => {
        finishReject(
          new Error(
            `Timed out waiting ${activeTimeoutMs}ms for Swiftail bridge URL. Logs:\n${capturedLogs}`,
          ),
        );
      }, activeTimeoutMs);
    };

    armTimer(timeoutMs);

    const handleLine = (line: string) => {
      const ev = parseSwiftailBridgeLine(line);
      if (!ev) {
        return;
      }
      if (ev.event === "needs_login") {
        if (abortOnNeedsLogin) {
          finishReject(new SwiftailLoginRequiredError(ev.loginUrl));
          return;
        }
        onEvent?.(ev);
        if (loginTimeoutMs > activeTimeoutMs) {
          armTimer(loginTimeoutMs);
        }
      } else if (ev.event === "needs_approval") {
        onEvent?.(ev);
        if (loginTimeoutMs > activeTimeoutMs) {
          armTimer(loginTimeoutMs);
        }
      } else if (ev.event === "waiting_certificate") {
        onEvent?.(ev);
        const certMs = Math.max(activeTimeoutMs, 180_000);
        if (certMs > activeTimeoutMs) {
          armTimer(certMs);
        }
      } else if (ev.event === "ready") {
        onEvent?.(ev);
        finishResolve(ev.url, ev.owner);
      } else if (ev.event === "error") {
        onEvent?.(ev);
        finishReject(new Error(`Swiftail bridge error: ${ev.message}`));
      }
    };

    const consume = (chunk: Buffer, isStderr: boolean) => {
      const text = chunk.toString("utf8");
      capturedLogs = (capturedLogs + text).slice(-4000);
      const combined = (isStderr ? stderrBuf : stdoutBuf) + text;
      const lines = combined.split(/\r?\n/);
      const tail = lines.pop() ?? "";
      if (isStderr) {
        stderrBuf = tail;
      } else {
        stdoutBuf = tail;
      }
      for (const line of lines) {
        handleLine(line);
      }
    };

    child.stdout?.on("data", (c: Buffer) => consume(c, false));
    child.stderr?.on("data", (c: Buffer) => consume(c, true));

    child.once("error", (err) => {
      finishReject(new Error(`Swiftail bridge spawn failed: ${err.message}`));
    });

    child.once("exit", (code, signal) => {
      if (stdoutBuf) {
        handleLine(stdoutBuf);
      }
      if (stderrBuf) {
        handleLine(stderrBuf);
      }
      finishReject(
        new Error(
          `Swiftail bridge exited before becoming ready (code=${code}, signal=${signal}). Logs:\n${capturedLogs}`,
        ),
      );
    });
  });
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
  const swiftailBin = resolveSwiftailBridgeBinary(options.swiftailBin);
  const cloudflaredBin = resolveCloudflaredBinary(options.cloudflaredBin);
  const lanIp = detectLanIpv4();

  const projectId = computeHubProjectId(absProject);
  const hubDisabled =
    options.noHub === true ||
    process.env.DESIGN_WORKBENCH_NO_HUB === "1" ||
    (Boolean(process.env.NODE_TEST_CONTEXT) &&
      !options.hubStateDir &&
      !process.env.DESIGN_WORKBENCH_HUB_DIR);

  const hubConn: MacHubConnection | null = hubDisabled
    ? null
    : requestedTransport === "hub" || requestedTransport === "auto"
      ? await ensureMacHubRunning({
          stateDir: options.hubStateDir,
          autoLaunch: options.autoLaunchHub,
        })
      : await probeMacHub({ stateDir: options.hubStateDir });

  const hubReadyForRemote = Boolean(
    hubConn &&
      hubConn.status.nodeState === "running" &&
      hubConn.status.pairedPeerCount > 0,
  );

  let transport: ReviewTransport;
  if (requestedTransport === "auto") {
    transport = hubReadyForRemote
      ? "hub"
      : swiftailBin
        ? "swiftail"
        : cloudflaredBin
          ? "cloudflared"
          : lanIp
            ? "lan"
            : "local";
  } else {
    transport = requestedTransport;
  }

  if (transport === "hub" && !hubConn) {
    throw new Error(
      "Transport 'hub' requested, but Design Studio Mac Hub is not running (checked ~/Library/Application Support/design-workbench/hub.json). Launch Design Studio.app or use --transport auto.",
    );
  }
  if (transport === "swiftail" && !swiftailBin) {
    throw new Error(
      "Transport 'swiftail' requested, but design-workbench-swiftail companion binary was not found (checked SWIFTAIL_BRIDGE_BIN, ~/.local/bin/design-workbench-swiftail, /usr/local/bin/design-workbench-swiftail). Install the Swiftail companion helper, or use --transport local --remotedebug (delivers via RemoteDebug's Swiftail node) / --transport cloudflared.",
    );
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
        outcome.status === "rejected" ||
        outcome.status === "finalized"
      ) {
        resolveWait(outcome);
      }
    },
  });

  let tunnelChild: ChildProcess | null = null;
  let hubRegistration: HubRegistrationHandle | null = null;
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
    if (!hubDisabled) {
      try {
        upsertPersistedHubProject({
          projectDir: absProject,
          stateDir: options.hubStateDir,
          status: serverHandle.getStatus().status,
          draftPaths: options.drafts,
        });
      } catch {
        // Non-fatal Hub catalog persistence
      }
    }
    if (hubRegistration) {
      let finalSnapshot: Record<string, unknown> | null = null;
      try {
        finalSnapshot = serverHandle.getSessionSnapshot();
      } catch {
        // Non-fatal during teardown
      }
      await hubRegistration.unregister(
        serverHandle.getStatus().status,
        finalSnapshot,
      );
      hubRegistration = null;
    }
    await stopChildProcess(tunnelChild);
    tunnelChild = null;
    await serverHandle.close();
  };

  try {
    const localOrigin = `http://127.0.0.1:${serverHandle.port}`;
    const localUrl = `${localOrigin}/?t=${encodeURIComponent(authToken)}`;

    let remoteBaseUrl = localOrigin;
    let swiftailMeta: SwiftailMeta | null = null;

    if (transport === "swiftail" && swiftailBin) {
      const canFallbackToCloudflared =
        requestedTransport === "auto" && Boolean(cloudflaredBin);
      const baseTimeoutMs = options.swiftailTimeoutMs ?? 60_000;
      const loginTimeoutMs =
        options.swiftailLoginTimeoutMs ?? Math.max(baseTimeoutMs, 300_000);
      try {
        const sw = await spawnSwiftailBridge(
          swiftailBin,
          localOrigin,
          options.swiftailHostname ?? "design-workbench-mac",
          baseTimeoutMs,
          loginTimeoutMs,
          canFallbackToCloudflared,
          options.onSwiftailEvent,
        );
        tunnelChild = sw.child;
        remoteBaseUrl = sw.publicUrl;
        swiftailMeta = {
          url: sw.publicUrl,
          ...(sw.owner ? { owner: sw.owner } : {}),
        };
        serverHandle.setSwiftailMeta(swiftailMeta);
        tunnelChild.once("exit", () => {
          if (!closed) {
            tunnelChild = null;
          }
        });
      } catch (err) {
        if (err instanceof SwiftailLoginRequiredError && cloudflaredBin) {
          options.onWarning?.(
            "[swiftail] Tailscale login not configured yet; falling back to cloudflared HTTPS tunnel (use --transport swiftail to log in).",
          );
          transport = "cloudflared";
          serverHandle.setTransport("cloudflared");
          const tun = await spawnCloudflaredTunnel(
            cloudflaredBin,
            localOrigin,
            options.tunnelTimeoutMs ?? 15_000,
            {
              maxRetries: options.cloudflaredMaxRetries,
              retryDelayMs: options.cloudflaredRetryDelayMs,
              onWarning: options.onWarning,
            },
          );
          tunnelChild = tun.child;
          remoteBaseUrl = tun.publicUrl;
          tunnelChild.once("exit", () => {
            if (!closed) {
              tunnelChild = null;
            }
          });
        } else {
          throw err;
        }
      }
    } else if (transport === "cloudflared" && cloudflaredBin) {
      const tun = await spawnCloudflaredTunnel(
        cloudflaredBin,
        localOrigin,
        options.tunnelTimeoutMs ?? 15_000,
        {
          maxRetries: options.cloudflaredMaxRetries,
          retryDelayMs: options.cloudflaredRetryDelayMs,
          onWarning: options.onWarning,
        },
      );
      tunnelChild = tun.child;
      remoteBaseUrl = tun.publicUrl;
      tunnelChild.once("exit", () => {
        if (!closed) {
          tunnelChild = null;
        }
      });
    } else if (transport === "lan" && lanIp) {
      remoteBaseUrl = `http://${lanIp}:${serverHandle.port}`;
    }

    const remoteUrl = `${remoteBaseUrl}/?t=${encodeURIComponent(authToken)}`;
    const appUrl =
      transport === "hub"
        ? `design-workbench://session?project=${encodeURIComponent(projectId)}`
        : `design-workbench://connect?url=${encodeURIComponent(remoteUrl)}`;
    serverHandle.setConnectUrls({ remoteUrl, appUrl });

    const validatedSession =
      hubConn || options.remotedebug || options.pushAppLink
        ? loadValidatedSession(absProject)
        : null;

    let hubMeta: HubMeta | null = null;
    if (!hubDisabled) {
      try {
        upsertPersistedHubProject({
          projectDir: absProject,
          stateDir: options.hubStateDir,
          status: serverHandle.getStatus().status,
          draftPaths: options.drafts,
        });
      } catch {
        // Non-fatal Hub catalog persistence
      }
    }
    if (hubConn && validatedSession) {
      const reg = await registerWithMacHub(
        hubConn,
        {
          projectId,
          projectName: validatedSession.project.name,
          projectSlug: validatedSession.project.slug,
          projectDir: absProject,
          port: serverHandle.port,
          authToken,
          transport,
          status: serverHandle.getStatus().status,
          round: validatedSession.round,
          draftCount: serverHandle.drafts.length,
          expiresAt,
        },
        () => {
          const snap = serverHandle.getStatus();
          return {
            status: snap.status,
            round: snap.round,
            draftCount: serverHandle.drafts.length,
          };
        },
      );
      if (reg) {
        hubRegistration = reg;
        hubMeta = {
          projectId: reg.projectId,
          hostName: reg.hostName,
          pairedPeerCount: reg.pairedPeerCount,
          nodeState: reg.nodeState,
        };
      }
    }

    const sessionForIntegration = validatedSession;

    let remotedebug: RemoteDebugReviewSubmission | null = null;
    if (options.remotedebug && sessionForIntegration) {
      remotedebug = submitRemoteDebugReview({
        projectDir: absProject,
        session: sessionForIntegration,
        remoteUrl,
        appUrl,
        useAppReviewUrl: options.useAppReviewUrl,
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

    let pushedLink: RemoteDebugLinkResult | null = null;
    if (options.pushAppLink && sessionForIntegration) {
      pushedLink = pushRemoteDebugLink({
        projectDir: absProject,
        sessionProjectName: sessionForIntegration.project.name,
        url: appUrl,
        title: `${sessionForIntegration.project.name} · Studio 앱 열기`,
        rdBin: options.rdBin,
        rdProject: options.rdProject,
        timeoutMs: options.linkTimeoutMs,
      });
      if (!pushedLink.ok) {
        options.onWarning?.(
          `[remotedebug] Warning: --push-app-link skipped (${pushedLink.error ?? "failed"}); deep link is available in Web Studio and review summary.`,
        );
      }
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
      appUrl,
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
      ...(swiftailMeta ? { swiftail: swiftailMeta } : {}),
      ...(hubMeta ? { hub: hubMeta } : {}),
      ...(pushedLink ? { pushedLink } : {}),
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
      appUrl,
      port: serverHandle.port,
      transport,
      authToken,
      expiresAt,
      drafts: serverHandle.drafts,
      remotedebug,
      pushedLink,
      swiftail: swiftailMeta,
      hub: hubMeta,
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

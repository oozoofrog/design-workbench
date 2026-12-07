import { spawn } from "node:child_process";
import crypto from "node:crypto";
import fs from "node:fs";
import http from "node:http";
import os from "node:os";
import path from "node:path";
import type { ReviewStatus, ReviewTransport } from "./server.js";

export interface HubDiscoveryFile {
  version: number;
  pid: number;
  port: number;
  hubToken: string;
  hostId: string;
  hostName: string;
  fqdn?: string | null;
  nodeState: string;
  pairedPeerCount: number;
  tailnetLockSignCommand?: string | null;
  updatedAt: string;
}

export interface MacHubConnection {
  stateDir: string;
  discovery: HubDiscoveryFile;
  status: HubDiscoveryFile;
}

export interface HubRegistrationPayload {
  projectId: string;
  projectName: string;
  projectSlug: string;
  projectDir: string;
  port: number;
  authToken?: string;
  transport: ReviewTransport;
  status: ReviewStatus;
  round: number;
  draftCount: number;
  expiresAt?: string;
  pid?: number;
}

export interface HubHeartbeatState {
  status: ReviewStatus;
  round: number;
  draftCount: number;
}

export interface HubRegistrationHandle {
  projectId: string;
  hostName: string;
  pairedPeerCount: number;
  nodeState: string;
  unregister: (
    finalStatus: ReviewStatus,
    lastSessionSnapshot?: Record<string, unknown> | null,
  ) => Promise<void>;
}

export function computeHubProjectId(projectDir: string): string {
  const resolved = path.resolve(projectDir);
  let canonical = resolved;
  try {
    canonical = fs.realpathSync.native(resolved);
  } catch {
    // Directory may not exist yet or be mocked; fall back to path.resolve.
  }
  const digest = crypto
    .createHash("sha256")
    .update(canonical, "utf8")
    .digest("hex")
    .slice(0, 12);
  return `p_${digest}`;
}

export function defaultHubStateDir(): string {
  const override = process.env.DESIGN_WORKBENCH_HUB_DIR?.trim();
  if (override) {
    return path.resolve(override);
  }
  if (process.platform === "darwin") {
    return path.join(
      os.homedir(),
      "Library",
      "Application Support",
      "design-workbench",
    );
  }
  return path.join(os.homedir(), ".config", "design-workbench");
}

function isProcessAlive(pid: number): boolean {
  if (!Number.isInteger(pid) || pid <= 0) {
    return true;
  }
  try {
    process.kill(pid, 0);
    return true;
  } catch (err) {
    const code = (err as NodeJS.ErrnoException | undefined)?.code;
    return code === "EPERM";
  }
}

function parseDiscoveryFile(raw: string): HubDiscoveryFile | null {
  try {
    const parsed = JSON.parse(raw) as Partial<HubDiscoveryFile>;
    if (
      !parsed ||
      typeof parsed !== "object" ||
      typeof parsed.port !== "number" ||
      !Number.isInteger(parsed.port) ||
      parsed.port <= 0 ||
      parsed.port > 65535 ||
      typeof parsed.hubToken !== "string" ||
      parsed.hubToken.trim().length === 0
    ) {
      return null;
    }
    return {
      version: typeof parsed.version === "number" ? parsed.version : 1,
      pid: typeof parsed.pid === "number" ? parsed.pid : 0,
      port: parsed.port,
      hubToken: parsed.hubToken,
      hostId: typeof parsed.hostId === "string" ? parsed.hostId : "",
      hostName: typeof parsed.hostName === "string" ? parsed.hostName : "Mac",
      ...(parsed.fqdn !== undefined ? { fqdn: parsed.fqdn } : {}),
      nodeState:
        typeof parsed.nodeState === "string" ? parsed.nodeState : "stopped",
      pairedPeerCount:
        typeof parsed.pairedPeerCount === "number" ? parsed.pairedPeerCount : 0,
      ...(parsed.tailnetLockSignCommand !== undefined
        ? { tailnetLockSignCommand: parsed.tailnetLockSignCommand }
        : {}),
      updatedAt:
        typeof parsed.updatedAt === "string" ? parsed.updatedAt : "",
    };
  } catch {
    return null;
  }
}

async function localHubRequest(
  port: number,
  hubToken: string,
  method: "GET" | "POST",
  urlPath: string,
  body?: unknown,
  timeoutMs = 1500,
): Promise<{ statusCode: number; bodyText: string } | null> {
  const payload = body === undefined ? undefined : JSON.stringify(body);
  return await new Promise((resolve) => {
    let settled = false;
    const finish = (res: { statusCode: number; bodyText: string } | null) => {
      if (settled) {
        return;
      }
      settled = true;
      resolve(res);
    };

    const req = http.request(
      {
        host: "127.0.0.1",
        port,
        method,
        path: urlPath,
        agent: false,
        headers: {
          Authorization: `Bearer ${hubToken}`,
          ...(payload !== undefined
            ? {
                "Content-Type": "application/json",
                "Content-Length": Buffer.byteLength(payload, "utf8"),
              }
            : {}),
        },
      },
      (res) => {
        const chunks: Buffer[] = [];
        res.on("data", (c: Buffer | string) => {
          chunks.push(Buffer.isBuffer(c) ? c : Buffer.from(c));
        });
        res.on("end", () => {
          finish({
            statusCode: res.statusCode ?? 0,
            bodyText: Buffer.concat(chunks).toString("utf8"),
          });
        });
        res.on("error", () => finish(null));
      },
    );

    req.setTimeout(timeoutMs, () => {
      req.destroy();
      finish(null);
    });
    req.on("error", () => finish(null));
    if (payload !== undefined) {
      req.write(payload);
    }
    req.end();
  });
}

export async function probeMacHub(options?: {
  stateDir?: string;
  timeoutMs?: number;
}): Promise<MacHubConnection | null> {
  const stateDir = options?.stateDir ?? defaultHubStateDir();
  const discoveryPath = path.join(stateDir, "hub.json");
  if (!fs.existsSync(discoveryPath)) {
    return null;
  }

  let raw: string;
  try {
    raw = fs.readFileSync(discoveryPath, "utf8");
  } catch {
    return null;
  }

  const discovery = parseDiscoveryFile(raw);
  if (!discovery) {
    return null;
  }
  if (discovery.pid > 0 && !isProcessAlive(discovery.pid)) {
    return null;
  }

  const reply = await localHubRequest(
    discovery.port,
    discovery.hubToken,
    "GET",
    "/v1/local/status",
    undefined,
    options?.timeoutMs ?? 1500,
  );
  if (!reply || reply.statusCode !== 200) {
    return null;
  }

  let parsedStatus: Partial<HubDiscoveryFile> | null = null;
  try {
    parsedStatus = JSON.parse(reply.bodyText) as Partial<HubDiscoveryFile>;
  } catch {
    return null;
  }

  const status: HubDiscoveryFile = {
    version:
      typeof parsedStatus?.version === "number"
        ? parsedStatus.version
        : discovery.version,
    pid:
      typeof parsedStatus?.pid === "number" && parsedStatus.pid > 0
        ? parsedStatus.pid
        : discovery.pid,
    port: discovery.port,
    hubToken: "",
    hostId:
      typeof parsedStatus?.hostId === "string"
        ? parsedStatus.hostId
        : discovery.hostId,
    hostName:
      typeof parsedStatus?.hostName === "string"
        ? parsedStatus.hostName
        : discovery.hostName,
    fqdn:
      parsedStatus?.fqdn !== undefined ? parsedStatus.fqdn : discovery.fqdn,
    nodeState:
      typeof parsedStatus?.nodeState === "string"
        ? parsedStatus.nodeState
        : discovery.nodeState,
    pairedPeerCount:
      typeof parsedStatus?.pairedPeerCount === "number"
        ? parsedStatus.pairedPeerCount
        : discovery.pairedPeerCount,
    tailnetLockSignCommand:
      parsedStatus?.tailnetLockSignCommand !== undefined
        ? parsedStatus.tailnetLockSignCommand
        : discovery.tailnetLockSignCommand,
    updatedAt:
      typeof parsedStatus?.updatedAt === "string"
        ? parsedStatus.updatedAt
        : discovery.updatedAt,
  };

  return { stateDir, discovery, status };
}

function launchMacStudioAppInBackground(): boolean {
  if (process.platform !== "darwin") {
    return false;
  }
  const appPath = "/Applications/Design Studio.app";
  const openArgs = fs.existsSync(appPath)
    ? ["-g", "-j", "-a", appPath]
    : ["-g", "-j", "-b", "dev.oozoofrog.DesignWorkbenchStudio"];
  try {
    const child = spawn("open", openArgs, {
      stdio: "ignore",
      detached: true,
    });
    child.on("error", () => {
      // Ignore spawn failure (e.g. app not installed).
    });
    child.unref();
    return true;
  } catch {
    return false;
  }
}

export async function ensureMacHubRunning(options?: {
  stateDir?: string;
  autoLaunch?: boolean;
  launchTimeoutMs?: number;
}): Promise<MacHubConnection | null> {
  const existing = await probeMacHub({ stateDir: options?.stateDir });
  if (existing) {
    return existing;
  }

  const allowAutoLaunch =
    options?.autoLaunch !== false &&
    process.env.DESIGN_WORKBENCH_NO_AUTO_HUB !== "1" &&
    process.platform === "darwin";
  if (!allowAutoLaunch) {
    return null;
  }

  if (!launchMacStudioAppInBackground()) {
    return null;
  }

  const deadline = Date.now() + Math.max(400, options?.launchTimeoutMs ?? 3500);
  while (Date.now() < deadline) {
    await new Promise((r) => setTimeout(r, 200));
    const ready = await probeMacHub({
      stateDir: options?.stateDir,
      timeoutMs: 800,
    });
    if (ready) {
      return ready;
    }
  }
  return null;
}

export async function registerWithMacHub(
  conn: MacHubConnection,
  payload: HubRegistrationPayload,
  getHeartbeatState?: () => HubHeartbeatState,
): Promise<HubRegistrationHandle | null> {
  const pid = payload.pid ?? process.pid;
  const registerBody = {
    projectId: payload.projectId,
    projectName: payload.projectName,
    projectSlug: payload.projectSlug,
    projectDir: payload.projectDir,
    port: payload.port,
    ...(payload.authToken !== undefined ? { authToken: payload.authToken } : {}),
    transport: payload.transport,
    status: payload.status,
    round: payload.round,
    draftCount: payload.draftCount,
    ...(payload.expiresAt ? { expiresAt: payload.expiresAt } : {}),
    pid,
  };

  const initialReply = await localHubRequest(
    conn.discovery.port,
    conn.discovery.hubToken,
    "POST",
    "/v1/local/sessions",
    registerBody,
    1500,
  );
  if (!initialReply || initialReply.statusCode !== 200) {
    return null;
  }

  let closed = false;
  const heartbeatTimer = setInterval(() => {
    if (closed) {
      return;
    }
    const latest = getHeartbeatState?.() ?? {
      status: payload.status,
      round: payload.round,
      draftCount: payload.draftCount,
    };
    void (async () => {
      const hbReply = await localHubRequest(
        conn.discovery.port,
        conn.discovery.hubToken,
        "POST",
        "/v1/local/sessions/heartbeat",
        {
          projectId: payload.projectId,
          pid,
          status: latest.status,
          round: latest.round,
          draftCount: latest.draftCount,
        },
        1500,
      );
      if (!closed && hbReply?.statusCode === 404) {
        await localHubRequest(
          conn.discovery.port,
          conn.discovery.hubToken,
          "POST",
          "/v1/local/sessions",
          {
            ...registerBody,
            status: latest.status,
            round: latest.round,
            draftCount: latest.draftCount,
          },
          1500,
        );
      }
    })();
  }, 15_000);
  heartbeatTimer.unref();

  return {
    projectId: payload.projectId,
    hostName: conn.status.hostName,
    pairedPeerCount: conn.status.pairedPeerCount,
    nodeState: conn.status.nodeState,
    unregister: async (finalStatus, lastSessionSnapshot) => {
      if (closed) {
        return;
      }
      closed = true;
      clearInterval(heartbeatTimer);
      try {
        await localHubRequest(
          conn.discovery.port,
          conn.discovery.hubToken,
          "POST",
          "/v1/local/sessions/unregister",
          {
            projectId: payload.projectId,
            finalStatus,
            ...(lastSessionSnapshot ? { lastSessionSnapshot } : {}),
          },
          1500,
        );
      } catch {
        // Ignore teardown failures when Hub already closed.
      }
    },
  };
}

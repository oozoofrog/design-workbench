import { spawn } from "node:child_process";
import crypto from "node:crypto";
import fs from "node:fs";
import http from "node:http";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { validateSessionSpec } from "../schema.js";
import { resolveMountedDrafts } from "./drafts.js";
import type { ReviewStatus, ReviewTransport } from "./server.js";

export interface PersistedHubProjectEntry {
  projectId: string;
  projectName: string;
  projectSlug: string;
  projectDir: string;
  round: number;
  status: ReviewStatus;
  draftCount: number;
  updatedAt: string;
  nodeExecPath?: string;
  cliScriptPath?: string;
}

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

function resolveDefaultCliScriptPath(): string | undefined {
  const candidate = path.resolve(
    path.dirname(fileURLToPath(import.meta.url)),
    "..",
    "cli.js",
  );
  return fs.existsSync(candidate) ? candidate : undefined;
}

function readReviewSessionStatus(projectDir: string): ReviewStatus | null {
  const statusPath = path.join(projectDir, ".design-env", "review-session.json");
  if (!fs.existsSync(statusPath)) {
    return null;
  }
  try {
    const parsed = JSON.parse(fs.readFileSync(statusPath, "utf8")) as {
      status?: unknown;
    };
    const st = parsed?.status;
    if (
      st === "pending" ||
      st === "feedback_received" ||
      st === "rejected" ||
      st === "finalized" ||
      st === "held" ||
      st === "expired"
    ) {
      return st;
    }
  } catch {
    // Ignore malformed review-session metadata
  }
  return null;
}

export function readPersistedHubProjects(
  stateDir?: string,
): PersistedHubProjectEntry[] {
  const catalogPath = path.join(
    stateDir ?? defaultHubStateDir(),
    "projects.json",
  );
  if (!fs.existsSync(catalogPath)) {
    return [];
  }
  try {
    const raw = JSON.parse(fs.readFileSync(catalogPath, "utf8")) as unknown;
    if (!Array.isArray(raw)) {
      return [];
    }
    return raw.filter(
      (item): item is PersistedHubProjectEntry =>
        Boolean(item) &&
        typeof item === "object" &&
        typeof (item as PersistedHubProjectEntry).projectId === "string" &&
        typeof (item as PersistedHubProjectEntry).projectDir === "string",
    );
  } catch {
    return [];
  }
}

export function upsertPersistedHubProject(options: {
  projectDir: string;
  stateDir?: string;
  status?: ReviewStatus;
  draftPaths?: string[];
  cliScriptPath?: string;
  strict?: boolean;
}): PersistedHubProjectEntry | null {
  if (
    Boolean(process.env.NODE_TEST_CONTEXT) &&
    !options.stateDir &&
    !process.env.DESIGN_WORKBENCH_HUB_DIR
  ) {
    return null;
  }

  const resolved = path.resolve(options.projectDir);
  let canonicalDir = resolved;
  try {
    canonicalDir = fs.realpathSync.native(resolved);
  } catch {
    // Keep path.resolve fallback
  }

  const sessionPath = path.join(canonicalDir, ".design-env", "session.json");
  if (!fs.existsSync(sessionPath)) {
    if (options.strict) {
      throw new Error(
        `Missing ${sessionPath}. Run \`design-workbench init --project ${canonicalDir}\` first.`,
      );
    }
    return null;
  }

  const rawSession = JSON.parse(fs.readFileSync(sessionPath, "utf8")) as unknown;
  const check = validateSessionSpec(rawSession);
  if (!check.ok) {
    if (options.strict) {
      throw new Error(`Invalid session.json:\n- ${check.errors.join("\n- ")}`);
    }
    return null;
  }

  const session = check.value;
  let draftCount = session.drafts?.length ?? 0;
  try {
    draftCount = resolveMountedDrafts(
      canonicalDir,
      session.drafts,
      options.draftPaths,
    ).length;
  } catch {
    // Keep declared draft count if draft path check fails outside strict validation
  }

  const projectId = computeHubProjectId(canonicalDir);
  const status =
    options.status ?? readReviewSessionStatus(canonicalDir) ?? "pending";
  const cliScript = options.cliScriptPath ?? resolveDefaultCliScriptPath();
  const entry: PersistedHubProjectEntry = {
    projectId,
    projectName: session.project.name,
    projectSlug: session.project.slug,
    projectDir: canonicalDir,
    round: session.round,
    status,
    draftCount,
    updatedAt: new Date().toISOString(),
    nodeExecPath: process.execPath,
    ...(cliScript ? { cliScriptPath: cliScript } : {}),
  };

  const stateDir = options.stateDir ?? defaultHubStateDir();
  fs.mkdirSync(stateDir, { recursive: true, mode: 0o700 });
  const existing = readPersistedHubProjects(stateDir).filter(
    (item) => item.projectId !== projectId,
  );
  const merged = [entry, ...existing].sort((a, b) =>
    b.updatedAt.localeCompare(a.updatedAt),
  );

  const targetPath = path.join(stateDir, "projects.json");
  const tempPath = path.join(
    stateDir,
    `.projects.${process.pid}.${Date.now()}.json`,
  );
  fs.writeFileSync(tempPath, JSON.stringify(merged, null, 2) + "\n", {
    mode: 0o600,
  });
  fs.renameSync(tempPath, targetPath);
  fs.chmodSync(targetPath, 0o600);
  return entry;
}

export async function reloadMacHubProjects(
  conn: MacHubConnection,
): Promise<boolean> {
  const reply = await localHubRequest(
    conn.discovery.port,
    conn.discovery.hubToken,
    "POST",
    "/v1/local/projects/reload",
    {},
    1500,
  );
  return Boolean(reply && reply.statusCode === 200);
}

export interface HubLocalProjectSummary {
  projectId: string;
  activity: "live" | "idle";
  localPort?: number | null;
  status?: string;
  round?: number;
  draftCount?: number;
}

export interface WakeMacHubProjectOptions {
  projectId: string;
  projectDir?: string;
  draftPaths?: string[];
  cliScriptPath?: string;
  ttlMinutes?: number;
  timeoutMs?: number;
}

export interface WakeMacHubProjectResult {
  port: number;
  pid: number | null;
  alreadyLive: boolean;
}

/** Query the local Mac Studio Hub's live and idle project catalog. */
export async function listMacHubProjects(
  conn: MacHubConnection,
  timeoutMs = 1500,
): Promise<HubLocalProjectSummary[] | null> {
  const reply = await localHubRequest(
    conn.discovery.port,
    conn.discovery.hubToken,
    "GET",
    "/v1/local/projects",
    undefined,
    timeoutMs,
  );
  if (!reply || reply.statusCode !== 200) {
    return null;
  }
  try {
    const parsed = JSON.parse(reply.bodyText) as {
      ok?: boolean;
      projects?: HubLocalProjectSummary[];
    };
    if (Array.isArray(parsed?.projects)) {
      return parsed.projects;
    }
  } catch {
    // Ignore malformed responses from local hub.
  }
  return null;
}

/** Ensure a registered project server is live via idempotent check, CLI detached spawn, or Hub wake fallback. */
export async function wakeMacHubProject(
  conn: MacHubConnection,
  options: WakeMacHubProjectOptions,
): Promise<WakeMacHubProjectResult | null> {
  const timeoutMs = options.timeoutMs ?? 10_000;
  const findLivePort = (projects: HubLocalProjectSummary[] | null): number | null => {
    const match = projects?.find((p) => p.projectId === options.projectId);
    if (
      match &&
      match.activity === "live" &&
      typeof match.localPort === "number" &&
      Number.isInteger(match.localPort) &&
      match.localPort > 0
    ) {
      return match.localPort;
    }
    return null;
  };

  const initialPort = findLivePort(await listMacHubProjects(conn));
  if (initialPort !== null) {
    return { port: initialPort, pid: null, alreadyLive: true };
  }

  const cliScript = options.cliScriptPath ?? resolveDefaultCliScriptPath();
  if (options.projectDir && cliScript && fs.existsSync(cliScript)) {
    const ttlMinutes = options.ttlMinutes ?? 1440;
    const childArgs = [
      cliScript,
      "review",
      "--project",
      path.resolve(options.projectDir),
      "--transport",
      "local",
      "--ttl",
      String(ttlMinutes),
    ];
    for (const draft of options.draftPaths ?? []) {
      childArgs.push("--draft", draft);
    }
    const env: NodeJS.ProcessEnv = {
      ...process.env,
      DESIGN_WORKBENCH_HUB_DIR: conn.stateDir,
    };
    delete env.NODE_TEST_CONTEXT;

    let spawnedPid: number | null = null;
    try {
      const child = spawn(process.execPath, childArgs, {
        detached: true,
        stdio: "ignore",
        env,
      });
      spawnedPid = child.pid ?? null;
      child.unref();
    } catch {
      spawnedPid = null;
    }

    if (spawnedPid !== null) {
      const deadline = Date.now() + timeoutMs;
      while (Date.now() < deadline) {
        const livePort = findLivePort(await listMacHubProjects(conn));
        if (livePort !== null) {
          return { port: livePort, pid: spawnedPid, alreadyLive: false };
        }
        await new Promise((r) => setTimeout(r, 100));
      }
      try {
        process.kill(spawnedPid, "SIGTERM");
      } catch {
        // Ignore already-exited child process.
      }
    }
  }

  const reply = await localHubRequest(
    conn.discovery.port,
    conn.discovery.hubToken,
    "POST",
    "/v1/local/projects/wake",
    { projectId: options.projectId },
    timeoutMs,
  );
  if (!reply || reply.statusCode !== 200) {
    return null;
  }
  try {
    const parsed = JSON.parse(reply.bodyText) as { ok?: boolean; port?: number };
    if (
      parsed?.ok &&
      typeof parsed.port === "number" &&
      Number.isInteger(parsed.port) &&
      parsed.port > 0
    ) {
      return { port: parsed.port, pid: null, alreadyLive: false };
    }
  } catch {
    // Ignore malformed responses from local hub.
  }
  return null;
}

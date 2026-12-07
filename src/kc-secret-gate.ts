import { spawn } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

export type HostGateAction = "xcode-mcp-approve" | "xcode-mcp-allow-folder";

const PROTECTED_EXACT_ROOTS = new Set([
  "/",
  "/System",
  "/Library",
  "/usr",
  "/bin",
  "/sbin",
  "/etc",
  "/private/etc",
  "/var",
  "/private/var",
  "/dev",
  "/Applications",
  "/cores",
  "/Users",
  "/Volumes",
]);

const PROTECTED_SUBTREE_PREFIXES = [
  "/System",
  "/Library",
  "/usr",
  "/bin",
  "/sbin",
  "/etc",
  "/private/etc",
  "/dev",
  "/cores",
];

/**
 * Validates and canonicalizes a folder path passed to `xcode-mcp-allow-folder`
 * so relative paths, missing directories, control chars, and protected OS roots fail closed.
 */
export function validateHostGateFolder(rawPath: string): string {
  const trimmed = rawPath.trim();
  if (!trimmed) {
    throw new Error("Host gate folder path cannot be empty.");
  }
  if (/[\x00-\x1f\x7f]/.test(trimmed)) {
    throw new Error("Host gate folder path contains invalid control characters.");
  }
  if (!path.isAbsolute(trimmed)) {
    throw new Error(`Host gate folder path must be absolute: "${trimmed}".`);
  }

  let canonical: string;
  try {
    canonical = fs.realpathSync(trimmed);
  } catch {
    throw new Error(`Host gate folder path does not exist: "${trimmed}".`);
  }

  let stat: fs.Stats;
  try {
    stat = fs.statSync(canonical);
  } catch {
    throw new Error(`Unable to stat host gate folder path: "${canonical}".`);
  }
  if (!stat.isDirectory()) {
    throw new Error(`Host gate folder path must be a directory: "${canonical}".`);
  }

  const normalized = canonical.length > 1 && canonical.endsWith("/")
    ? canonical.slice(0, -1)
    : canonical;

  if (PROTECTED_EXACT_ROOTS.has(normalized)) {
    throw new Error(`Refusing protected root path for host gate: "${normalized}".`);
  }
  for (const prefix of PROTECTED_SUBTREE_PREFIXES) {
    if (normalized === prefix || normalized.startsWith(`${prefix}/`)) {
      throw new Error(`Refusing protected OS path for host gate: "${normalized}".`);
    }
  }

  return normalized;
}

export function resolveKcSecretBin(explicitBin?: string): string {
  const fromExplicit = explicitBin?.trim();
  if (fromExplicit) {
    return fromExplicit;
  }
  const fromEnv = process.env.KC_SECRET_BIN?.trim();
  if (fromEnv) {
    return fromEnv;
  }
  const localDefault = path.join(os.homedir(), ".local", "bin", "kc-secret");
  if (fs.existsSync(localDefault)) {
    return localDefault;
  }
  return "kc-secret";
}

export interface KcSecretExecResult {
  exitCode: number;
  stdout: string;
  stderr: string;
  parsed: Record<string, unknown> | null;
}

async function execKcSecretJson(
  binPath: string,
  args: string[],
  timeoutMs: number,
): Promise<KcSecretExecResult> {
  return new Promise((resolve, reject) => {
    const child = spawn(binPath, args, {
      stdio: ["ignore", "pipe", "pipe"],
      shell: false,
    });

    let stdout = "";
    let stderr = "";
    let settled = false;

    const timer = setTimeout(() => {
      if (settled) return;
      settled = true;
      child.kill("SIGTERM");
      reject(new Error(`kc-secret command timed out after ${timeoutMs}ms`));
    }, timeoutMs);
    timer.unref();

    child.stdout?.on("data", (chunk: Buffer | string) => {
      stdout += chunk.toString();
    });
    child.stderr?.on("data", (chunk: Buffer | string) => {
      stderr += chunk.toString();
    });
    child.on("error", (err) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      reject(err);
    });
    child.on("close", (code) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);

      let parsed: Record<string, unknown> | null = null;
      const trimmedOut = stdout.trim();
      if (trimmedOut.startsWith("{")) {
        try {
          const obj = JSON.parse(trimmedOut) as unknown;
          if (obj && typeof obj === "object" && !Array.isArray(obj)) {
            parsed = obj as Record<string, unknown>;
          }
        } catch {
          parsed = null;
        }
      }

      resolve({
        exitCode: code ?? 1,
        stdout: trimmedOut,
        stderr: stderr.trim(),
        parsed,
      });
    });
  });
}

function interpretKcSecretGateFailure(result: KcSecretExecResult): string {
  const combined = `${result.stdout}\n${result.stderr}`.toLowerCase();
  if (
    combined.includes("unknown command") ||
    combined.includes("unknown argument") ||
    combined.includes("unrecognized") ||
    combined.includes("help") && combined.includes("usage:")
  ) {
    return (
      "Installed kc-secret binary does not yet include the 'gate' subcommand. " +
      "Build/deploy kc-secret from /Volumes/eyedisk/develop/tools/kc-secret and store " +
      "KC_SECRET_HOST_ADMIN_PASSWORD via `kc-secret request KC_SECRET_HOST_ADMIN_PASSWORD --gui`."
    );
  }
  if (result.parsed && typeof result.parsed.message === "string") {
    const nextAction =
      typeof result.parsed.next_action === "string"
        ? ` Next action: ${result.parsed.next_action}`
        : "";
    return `${result.parsed.message}${nextAction}`;
  }
  return result.stderr || result.stdout || `kc-secret exited with status ${result.exitCode}`;
}

export async function listKcSecretHostGates(options?: {
  kcSecretBin?: string;
  timeoutMs?: number;
}): Promise<Record<string, unknown>> {
  const binPath = resolveKcSecretBin(options?.kcSecretBin);
  const res = await execKcSecretJson(
    binPath,
    ["gate", "list", "--json"],
    options?.timeoutMs ?? 15_000,
  );
  if (res.exitCode !== 0 || !res.parsed) {
    throw new Error(interpretKcSecretGateFailure(res));
  }
  return res.parsed;
}

export async function requestKcSecretHostGate(options: {
  action: HostGateAction;
  folderPath?: string;
  reason?: string;
  remote?: boolean;
  timeoutSeconds?: number;
  kcSecretBin?: string;
}): Promise<Record<string, unknown>> {
  const args: string[] = ["gate", "request", "--action", options.action];

  if (options.action === "xcode-mcp-allow-folder") {
    if (!options.folderPath) {
      throw new Error("--path is required when action is xcode-mcp-allow-folder.");
    }
    const canonical = validateHostGateFolder(options.folderPath);
    args.push("--path", canonical);
  } else if (options.folderPath) {
    throw new Error("--path is only valid with xcode-mcp-allow-folder.");
  }

  if (options.reason?.trim()) {
    args.push("--reason", options.reason.trim());
  }
  if (options.remote) {
    args.push("--remote");
  }
  if (options.timeoutSeconds !== undefined) {
    if (!Number.isFinite(options.timeoutSeconds) || options.timeoutSeconds <= 0) {
      throw new Error("--timeout must be a positive number of seconds.");
    }
    args.push("--timeout", String(Math.floor(options.timeoutSeconds)));
  }
  args.push("--json");

  const binPath = resolveKcSecretBin(options.kcSecretBin);
  const timeoutMs = ((options.timeoutSeconds ?? 95) + 15) * 1000;
  const res = await execKcSecretJson(binPath, args, timeoutMs);
  if (res.exitCode !== 0 || !res.parsed) {
    const err = new Error(interpretKcSecretGateFailure(res)) as Error & {
      kcSecretPayload?: Record<string, unknown>;
      exitCode?: number;
    };
    if (res.parsed) {
      err.kcSecretPayload = res.parsed;
    }
    err.exitCode = res.exitCode;
    throw err;
  }
  return res.parsed;
}

import { spawnSync } from "node:child_process";
import crypto from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import type { SessionSpec } from "../schema.js";
import type { MountedDraft } from "./drafts.js";

export const DEFAULT_REMOTEDEBUG_CLI =
  "/Users/oozoofrog/Library/Application Support/RemoteDebug/agent/rd";

export interface RemoteDebugReviewSubmission {
  reviewId: string;
  itemId: string;
  revision?: number;
  project?: string;
  waitCommand?: string;
  deliveryGuidance?: string;
  rawResponse: Record<string, unknown>;
}

export interface SubmitRemoteDebugReviewOptions {
  projectDir: string;
  session: SessionSpec;
  remoteUrl: string;
  appUrl?: string;
  useAppReviewUrl?: boolean;
  localPort: number;
  callbackToken: string;
  drafts: MountedDraft[];
  rdBin?: string;
  rdProject?: string;
}

export function truncateUtf8Bytes(text: string, maxBytes: number): string {
  if (Buffer.byteLength(text, "utf8") <= maxBytes) {
    return text;
  }
  const ellipsis = "…";
  const ellipsisBytes = Buffer.byteLength(ellipsis, "utf8");
  const limit = Math.max(0, maxBytes - ellipsisBytes);
  let out = "";
  let used = 0;
  for (const ch of text) {
    const chBytes = Buffer.byteLength(ch, "utf8");
    if (used + chBytes > limit) {
      break;
    }
    out += ch;
    used += chBytes;
  }
  return out + ellipsis;
}

export function resolveRemoteDebugCli(explicitPath?: string): string | null {
  const candidate =
    explicitPath ?? process.env.REMOTEDEBUG_CLI ?? DEFAULT_REMOTEDEBUG_CLI;
  if (!candidate || !fs.existsSync(candidate)) {
    return null;
  }
  try {
    fs.accessSync(candidate, fs.constants.X_OK);
    return candidate;
  } catch {
    return null;
  }
}

export function inferRemoteDebugProject(
  projectDir: string,
  sessionProjectName: string,
  rdBin: string,
  explicitProject?: string,
): string | undefined {
  if (explicitProject && explicitProject.trim().length > 0) {
    return explicitProject.trim();
  }

  const absProject = path.resolve(projectDir);
  const folderName = path.basename(absProject).toLowerCase();
  const sessionName = sessionProjectName.trim().toLowerCase();

  try {
    const statusRes = spawnSync(rdBin, ["status"], {
      encoding: "utf8",
      timeout: 5000,
    });
    if (statusRes.status !== 0 || !statusRes.stdout) {
      return undefined;
    }
    const parsed = JSON.parse(statusRes.stdout) as {
      ok?: boolean;
      projects?: Array<{ name?: string; container?: string }>;
    };
    const projects = Array.isArray(parsed.projects) ? parsed.projects : [];

    // 1. Exact container inside projectDir
    for (const p of projects) {
      if (typeof p.container === "string" && p.container.length > 0) {
        const containerAbs = path.resolve(p.container);
        if (
          containerAbs === absProject ||
          containerAbs.startsWith(absProject + path.sep)
        ) {
          return p.container;
        }
      }
    }

    // 2. Name match against directory name or session project name
    for (const p of projects) {
      if (typeof p.name === "string") {
        const lower = p.name.toLowerCase();
        if (lower === folderName || lower === sessionName) {
          return p.container ?? p.name;
        }
      }
    }
  } catch {
    return undefined;
  }

  return undefined;
}

export function buildRemoteDebugReviewPayload(
  opts: Omit<SubmitRemoteDebugReviewOptions, "rdBin">,
): Record<string, unknown> {
  const absProject = path.resolve(opts.projectDir);
  const title = truncateUtf8Bytes(
    `${opts.session.project.name} · Round ${opts.session.round} 디자인 시안 검토`,
    190,
  );
  const summaryLines = [
    opts.session.project.oneLiner,
    `후보 (${opts.session.candidates.length}): ${opts.session.candidates
      .map((c) => `${c.name} [${c.id}]`)
      .join(" · ")}`,
    "review_url에서 실시간 2D/3D 다이얼 조정, 시안 탭 비교, 수정 요청 및 최종 확정을 바로 진행할 수 있습니다.",
  ];
  if (opts.appUrl) {
    summaryLines.push(`Design Studio 앱 열기: ${opts.appUrl}`);
  }

  const seenMediaIds = new Set<string>();
  const mediaIdByDraftId = new Map<string, string>();
  const media = opts.drafts.slice(0, 16).map((draft, idx) => {
    const baseId =
      draft.id.replace(/[^a-zA-Z0-9_-]/g, "_").replace(/^_+/, "") ||
      `draft_${idx + 1}`;
    let safeId = baseId;
    let suffix = 2;
    while (seenMediaIds.has(safeId)) {
      safeId = `${baseId}_${suffix}`;
      suffix++;
    }
    seenMediaIds.add(safeId);
    mediaIdByDraftId.set(draft.id, safeId);

    return {
      id: safeId,
      file_path: draft.absPath,
      label: draft.label,
      role: "primary",
      ...(draft.isDirectory ? { entry_point: draft.entryPoint ?? "index.html" } : {}),
    };
  });

  const effectiveReviewUrl =
    opts.useAppReviewUrl && opts.appUrl ? opts.appUrl : opts.remoteUrl;

  const payload: Record<string, unknown> = {
    title,
    summary: summaryLines.join("\n"),
    source_bot: "design-workbench",
    item_id: `${opts.session.project.slug}-round-${opts.session.round}`,
    review_url: effectiveReviewUrl,
    option_groups: [
      {
        id: "candidate",
        title: "디자인 방향 선택",
        required: true,
        max_selections: 1,
        options: opts.session.candidates.map((c) => {
          const matchingDraft = opts.drafts.find((d) => d.candidateId === c.id);
          const mediaId = matchingDraft
            ? mediaIdByDraftId.get(matchingDraft.id)
            : undefined;
          return {
            id: c.id,
            label: c.name,
            description: `${c.tagline} (${c.referenceMetaphor})`,
            ...(mediaId ? { media_id: mediaId } : {}),
          };
        }),
      },
    ],
    callback_url: `http://127.0.0.1:${opts.localPort}/api/remotedebug-callback`,
    callback_token: opts.callbackToken,
    decision_file: path.join(
      absProject,
      ".design-env",
      "remotedebug-decision.json",
    ),
    notify: "auto",
  };

  if (opts.rdProject) {
    payload.project = opts.rdProject;
  }
  if (media.length > 0) {
    payload.media = media;
  }

  return payload;
}

export function submitRemoteDebugReview(
  opts: SubmitRemoteDebugReviewOptions,
): RemoteDebugReviewSubmission {
  const rdBin = resolveRemoteDebugCli(opts.rdBin);
  if (!rdBin) {
    throw new Error(
      `RemoteDebug CLI not found or not executable (checked ${opts.rdBin ?? process.env.REMOTEDEBUG_CLI ?? DEFAULT_REMOTEDEBUG_CLI})`,
    );
  }

  const absProject = path.resolve(opts.projectDir);
  fs.mkdirSync(path.join(absProject, ".design-env"), { recursive: true });

  const resolvedProject = inferRemoteDebugProject(
    absProject,
    opts.session.project.name,
    rdBin,
    opts.rdProject,
  );

  const payload = buildRemoteDebugReviewPayload({
    ...opts,
    rdProject: resolvedProject,
  });

  const tmpPath = path.join(
    os.tmpdir(),
    `design-workbench-rd-${crypto.randomUUID()}.json`,
  );

  try {
    fs.writeFileSync(tmpPath, JSON.stringify(payload, null, 2) + "\n", {
      encoding: "utf8",
      mode: 0o600,
    });
    const run = spawnSync(rdBin, ["review", tmpPath], {
      encoding: "utf8",
      timeout: 20_000,
    });
    if (run.error) {
      throw new Error(`Failed to execute RemoteDebug CLI: ${run.error.message}`);
    }
    const rawOut = (run.stdout ?? "").trim();
    const rawErr = (run.stderr ?? "").trim();
    if (!rawOut) {
      throw new Error(
        `RemoteDebug CLI produced no output (exit ${run.status}): ${rawErr}`,
      );
    }

    let parsed: Record<string, unknown>;
    try {
      parsed = JSON.parse(rawOut) as Record<string, unknown>;
    } catch {
      throw new Error(
        `Invalid JSON from RemoteDebug CLI (exit ${run.status}): ${rawOut}`,
      );
    }

    if (run.status !== 0 || parsed.ok === false) {
      const errMsg =
        typeof parsed.error === "string"
          ? parsed.error
          : rawErr || `exit ${run.status}`;
      throw new Error(`RemoteDebug review submission failed: ${errMsg}`);
    }

    const nestedReview =
      typeof parsed.review === "object" && parsed.review !== null
        ? (parsed.review as Record<string, unknown>)
        : undefined;

    const reviewId =
      (typeof parsed.reviewId === "string" ? parsed.reviewId : undefined) ??
      (typeof parsed.id === "string" ? parsed.id : undefined) ??
      (typeof nestedReview?.id === "string" ? nestedReview.id : undefined) ??
      "unknown";
    const itemId =
      (typeof parsed.itemId === "string" ? parsed.itemId : undefined) ??
      (typeof nestedReview?.itemId === "string"
        ? nestedReview.itemId
        : undefined) ??
      String(payload.item_id);
    const revision =
      typeof parsed.revision === "number"
        ? parsed.revision
        : typeof nestedReview?.revision === "number"
          ? nestedReview.revision
          : undefined;
    const waitCommand =
      typeof parsed.waitCommand === "string" ? parsed.waitCommand : undefined;
    const deliveryGuidance =
      typeof parsed.deliveryGuidance === "string"
        ? parsed.deliveryGuidance
        : undefined;

    return {
      reviewId,
      itemId,
      ...(revision !== undefined ? { revision } : {}),
      ...(resolvedProject !== undefined ? { project: resolvedProject } : {}),
      ...(waitCommand !== undefined ? { waitCommand } : {}),
      ...(deliveryGuidance !== undefined ? { deliveryGuidance } : {}),
      rawResponse: parsed,
    };
  } finally {
    try {
      if (fs.existsSync(tmpPath)) {
        fs.unlinkSync(tmpPath);
      }
    } catch {
      // ignore cleanup error
    }
  }
}

export interface PushRemoteDebugLinkOptions {
  projectDir: string;
  sessionProjectName: string;
  url: string;
  title: string;
  rdBin?: string;
  rdProject?: string;
  timeoutMs?: number;
}

export interface RemoteDebugLinkResult {
  ok: boolean;
  url: string;
  title: string;
  project?: string;
  error?: string;
}

export function pushRemoteDebugLink(
  opts: PushRemoteDebugLinkOptions,
): RemoteDebugLinkResult {
  const fail = (error: string, project?: string): RemoteDebugLinkResult => ({
    ok: false,
    url: opts.url,
    title: opts.title,
    ...(project !== undefined ? { project } : {}),
    error,
  });

  const rdBin = resolveRemoteDebugCli(opts.rdBin);
  if (!rdBin) {
    return fail(
      `RemoteDebug CLI not found or not executable (checked ${opts.rdBin ?? process.env.REMOTEDEBUG_CLI ?? DEFAULT_REMOTEDEBUG_CLI})`,
    );
  }

  const absProject = path.resolve(opts.projectDir);
  const resolvedProject = inferRemoteDebugProject(
    absProject,
    opts.sessionProjectName,
    rdBin,
    opts.rdProject,
  );

  const cmdArgs = resolvedProject
    ? ["link", opts.url, opts.title, resolvedProject]
    : ["link", opts.url, opts.title];

  const run = spawnSync(rdBin, cmdArgs, {
    encoding: "utf8",
    timeout: opts.timeoutMs ?? 4_000,
  });
  if (run.error) {
    return fail(
      `Failed to execute RemoteDebug CLI link: ${run.error.message}`,
      resolvedProject,
    );
  }
  const rawOut = (run.stdout ?? "").trim();
  const rawErr = (run.stderr ?? "").trim();
  if (!rawOut) {
    return fail(
      `RemoteDebug link produced no output (exit ${run.status}): ${rawErr}`,
      resolvedProject,
    );
  }
  let parsed: Record<string, unknown>;
  try {
    parsed = JSON.parse(rawOut) as Record<string, unknown>;
  } catch {
    return fail(
      `Invalid JSON from RemoteDebug link (exit ${run.status}): ${rawOut}`,
      resolvedProject,
    );
  }
  if (run.status !== 0 || parsed.ok === false) {
    const errMsg =
      typeof parsed.error === "string"
        ? parsed.error
        : rawErr || `exit ${run.status}`;
    return fail(`RemoteDebug link push failed: ${errMsg}`, resolvedProject);
  }

  return {
    ok: true,
    url: opts.url,
    title: opts.title,
    ...(resolvedProject !== undefined ? { project: resolvedProject } : {}),
  };
}

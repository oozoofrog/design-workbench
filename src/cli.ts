#!/usr/bin/env node
import { spawn } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { compileDesignEnvironment } from "./compiler/compile.js";
import {
  type HostGateAction,
  listKcSecretHostGates,
  requestKcSecretHostGate,
} from "./kc-secret-gate.js";
import { lintProject } from "./lint/linter.js";
import { checkDesignSync } from "./lint/sync-check.js";
import type { SessionSpec } from "./schema.js";
import {
  type ReviewServiceHandle,
  type ReviewTransportOption,
  startReviewService,
} from "./studio/review-service.js";
import {
  type HubRegistrationHandle,
  computeHubProjectId,
  ensureMacHubRunning,
  probeMacHub,
  readPersistedHubProjects,
  registerWithMacHub,
  reloadMacHubProjects,
  upsertPersistedHubProject,
  wakeMacHubProject,
} from "./studio/hub-client.js";
import { startStudioServer } from "./studio/server.js";

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

function printHelp(): void {
  console.log(`design-workbench — Co-design skill, local studio, compiler & deterministic linter

Usage:
  design-workbench init [--project <dir>] [--example]
  design-workbench studio [--project <dir>] [--port <n>] [--no-open] [--draft <paths...>] [--remote] [--transport hub|swiftail|cloudflared|lan|local|auto] [--no-hub] [--swiftail-hostname <name>] [--swiftail-timeout <sec>] [--ttl <minutes>] [--token <token>] [--remotedebug] [--push-app-link] [--app-review-url] [--rd-project <name|path>] [--wait] [--json]
  design-workbench review [--project <dir>] [--draft <paths...>] [--transport hub|swiftail|cloudflared|lan|local|auto] [--no-hub] [--swiftail-hostname <name>] [--swiftail-timeout <sec>] [--port <n>] [--ttl <minutes>] [--token <token>] [--remotedebug] [--push-app-link] [--app-review-url] [--rd-project <name|path>] [--wait] [--json] [--open]
  design-workbench hub [register|wake|list|status] [--project <dir>] [--draft <paths...>] [--wake] [--ttl <minutes>] [--json]
  design-workbench compile [--project <dir>]
  design-workbench sync-check [--project <dir>]
  design-workbench lint [--project <dir>] [--target <paths...>] [--json] [--strict-advisory]
  design-workbench host-gate [--list] [--action xcode-mcp-approve|xcode-mcp-allow-folder] [--path <dir>] [--reason <text>] [--remote] [--timeout <sec>] [--json]
  design-workbench --help
`);
}

function toSlug(name: string): string {
  const cleaned = name
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, "-")
    .replace(/^-+|-+$/g, "");
  return cleaned.length > 0 ? cleaned : "my-product";
}

function buildStarterSession(projectDir: string): SessionSpec {
  const folderName = path.basename(path.resolve(projectDir)) || "My Service";
  const slug = toSlug(folderName);

  return {
    version: 1,
    round: 1,
    project: {
      name: folderName,
      slug,
      oneLiner: "30초 안에 핵심 작업을 끝낼 수 있도록 돕는 맞춤형 제품 워크스페이스",
      audience: "실무 사용자",
      platforms: ["web"],
      references: [
        "불필요한 장식 없이 도구 본연의 기능에 집중하는 단정한 작업대",
      ],
      constraints: [
        "긴 제목과 데이터 문자열이 깨지지 않고 읽기 쉬울 것",
        "라이트/다크 모드 및 Reduce Motion 설정을 모두 지원할 것",
      ],
    },
    realContent: {
      appTitle: folderName,
      primaryAction: "새 항목 저장",
      secondaryAction: "변경 비교",
      navItems: ["작업 보드", "최근 기록", "설정"],
      metrics: [
        { label: "처리 대기", value: "4건", delta: "오늘 기준" },
        { label: "평균 완료 시간", value: "18초", delta: "-12%" },
        { label: "동기화 상태", value: "정상", delta: "방금 전" },
      ],
      workspaceTitle: "현재 진행 중인 항목",
      workspaceItems: [
        {
          title: "핵심 워크플로 항목 A",
          subtitle: "실제 서비스 문구로 교체해 주세요",
          status: "진행 중",
          meta: "2분 전",
        },
        {
          title: "핵심 워크플로 항목 B",
          subtitle: "상태와 메타데이터가 어떻게 배치되는지 확인합니다",
          status: "완료",
          meta: "14분 전",
        },
      ],
      longStringSample:
        "아주_긴_실제_문서_제목_또는_파일명_2026_최종_검토본_v12_updated_by_team_member.json",
      emptyState: {
        title: "아직 등록된 항목이 없습니다",
        body: "첫 항목을 만들어 작업 흐름을 시작하세요.",
        action: "첫 항목 만들기",
      },
      errorState: {
        title: "데이터를 불러오지 못했습니다",
        body: "네트워크 연결을 확인한 뒤 다시 시도해 주세요.",
        retryLabel: "다시 시도",
      },
    },
    candidates: [
      {
        id: "crisp-workbench",
        name: "정밀 작업대",
        tagline: "명확한 구분선과 차분한 슬레이트 기반의 실무 중심 톤",
        rationale: "정보를 빠르게 훑고 실행해야 하는 도구형 서비스에 높은 판독성을 제공합니다.",
        referenceMetaphor: "정돈된 계측기 패널과 인쇄 매뉴얼",
        palette: {
          light: {
            canvas: "#F3F5F7",
            surface: "#FFFFFF",
            surfaceElevated: "#FFFFFF",
            textPrimary: "#11161C",
            textSecondary: "#4B5563",
            border: "#D4DAE2",
            borderStrong: "#8A95A5",
            accent: "#1B4FD8",
            accentForeground: "#FFFFFF",
            danger: "#B91C1C",
            success: "#15803D",
            warning: "#A16207",
          },
          dark: {
            canvas: "#0F1318",
            surface: "#171D25",
            surfaceElevated: "#1F2833",
            textPrimary: "#F1F5F9",
            textSecondary: "#94A3B8",
            border: "#293444",
            borderStrong: "#4E6078",
            accent: "#60A5FA",
            accentForeground: "#0A1220",
            danger: "#F87171",
            success: "#4ADE80",
            warning: "#FBBF24",
          },
        },
        typography: {
          displayFont: "'Pretendard Variable', -apple-system, BlinkMacSystemFont, sans-serif",
          bodyFont: "'Pretendard Variable', -apple-system, BlinkMacSystemFont, sans-serif",
          monoFont: "'JetBrains Mono', ui-monospace, 'SF Mono', monospace",
          appleFontDesign: "default",
          baseSizePx: 14,
          scaleRatio: 1.2,
        },
        defaultDials: {
          density: 64,
          warmth: 25,
          borderClarity: 80,
          roundness: 20,
          motion: 20,
        },
      },
      {
        id: "calm-editorial-stone",
        name: "차분한 스톤 페이퍼",
        tagline: "넉넉한 여백과 딥 그린 포인트의 읽기 중심 톤",
        rationale: "장시간 읽고 판단하는 서비스에서 시각적 피로를 낮추고 차분한 집중감을 유지합니다.",
        referenceMetaphor: "두꺼운 도록 종이와 단정한 북디자인",
        palette: {
          light: {
            canvas: "#EFEFE9",
            surface: "#F8F8F4",
            surfaceElevated: "#FFFFFF",
            textPrimary: "#1B201D",
            textSecondary: "#525B56",
            border: "#D5D9D1",
            borderStrong: "#8D9790",
            accent: "#1E6B52",
            accentForeground: "#FFFFFF",
            danger: "#B42318",
            success: "#157347",
            warning: "#9A6700",
          },
          dark: {
            canvas: "#141816",
            surface: "#1C221F",
            surfaceElevated: "#262E2A",
            textPrimary: "#EEF2EE",
            textSecondary: "#9BA8A0",
            border: "#2E3833",
            borderStrong: "#54655C",
            accent: "#43B58F",
            accentForeground: "#0B1612",
            danger: "#F97066",
            success: "#4ADE80",
            warning: "#FACC15",
          },
        },
        typography: {
          displayFont: "'Noto Serif KR', Georgia, serif",
          bodyFont: "'Pretendard Variable', -apple-system, BlinkMacSystemFont, sans-serif",
          monoFont: "'SF Mono', ui-monospace, Menlo, monospace",
          appleFontDesign: "serif",
          baseSizePx: 15,
          scaleRatio: 1.24,
        },
        defaultDials: {
          density: 36,
          warmth: 62,
          borderClarity: 48,
          roundness: 46,
          motion: 45,
        },
      },
    ],
  };
}

function parseFlag(args: string[], flag: string): string | undefined {
  const idx = args.indexOf(flag);
  if (idx === -1 || idx + 1 >= args.length) {
    return undefined;
  }
  return args[idx + 1];
}

function parseMultiFlag(args: string[], flag: string): string[] {
  const values: string[] = [];
  for (let i = 0; i < args.length; i++) {
    if (args[i] === flag) {
      let j = i + 1;
      while (j < args.length && !args[j]!.startsWith("--")) {
        values.push(args[j]!);
        j++;
      }
      i = j - 1;
    }
  }
  return values;
}

function parsePortFlag(args: string[]): number {
  const portArg = parseFlag(args, "--port");
  const port = portArg !== undefined ? Number.parseInt(portArg, 10) : 0;
  if (Number.isNaN(port) || port < 0 || port > 65535) {
    throw new Error(`Invalid --port value: ${portArg}`);
  }
  return port;
}

function parseTtlFlag(args: string[]): number {
  const ttlArg = parseFlag(args, "--ttl");
  if (ttlArg === undefined) {
    return 120;
  }
  const ttl = Number(ttlArg);
  if (!Number.isFinite(ttl) || ttl <= 0) {
    throw new Error(`Invalid --ttl value (expected positive minutes): ${ttlArg}`);
  }
  return ttl;
}

function parseTransportFlag(args: string[]): ReviewTransportOption {
  const raw = parseFlag(args, "--transport");
  if (raw === undefined) {
    return "auto";
  }
  if (
    raw === "auto" ||
    raw === "hub" ||
    raw === "swiftail" ||
    raw === "cloudflared" ||
    raw === "lan" ||
    raw === "local"
  ) {
    return raw;
  }
  throw new Error(
    `Invalid --transport "${raw}" (expected hub|swiftail|cloudflared|lan|local|auto)`,
  );
}

function openBrowser(url: string): void {
  const cmd =
    process.platform === "darwin"
      ? "open"
      : process.platform === "win32"
        ? "cmd"
        : "xdg-open";
  const cmdArgs = process.platform === "win32" ? ["/c", "start", "", url] : [url];
  const child = spawn(cmd, cmdArgs, { detached: true, stdio: "ignore" });
  child.unref();
}

function formatReviewSummary(
  projectDir: string,
  handle: ReviewServiceHandle,
): string {
  const lines = [
    `Design Workbench Review Service (${handle.transport})`,
    `Project:    ${projectDir}`,
    `Local URL:  ${handle.localUrl}`,
    `Remote URL: ${handle.remoteUrl}`,
    `Studio App: ${handle.appUrl}`,
    `Expires At: ${handle.expiresAt}`,
  ];
  if (handle.drafts.length > 0) {
    lines.push(
      `Mounted Drafts (${handle.drafts.length}):`,
      ...handle.drafts.map(
        (d) =>
          `  - ${d.label} (${d.relativePath}) -> /drafts/${encodeURIComponent(d.id)}`,
      ),
    );
  }
  if (handle.swiftail?.owner) {
    lines.push(`Swiftail Owner: ${handle.swiftail.owner}`);
  }
  if (handle.hub) {
    lines.push(
      `Mac Studio Hub: ${handle.hub.hostName} (${handle.hub.projectId}, peers: ${handle.hub.pairedPeerCount})`,
    );
  }
  if (handle.remotedebug) {
    lines.push(
      `RemoteDebug Review ID: ${handle.remotedebug.reviewId}`,
      `RemoteDebug Item ID:   ${handle.remotedebug.itemId}`,
    );
    if (handle.remotedebug.project) {
      lines.push(`RemoteDebug Project:   ${handle.remotedebug.project}`);
    }
  }
  if (handle.pushedLink) {
    if (handle.pushedLink.ok) {
      lines.push(`RemoteDebug App Link:  pushed (${handle.pushedLink.title})`);
    } else {
      lines.push(
        `RemoteDebug App Link:  skipped (${handle.pushedLink.error ?? "failed"})`,
      );
    }
  }
  return lines.join("\n");
}

function parseSwiftailTimeoutFlag(args: string[]): number | undefined {
  const raw = parseFlag(args, "--swiftail-timeout");
  if (raw === undefined) {
    return undefined;
  }
  const sec = Number.parseInt(raw, 10);
  if (!Number.isFinite(sec) || sec <= 0) {
    throw new Error(
      `Invalid --swiftail-timeout value (expected positive seconds): ${raw}`,
    );
  }
  return sec * 1000;
}

async function runReviewCommand(
  args: string[],
  projectDir: string,
  shouldOpenDefault: boolean,
): Promise<void> {
  const port = parsePortFlag(args);
  const ttlMinutes = parseTtlFlag(args);
  const transport = parseTransportFlag(args);
  const drafts = parseMultiFlag(args, "--draft");
  const token = parseFlag(args, "--token");
  const swiftailHostname = parseFlag(args, "--swiftail-hostname");
  const swiftailTimeoutMs = parseSwiftailTimeoutFlag(args);
  const remotedebug = args.includes("--remotedebug");
  const pushAppLink = args.includes("--push-app-link");
  const useAppReviewUrl = args.includes("--app-review-url");
  const rdProject = parseFlag(args, "--rd-project");
  const noHub = args.includes("--no-hub");
  const waitMode = args.includes("--wait");
  const asJson = args.includes("--json");
  const shouldOpen = shouldOpenDefault
    ? !args.includes("--no-open") && !asJson && !waitMode
    : args.includes("--open") && !args.includes("--no-open");

  const handle = await startReviewService({
    projectDir,
    port,
    ttlMinutes,
    transport,
    drafts,
    token,
    noHub,
    swiftailHostname,
    swiftailTimeoutMs,
    onSwiftailEvent: (ev) => {
      if (ev.event === "needs_login") {
        const timeoutLabel =
          Math.round(Math.max(swiftailTimeoutMs ?? 60_000, 300_000) / 1000);
        console.error(
          `[swiftail] Login required (timeout extended to ${timeoutLabel}s): ${ev.loginUrl}`,
        );
      } else if (ev.event === "needs_approval") {
        console.error(
          `[swiftail] Waiting for machine approval${ev.message ? `: ${ev.message}` : "..."}`,
        );
      } else if (ev.event === "waiting_certificate") {
        console.error(
          `[swiftail] Provisioning TLS certificate${ev.domain ? ` for ${ev.domain}` : "..."}`,
        );
      }
    },
    onWarning: (msg) => {
      console.error(msg);
    },
    remotedebug,
    pushAppLink,
    useAppReviewUrl,
    rdProject,
  });

  const shutdown = async () => {
    await handle.close();
    process.exit(0);
  };
  process.on("SIGINT", () => void shutdown());
  process.on("SIGTERM", () => void shutdown());

  if (shouldOpen) {
    openBrowser(handle.remoteUrl);
  }

  if (waitMode) {
    console.error(formatReviewSummary(projectDir, handle));
    const outcome = await handle.waitForDecision();
    await new Promise((r) => setTimeout(r, 150));
    await handle.close();
    const resultPayload = {
      ...handle.toJsonPayload(),
      ok: outcome.status !== "expired",
      status: outcome.status,
      outcome,
    };
    console.log(JSON.stringify(resultPayload, null, 2));
    process.exit(outcome.status === "expired" ? 1 : 0);
  }

  if (asJson) {
    console.log(JSON.stringify(handle.toJsonPayload(), null, 2));
    return;
  }

  console.log(formatReviewSummary(projectDir, handle));
}

async function run(): Promise<void> {
  const args = process.argv.slice(2);
  const command = args[0];

  if (!command || command === "--help" || command === "-h") {
    printHelp();
    process.exit(0);
  }

  const projectDir = path.resolve(parseFlag(args, "--project") ?? process.cwd());

  if (command === "init") {
    const useExample = args.includes("--example");
    const envDir = path.join(projectDir, ".design-env");
    const sessionPath = path.join(envDir, "session.json");
    fs.mkdirSync(envDir, { recursive: true });

    if (useExample) {
      const examplePath = path.resolve(
        __dirname,
        "..",
        "examples",
        "audio-synth-session.json",
      );
      if (!fs.existsSync(examplePath)) {
        throw new Error(`Example fixture missing at ${examplePath}`);
      }
      fs.copyFileSync(examplePath, sessionPath);
      console.log(`Initialized multi-platform example session at ${sessionPath}`);
    } else {
      const starter = buildStarterSession(projectDir);
      fs.writeFileSync(
        sessionPath,
        JSON.stringify(starter, null, 2) + "\n",
        "utf8",
      );
      console.log(`Initialized starter session at ${sessionPath}`);
    }
    if (!args.includes("--no-hub") && process.env.DESIGN_WORKBENCH_NO_HUB !== "1") {
      try {
        upsertPersistedHubProject({ projectDir });
        const hubConn = await probeMacHub();
        if (hubConn) {
          await reloadMacHubProjects(hubConn);
        }
      } catch {
        // Non-fatal Hub catalog sync
      }
    }
    return;
  }

  if (command === "review") {
    await runReviewCommand(args, projectDir, false);
    return;
  }

  if (command === "studio") {
    const useRemoteReview =
      args.includes("--remote") ||
      args.includes("--transport") ||
      args.includes("--remotedebug") ||
      args.includes("--push-app-link") ||
      args.includes("--app-review-url") ||
      args.includes("--swiftail-timeout") ||
      args.includes("--wait") ||
      args.includes("--json") ||
      args.includes("--ttl") ||
      args.includes("--token");

    if (useRemoteReview) {
      await runReviewCommand(args, projectDir, true);
      return;
    }

    const port = parsePortFlag(args);
    const noOpen = args.includes("--no-open");
    const noHub = args.includes("--no-hub") || process.env.DESIGN_WORKBENCH_NO_HUB === "1";
    const drafts = parseMultiFlag(args, "--draft");

    const handle = await startStudioServer({
      projectDir,
      port,
      host: "127.0.0.1",
      drafts,
    });

    let hubReg: HubRegistrationHandle | null = null;
    if (!noHub) {
      try {
        upsertPersistedHubProject({
          projectDir,
          status: handle.getStatus().status,
          draftPaths: drafts,
        });
        const hubConn = await ensureMacHubRunning();
        if (hubConn) {
          const snap = handle.getSessionSnapshot() as {
            session?: SessionSpec;
          };
          const sessionSpec = snap.session;
          if (sessionSpec) {
            hubReg = await registerWithMacHub(
              hubConn,
              {
                projectId: computeHubProjectId(projectDir),
                projectName: sessionSpec.project.name,
                projectSlug: sessionSpec.project.slug,
                projectDir: path.resolve(projectDir),
                port: handle.port,
                authToken: handle.authToken ?? "",
                transport: "local",
                status: handle.getStatus().status,
                round: sessionSpec.round,
                draftCount: handle.drafts.length,
              },
              () => {
                const st = handle.getStatus();
                return {
                  status: st.status,
                  round: st.round,
                  draftCount: handle.drafts.length,
                };
              },
            );
          }
        }
      } catch {
        // Non-fatal Hub registration in local studio mode
      }
    }

    console.log(`Design Workbench Studio listening at ${handle.url}`);
    console.log(`Project: ${projectDir}`);
    if (hubReg) {
      console.log(`Mac Studio Hub: ${hubReg.hostName} (${hubReg.projectId})`);
    }
    if (handle.drafts.length > 0) {
      console.log(
        `Mounted Drafts: ${handle.drafts.map((d) => `${d.label} (${d.relativePath})`).join(", ")}`,
      );
    }
    if (!noOpen) {
      openBrowser(handle.url);
    }

    const shutdown = async () => {
      if (!noHub) {
        try {
          upsertPersistedHubProject({
            projectDir,
            status: handle.getStatus().status,
            draftPaths: drafts,
          });
        } catch {
          // Non-fatal
        }
      }
      if (hubReg) {
        let finalSnap: Record<string, unknown> | null = null;
        try {
          finalSnap = handle.getSessionSnapshot();
        } catch {
          // ignore
        }
        await hubReg.unregister(handle.getStatus().status, finalSnap);
        hubReg = null;
      }
      await handle.close();
      process.exit(0);
    };
    process.on("SIGINT", () => void shutdown());
    process.on("SIGTERM", () => void shutdown());
    return;
  }

  if (command === "hub") {
    const asJson = args.includes("--json");
    const subArg = args[1] && !args[1].startsWith("-") ? args[1] : undefined;
    const sub = subArg ?? (args.includes("--list") ? "list" : "register");

    if (sub === "list" || sub === "status") {
      const projects = readPersistedHubProjects();
      const hubConn = await probeMacHub();
      if (asJson) {
        console.log(
          JSON.stringify(
            {
              ok: true,
              hub: hubConn ? hubConn.status : null,
              projects,
            },
            null,
            2,
          ),
        );
        return;
      }
      if (hubConn) {
        console.log(
          `Mac Studio Hub: ${hubConn.status.hostName} (port ${hubConn.status.port}, node: ${hubConn.status.nodeState}, peers: ${hubConn.status.pairedPeerCount})`,
        );
      } else {
        console.log("Mac Studio Hub: not running");
      }
      if (projects.length === 0) {
        console.log("Persisted projects: none");
      } else {
        console.log(`Persisted projects (${projects.length}):`);
        for (const p of projects) {
          console.log(
            `  - ${p.projectName} [${p.projectId}] (${p.status}, R${p.round}, drafts: ${p.draftCount}) -> ${p.projectDir}`,
          );
        }
      }
      return;
    }

    if (sub === "register" || sub === "wake") {
      const drafts = parseMultiFlag(args, "--draft");
      const shouldWake = sub === "wake" || args.includes("--wake");
      const ttlMinutes = args.includes("--ttl") ? parseTtlFlag(args) : 1440;
      const entry = upsertPersistedHubProject({
        projectDir,
        draftPaths: drafts,
        cliScriptPath: __filename,
        strict: true,
      })!;
      const hubConn = await ensureMacHubRunning();
      const reloaded = hubConn ? await reloadMacHubProjects(hubConn) : false;
      const wakeRes =
        shouldWake && hubConn
          ? await wakeMacHubProject(hubConn, {
              projectId: entry.projectId,
              projectDir,
              draftPaths: drafts,
              cliScriptPath: __filename,
              ttlMinutes,
            })
          : null;
      const wokePort = wakeRes?.port ?? null;
      const wokePid = wakeRes?.pid ?? null;
      const alreadyLive = wakeRes?.alreadyLive ?? false;
      if (shouldWake && wokePort === null) {
        throw new Error(
          hubConn
            ? `Mac Studio Hub could not wake project "${entry.projectName}" (${entry.projectId}).`
            : "Mac Studio Hub is not running, so --wake could not start the project server.",
        );
      }
      if (asJson) {
        console.log(
          JSON.stringify(
            {
              ok: true,
              reloaded,
              wokePort,
              wokePid,
              alreadyLive,
              project: entry,
              hub: hubConn
                ? {
                    hostName: hubConn.status.hostName,
                    port: hubConn.status.port,
                    nodeState: hubConn.status.nodeState,
                    pairedPeerCount: hubConn.status.pairedPeerCount,
                  }
                : null,
            },
            null,
            2,
          ),
        );
        return;
      }
      console.log(
        `Registered project in Mac Hub catalog: ${entry.projectName} (${entry.projectId}, drafts: ${entry.draftCount})`,
      );
      if (hubConn) {
        console.log(
          `Mac Studio Hub: ${hubConn.status.hostName} (reloaded=${String(reloaded)}, node=${hubConn.status.nodeState}, peers=${hubConn.status.pairedPeerCount}${wokePort !== null ? `, wokePort=${wokePort}, alreadyLive=${String(alreadyLive)}` : ""})`,
        );
      } else {
        console.log(
          "Mac Studio Hub is not currently running; project saved to projects.json for next launch.",
        );
      }
      return;
    }

    throw new Error(
      `Unknown hub subcommand "${sub}" (expected register, wake, list, or status).`,
    );
  }

  if (command === "compile") {
    const res = compileDesignEnvironment(projectDir);
    console.log(
      `Compiled Design Environment (${res.writtenFiles.length} files):`,
    );
    for (const f of res.writtenFiles) {
      console.log(`  - ${f}`);
    }
    return;
  }

  if (command === "sync-check") {
    const res = checkDesignSync(projectDir);
    if (res.ok) {
      console.log(`OK: ${res.message}`);
      process.exit(0);
    } else {
      console.error(`DRIFT: ${res.message}`);
      for (const d of res.details ?? []) {
        console.error(`  ${d}`);
      }
      process.exit(1);
    }
  }

  if (command === "lint") {
    const targets = parseMultiFlag(args, "--target");
    const asJson = args.includes("--json");
    const strictAdvisory = args.includes("--strict-advisory");

    const report = lintProject({
      projectDir,
      targets: targets.length > 0 ? targets : undefined,
      strictAdvisory,
    });

    if (asJson) {
      console.log(JSON.stringify(report, null, 2));
      process.exit(report.exitCode);
    }

    console.log(
      `design-workbench lint: scanned ${report.scannedFiles} file(s) — ${report.errors.length} error(s), ${report.advisories.length} advisory warning(s), ${report.suppressed.length} allowlisted`,
    );

    if (report.errors.length > 0) {
      console.error("\n[HARD BLOCKING INVARIANTS]");
      for (const e of report.errors) {
        console.error(`  ERROR ${e.ruleId}  ${e.file}:${e.line}  ${e.message}`);
      }
    }

    if (report.advisories.length > 0) {
      console.log("\n[SOFT ADVISORY SLOP WARNINGS]");
      for (const a of report.advisories) {
        console.log(`  WARN  ${a.ruleId}  ${a.file}:${a.line}  ${a.message}`);
      }
    }

    if (report.unusedAllowlist.length > 0) {
      console.log("\n[UNUSED ALLOWLIST ENTRIES]");
      for (const u of report.unusedAllowlist) {
        console.log(
          `  STALE ${u.ruleId}  ${u.path}  (reason: ${u.reason})`,
        );
      }
    }

    process.exit(report.exitCode);
  }

  if (command === "host-gate") {
    const asJson = args.includes("--json");
    const listOnly = args.includes("--list") || !args.includes("--action");
    const kcSecretBin = parseFlag(args, "--kc-secret-bin");

    if (listOnly && !args.includes("--action")) {
      const result = await listKcSecretHostGates({ kcSecretBin });
      console.log(JSON.stringify(result, null, 2));
      return;
    }

    const actionRaw = parseFlag(args, "--action");
    if (actionRaw !== "xcode-mcp-approve" && actionRaw !== "xcode-mcp-allow-folder") {
      throw new Error(
        'Invalid or missing --action. Expected "xcode-mcp-approve" or "xcode-mcp-allow-folder".',
      );
    }
    const action: HostGateAction = actionRaw;
    const folderPath = parseFlag(args, "--path") ?? (action === "xcode-mcp-allow-folder" ? projectDir : undefined);
    const reason = parseFlag(args, "--reason");
    const remote = args.includes("--remote");
    const timeoutRaw = parseFlag(args, "--timeout");
    const timeoutSeconds = timeoutRaw ? Number.parseInt(timeoutRaw, 10) : undefined;

    const result = await requestKcSecretHostGate({
      action,
      folderPath,
      reason,
      remote,
      timeoutSeconds,
      kcSecretBin,
    });
    if (asJson) {
      console.log(JSON.stringify(result, null, 2));
      return;
    }
    console.log(
      `Host gate ${action} verified=${String(result.verified ?? false)} executed=${String(result.executed ?? false)}`,
    );
    return;
  }

  console.error(`Unknown command: ${command}`);
  printHelp();
  process.exit(1);
}

run().catch((err) => {
  console.error(err instanceof Error ? err.message : String(err));
  process.exit(1);
});

import fs from "node:fs";
import http from "node:http";
import type { AddressInfo } from "node:net";
import path from "node:path";
import { compileDesignEnvironment } from "../compiler/compile.js";
import {
  type DecisionsSpec,
  type FeedbackSpec,
  type SessionSpec,
  validateFeedbackSpec,
  validateSessionSpec,
} from "../schema.js";
import { renderStudioHtml } from "./ui.js";

export interface StudioServerOptions {
  projectDir: string;
  port?: number;
  host?: string;
}

export interface StudioServerHandle {
  url: string;
  port: number;
  host: string;
  close: () => Promise<void>;
}

function sendJson(
  res: http.ServerResponse,
  statusCode: number,
  body: unknown,
): void {
  const payload = JSON.stringify(body, null, 2);
  res.writeHead(statusCode, {
    "Content-Type": "application/json; charset=utf-8",
    "Cache-Control": "no-store",
  });
  res.end(payload);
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

export async function startStudioServer(
  options: StudioServerOptions,
): Promise<StudioServerHandle> {
  const absProject = path.resolve(options.projectDir);
  const host = options.host ?? "127.0.0.1";
  const requestedPort = options.port ?? 0;

  // Validate session upfront so errors fail fast
  loadSession(absProject);

  const html = renderStudioHtml();

  const server = http.createServer(async (req, res) => {
    const urlPath = (req.url ?? "/").split("?")[0] ?? "/";
    const method = req.method ?? "GET";

    try {
      if (method === "GET" && urlPath === "/") {
        res.writeHead(200, {
          "Content-Type": "text/html; charset=utf-8",
          "Cache-Control": "no-store",
        });
        res.end(html);
        return;
      }

      if (method === "GET" && urlPath === "/api/health") {
        sendJson(res, 200, { ok: true, projectDir: absProject });
        return;
      }

      if (method === "GET" && urlPath === "/api/session") {
        const session = loadSession(absProject);
        const feedback = loadOptionalFeedback(absProject);
        sendJson(res, 200, { session, feedback });
        return;
      }

      if (method === "POST" && urlPath === "/api/feedback") {
        const session = loadSession(absProject);
        const body = (await readJsonBody(req)) as Record<string, unknown>;
        const feedbackCandidate: unknown = {
          version: 1,
          round: session.round,
          timestamp: new Date().toISOString(),
          selectedCandidateId: body.selectedCandidateId,
          dials: body.dials,
          dials3D: body.dials3D,
          rejectedPatterns: Array.isArray(body.rejectedPatterns)
            ? body.rejectedPatterns
            : [],
          notes: typeof body.notes === "string" ? body.notes : "",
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

        sendJson(res, 200, {
          ok: true,
          savedPath: path.relative(absProject, feedbackPath),
          feedback: check.value,
        });
        return;
      }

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

        const decisions: DecisionsSpec = {
          version: 1,
          lockedAt: new Date().toISOString(),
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

        sendJson(res, 200, {
          ok: true,
          decisionsPath: path.relative(absProject, decisionsPath),
          writtenFiles: [
            path.relative(absProject, decisionsPath),
            ...compiled.writtenFiles,
          ],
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

  return {
    url,
    port: addr.port,
    host,
    close: () =>
      new Promise<void>((resolve, reject) => {
        server.close((err) => (err ? reject(err) : resolve()));
      }),
  };
}

import fs from "node:fs";
import path from "node:path";
import type { SessionDraftSpec } from "../schema.js";

export interface MountedDraft {
  id: string;
  label: string;
  relativePath: string;
  absPath: string;
  isDirectory: boolean;
  entryPoint?: string;
  candidateId?: string;
}

export type DraftAssetResolution =
  | { kind: "redirect"; location: string }
  | { kind: "file"; absPath: string; contentType: string }
  | { kind: "error"; statusCode: number; message: string };

const MIME_TYPES: Record<string, string> = {
  ".html": "text/html; charset=utf-8",
  ".htm": "text/html; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".js": "text/javascript; charset=utf-8",
  ".mjs": "text/javascript; charset=utf-8",
  ".json": "application/json; charset=utf-8",
  ".svg": "image/svg+xml",
  ".png": "image/png",
  ".jpg": "image/jpeg",
  ".jpeg": "image/jpeg",
  ".webp": "image/webp",
  ".gif": "image/gif",
  ".ico": "image/x-icon",
  ".woff2": "font/woff2",
  ".woff": "font/woff",
  ".ttf": "font/ttf",
  ".txt": "text/plain; charset=utf-8",
  ".md": "text/markdown; charset=utf-8",
  ".map": "application/json; charset=utf-8",
};

export function getDraftMimeType(filePath: string): string {
  const ext = path.extname(filePath).toLowerCase();
  return MIME_TYPES[ext] ?? "application/octet-stream";
}

function isInsideDirectory(parentRealDir: string, targetRealPath: string): boolean {
  const rel = path.relative(parentRealDir, targetRealPath);
  return rel.length > 0 && !rel.startsWith("..") && !path.isAbsolute(rel);
}

function slugifyDraftId(raw: string): string {
  const cleaned = raw
    .toLowerCase()
    .replace(/[^a-z0-9._-]+/g, "-")
    .replace(/^[^a-z0-9]+/, "")
    .replace(/-+$/g, "");
  return cleaned.length > 0 ? cleaned : "draft";
}

function allocateUniqueId(base: string, seenIds: Set<string>): string {
  let candidate = base;
  let n = 2;
  while (seenIds.has(candidate)) {
    candidate = `${base}-${n}`;
    n++;
  }
  seenIds.add(candidate);
  return candidate;
}

function validateSafeSubpath(raw: string, context: string): void {
  if (raw.includes("\0")) {
    throw new Error(`${context} contains invalid null byte`);
  }
  if (raw.startsWith("/") || raw.startsWith("\\") || /^[a-zA-Z]:/.test(raw)) {
    throw new Error(`${context} must be a relative path inside draft directory: ${raw}`);
  }
  if (raw.split(/[\\/]/).some((seg) => seg === "..")) {
    throw new Error(`${context} escapes directory via '..': ${raw}`);
  }
}

function parseCliDraftSpec(
  absProject: string,
  rawArg: string,
): { label?: string; rawPath: string } {
  const trimmed = rawArg.trim();
  if (!trimmed) {
    throw new Error("Draft path cannot be empty");
  }
  const eqIdx = trimmed.indexOf("=");
  if (eqIdx > 0) {
    // Only split label=path when the literal string does not already exist as a path
    const literalCandidate = path.resolve(absProject, trimmed);
    if (!fs.existsSync(literalCandidate)) {
      const label = trimmed.slice(0, eqIdx).trim();
      const rhs = trimmed.slice(eqIdx + 1).trim();
      if (label.length > 0 && rhs.length > 0) {
        return { label, rawPath: rhs };
      }
    }
  }
  return { rawPath: trimmed };
}

function resolveSingleDraft(
  realProject: string,
  absProject: string,
  rawPath: string,
  label: string,
  idHint: string,
  seenIds: Set<string>,
  candidateId?: string,
  entryPoint?: string,
): MountedDraft {
  if (rawPath.includes("\0")) {
    throw new Error(`Draft path contains null byte: ${rawPath}`);
  }

  const candidateAbs = path.resolve(absProject, rawPath);
  if (!isInsideDirectory(absProject, candidateAbs)) {
    throw new Error(`Draft path escapes project directory: ${rawPath}`);
  }
  if (!fs.existsSync(candidateAbs)) {
    throw new Error(`Draft path does not exist: ${rawPath}`);
  }

  const realTarget = fs.realpathSync(candidateAbs);
  if (!isInsideDirectory(realProject, realTarget)) {
    throw new Error(`Draft path escapes project directory: ${rawPath}`);
  }

  const stat = fs.statSync(realTarget);
  const isDirectory = stat.isDirectory();
  if (!isDirectory && !stat.isFile()) {
    throw new Error(`Draft path must be a regular file or directory: ${rawPath}`);
  }

  let resolvedEntryPoint: string | undefined;
  if (isDirectory) {
    const entry = entryPoint ?? "index.html";
    validateSafeSubpath(entry, "Draft entryPoint");
    const entryAbs = path.resolve(realTarget, entry);
    if (!isInsideDirectory(realTarget, entryAbs) || !fs.existsSync(entryAbs)) {
      throw new Error(`Draft directory entryPoint missing: ${entry}`);
    }
    const realEntry = fs.realpathSync(entryAbs);
    if (!isInsideDirectory(realTarget, realEntry) || !fs.statSync(realEntry).isFile()) {
      throw new Error(`Draft entryPoint escapes directory or is not a file: ${entry}`);
    }
    resolvedEntryPoint = entry.split(path.sep).join("/");
  }

  const relativePath = path.relative(realProject, realTarget).split(path.sep).join("/");
  const id = allocateUniqueId(slugifyDraftId(idHint), seenIds);

  return {
    id,
    label,
    relativePath,
    absPath: realTarget,
    isDirectory,
    ...(resolvedEntryPoint !== undefined ? { entryPoint: resolvedEntryPoint } : {}),
    ...(candidateId !== undefined ? { candidateId } : {}),
  };
}

export function resolveMountedDrafts(
  projectDir: string,
  sessionDrafts?: SessionDraftSpec[],
  cliDraftArgs?: string[],
): MountedDraft[] {
  const absProject = path.resolve(projectDir);
  const realProject = fs.realpathSync(absProject);
  const mounted: MountedDraft[] = [];
  const seenIds = new Set<string>();
  const byAbsPath = new Map<string, MountedDraft>();

  for (const spec of sessionDrafts ?? []) {
    const draft = resolveSingleDraft(
      realProject,
      absProject,
      spec.path,
      spec.label,
      spec.id,
      seenIds,
      spec.candidateId,
      spec.entryPoint,
    );
    mounted.push(draft);
    byAbsPath.set(draft.absPath, draft);
  }

  for (const arg of cliDraftArgs ?? []) {
    const { label, rawPath } = parseCliDraftSpec(absProject, arg);
    const stem = path.basename(rawPath, path.extname(rawPath));
    const resolvedLabel = label ?? path.basename(rawPath);

    // Check if CLI path matches an already mounted session draft
    const candidateAbs = path.resolve(absProject, rawPath);
    if (
      isInsideDirectory(absProject, candidateAbs) &&
      fs.existsSync(candidateAbs)
    ) {
      const realCandidate = fs.realpathSync(candidateAbs);
      const existing = byAbsPath.get(realCandidate);
      if (existing) {
        if (label) {
          existing.label = label;
        }
        continue;
      }
    }

    const draft = resolveSingleDraft(
      realProject,
      absProject,
      rawPath,
      resolvedLabel,
      stem || "draft",
      seenIds,
    );
    mounted.push(draft);
    byAbsPath.set(draft.absPath, draft);
  }

  return mounted;
}

export function resolveDraftAssetRequest(
  rawUrlPath: string,
  rawSearch: string,
  drafts: MountedDraft[],
): DraftAssetResolution {
  if (!rawUrlPath.startsWith("/drafts/")) {
    return { kind: "error", statusCode: 404, message: "Not found" };
  }

  if (
    rawUrlPath.includes("\0") ||
    rawUrlPath.includes("\\") ||
    /%2e%2e/i.test(rawUrlPath) ||
    /%5c/i.test(rawUrlPath) ||
    /%00/i.test(rawUrlPath)
  ) {
    return { kind: "error", statusCode: 403, message: "Forbidden draft path" };
  }

  let decodedPath: string;
  try {
    decodedPath = decodeURIComponent(rawUrlPath);
  } catch {
    return { kind: "error", statusCode: 400, message: "Malformed draft URL" };
  }

  if (
    decodedPath.includes("\0") ||
    decodedPath.includes("\\") ||
    decodedPath.split("/").some((seg) => seg === "..")
  ) {
    return { kind: "error", statusCode: 403, message: "Forbidden draft path" };
  }

  const remainder = decodedPath.slice("/drafts/".length);
  const slashIdx = remainder.indexOf("/");
  const draftId = slashIdx === -1 ? remainder : remainder.slice(0, slashIdx);
  const hasTrailingOrSubpath = slashIdx !== -1;
  const rawSubpath = slashIdx === -1 ? "" : remainder.slice(slashIdx + 1);

  if (!draftId) {
    return { kind: "error", statusCode: 404, message: "Draft ID missing" };
  }

  const draft = drafts.find((d) => d.id === draftId);
  if (!draft) {
    return { kind: "error", statusCode: 404, message: `Unknown draft "${draftId}"` };
  }

  if (!draft.isDirectory) {
    const fileName = path.basename(draft.absPath);
    if (
      rawSubpath !== "" &&
      rawSubpath !== fileName
    ) {
      return { kind: "error", statusCode: 404, message: `Asset not found: ${rawSubpath}` };
    }
    return {
      kind: "file",
      absPath: draft.absPath,
      contentType: getDraftMimeType(draft.absPath),
    };
  }

  if (!hasTrailingOrSubpath) {
    return {
      kind: "redirect",
      location: `/drafts/${encodeURIComponent(draft.id)}/${rawSearch}`,
    };
  }

  const relAsset = rawSubpath === "" ? (draft.entryPoint ?? "index.html") : rawSubpath;
  const candidateFile = path.resolve(draft.absPath, relAsset);
  if (!isInsideDirectory(draft.absPath, candidateFile)) {
    return { kind: "error", statusCode: 403, message: "Forbidden draft path" };
  }

  if (!fs.existsSync(candidateFile)) {
    return { kind: "error", statusCode: 404, message: `Asset not found: ${relAsset}` };
  }

  const realFile = fs.realpathSync(candidateFile);
  if (!isInsideDirectory(draft.absPath, realFile)) {
    return { kind: "error", statusCode: 403, message: "Forbidden draft symlink" };
  }

  const stat = fs.statSync(realFile);
  if (!stat.isFile()) {
    return { kind: "error", statusCode: 404, message: `Not a file: ${relAsset}` };
  }

  return {
    kind: "file",
    absPath: realFile,
    contentType: getDraftMimeType(realFile),
  };
}

import Foundation

public struct MountedDraft: Sendable, Equatable {
    public var id: String
    public var label: String
    public var relativePath: String
    public var absPath: String
    public var isDirectory: Bool
    public var entryPoint: String?
    public var candidateId: String?

    public var info: MountedDraftInfo {
        MountedDraftInfo(
            id: id, label: label, relativePath: relativePath,
            url: "/drafts/\(DraftMounting.encodeURIComponent(id))", candidateId: candidateId)
    }
}

public enum DraftAssetResolution: Sendable, Equatable {
    case redirect(location: String)
    case file(absPath: String, contentType: String)
    case error(statusCode: Int, message: String)
}

/// Draft prototype mounting and sandboxed asset resolution (`src/studio/drafts.ts`).
public enum DraftMounting {
    static let mimeTypes: [String: String] = [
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
    ]

    public static func mimeType(for filePath: String) -> String {
        mimeTypes[DWPath.extname(filePath).lowercased()] ?? "application/octet-stream"
    }

    /// `encodeURIComponent`.
    public static func encodeURIComponent(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics.intersection(CharacterSet(charactersIn: Unicode.Scalar(0)..<Unicode.Scalar(128)))
        allowed.insert(charactersIn: "-_.!~*'()")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    static let slugInvalid = JSRegex("[^a-z0-9._-]+")
    static let slugLeading = JSRegex("^[^a-z0-9]+")
    static let slugTrailingDash = JSRegex("-+$")

    static func replace(_ re: JSRegex, in s: String, with template: String) -> String {
        re.regex.stringByReplacingMatches(
            in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: template)
    }

    static func slugifyDraftId(_ raw: String) -> String {
        var cleaned = replace(slugInvalid, in: raw.lowercased(), with: "-")
        cleaned = replace(slugLeading, in: cleaned, with: "")
        cleaned = replace(slugTrailingDash, in: cleaned, with: "")
        return cleaned.isEmpty ? "draft" : cleaned
    }

    static func allocateUniqueId(_ base: String, _ seen: inout Set<String>) -> String {
        var candidate = base
        var n = 2
        while seen.contains(candidate) {
            candidate = "\(base)-\(n)"
            n += 1
        }
        seen.insert(candidate)
        return candidate
    }

    static func validateSafeSubpath(_ raw: String, _ context: String) throws {
        if raw.contains("\0") {
            throw DesignWorkbenchError("\(context) contains invalid null byte")
        }
        if raw.hasPrefix("/") || raw.hasPrefix("\\") || SchemaValidator.windowsDriveRegex.test(raw) {
            throw DesignWorkbenchError("\(context) must be a relative path inside draft directory: \(raw)")
        }
        if SchemaValidator.splitPathSegments(raw).contains("..") {
            throw DesignWorkbenchError("\(context) escapes directory via '..': \(raw)")
        }
    }

    /// Parses CLI `label=path` syntax (only when the literal argument is not an existing path).
    public static func parseCliDraftSpec(_ absProject: String, _ rawArg: String) throws -> (label: String?, rawPath: String) {
        let trimmed = jsTrim(rawArg)
        guard !trimmed.isEmpty else { throw DesignWorkbenchError("Draft path cannot be empty") }
        if let eqIdx = trimmed.firstIndex(of: "="), eqIdx > trimmed.startIndex {
            let literal = DWPath.resolve(absProject, trimmed)
            if !DWPath.exists(literal) {
                let label = jsTrim(String(trimmed[..<eqIdx]))
                let rhs = jsTrim(String(trimmed[trimmed.index(after: eqIdx)...]))
                if !label.isEmpty && !rhs.isEmpty {
                    return (label, rhs)
                }
            }
        }
        return (nil, trimmed)
    }

    static func resolveSingleDraft(
        realProject: String, absProject: String, rawPath: String, label: String, idHint: String,
        seenIds: inout Set<String>, candidateId: String? = nil, entryPoint: String? = nil
    ) throws -> MountedDraft {
        if rawPath.contains("\0") {
            throw DesignWorkbenchError("Draft path contains null byte: \(rawPath)")
        }
        let candidateAbs = DWPath.resolve(absProject, rawPath)
        guard DWPath.isInsideDirectory(absProject, candidateAbs) else {
            throw DesignWorkbenchError("Draft path escapes project directory: \(rawPath)")
        }
        guard DWPath.exists(candidateAbs), let realTarget = DWPath.realpath(candidateAbs) else {
            throw DesignWorkbenchError("Draft path does not exist: \(rawPath)")
        }
        guard DWPath.isInsideDirectory(realProject, realTarget) else {
            throw DesignWorkbenchError("Draft path escapes project directory: \(rawPath)")
        }
        let isDirectory = DWPath.isDirectory(realTarget)
        if !isDirectory && !DWPath.isRegularFile(realTarget) {
            throw DesignWorkbenchError("Draft path must be a regular file or directory: \(rawPath)")
        }

        var resolvedEntry: String?
        if isDirectory {
            let entry = entryPoint ?? "index.html"
            try validateSafeSubpath(entry, "Draft entryPoint")
            let entryAbs = DWPath.resolve(realTarget, entry)
            guard DWPath.isInsideDirectory(realTarget, entryAbs), DWPath.exists(entryAbs) else {
                throw DesignWorkbenchError("Draft directory entryPoint missing: \(entry)")
            }
            guard let realEntry = DWPath.realpath(entryAbs),
                  DWPath.isInsideDirectory(realTarget, realEntry), DWPath.isRegularFile(realEntry)
            else {
                throw DesignWorkbenchError("Draft entryPoint escapes directory or is not a file: \(entry)")
            }
            resolvedEntry = entry
        }

        return MountedDraft(
            id: allocateUniqueId(slugifyDraftId(idHint), &seenIds),
            label: label,
            relativePath: DWPath.relative(realProject, realTarget),
            absPath: realTarget,
            isDirectory: isDirectory,
            entryPoint: resolvedEntry,
            candidateId: candidateId)
    }

    /// Resolves session-declared drafts plus CLI `--draft` arguments with realpath containment.
    public static func resolveMountedDrafts(
        projectDir: String, sessionDrafts: [SessionDraftSpec]?, cliDraftArgs: [String]?
    ) throws -> [MountedDraft] {
        let absProject = DWPath.resolve(projectDir)
        guard let realProject = DWPath.realpath(absProject) else {
            throw DesignWorkbenchError("Project directory does not exist: \(absProject)")
        }
        var mounted: [MountedDraft] = []
        var seenIds = Set<String>()
        var indexByAbsPath: [String: Int] = [:]

        for spec in sessionDrafts ?? [] {
            let draft = try resolveSingleDraft(
                realProject: realProject, absProject: absProject, rawPath: spec.path, label: spec.label,
                idHint: spec.id, seenIds: &seenIds, candidateId: spec.candidateId, entryPoint: spec.entryPoint)
            indexByAbsPath[draft.absPath] = mounted.count
            mounted.append(draft)
        }

        for arg in cliDraftArgs ?? [] {
            let (label, rawPath) = try parseCliDraftSpec(absProject, arg)
            let stem = DWPath.stem(rawPath)
            let resolvedLabel = label ?? DWPath.basename(rawPath)

            let candidateAbs = DWPath.resolve(absProject, rawPath)
            if DWPath.isInsideDirectory(absProject, candidateAbs), let real = DWPath.realpath(candidateAbs),
               let existingIdx = indexByAbsPath[real] {
                if let label { mounted[existingIdx].label = label }
                continue
            }

            let draft = try resolveSingleDraft(
                realProject: realProject, absProject: absProject, rawPath: rawPath, label: resolvedLabel,
                idHint: stem.isEmpty ? "draft" : stem, seenIds: &seenIds)
            indexByAbsPath[draft.absPath] = mounted.count
            mounted.append(draft)
        }
        return mounted
    }

    static let encodedDotDot = JSRegex("%2e%2e", caseInsensitive: true)
    static let encodedBackslash = JSRegex("%5c", caseInsensitive: true)
    static let encodedNull = JSRegex("%00", caseInsensitive: true)

    /// Resolves `GET /drafts/<id>/<asset>` against mounted drafts with traversal and symlink guards.
    public static func resolveDraftAssetRequest(
        rawUrlPath: String, rawSearch: String, drafts: [MountedDraft]
    ) -> DraftAssetResolution {
        guard rawUrlPath.hasPrefix("/drafts/") else {
            return .error(statusCode: 404, message: "Not found")
        }
        if rawUrlPath.contains("\0") || rawUrlPath.contains("\\") || encodedDotDot.test(rawUrlPath)
            || encodedBackslash.test(rawUrlPath) || encodedNull.test(rawUrlPath) {
            return .error(statusCode: 403, message: "Forbidden draft path")
        }
        guard let decodedPath = rawUrlPath.removingPercentEncoding else {
            return .error(statusCode: 400, message: "Malformed draft URL")
        }
        if decodedPath.contains("\0") || decodedPath.contains("\\")
            || decodedPath.split(separator: "/", omittingEmptySubsequences: false).contains("..") {
            return .error(statusCode: 403, message: "Forbidden draft path")
        }

        let remainder = String(decodedPath.dropFirst("/drafts/".count))
        let slashIdx = remainder.firstIndex(of: "/")
        let draftId = slashIdx.map { String(remainder[..<$0]) } ?? remainder
        let hasSubpath = slashIdx != nil
        let rawSubpath = slashIdx.map { String(remainder[remainder.index(after: $0)...]) } ?? ""

        guard !draftId.isEmpty else { return .error(statusCode: 404, message: "Draft ID missing") }
        guard let draft = drafts.first(where: { $0.id == draftId }) else {
            return .error(statusCode: 404, message: "Unknown draft \"\(draftId)\"")
        }

        if !draft.isDirectory {
            let fileName = DWPath.basename(draft.absPath)
            if !rawSubpath.isEmpty && rawSubpath != fileName {
                return .error(statusCode: 404, message: "Asset not found: \(rawSubpath)")
            }
            return .file(absPath: draft.absPath, contentType: mimeType(for: draft.absPath))
        }

        if !hasSubpath {
            return .redirect(location: "/drafts/\(encodeURIComponent(draft.id))/\(rawSearch)")
        }

        let relAsset = rawSubpath.isEmpty ? (draft.entryPoint ?? "index.html") : rawSubpath
        let candidateFile = DWPath.resolve(draft.absPath, relAsset)
        guard DWPath.isInsideDirectory(draft.absPath, candidateFile) else {
            return .error(statusCode: 403, message: "Forbidden draft path")
        }
        guard DWPath.exists(candidateFile), let realFile = DWPath.realpath(candidateFile) else {
            return .error(statusCode: 404, message: "Asset not found: \(relAsset)")
        }
        guard DWPath.isInsideDirectory(draft.absPath, realFile) else {
            return .error(statusCode: 403, message: "Forbidden draft symlink")
        }
        guard DWPath.isRegularFile(realFile) else {
            return .error(statusCode: 404, message: "Not a file: \(relAsset)")
        }
        return .file(absPath: realFile, contentType: mimeType(for: realFile))
    }
}

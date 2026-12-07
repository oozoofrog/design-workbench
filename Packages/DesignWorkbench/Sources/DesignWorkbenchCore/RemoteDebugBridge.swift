#if os(macOS)
import Foundation

public struct RemoteDebugReviewSubmission: Sendable, Equatable {
    public var reviewId: String
    public var itemId: String
    public var revision: Double?
    public var project: String?
    public var waitCommand: String?
    public var deliveryGuidance: String?
    public var rawResponse: JSONValue
}

public struct RemoteDebugReviewOptions: Sendable {
    public var projectDir: String
    public var session: SessionSpec
    public var projectId: String
    public var localPort: Int
    public var callbackToken: String
    public var drafts: [MountedDraft]
    public var rdBin: String?
    public var rdProject: String?

    public init(
        projectDir: String, session: SessionSpec, projectId: String, localPort: Int, callbackToken: String,
        drafts: [MountedDraft], rdBin: String? = nil, rdProject: String? = nil
    ) {
        self.projectDir = projectDir
        self.session = session
        self.projectId = projectId
        self.localPort = localPort
        self.callbackToken = callbackToken
        self.drafts = drafts
        self.rdBin = rdBin
        self.rdProject = rdProject
    }

    /// Native Studio deep link delivered as the RemoteDebug `review_url`.
    public var reviewURL: String { HubClient.sessionDeepLink(projectId: projectId) }
}

/// RemoteDebug `rd` CLI bridge (`src/studio/remotedebug.ts`).
public enum RemoteDebugBridge {
    public static var defaultCliPath: String {
        DWPath.join(DWPath.homeDirectory(), "Library", "Application Support", "RemoteDebug", "agent", "rd")
    }

    public static func truncateUtf8Bytes(_ text: String, _ maxBytes: Int) -> String {
        if text.utf8.count <= maxBytes { return text }
        let ellipsis = "…"
        let limit = max(0, maxBytes - ellipsis.utf8.count)
        var out = ""
        var used = 0
        for ch in text.unicodeScalars {
            let n = String(ch).utf8.count
            if used + n > limit { break }
            out.unicodeScalars.append(ch)
            used += n
        }
        return out + ellipsis
    }

    public static func resolveCli(_ explicitPath: String? = nil) -> String? {
        let candidate = explicitPath ?? ProcessInfo.processInfo.environment["REMOTEDEBUG_CLI"] ?? defaultCliPath
        return DWPath.isExecutableFile(candidate) ? candidate : nil
    }

    /// Infers the RemoteDebug project via `rd status` (container inside project, then name match).
    public static func inferProject(
        projectDir: String, sessionProjectName: String, rdBin: String, explicitProject: String? = nil
    ) async -> String? {
        if let explicit = explicitProject.map(jsTrim), !explicit.isEmpty { return explicit }
        let absProject = DWPath.resolve(projectDir)
        let folderName = DWPath.basename(absProject).lowercased()
        let sessionName = jsTrim(sessionProjectName).lowercased()

        guard let run = try? await ProcessRunner.run(rdBin, ["status"], timeout: 5),
              run.exitCode == 0, !run.stdout.isEmpty,
              let raw = try? DWJSON.parse(run.stdout), let rec = RawJSON.record(raw)
        else { return nil }
        let projects = (RawJSON.array(rec["projects"]) ?? []).compactMap(RawJSON.record)

        for p in projects {
            if let container = RawJSON.string(p["container"]), !container.isEmpty {
                let containerAbs = DWPath.resolve(container)
                if containerAbs == absProject || containerAbs.hasPrefix(absProject + "/") {
                    return container
                }
            }
        }
        for p in projects {
            if let name = RawJSON.string(p["name"]) {
                let lower = name.lowercased()
                if lower == folderName || lower == sessionName {
                    return RawJSON.string(p["container"]) ?? name
                }
            }
        }
        return nil
    }

    public static func buildReviewPayload(_ opts: RemoteDebugReviewOptions, rdProject: String?) -> JSONValue {
        let absProject = DWPath.resolve(opts.projectDir)
        let session = opts.session
        let title = truncateUtf8Bytes("\(session.project.name) · Round \(session.round) 디자인 시안 검토", 190)
        let summaryLines = [
            session.project.oneLiner,
            "후보 (\(session.candidates.count)): " + session.candidates.map { "\($0.name) [\($0.id)]" }.joined(separator: " · "),
            "review_url에서 실시간 2D/3D 다이얼 조정, 시안 탭 비교, 수정 요청 및 최종 확정을 바로 진행할 수 있습니다.",
            "Design Studio 앱 열기: \(opts.reviewURL)",
        ]

        var seen = Set<String>()
        var mediaIdByDraftId: [String: String] = [:]
        let invalid = JSRegex("[^a-zA-Z0-9_-]")
        let leadingUnderscore = JSRegex("^_+")
        var media: [JSONValue] = []
        for (idx, draft) in opts.drafts.prefix(16).enumerated() {
            var baseId = DraftMounting.replace(invalid, in: draft.id, with: "_")
            baseId = DraftMounting.replace(leadingUnderscore, in: baseId, with: "")
            if baseId.isEmpty { baseId = "draft_\(idx + 1)" }
            var safeId = baseId
            var suffix = 2
            while seen.contains(safeId) {
                safeId = "\(baseId)_\(suffix)"
                suffix += 1
            }
            seen.insert(safeId)
            mediaIdByDraftId[draft.id] = safeId
            var item: [String: JSONValue] = [
                "id": .string(safeId),
                "file_path": .string(draft.absPath),
                "label": .string(draft.label),
                "role": .string("primary"),
            ]
            if draft.isDirectory {
                item["entry_point"] = .string(draft.entryPoint ?? "index.html")
            }
            media.append(.object(item))
        }

        let options: [JSONValue] = session.candidates.map { c in
            var option: [String: JSONValue] = [
                "id": .string(c.id),
                "label": .string(c.name),
                "description": .string("\(c.tagline) (\(c.referenceMetaphor))"),
            ]
            if let draft = opts.drafts.first(where: { $0.candidateId == c.id }), let mediaId = mediaIdByDraftId[draft.id] {
                option["media_id"] = .string(mediaId)
            }
            return .object(option)
        }

        var payload: [String: JSONValue] = [
            "title": .string(title),
            "summary": .string(summaryLines.joined(separator: "\n")),
            "source_bot": .string("design-workbench"),
            "item_id": .string("\(session.project.slug)-round-\(session.round)"),
            "review_url": .string(opts.reviewURL),
            "option_groups": .array([
                .object([
                    "id": .string("candidate"),
                    "title": .string("디자인 방향 선택"),
                    "required": .bool(true),
                    "max_selections": .number(1),
                    "options": .array(options),
                ])
            ]),
            "callback_url": .string("http://127.0.0.1:\(opts.localPort)/api/remotedebug-callback"),
            "callback_token": .string(opts.callbackToken),
            "decision_file": .string(DWPath.join(absProject, ".design-env", "remotedebug-decision.json")),
            "notify": .string("auto"),
        ]
        if let rdProject { payload["project"] = .string(rdProject) }
        if !media.isEmpty { payload["media"] = .array(media) }
        return .object(payload)
    }

    /// Submits a review card via `rd review <tmpJson>`.
    public static func submitReview(_ opts: RemoteDebugReviewOptions) async throws -> RemoteDebugReviewSubmission {
        guard let rdBin = resolveCli(opts.rdBin) else {
            let checked = opts.rdBin ?? ProcessInfo.processInfo.environment["REMOTEDEBUG_CLI"] ?? defaultCliPath
            throw DesignWorkbenchError("RemoteDebug CLI not found or not executable (checked \(checked))")
        }
        let absProject = DWPath.resolve(opts.projectDir)
        try DWFile.mkdirp(DWPath.join(absProject, ".design-env"))

        let resolvedProject = await inferProject(
            projectDir: absProject, sessionProjectName: opts.session.project.name, rdBin: rdBin,
            explicitProject: opts.rdProject)
        let payload = buildReviewPayload(opts, rdProject: resolvedProject)

        let tmpPath = DWPath.join(NSTemporaryDirectory(), "design-workbench-rd-\(UUID().uuidString.lowercased()).json")
        defer { try? FileManager.default.removeItem(atPath: tmpPath) }
        FileManager.default.createFile(
            atPath: tmpPath, contents: Data(try DWJSON.prettyString(payload).utf8),
            attributes: [.posixPermissions: 0o600])

        let run = try await ProcessRunner.run(rdBin, ["review", tmpPath], timeout: 20)
        let rawOut = jsTrim(run.stdout)
        let rawErr = jsTrim(run.stderr)
        guard !rawOut.isEmpty else {
            throw DesignWorkbenchError("RemoteDebug CLI produced no output (exit \(run.exitCode)): \(rawErr)")
        }
        guard let raw = try? DWJSON.parse(rawOut), RawJSON.record(raw) != nil else {
            throw DesignWorkbenchError("Invalid JSON from RemoteDebug CLI (exit \(run.exitCode)): \(rawOut)")
        }
        let parsed = JSONValue(raw: raw)
        if run.exitCode != 0 || parsed["ok"] == .bool(false) {
            let errMsg = parsed["error"]?.stringValue ?? (rawErr.isEmpty ? "exit \(run.exitCode)" : rawErr)
            throw DesignWorkbenchError("RemoteDebug review submission failed: \(errMsg)")
        }

        let nested = parsed["review"]?.objectValue
        let reviewId = parsed["reviewId"]?.stringValue ?? parsed["id"]?.stringValue ?? nested?["id"]?.stringValue ?? "unknown"
        let itemId = parsed["itemId"]?.stringValue ?? nested?["itemId"]?.stringValue
            ?? payload["item_id"]?.stringValue ?? ""
        return RemoteDebugReviewSubmission(
            reviewId: reviewId,
            itemId: itemId,
            revision: parsed["revision"]?.numberValue ?? nested?["revision"]?.numberValue,
            project: resolvedProject,
            waitCommand: parsed["waitCommand"]?.stringValue,
            deliveryGuidance: parsed["deliveryGuidance"]?.stringValue,
            rawResponse: parsed)
    }
}
#endif

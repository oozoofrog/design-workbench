#if os(macOS)
import CryptoKit
import Darwin
import Dispatch
import Foundation

/// Pure file-based project catalog stored atomically with `0600` permissions at
/// `~/Library/Application Support/design-workbench/projects.json` (zero loopback HTTP servers).
public enum ProjectCatalogStore {
    public static func defaultHubStateDir() -> String {
        if let override = ProcessInfo.processInfo.environment["DESIGN_WORKBENCH_HUB_DIR"].map(jsTrim),
           !override.isEmpty {
            return DWPath.resolve(override)
        }
        return DWPath.join(DWPath.homeDirectory(), "Library", "Application Support", "design-workbench")
    }

    public static func computeProjectId(_ projectDir: String) -> String {
        let abs = DWPath.resolve(projectDir)
        let canonical = DWPath.realpath(abs) ?? abs
        let digest = SHA256.hash(data: Data(canonical.utf8))
        return "p_" + digest.prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    public static func sessionDeepLink(projectId: String) -> String {
        "design-workbench://session?project=\(projectId)"
    }

    public static func readCatalog(stateDir: String? = nil) -> [PersistedHubProjectEntry] {
        let root = stateDir.map { DWPath.resolve($0) } ?? defaultHubStateDir()
        let file = DWPath.join(root, "projects.json")
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: file)),
              let rawArray = try? JSONSerialization.jsonObject(with: data) as? [Any] else {
            return []
        }
        return rawArray.compactMap { item in
            guard let itemData = try? JSONSerialization.data(withJSONObject: item) else { return nil }
            return try? JSONDecoder().decode(PersistedHubProjectEntry.self, from: itemData)
        }
    }

    /// Upserts a project into `projects.json` atomically (`0600`), preserving foreign entries.
    @discardableResult
    public static func registerProject(
        projectDir: String,
        draftPaths: [String] = [],
        stateDir: String? = nil,
        cliBinPath: String? = nil,
        statusOverride: ReviewStatus? = nil,
        strict: Bool = false
    ) throws -> PersistedHubProjectEntry? {
        let abs = DWPath.resolve(projectDir)
        let canonical = DWPath.realpath(abs) ?? abs
        let sessionPath = DWPath.join(canonical, ".design-env", "session.json")

        guard DWPath.exists(sessionPath) else {
            if strict {
                throw DesignWorkbenchError("Missing \(sessionPath). Run `design-workbench init --project <dir>` first.")
            }
            return nil
        }

        let session: SessionSpec
        switch try SchemaValidator.load(sessionPath, validator: SchemaValidator.validateSessionSpec) {
        case .success(let spec):
            session = spec
        case .failure(let failure):
            if strict {
                throw DesignWorkbenchError("Invalid \(sessionPath):\n\(failure.description)")
            }
            return nil
        }

        let draftCount: Int
        if strict {
            let mounted = try DraftMounting.resolveMountedDrafts(
                projectDir: canonical,
                sessionDrafts: session.drafts,
                cliDraftArgs: draftPaths.isEmpty ? nil : draftPaths
            )
            draftCount = mounted.count
        } else {
            let mounted = try? DraftMounting.resolveMountedDrafts(
                projectDir: canonical,
                sessionDrafts: session.drafts,
                cliDraftArgs: draftPaths.isEmpty ? nil : draftPaths
            )
            draftCount = mounted?.count ?? (session.drafts?.count ?? 0)
        }

        let resolvedStatus = statusOverride ?? inferReviewStatus(projectDir: canonical)
        let hasCanvas = DWPath.exists(DWPath.join(canonical, ".design-env", "canvas.json"))
        let projectId = computeProjectId(canonical)
        let entry = PersistedHubProjectEntry(
            projectId: projectId,
            projectName: session.project.name,
            projectSlug: session.project.slug,
            projectDir: canonical,
            round: session.round,
            status: resolvedStatus,
            draftCount: draftCount,
            hasCanvas: hasCanvas,
            updatedAt: isoTimestamp(),
            cliBinPath: cliBinPath
        )

        let root = stateDir.map { DWPath.resolve($0) } ?? defaultHubStateDir()
        try ensureSecureDirectory(root)

        let catalogPath = DWPath.join(root, "projects.json")
        var rawItems: [[String: Any]] = []
        if let existingData = try? Data(contentsOf: URL(fileURLWithPath: catalogPath)),
           let parsed = try? JSONSerialization.jsonObject(with: existingData) as? [[String: Any]] {
            rawItems = parsed
        }

        var merged = rawItems.filter { item in
            let id = item["projectId"] as? String
            let dir = item["projectDir"] as? String
            return id != projectId && dir != canonical
        }

        let encodedData = try DWJSON.compactEncoder().encode(entry)
        if var encodedDict = try JSONSerialization.jsonObject(with: encodedData) as? [String: Any] {
            if let prev = rawItems.first(where: { ($0["projectId"] as? String) == projectId || ($0["projectDir"] as? String) == canonical }) {
                if encodedDict["cliBinPath"] == nil, let prevCli = prev["cliBinPath"] {
                    encodedDict["cliBinPath"] = prevCli
                }
            }
            merged.insert(encodedDict, at: 0)
        }

        merged.sort { lhs, rhs in
            let lu = lhs["updatedAt"] as? String ?? ""
            let ru = rhs["updatedAt"] as? String ?? ""
            return lu > ru
        }

        let outData = try JSONSerialization.data(withJSONObject: merged, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        var finalData = outData
        finalData.append(0x0A)
        try writeAtomicSecureFile(at: catalogPath, data: finalData, stateRoot: root)
        return entry
    }

    public static func resolveSelfCliPath() -> String? {
        guard let arg0 = CommandLine.arguments.first, !arg0.isEmpty else { return nil }
        if arg0.contains("/") {
            return DWPath.realpath(DWPath.resolve(arg0)) ?? DWPath.resolve(arg0)
        }
        return nil
    }

    private static func inferReviewStatus(projectDir: String) -> ReviewStatus {
        let envDir = DWPath.join(projectDir, ".design-env")
        let decisionsPath = DWPath.join(envDir, "decisions.json")
        if DWPath.exists(decisionsPath) {
            return .finalized
        }
        let feedbackPath = DWPath.join(envDir, "feedback.json")
        if let data = try? Data(contentsOf: URL(fileURLWithPath: feedbackPath)),
           let fb = try? JSONDecoder().decode(FeedbackSpec.self, from: data) {
            switch fb.decision {
            case .reject: return .rejected
            case .hold: return .held
            case .revise, .none: return .feedbackReceived
            }
        }
        let rsPath = DWPath.join(envDir, "review-session.json")
        if let data = try? Data(contentsOf: URL(fileURLWithPath: rsPath)),
           let rs = try? JSONDecoder().decode(ReviewStatusSnapshot.self, from: data) {
            return rs.status
        }
        return .pending
    }

    private static func ensureSecureDirectory(_ path: String) throws {
        try FileManager.default.createDirectory(
            atPath: path,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path)
    }

    private static func writeAtomicSecureFile(at targetPath: String, data: Data, stateRoot: String) throws {
        let targetURL = URL(fileURLWithPath: targetPath)
        let tempPath = DWPath.join(stateRoot, ".\(DWPath.basename(targetPath)).\(UUID().uuidString).tmp")
        let tempURL = URL(fileURLWithPath: tempPath)
        guard FileManager.default.createFile(atPath: tempPath, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw DesignWorkbenchError("Failed to create temporary catalog file at \(tempPath)")
        }
        do {
            _ = try FileManager.default.replaceItemAt(targetURL, withItemAt: tempURL)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: targetPath)
        } catch {
            try? FileManager.default.removeItem(atPath: tempPath)
            throw error
        }
    }
}

/// Watches `.design-env/` on disk for decisions (`decisions.json`) or feedback (`feedback.json`)
/// without running any localhost HTTP listener.
public enum ProjectDecisionWatcher {
    public enum DecisionWaitResult: Sendable, Equatable {
        case decided(status: ReviewStatus, decision: String, filePath: String)
        case timedOut
    }

    public static func waitForDecision(
        projectDir: String,
        timeout: Duration? = nil,
        pollInterval: Duration = .milliseconds(350),
        onArmed: (@Sendable () -> Void)? = nil
    ) async throws -> DecisionWaitResult {
        let abs = DWPath.resolve(projectDir)
        let envDir = DWPath.join(abs, ".design-env")
        guard DWPath.isDirectory(envDir) else {
            throw DesignWorkbenchError("Missing \(envDir). Run `design-workbench init --project <dir>` first.")
        }

        let decisionsPath = DWPath.join(envDir, "decisions.json")
        let feedbackPath = DWPath.join(envDir, "feedback.json")
        let initialDecisionsSig = DWPath.modificationSignature(decisionsPath)
        let initialDecisionsHash = fileSHA256(decisionsPath)
        let initialFeedbackSig = DWPath.modificationSignature(feedbackPath)
        let initialFeedbackHash = fileSHA256(feedbackPath)

        let dirMonitor = DirectoryWatcher(path: envDir)
        onArmed?()
        let clock = ContinuousClock()
        let deadline = timeout.map { clock.now + $0 }

        while !Task.isCancelled {
            if let outcome = checkChangedOutcome(
                decisionsPath: decisionsPath,
                initialDecisionsSig: initialDecisionsSig,
                initialDecisionsHash: initialDecisionsHash,
                feedbackPath: feedbackPath,
                initialFeedbackSig: initialFeedbackSig,
                initialFeedbackHash: initialFeedbackHash
            ) {
                return outcome
            }

            if let deadline, clock.now >= deadline {
                return .timedOut
            }

            let step: Duration
            if let deadline {
                let remaining = deadline - clock.now
                step = remaining < pollInterval ? max(.milliseconds(20), remaining) : pollInterval
            } else {
                step = pollInterval
            }
            await dirMonitor.waitForEventOrSleep(timeout: step)
        }
        return .timedOut
    }

    private static func checkChangedOutcome(
        decisionsPath: String,
        initialDecisionsSig: String?,
        initialDecisionsHash: String?,
        feedbackPath: String,
        initialFeedbackSig: String?,
        initialFeedbackHash: String?
    ) -> DecisionWaitResult? {
        let curDecisionsSig = DWPath.modificationSignature(decisionsPath)
        if curDecisionsSig != nil,
           curDecisionsSig != initialDecisionsSig || fileSHA256(decisionsPath) != initialDecisionsHash,
           case .success = (try? SchemaValidator.load(decisionsPath, validator: SchemaValidator.validateDecisionsSpec)) {
            return .decided(status: .finalized, decision: "approve", filePath: decisionsPath)
        }

        let curFeedbackSig = DWPath.modificationSignature(feedbackPath)
        if curFeedbackSig != nil,
           curFeedbackSig != initialFeedbackSig || fileSHA256(feedbackPath) != initialFeedbackHash,
           let data = try? Data(contentsOf: URL(fileURLWithPath: feedbackPath)),
           let fb = try? JSONDecoder().decode(FeedbackSpec.self, from: data) {
            switch fb.decision {
            case .hold:
                return nil
            case .reject:
                return .decided(status: .rejected, decision: "reject", filePath: feedbackPath)
            case .revise, .none:
                return .decided(status: .feedbackReceived, decision: "revise", filePath: feedbackPath)
            }
        }

        return nil
    }

    private static func fileSHA256(_ path: String) -> String? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return nil }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

private final class DirectoryWatcher: @unchecked Sendable {
    private let fd: Int32
    private var source: DispatchSourceFileSystemObject?
    private let semaphore = DispatchSemaphore(value: 0)
    private let queue = DispatchQueue(label: "design-workbench.dir-watcher")

    init(path: String) {
        self.fd = Darwin.open(path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .extend, .attrib],
            queue: queue
        )
        src.setEventHandler { [weak self] in
            self?.semaphore.signal()
        }
        src.setCancelHandler { [fd = self.fd] in
            Darwin.close(fd)
        }
        src.resume()
        self.source = src
    }

    deinit {
        source?.cancel()
    }

    func waitForEventOrSleep(timeout: Duration) async {
        let nanos = max(1_000_000, Int64(timeout.components.seconds) * 1_000_000_000 + Int64(timeout.components.attoseconds / 1_000_000_000))
        let sem = semaphore
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async {
                _ = sem.wait(timeout: .now() + .nanoseconds(Int(clamping: nanos)))
                cont.resume()
            }
        }
    }
}
#endif

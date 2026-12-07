import Foundation

public struct SyncCheckResult: Codable, Sendable, Equatable {
    public var ok: Bool
    public var message: String
    public var details: [String]?

    public init(ok: Bool, message: String, details: [String]? = nil) {
        self.ok = ok
        self.message = message
        self.details = details
    }
}

/// `DESIGN.md` ↔ `.design-env/tokens.json` drift check (`src/lint/sync-check.ts`).
public enum SyncChecker {
    public static func checkDesignSync(projectDir: String) -> SyncCheckResult {
        let absProject = DWPath.resolve(projectDir)
        let envDir = DWPath.join(absProject, ".design-env")
        let tokensPath = DWPath.join(envDir, "tokens.json")
        let tokens3dPath = DWPath.join(envDir, "tokens.3d.json")
        let designMdPath = DWPath.join(absProject, "DESIGN.md")

        guard DWPath.exists(tokensPath) else {
            return SyncCheckResult(
                ok: false, message: "Missing .design-env/tokens.json",
                details: ["Run `design-workbench compile` after locking decisions."])
        }
        guard DWPath.exists(designMdPath) else {
            return SyncCheckResult(
                ok: false, message: "Missing DESIGN.md at project root",
                details: ["Run `design-workbench compile` to generate DESIGN.md."])
        }

        let rawTokens: Any
        do {
            rawTokens = try DWJSON.parse(Data(contentsOf: URL(fileURLWithPath: tokensPath)))
        } catch {
            return SyncCheckResult(
                ok: false, message: "Failed to parse .design-env/tokens.json", details: [String(describing: error)])
        }
        let tokens: DtcgTokens
        switch SchemaValidator.validateDtcgTokens(rawTokens) {
        case .success(let v): tokens = v
        case .failure(let f):
            return SyncCheckResult(
                ok: false, message: ".design-env/tokens.json failed schema validation", details: f.errors)
        }

        var tokens3d: Tokens3D?
        if DWPath.exists(tokens3dPath) {
            let raw3d: Any
            do {
                raw3d = try DWJSON.parse(Data(contentsOf: URL(fileURLWithPath: tokens3dPath)))
            } catch {
                return SyncCheckResult(
                    ok: false, message: "Failed to parse .design-env/tokens.3d.json",
                    details: [String(describing: error)])
            }
            switch SchemaValidator.validateTokens3D(raw3d) {
            case .success(let v): tokens3d = v
            case .failure(let f):
                return SyncCheckResult(
                    ok: false, message: ".design-env/tokens.3d.json failed schema validation", details: f.errors)
            }
        }

        let designMd = (try? DWFile.readText(designMdPath)) ?? ""
        guard let range = EmitDocs.tokenBlockRange(in: designMd) else {
            return SyncCheckResult(
                ok: false,
                message: "DESIGN.md is missing valid token sync markers (design-workbench:tokens:start/end)",
                details: ["Re-run `design-workbench compile` to restore the deterministic token block."])
        }

        let actualBlock = (designMd as NSString).substring(with: NSRange(location: range.start, length: range.end - range.start))
        let expectedBlock = EmitDocs.designTokenBlock(tokens, tokens3d)

        if actualBlock != expectedBlock {
            let actualLines = actualBlock.components(separatedBy: "\n")
            let expectedLines = expectedBlock.components(separatedBy: "\n")
            var diffs: [String] = []
            let maxLen = max(actualLines.count, expectedLines.count)
            var i = 0
            while i < maxLen && diffs.count < 6 {
                let a = i < actualLines.count ? actualLines[i] : nil
                let e = i < expectedLines.count ? expectedLines[i] : nil
                if a != e {
                    diffs.append(
                        "Line +\(i + 1): expected \(jsStringLiteral(e ?? "<EOF>")) but found \(jsStringLiteral(a ?? "<EOF>"))")
                }
                i += 1
            }
            return SyncCheckResult(
                ok: false,
                message: "DESIGN.md token block drifted from .design-env/tokens.json" + (tokens3d != nil ? " / tokens.3d.json" : ""),
                details: diffs + ["Run `design-workbench compile` to re-sync DESIGN.md."])
        }

        return SyncCheckResult(
            ok: true,
            message: "DESIGN.md is in sync with .design-env/tokens.json"
                + (tokens3d != nil ? " and .design-env/tokens.3d.json" : "") + ".")
    }
}

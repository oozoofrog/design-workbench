import Foundation
import Testing
@testable import DesignWorkbenchCore

@Suite("Draft mounting + sandboxed asset resolution")
struct DraftTests {
    @Test("session.drafts validation, path/symlink escape rejection, label=path bundles")
    func containment() throws {
        let dir = try Fixtures.initProject("dw-draft-sandbox-")
        let outside = try TempDir("dw-outside-")
        let session = try Fixtures.exampleSession()
        try dir.write("docs/design/ipad-draft.html", "<!doctype html><h1>Draft</h1>")

        var valid = session
        valid.drafts = [SessionDraftSpec(
            id: "ipad-draft", label: "iPad Draft", path: "docs/design/ipad-draft.html", candidateId: session.candidates[0].id)]
        #expect(SchemaValidator.validate(valid).isOK)

        var escaping = valid
        escaping.drafts?[0].path = "../secret.html"
        #expect(!SchemaValidator.validate(escaping).isOK)
        var absolute = valid
        absolute.drafts?[0].path = "/etc/passwd"
        #expect(!SchemaValidator.validate(absolute).isOK)

        try outside.write("secret.html", "<h1>Secret</h1>")
        #expect {
            _ = try DraftMounting.resolveMountedDrafts(projectDir: dir.path, sessionDrafts: nil, cliDraftArgs: [outside.file("secret.html")])
        } throws: { "\($0)".lowercased().contains("escapes project directory") }

        try FileManager.default.createSymbolicLink(
            atPath: dir.file("docs/design/escape-link.html"), withDestinationPath: outside.file("secret.html"))
        #expect {
            _ = try DraftMounting.resolveMountedDrafts(projectDir: dir.path, sessionDrafts: nil, cliDraftArgs: ["docs/design/escape-link.html"])
        } throws: { "\($0)".lowercased().contains("escapes project directory") }

        try dir.write("docs/bundle/index.html", "<h1>Bundle</h1>")
        try dir.write("docs/bundle/app.js", "console.log(1);")
        let mounted = try DraftMounting.resolveMountedDrafts(
            projectDir: dir.path, sessionDrafts: valid.drafts, cliDraftArgs: ["Interactive Bundle=docs/bundle"])
        #expect(mounted.count == 2)
        #expect(mounted[0].id == "ipad-draft")
        #expect(mounted[1].label == "Interactive Bundle")
        #expect(mounted[1].isDirectory)
        #expect(mounted[0].info.url == "/drafts/ipad-draft")

        // Duplicate CLI path re-labels instead of double-mounting.
        let dup = try DraftMounting.resolveMountedDrafts(
            projectDir: dir.path, sessionDrafts: valid.drafts, cliDraftArgs: ["Renamed=docs/design/ipad-draft.html"])
        #expect(dup.count == 1)
        #expect(dup[0].label == "Renamed")
    }

    @Test("asset requests: 302 bundle redirect, file serving, traversal 403, symlink 403, unknown 404")
    func assetResolution() throws {
        let dir = try Fixtures.initProject("dw-draft-assets-")
        let outside = try TempDir("dw-outside-assets-")
        try outside.write("secret.txt", "top secret")
        try dir.write("docs/bundle/index.html", "<h1>Bundle</h1>")
        try dir.write("docs/bundle/app.js", "console.log(1);")
        try dir.write("docs/single.html", "<h1>Single</h1>")
        try FileManager.default.createSymbolicLink(
            atPath: dir.file("docs/bundle/leak.txt"), withDestinationPath: outside.file("secret.txt"))
        let drafts = try DraftMounting.resolveMountedDrafts(
            projectDir: dir.path, sessionDrafts: nil, cliDraftArgs: ["Bundle=docs/bundle", "docs/single.html"])
        let bundleId = try #require(drafts.first { $0.isDirectory }?.id)
        let singleId = try #require(drafts.first { !$0.isDirectory }?.id)

        #expect(DraftMounting.resolveDraftAssetRequest(rawUrlPath: "/drafts/\(bundleId)", rawSearch: "?v=1", drafts: drafts)
            == .redirect(location: "/drafts/\(bundleId)/?v=1"))
        guard case .file(let indexPath, let indexType) = DraftMounting.resolveDraftAssetRequest(
            rawUrlPath: "/drafts/\(bundleId)/", rawSearch: "", drafts: drafts) else {
            Issue.record("expected index.html")
            return
        }
        #expect(indexPath.hasSuffix("docs/bundle/index.html"))
        #expect(indexType == "text/html; charset=utf-8")
        guard case .file(_, let jsType) = DraftMounting.resolveDraftAssetRequest(
            rawUrlPath: "/drafts/\(bundleId)/app.js", rawSearch: "", drafts: drafts) else {
            Issue.record("expected app.js")
            return
        }
        #expect(jsType == "text/javascript; charset=utf-8")
        guard case .file(let singlePath, _) = DraftMounting.resolveDraftAssetRequest(
            rawUrlPath: "/drafts/\(singleId)", rawSearch: "", drafts: drafts) else {
            Issue.record("expected single file")
            return
        }
        #expect(singlePath.hasSuffix("docs/single.html"))

        func status(_ path: String) -> Int? {
            if case .error(let code, _) = DraftMounting.resolveDraftAssetRequest(rawUrlPath: path, rawSearch: "", drafts: drafts) {
                return code
            }
            return nil
        }
        #expect(status("/drafts/\(bundleId)/leak.txt") == 403)
        #expect(status("/drafts/\(bundleId)/../../.design-env/session.json") == 403)
        #expect(status("/drafts/\(bundleId)/%2e%2e/secret") == 403)
        #expect(status("/drafts/\(bundleId)/a%5cb") == 403)
        #expect(status("/drafts/\(bundleId)/missing.css") == 404)
        #expect(status("/drafts/nope/index.html") == 404)
        #expect(status("/drafts/\(singleId)/other.html") == 404)
    }

    @Test("mime types and encodeURIComponent parity")
    func helpers() {
        #expect(DraftMounting.mimeType(for: "a/b.SVG") == "image/svg+xml")
        #expect(DraftMounting.mimeType(for: "a/b.bin") == "application/octet-stream")
        #expect(DraftMounting.encodeURIComponent("a b/c?d") == "a%20b%2Fc%3Fd")
        #expect(DraftMounting.encodeURIComponent("p_abc-1.2~x!*'()") == "p_abc-1.2~x!*'()")
    }
}

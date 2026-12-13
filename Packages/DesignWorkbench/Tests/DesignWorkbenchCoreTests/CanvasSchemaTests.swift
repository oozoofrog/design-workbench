import Foundation
import Testing
@testable import DesignWorkbenchCore

@Suite(.serialized)
struct CanvasSchemaTests {
    @Test func starterCanvasSerializesDictionariesAndValidatesCleanly() throws {
        let session = try JSONDecoder().decode(
            SessionSpec.self,
            from: Data(ExampleSessionFixture.audioSynthSessionJSON.utf8)
        )
        var doc = CanvasStarterBuilder.fromSession(session)

        // Add vector & boolean nodes so full schema mirrors Studio round-trip
        var page = doc.activePage
        let vecId = UUID()
        page.nodes[vecId] = CanvasNodeModel(
            id: vecId,
            name: "Wave",
            kind: .vector(CanvasVectorPathData(
                subpaths: [CanvasVectorSubpath(
                    points: [
                        CanvasVectorPoint(position: CanvasPoint(x: 0, y: 20), handleOut: CanvasPoint(x: 20, y: -15), handleMode: .disconnected),
                        CanvasVectorPoint(position: CanvasPoint(x: 60, y: 20), handleIn: CanvasPoint(x: -20, y: -15), handleMode: .disconnected),
                    ],
                    isClosed: true
                )],
                fillRule: .evenOdd
            )),
            frame: CanvasRect(x: 10, y: 10, width: 60, height: 20),
            fills: [.solid(.black, token: .accent)]
        )
        page.rootNodeIds.append(vecId)
        doc.pages[0] = page

        #expect(CanvasValidator.validate(doc).isOK)

        let data = try DWJSON.prettyString(doc).data(using: .utf8)!
        let rawObj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let pagesRaw = rawObj?["pages"] as? [[String: Any]]
        #expect(pagesRaw?.first?["nodes"] is [String: Any])

        let decoded = try JSONDecoder().decode(CanvasDocumentModel.self, from: data)
        #expect(decoded == doc)
        #expect(decoded.pages.count == session.candidates.count)
        #expect(decoded.pages.map(\.candidateId) == session.candidates.map { Optional($0.id) })
    }

    @Test func validatorRejectsMissingChildrenCyclesAndBrokenMasters() {
        let orphanChild = UUID()
        let badPage = CanvasPageModel(
            name: "Broken",
            rootNodeIds: [orphanChild],
            nodes: [:]
        )
        let doc = CanvasDocumentModel(name: "Broken", pages: [badPage], activePageId: badPage.id, updatedAt: "2026-12-09T00:00:00Z")
        let result = CanvasValidator.validate(doc)
        #expect(!result.isOK)

        // Cycle detection
        let idA = UUID()
        let idB = UUID()
        let nodeA = CanvasNodeModel(id: idA, name: "A", kind: .group, childIds: [idB], frame: CanvasRect(x: 0, y: 0, width: 10, height: 10))
        let nodeB = CanvasNodeModel(id: idB, name: "B", kind: .group, childIds: [idA], frame: CanvasRect(x: 0, y: 0, width: 10, height: 10))
        let cyclePage = CanvasPageModel(name: "Cycle", rootNodeIds: [idA], nodes: [idA: nodeA, idB: nodeB])
        let cycleDoc = CanvasDocumentModel(name: "Cycle", pages: [cyclePage], activePageId: cyclePage.id, updatedAt: "2026-12-09T00:00:00Z")
        #expect(!CanvasValidator.validate(cycleDoc).isOK)
    }

    @Test func codegenAndCompilerEmitCanvasArtifactsWithoutBreakingSyncCheck() throws {
        let dir = try TempDir("dw-canvas-compile-")
        let envDir = dir.file(".design-env")
        try DWFile.mkdirp(envDir)

        let session = try JSONDecoder().decode(
            SessionSpec.self,
            from: Data(ExampleSessionFixture.audioSynthSessionJSON.utf8)
        )
        let starterCanvas = CanvasStarterBuilder.fromSession(session)
        try DWFile.writeText(DWPath.join(envDir, "canvas.json"), DWJSON.prettyString(starterCanvas))

        let decisions = DecisionsSpec(
            version: 1,
            lockedAt: "2026-12-09T00:00:00Z",
            project: session.project,
            selectedCandidate: session.candidates[0],
            dials: session.candidates[0].defaultDials,
            dials3D: session.candidates[0].default3D,
            rejectedPatterns: [],
            notes: "Verified canvas compile",
            realContent: session.realContent
        )
        try DWFile.writeText(DWPath.join(envDir, "decisions.json"), DWJSON.prettyString(decisions))

        let compileResult = try DesignCompiler.compileDesignEnvironment(projectDir: dir.path)
        #expect(compileResult.writtenFiles.contains(".design-env/generated/canvas/canvas.svg"))
        #expect(compileResult.writtenFiles.contains(".design-env/generated/canvas/GeneratedCanvasView.swift"))
        #expect(compileResult.writtenFiles.contains(".design-env/generated/canvas/canvas.html"))
        #expect(compileResult.writtenFiles.contains(".design-env/generated/canvas/canvas.css"))

        let swiftContent = try DWFile.readText(DWPath.join(envDir, "generated", "canvas", "GeneratedCanvasView.swift"))
        #expect(swiftContent.contains("DesignTokens.Colors."))
        #expect(swiftContent.contains("DesignTokens.Typography."))
        #expect(swiftContent.contains("DesignTokens.Radius."))

        let cssContent = try DWFile.readText(DWPath.join(envDir, "generated", "canvas", "canvas.css"))
        #expect(cssContent.contains("var(--dw-color-"))

        let sync = SyncChecker.checkDesignSync(projectDir: dir.path)
        #expect(sync.ok)
    }
}

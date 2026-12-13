import Foundation
import Testing
@testable import DesignWorkbenchCore

@Suite("Schema + fixture parity")
struct SchemaTests {
    @Test("bundled example fixture is byte-identical to examples/audio-synth-session.json")
    func fixtureParity() throws {
        let onDisk = try Data(contentsOf: URL(fileURLWithPath: RepoPaths.exampleSessionPath))
        #expect(onDisk.count == 11239)
        #expect(Data(ExampleSessionFixture.audioSynthSessionJSON.utf8) == onDisk)
    }

    @Test("example multi-platform session passes validation and decodes typed")
    func exampleValidates() throws {
        let raw = try DWJSON.parse(ExampleSessionFixture.audioSynthSessionJSON)
        #expect(SchemaValidator.sessionErrors(raw).isEmpty)
        let session = try #require(SchemaValidator.validateSessionSpec(raw).value)
        #expect(session.project.slug == "harmonic-field")
        #expect(session.candidates.count >= 2)
        #expect(session.candidates[0].default3D != nil)
        #expect(SchemaValidator.validate(session).isOK)
    }

    @Test("invalid session cases are rejected with schema.ts messages")
    func invalidSessions() throws {
        var oneCandidate = try Fixtures.exampleRaw()
        oneCandidate["candidates"] = [try #require((oneCandidate["candidates"] as? [Any])?.first)]
        let e1 = SchemaValidator.sessionErrors(oneCandidate)
        #expect(e1.contains { $0.contains("2 or 3") })

        var missing3d = try Fixtures.exampleRaw()
        var cands = try #require(missing3d["candidates"] as? [[String: Any]])
        cands[0].removeValue(forKey: "default3D")
        missing3d["candidates"] = cands
        #expect(SchemaValidator.sessionErrors(missing3d).contains { $0.contains("default3D") })

        var badHex = try Fixtures.exampleRaw()
        var cands2 = try #require(badHex["candidates"] as? [[String: Any]])
        var palette = try #require(cands2[0]["palette"] as? [String: Any])
        var light = try #require(palette["light"] as? [String: Any])
        light["accent"] = "not-a-hex"
        palette["light"] = light
        cands2[0]["palette"] = palette
        badHex["candidates"] = cands2
        #expect(SchemaValidator.sessionErrors(badHex).contains { $0.contains("#RRGGBB") })

        // JS typeof parity: booleans are not numbers.
        var boolRound = try Fixtures.exampleRaw()
        boolRound["round"] = true
        #expect(!SchemaValidator.sessionErrors(boolRound).isEmpty)
        #expect(SchemaValidator.validateSessionSpec(NSNull()).errors.count >= 1)
    }

    @Test("decisions, DTCG tokens, 3D tokens and allowlist validate and reject violations")
    func decisionsAndTokens() throws {
        let session = try Fixtures.exampleSession()
        let decisions = Fixtures.decisions(session, notes: "Keep it crisp.")
        #expect(SchemaValidator.validate(decisions).isOK)

        let tokens = TokenResolver.resolveDtcgTokens(decisions)
        #expect(SchemaValidator.validate(tokens).isOK)

        let tokens3d = try #require(TokenResolver.resolveTokens3D(decisions))
        #expect(SchemaValidator.validate(tokens3d).isOK)
        #expect(tokens3d.lighting.maxShadowCastingLights.value == 1)
        let encoded3d = try DWJSON.prettyString(tokens3d)
        #expect(encoded3d.contains("\"$value\" : 1\n") || encoded3d.contains("\"$value\" : 1,"))

        var invalid3d = tokens3d
        invalid3d.lighting.maxShadowCastingLights.value = 4
        let r3d = SchemaValidator.validate(invalid3d)
        #expect(!r3d.isOK)
        #expect(r3d.errors.contains { $0.contains("<= 2") })

        var invalidTokens = tokens
        invalidTokens.color.light.accent.value = "blue"
        #expect(!SchemaValidator.validate(invalidTokens).isOK)

        let validAllow: [String: Any] = [
            "version": 1,
            "entries": [["ruleId": "web-raw-hex", "path": "src/legacy.css", "reason": "Legacy chart palette"]],
        ]
        #expect(SchemaValidator.validateAllowlistSpec(validAllow).isOK)
        let invalidAllow: [String: Any] = ["version": 1, "entries": [["ruleId": "web-raw-hex", "path": "", "reason": ""]]]
        #expect(!SchemaValidator.validateAllowlistSpec(invalidAllow).isOK)
    }

    @Test("legacy cloudflared/lan/swiftail transports decode as .local; hub round-trips")
    func legacyTransportDecode() throws {
        for legacy in ["cloudflared", "lan", "swiftail", "local"] {
            let decoded = try DWJSON.decode(ReviewTransport.self, from: Data("\"\(legacy)\"".utf8))
            #expect(decoded == .local)
        }
        #expect(try DWJSON.decode(ReviewTransport.self, from: Data("\"hub\"".utf8)) == .hub)
        #expect(throws: (any Error).self) { try DWJSON.decode(ReviewTransport.self, from: Data("\"carrier-pigeon\"".utf8)) }

        let legacyStatus = """
        {"version":1,"status":"pending","round":2,"projectSlug":"harmonic-field","transport":"cloudflared",
         "startedAt":"2026-12-07T00:00:00.000Z","expiresAt":null,"closedAt":null,"drafts":[],"remotedebug":null,"lastEvent":null}
        """
        let snap = try DWJSON.decode(ReviewStatusSnapshot.self, from: Data(legacyStatus.utf8))
        #expect(snap.transport == .local)
        #expect(snap.round == 2)
        let reencoded = try jsonObject(DWJSON.prettyString(snap))
        #expect(reencoded["transport"] as? String == "local")
        #expect(reencoded["closedAt"] is NSNull)
        #expect(reencoded["lastEvent"] is NSNull)
    }

    @Test("Hub catalog entry carries cliBinPath and tolerates older entries without it")
    func persistedEntryCodable() throws {
        let entry = PersistedHubProjectEntry(
            projectId: "p_0123456789ab", projectName: "X", projectSlug: "x", projectDir: "/tmp/x", round: 1,
            status: .pending, draftCount: 0, updatedAt: "2026-12-07T00:00:00.000Z", cliBinPath: "/usr/local/bin/design-workbench")
        let obj = try jsonObject(DWJSON.prettyString(entry))
        #expect(obj["cliBinPath"] as? String == "/usr/local/bin/design-workbench")
        let old = #"{"projectId":"p_1","projectName":"Y","projectSlug":"y","projectDir":"/y","round":3,"status":"held","draftCount":2,"updatedAt":"t"}"#
        let decoded = try DWJSON.decode(PersistedHubProjectEntry.self, from: Data(old.utf8))
        #expect(decoded.cliBinPath == nil)
        #expect(decoded.status == .held)
    }

    @Test("JS parity helpers: cleanNumber, jsRound, deterministic encoder")
    func parityHelpers() throws {
        #expect(cleanNumber(14) == "14")
        #expect(cleanNumber(1.2) == "1.2")
        #expect(cleanNumber(-0.5) == "-0.5")
        #expect(jsRound(2.5) == 3)
        #expect(jsRound(-2.5) == -2)
        let text = try DWJSON.prettyString(["b": "x/y", "a": "1"])
        #expect(text == "{\n  \"a\" : \"1\",\n  \"b\" : \"x/y\"\n}\n")
    }

    @Test("starter session is valid and uses a slugified folder name")
    func starterSession() throws {
        let starter = ExampleSessionFixture.buildStarterSession(projectDir: "/tmp/My Cool App!!")
        #expect(starter.project.slug == "my-cool-app")
        #expect(starter.project.name == "My Cool App!!")
        #expect(starter.candidates.count == 2)
        #expect(starter.candidates[0].layoutProfile != nil)
        #expect(starter.candidates[1].layoutProfile != nil)
        #expect(starter.candidates[0].layoutProfile?.sharesArchetype(with: starter.candidates[1].layoutProfile!) == false)
        #expect(SchemaValidator.validate(starter).isOK)
        #expect(ExampleSessionFixture.toSlug("한글만") == "my-product")
    }

    @Test("round 1 rejects palette-only swaps, duplicate layoutProfile archetypes, and identical 3D axes; round 2 relaxes to advisory")
    func structuralDiversityGates() throws {
        // 1) Palette-only swap (even with maximal warmth & motion divergence) MUST fail in round 1
        var raw = try Fixtures.exampleRaw()
        var project = try #require(raw["project"] as? [String: Any])
        project["platforms"] = ["web", "apple"]
        raw["project"] = project
        let cands = try #require(raw["candidates"] as? [[String: Any]])
        var first = cands[0]
        first.removeValue(forKey: "default3D")
        first["defaultDials"] = ["density": 50, "warmth": 10, "borderClarity": 50, "roundness": 50, "motion": 10]
        var second = first
        second["id"] = "palette-clone"
        second["name"] = "Palette Clone"
        // Change only palette accent, warmth, and motion — spatialDialL1 = 0, identical typography
        var pal = try #require(second["palette"] as? [String: Any])
        var light = try #require(pal["light"] as? [String: Any])
        light["accent"] = "#0B7A75"
        pal["light"] = light
        second["palette"] = pal
        second["defaultDials"] = ["density": 50, "warmth": 95, "borderClarity": 50, "roundness": 50, "motion": 95]
        raw["candidates"] = [first, second]

        let r1Errors = SchemaValidator.sessionErrors(raw)
        #expect(r1Errors.contains { $0.contains("palette-only swap") })

        // 2) Round 2 allows palette refinement with 0 hard errors while emitting an advisory
        raw["round"] = 2
        #expect(SchemaValidator.sessionErrors(raw).isEmpty)
        let r2Advisories = SchemaValidator.sessionAdvisories(raw)
        #expect(r2Advisories.contains { $0.contains("Round 2 advisory") })

        // 3) Duplicate layoutProfile archetype MUST fail in round 1 even if dials/typography differ
        raw["round"] = 1
        let sameProfile: [String: Any] = [
            "navigation": "sidebar-rail",
            "surfaceTreatment": "hairline-grid",
            "contentLayout": "dense-table",
            "viewportFocus": "immediate-workspace",
        ]
        var c0 = cands[0]
        var c1 = cands[1]
        c0.removeValue(forKey: "default3D")
        c1.removeValue(forKey: "default3D")
        c0["layoutProfile"] = sameProfile
        c1["layoutProfile"] = sameProfile
        raw["candidates"] = [c0, c1]
        #expect(SchemaValidator.sessionErrors(raw).contains { $0.contains("share the same layoutProfile archetype") })

        // 4) Divergent layoutProfile passes cleanly
        c1["layoutProfile"] = [
            "navigation": "top-tabs",
            "surfaceTreatment": "tonal-flat",
            "contentLayout": "single-column",
            "viewportFocus": "editorial-index",
        ]
        raw["candidates"] = [c0, c1]
        #expect(SchemaValidator.sessionErrors(raw).isEmpty)

        // 5) 3D candidates sharing identical lightingMood + materialFeel + cameraPerspective MUST fail in round 1
        var raw3d = try Fixtures.exampleRaw()
        var cands3d = try #require(raw3d["candidates"] as? [[String: Any]])
        cands3d[1]["default3D"] = cands3d[0]["default3D"]
        raw3d["candidates"] = [cands3d[0], cands3d[1]]
        #expect(SchemaValidator.sessionErrors(raw3d).contains { $0.contains("3D structural axes") })

        // 6) Overflowing JSON round (e.g. 1e30) MUST return a validation error instead of trapping on Int(Double)
        var hugeRound = try Fixtures.exampleRaw()
        hugeRound["round"] = 1e30
        #expect(SchemaValidator.sessionErrors(hugeRound).contains { $0.contains("round must be a positive integer") })
        #expect(SchemaValidator.sessionAdvisories(hugeRound).isEmpty)
    }

    @Test("drafts validation checks candidateId membership, blocks shared files across candidates, and emits HTML DOM clone advisory")
    func draftStructuralGuardsAndAdvisories() throws {
        let dir = try TempDir("dw-draft-adv-")
        try DWFile.mkdirp(dir.file("drafts"))
        let htmlA = """
        <!doctype html><html><body>
          <header class="top-bar"><nav class="tabs"><a>One</a><a>Two</a></nav></header>
          <main class="grid"><section class="card"><h1>Title A</h1><p>Body A</p></section><section class="card"><h2>Sub</h2></section></main>
          <footer><span>Footer</span></footer>
        </body></html>
        """
        let htmlClone = """
        <!doctype html><html><head><style>:root{--accent:#ff0000;}</style></head><body>
          <header class="top-bar"><nav class="tabs"><a>Alpha</a><a>Beta</a></nav></header>
          <main class="grid"><section class="card"><h1>Title B</h1><p>Body B</p></section><section class="card"><h2>Sub 2</h2></section></main>
          <footer><span>Other</span></footer>
        </body></html>
        """
        let htmlDistinct = """
        <!doctype html><html><body>
          <aside class="sidebar rail"><nav><ul><li>Nav</li></ul></nav></aside>
          <main class="split"><article class="stage"><table><tr><td>Cell</td></tr></table></article></main>
        </body></html>
        """
        try DWFile.writeText(dir.file("drafts/a.html"), htmlA)
        try DWFile.writeText(dir.file("drafts/clone.html"), htmlClone)
        try DWFile.writeText(dir.file("drafts/distinct.html"), htmlDistinct)

        var raw = try Fixtures.exampleRaw()
        // Unknown candidateId rejected
        raw["drafts"] = [
            ["id": "d1", "label": "Draft 1", "path": "drafts/a.html", "candidateId": "nonexistent-id"],
        ]
        #expect(SchemaValidator.sessionErrors(raw).contains { $0.contains("does not match any candidate id") })

        // Distinct candidateIds sharing same file rejected
        raw["drafts"] = [
            ["id": "d1", "label": "Draft 1", "path": "drafts/a.html", "candidateId": "braun-acoustic-lab"],
            ["id": "d2", "label": "Draft 2", "path": "./drafts/a.html", "candidateId": "cobalt-cad-console"],
        ]
        #expect(SchemaValidator.sessionErrors(raw).contains { $0.contains("shares the same draft file") })

        // Distinct files with cloned HTML DOM pass hard validation but trigger advisory
        raw["drafts"] = [
            ["id": "d1", "label": "Draft 1", "path": "drafts/a.html", "candidateId": "braun-acoustic-lab"],
            ["id": "d2", "label": "Draft 2", "path": "drafts/clone.html", "candidateId": "cobalt-cad-console"],
        ]
        #expect(SchemaValidator.sessionErrors(raw).isEmpty)
        let cloneAdv = SchemaValidator.sessionAdvisories(raw, projectDir: dir.path)
        #expect(cloneAdv.contains { $0.contains("DOM skeleton overlap") })

        // Structurally distinct HTML emits no DOM clone advisory
        raw["drafts"] = [
            ["id": "d1", "label": "Draft 1", "path": "drafts/a.html", "candidateId": "braun-acoustic-lab"],
            ["id": "d2", "label": "Draft 2", "path": "drafts/distinct.html", "candidateId": "cobalt-cad-console"],
        ]
        #expect(SchemaValidator.sessionAdvisories(raw, projectDir: dir.path).isEmpty)
    }

    @Test("compiled DESIGN.md and project SKILL.md include locked layoutProfile when present")
    func compilerEmitsLayoutProfile() throws {
        let starter = ExampleSessionFixture.buildStarterSession(projectDir: "/tmp/LayoutTest")
        let decisions = Fixtures.decisions(starter)
        let tokens = TokenResolver.resolveDtcgTokens(decisions)
        let designMd = EmitDocs.designMd(decisions, tokens, nil)
        let skillMd = EmitSkill.projectDesignSkillMd(decisions, tokens, nil)
        #expect(designMd.contains("## Structural Layout Profile"))
        #expect(designMd.contains("`sidebar-rail`"))
        #expect(skillMd.contains("**Layout Architecture**"))
        #expect(skillMd.contains("`dense-table`"))
    }

    @Test func tokenResolverDialsAreMonotonicAndPerceptible() throws {
        let session = try ExampleSessionFixture.audioSynthSession
        let candidate = session.candidates[0]
        func tokens(_ d: DialSettings) -> DtcgTokens {
            TokenResolver.resolveDtcgTokens(project: session.project, selectedCandidate: candidate, dials: d)
        }
        func num(_ s: String) -> Double { Double(s.replacingOccurrences(of: "px", with: "").replacingOccurrences(of: "ms", with: "")) ?? .nan }
        let neutral = DialSettings(density: 50, warmth: 50, borderClarity: 50, roundness: 50, motion: 50)
        func with(_ f: (inout DialSettings) -> Void, _ v: Double, _ kp: WritableKeyPath<DialSettings, Double>) -> DtcgTokens {
            var d = neutral; d[keyPath: kp] = v; return tokens(d)
        }
        let dLo = with({ _ in }, 0, \.density), dHi = with({ _ in }, 100, \.density)
        #expect(num(dLo.spacing.panelPadding.value) > num(dHi.spacing.panelPadding.value) * 1.8)
        let bLo = with({ _ in }, 0, \.borderClarity), bHi = with({ _ in }, 100, \.borderClarity)
        #expect(bLo.border.width.value == "0.5px")
        #expect(bHi.border.width.value == "2.5px")
        #expect(bHi.border.strongWidth.value == "3px")
        let rLo = with({ _ in }, 0, \.roundness), rHi = with({ _ in }, 100, \.roundness)
        #expect(rLo.radius.lg.value == "0px")
        #expect(rHi.radius.lg.value == "28px")
        let mLo = with({ _ in }, 0, \.motion), mHi = with({ _ in }, 100, \.motion)
        #expect(mLo.motion.durationFast.value == "60ms")
        #expect(mHi.motion.durationSlow.value == "540ms")
        #expect(mHi.motion.springResponse.value > mLo.motion.springResponse.value)
        #expect(mHi.motion.springDamping.value < mLo.motion.springDamping.value)
        let wCool = with({ _ in }, 0, \.warmth), wWarm = with({ _ in }, 100, \.warmth)
        #expect(wCool.color.light.canvas.value != wWarm.color.light.canvas.value)
        let (_, _, cb) = TokenResolver.hexToRgb(wCool.color.light.canvas.value)
        let (_, _, wb) = TokenResolver.hexToRgb(wWarm.color.light.canvas.value)
        #expect(cb > wb)
    }
}

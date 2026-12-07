import Foundation
import Testing
@testable import DesignWorkbenchCore

@Suite("Compiler + sync-check")
struct CompilerSyncTests {
    static let expectedPaths = [
        "PRODUCT.md",
        "DESIGN.md",
        ".design-env/tokens.json",
        ".design-env/tokens.3d.json",
        ".design-env/allowlist.json",
        ".design-env/generated/web/tokens.css",
        ".design-env/generated/web/tailwind-theme.css",
        ".design-env/generated/apple/DesignTokens.swift",
        ".design-env/generated/apple/Assets.xcassets/Contents.json",
        ".design-env/generated/apple/Assets.xcassets/DWAccent.colorset/Contents.json",
        ".design-env/generated/3d/scene-tokens.ts",
        ".design-env/generated/3d/RealitySceneTokens.swift",
        ".agents/skills/harmonic-field-design/SKILL.md",
    ]

    func compiledFixture() throws -> (TempDir, CompileResult) {
        let dir = try TempDir("dw-compile-")
        let session = try Fixtures.exampleSession()
        let decisions = Fixtures.decisions(
            session, lockedAt: "2026-12-07T02:30:00.000Z",
            dials: DialSettings(density: 68, warmth: 40, borderClarity: 82, roundness: 20, motion: 24),
            rejected: ["purple-gradients", "excessive-3d-neon-bloom"], notes: "Signal orange only for active knobs.")
        try dir.write(".design-env/decisions.json", DWJSON.prettyString(decisions))
        let result = try DesignCompiler.compileDesignEnvironment(projectDir: dir.path)
        return (dir, result)
    }

    @Test("emits 20+ Web, Apple, 3D, Docs and Skill artifacts")
    func emitsAllArtifacts() throws {
        let (dir, result) = try compiledFixture()
        #expect(result.writtenFiles.count >= 20)
        for rel in Self.expectedPaths {
            #expect(dir.exists(rel), "Expected generated file missing: \(rel)")
            #expect(result.writtenFiles.contains(rel), "writtenFiles missing \(rel)")
        }
        let colorsets = try FileManager.default.contentsOfDirectory(
            atPath: dir.file(".design-env/generated/apple/Assets.xcassets")).filter { $0.hasSuffix(".colorset") }
        #expect(colorsets.count == 12)
    }

    @Test("DWAccent.colorset has Light, Dark, High-Contrast Light and High-Contrast Dark")
    func fourAppearanceColorset() throws {
        let (dir, _) = try compiledFixture()
        let obj = try jsonObject(dir.read(".design-env/generated/apple/Assets.xcassets/DWAccent.colorset/Contents.json"))
        let colors = try #require(obj["colors"] as? [[String: Any]])
        #expect(colors.count == 4)
        let appearances = colors.compactMap { $0["appearances"] as? [[String: String]] }
        #expect(appearances.contains { $0.contains { $0["appearance"] == "contrast" && $0["value"] == "high" } })
        #expect(appearances.contains { $0.contains { $0["appearance"] == "luminosity" && $0["value"] == "dark" } })
        #expect(colors.contains { $0["appearances"] == nil })
    }

    @Test("Tailwind v4 @theme, SwiftUI Dynamic Type + Reduce Motion, 3D token guards")
    func platformArtifacts() throws {
        let (dir, _) = try compiledFixture()
        let tailwind = try dir.read(".design-env/generated/web/tailwind-theme.css")
        #expect(tailwind.contains("@theme {"))
        #expect(tailwind.contains("--color-accent: var(--dw-color-accent);"))

        let css = try dir.read(".design-env/generated/web/tokens.css")
        #expect(css.contains("--dw-color-accent"))
        #expect(css.contains("prefers-reduced-motion"))

        let swiftTokens = try dir.read(".design-env/generated/apple/DesignTokens.swift")
        #expect(swiftTokens.contains(".system(.body, design: design)"))
        #expect(swiftTokens.contains("accessibilityReduceMotion"))

        let web3d = try dir.read(".design-env/generated/3d/scene-tokens.ts")
        #expect(web3d.contains("prefersReducedMotion3D"))
        #expect(web3d.contains("maxShadowCastingLights: 1"))

        let apple3d = try dir.read(".design-env/generated/3d/RealitySceneTokens.swift")
        #expect(apple3d.contains("PhysicallyBasedMaterial"))
        #expect(apple3d.contains("shouldAnimateContinuously"))

        let tokens3d = try jsonObject(dir.read(".design-env/tokens.3d.json"))
        let lighting = try #require(tokens3d["lighting"] as? [String: Any])
        let cap = try #require(lighting["maxShadowCastingLights"] as? [String: Any])
        #expect((cap["$value"] as? NSNumber)?.intValue == 1)
        #expect(try dir.read(".design-env/tokens.3d.json").contains("\"$value\" : 1"))
        #expect(!(try dir.read(".design-env/tokens.3d.json")).contains("\"$value\" : 1.0"))

        let tokens = try dir.read(".design-env/tokens.json")
        #expect(tokens.hasSuffix("}\n"))
        #expect(tokens.contains("https://tr.designtokens.org/format/"))
    }

    @Test("sync-check passes, preserves human prose across recompiles, and detects tampering")
    func proseAndDrift() throws {
        let (dir, _) = try compiledFixture()
        #expect(SyncChecker.checkDesignSync(projectDir: dir.path).ok)

        let designPath = dir.file("DESIGN.md")
        let note = "\n## Team Audio Hardware Notes\nKeep meters readable at 2m distance.\n"
        try DWFile.writeText(designPath, try DWFile.readText(designPath) + note)
        _ = try DesignCompiler.compileDesignEnvironment(projectDir: dir.path)
        let recompiled = try DWFile.readText(designPath)
        #expect(recompiled.contains("Team Audio Hardware Notes"))
        #expect(recompiled.components(separatedBy: EmitDocs.tokensStartMarker).count == 2)
        #expect(SyncChecker.checkDesignSync(projectDir: dir.path).ok)

        try DWFile.writeText(designPath, recompiled.replacingOccurrences(of: "#C84B11", with: "#000001"))
        let drift = SyncChecker.checkDesignSync(projectDir: dir.path)
        #expect(!drift.ok)
        #expect(drift.message.contains("drifted"))
        #expect(!(drift.details ?? []).isEmpty)
    }

    @Test("compile is deterministic and keeps a valid user allowlist")
    func deterministicAndAllowlist() throws {
        let (dir, _) = try compiledFixture()
        let custom = #"{"version":1,"entries":[{"ruleId":"web-raw-hex","path":"src/legacy.css","reason":"VU meter"}]}"#
        try dir.write(".design-env/allowlist.json", custom)
        let before = try dir.read(".design-env/tokens.json")
        let second = try DesignCompiler.compileDesignEnvironment(projectDir: dir.path)
        #expect(try dir.read(".design-env/tokens.json") == before)
        #expect(try dir.read(".design-env/allowlist.json") == custom)
        #expect(!second.writtenFiles.contains(".design-env/allowlist.json"))

        try dir.write(".design-env/allowlist.json", "{not json")
        let third = try DesignCompiler.compileDesignEnvironment(projectDir: dir.path)
        #expect(third.writtenFiles.contains(".design-env/allowlist.json"))
        #expect(SchemaValidator.validateAllowlistSpec(try DWJSON.parse(dir.read(".design-env/allowlist.json"))).isOK)
    }

    @Test("compile without decisions.json fails with an actionable error; sync-check reports missing tokens")
    func missingDecisions() throws {
        let dir = try Fixtures.initProject("dw-nodecisions-")
        #expect(throws: DesignWorkbenchError.self) { try DesignCompiler.compileDesignEnvironment(projectDir: dir.path) }
        let res = SyncChecker.checkDesignSync(projectDir: dir.path)
        #expect(!res.ok)
        #expect(res.message.contains("tokens.json"))
    }
}

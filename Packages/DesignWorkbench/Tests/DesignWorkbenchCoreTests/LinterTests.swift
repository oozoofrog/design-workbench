import Foundation
import Testing
@testable import DesignWorkbenchCore

@Suite("Deterministic linter")
struct LinterTests {
    @Test("hard-fails on all 9 Web, Apple, 3D and DESIGN.md drift invariants")
    func allHardRules() throws {
        let dir = try Fixtures.compiledProject()
        try dir.write("src/panel.css", ".card { background: #FF00AA; transition: all 200ms ease; }\n")
        try dir.write("src/SynthView.swift", """
        import SwiftUI
        struct SynthView: View {
          var body: some View {
            Text("Gain")
              .foregroundStyle(Color(hex: "#112233"))
              .font(.system(size: 16))
              .frame(width: 240, height: 120)
          }
        }

        """)
        try dir.write("src/Stage3D.tsx", """
        import { useFrame } from "@react-three/fiber";
        export function Stage3D() {
          useFrame((state) => { state.scene.rotation.y += 0.01; });
          return (
            <>
              <directionalLight castShadow position={[1, 2, 3]} />
              <spotLight castShadow position={[-2, 3, 1]} />
              <pointLight castShadow position={[0, 4, -2]} />
              <mesh>
                <meshStandardMaterial color="#ff0099" />
              </mesh>
            </>
          );
        }

        """)
        try dir.write("DESIGN.md", try dir.read("DESIGN.md").replacingOccurrences(of: "#C84B11", with: "#DEAD00"))

        let report = DesignLinter.lintProject(LintOptions(projectDir: dir.path))
        #expect(report.exitCode == 1)
        let ids = Set(report.errors.map(\.ruleId))
        #expect(DesignLinter.hardRuleIds.count == 9)
        for rule in DesignLinter.hardRuleIds {
            #expect(ids.contains(rule), "Expected hard error rule \(rule) to fire; got \(ids.sorted())")
        }
        let web = try #require(report.errors.first { $0.ruleId == "web-raw-hex" && $0.file == "src/panel.css" })
        #expect(web.line == 1)
        #expect(report.errors.contains { $0.ruleId == "apple-fixed-font-size" && $0.file == "src/SynthView.swift" && $0.line == 6 })
        #expect(report.errors.allSatisfy { $0.severity == .error })
    }

    @Test("clean fixtures pass with advisories, allowlist suppression, unused entries, --strict-advisory and --target")
    func advisoriesAllowlistStrictTarget() throws {
        let dir = try Fixtures.compiledProject()
        try dir.write("src/Hero.tsx", """
        export function Hero() {
          return (
            <section className="from-indigo-500 to-purple-600" style={{ background: "var(--dw-color-canvas)" }}>
              <span>01</span><span>02</span><span>03</span>
            </section>
          );
        }

        """)
        try dir.write("src/CleanSynthView.swift", """
        import SwiftUI
        struct CleanSynthView: View {
          var body: some View {
            Text("Gain")
              .foregroundStyle(DesignTokens.Colors.textPrimary)
              .font(DesignTokens.Typography.body)
              .padding(DesignTokens.Spacing.md)
          }
        }

        """)
        try dir.write("src/CleanStage.tsx", """
        import { useFrame } from "@react-three/fiber";
        import { sceneTokens, prefersReducedMotion3D } from "../.design-env/generated/3d/scene-tokens";
        export function CleanStage() {
          const reducedMotion = prefersReducedMotion3D();
          useFrame((state) => {
            if (!reducedMotion) state.scene.rotation.y += 0.002;
          });
          return (
            <>
              <directionalLight castShadow color={sceneTokens.lighting.key.color} />
              <meshStandardMaterial color={sceneTokens.materials.primary.color} emissiveIntensity={2.2} />
            </>
          );
        }

        """)
        try dir.write("src/legacy.css", ".meter-needle { color: #CC3300; }\n")
        try dir.write(".design-env/allowlist.json", try DWJSON.prettyString(AllowlistSpec(entries: [
            AllowlistEntry(ruleId: "web-raw-hex", path: "src/legacy.css", reason: "Hardware VU meter calibration color"),
            AllowlistEntry(ruleId: "apple-raw-color", path: "src/deleted-file.swift", reason: "Old waiver that should now be reported unused"),
        ])))

        let report = DesignLinter.lintProject(LintOptions(projectDir: dir.path))
        #expect(report.exitCode == 0, "\(report.errors)")
        #expect(report.errors.isEmpty)
        #expect(report.suppressed.count == 1)
        #expect(report.suppressed.first?.finding.ruleId == "web-raw-hex")
        #expect(report.unusedAllowlist.count == 1)
        #expect(report.unusedAllowlist.first?.path == "src/deleted-file.swift")
        let advisoryIds = Set(report.advisories.map(\.ruleId))
        #expect(advisoryIds.contains("slop-purple-hero-gradient"))
        #expect(advisoryIds.contains("slop-decorative-step-markers"))
        #expect(advisoryIds.contains("slop-3d-neon-bloom"))

        let strict = DesignLinter.lintProject(LintOptions(projectDir: dir.path, strictAdvisory: true))
        #expect(strict.exitCode == 1)

        try dir.write("src/cliche.css", "/* #F4F1EA and #D97757 reference */\n.page { background: var(--dw-color-canvas); }\n")
        let scoped = DesignLinter.lintProject(LintOptions(projectDir: dir.path, targets: ["src/cliche.css"]))
        #expect(scoped.errors.isEmpty)
        #expect(scoped.scannedFiles == 1)
        #expect(scoped.advisories.contains { $0.ruleId == "slop-warm-cream-terracotta" })
        #expect(Set(DesignLinter.advisoryRuleIds).isSuperset(of: advisoryIds.union(["slop-warm-cream-terracotta"])))

        try dir.write("src/BadRealityStage.swift", """
        import RealityKit
        import Combine
        struct BadRealityStage {
          let timer = Timer.publish(every: 0.016, on: .main, in: .common)
          func makeMat() -> PhysicallyBasedMaterial { PhysicallyBasedMaterial() }
        }

        """)
        let swift3d = DesignLinter.lintProject(LintOptions(projectDir: dir.path, targets: ["src/BadRealityStage.swift"]))
        #expect(swift3d.exitCode == 1)
        #expect(swift3d.errors.contains { $0.ruleId == "3d-missing-reduced-motion" })
    }

    @Test("allowlist glob/prefix matching and wildcard rule ids")
    func allowlistMatching() throws {
        #expect(DesignLinter.matchesAllowlistPath("src/legacy/a.css", "src/legacy"))
        #expect(DesignLinter.matchesAllowlistPath("src/legacy/a.css", "src/legacy/"))
        #expect(!DesignLinter.matchesAllowlistPath("src/legacyX/a.css", "src/legacy"))
        #expect(DesignLinter.matchesAllowlistPath("src/a/b/c.css", "src/*.css"))
        #expect(!DesignLinter.matchesAllowlistPath("lib/c.css", "src/*.css"))
        #expect(DesignLinter.matchesAllowlistPath("anything", "*"))

        let dir = try Fixtures.compiledProject()
        try dir.write("src/vendor/chart.css", ".x { color: #123456; }\n")
        try dir.write(".design-env/allowlist.json", try DWJSON.prettyString(AllowlistSpec(entries: [
            AllowlistEntry(ruleId: "web-raw-hex", path: "src/vendor", reason: "Vendored chart palette"),
        ])))
        let report = DesignLinter.lintProject(LintOptions(projectDir: dir.path))
        #expect(report.errors.isEmpty)
        #expect(report.suppressed.count == 1)
        #expect(report.unusedAllowlist.isEmpty)
    }

    @Test("ignored directories and symlinks are not scanned")
    func ignoredDirsAndSymlinks() throws {
        let dir = try Fixtures.compiledProject()
        try dir.write("node_modules/pkg/bad.css", ".x { color: #FF0000; }\n")
        try dir.write("build/bad.css", ".x { color: #FF0000; }\n")
        let outside = try TempDir("dw-lint-outside-")
        try outside.write("evil.css", ".x { color: #FF0000; }\n")
        try FileManager.default.createDirectory(atPath: dir.file("src"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: dir.file("src/linked.css"), withDestinationPath: outside.file("evil.css"))
        let report = DesignLinter.lintProject(LintOptions(projectDir: dir.path))
        #expect(report.errors.isEmpty, "\(report.errors)")
        #expect(report.exitCode == 0)
    }

    @Test("lint report JSON shape matches the CLI contract")
    func reportJSON() throws {
        let dir = try Fixtures.compiledProject()
        let report = DesignLinter.lintProject(LintOptions(projectDir: dir.path))
        let obj = try jsonObject(DWJSON.prettyString(report))
        for key in ["projectDir", "scannedFiles", "errors", "advisories", "suppressed", "unusedAllowlist", "exitCode"] {
            #expect(obj[key] != nil, "missing \(key)")
        }
        #expect((obj["exitCode"] as? NSNumber)?.intValue == 0)
    }
}

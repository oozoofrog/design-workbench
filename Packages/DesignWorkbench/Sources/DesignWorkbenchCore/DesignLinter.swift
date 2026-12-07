import Foundation

public enum FindingSeverity: String, Codable, Sendable, Equatable {
    case error
    case advisory
}

public struct LintFinding: Codable, Sendable, Equatable {
    public var ruleId: String
    public var severity: FindingSeverity
    public var file: String
    public var line: Int
    public var message: String
    public var snippet: String?

    public init(ruleId: String, severity: FindingSeverity, file: String, line: Int, message: String, snippet: String? = nil) {
        self.ruleId = ruleId
        self.severity = severity
        self.file = file
        self.line = line
        self.message = message
        self.snippet = snippet
    }
}

public struct SuppressedFinding: Codable, Sendable, Equatable {
    public var finding: LintFinding
    public var allowlist: AllowlistEntry
}

public struct LintReport: Codable, Sendable, Equatable {
    public var projectDir: String
    public var scannedFiles: Int
    public var errors: [LintFinding]
    public var advisories: [LintFinding]
    public var suppressed: [SuppressedFinding]
    public var unusedAllowlist: [AllowlistEntry]
    public var exitCode: Int32
}

public struct LintOptions: Sendable {
    public var projectDir: String
    public var targets: [String]?
    public var strictAdvisory: Bool

    public init(projectDir: String, targets: [String]? = nil, strictAdvisory: Bool = false) {
        self.projectDir = projectDir
        self.targets = targets
        self.strictAdvisory = strictAdvisory
    }
}

/// Deterministic anti-slop linter with rule parity to `src/lint/linter.ts`.
public enum DesignLinter {
    public static let hardRuleIds = [
        "design-md-sync", "web-raw-hex", "web-transition-all", "apple-raw-color", "apple-fixed-font-size",
        "apple-magic-frame", "3d-raw-hex", "3d-excessive-shadow-lights", "3d-missing-reduced-motion",
    ]
    public static let advisoryRuleIds = [
        "slop-purple-hero-gradient", "slop-warm-cream-terracotta", "slop-decorative-step-markers", "slop-3d-neon-bloom",
    ]

    static let ignoredDirs: Set<String> = [
        "node_modules", ".git", "dist", "build", ".build", ".next", ".nuxt", ".svelte-kit", ".design-env",
        ".agents", "DerivedData", "coverage",
    ]
    static let webExts: Set<String> = [".css", ".scss", ".less", ".tsx", ".jsx", ".html"]
    static let swiftExts: Set<String> = [".swift"]
    static let sceneCandidateExts: Set<String> = [".ts", ".tsx", ".js", ".jsx", ".swift"]

    static let scene3DMarker = JSRegex(
        #"\b(?:three|@react-three/fiber|@react-three/drei|useFrame|MeshStandardMaterial|MeshPhysicalMaterial|meshStandardMaterial|meshPhysicalMaterial|directionalLight|pointLight|spotLight|PhysicallyBasedMaterial|RealityView|SCNMaterial|SCNLight|RealityKit|SceneKit)\b"#)
    static let continuousLoop = JSRegex(
        #"\b(?:useFrame\s*\(|requestAnimationFrame\s*\(|Timer\.publish\b|CADisplayLink\b)"#)
    static let reducedMotion = JSRegex(
        #"\b(?:reducedMotion|prefers-reduced-motion|prefersReducedMotion3D|accessibilityReduceMotion|reduceMotion|shouldAnimateContinuously)\b"#,
        caseInsensitive: true)

    // Web rules
    static let hexInCode = JSRegex(
        #"(?<![A-Za-z0-9_#-])#(?:[0-9a-fA-F]{6}|[0-9a-fA-F]{3}|[0-9a-fA-F]{8})(?![0-9a-fA-F])"#)
    static let hrefOrUrlHash = JSRegex(#"(?:href|xlink:href|src)\s*=\s*["']#|url\(\s*['"]?#"#, caseInsensitive: true)
    static let transitionAllProp = JSRegex(#"\btransition\s*:\s*all\b"#, caseInsensitive: true)
    static let transitionAllUtility = JSRegex(#"\btransition-all\b"#)
    static let purpleUtility = JSRegex(#"(?:from-indigo-\d+|from-purple-\d+|to-purple-\d+|to-violet-\d+)"#, caseInsensitive: true)
    static let gradientWord = JSRegex("gradient", caseInsensitive: true)
    static let purpleHex = JSRegex(#"#(?:6366f1|7c3aed|8b5cf6|a855f7|4f46e5)"#, caseInsensitive: true)
    static let step01 = JSRegex(#"(?:>|["'`\s])01(?:\s*/\s*02|\s*<|["'`])"#)
    static let step02 = JSRegex(#"(?:>|["'`\s])02(?:\s*/\s*03|\s*<|["'`])"#)
    static let step03 = JSRegex(#"(?:>|["'`\s])03(?:\s*<|["'`\s])"#)

    // Apple rules
    static let appleRawColor = JSRegex(#"\b(?:Color|NSColor|UIColor)\s*\(\s*(?:hex|red|srgbRed)\s*:"#)
    static let appleFixedFont = JSRegex(#"\.font\(\s*\.system\(\s*size\s*:"#)
    static let appleMagicFrame = JSRegex(
        #"\.frame\(\s*width\s*:\s*\d+(?:\.\d+)?\s*,\s*height\s*:\s*\d+(?:\.\d+)?\s*(?:,|\))"#)

    // 3D rules
    static let hex0x = JSRegex(#"\b0x[0-9a-fA-F]{6}\b"#)
    static let hexColorProp = JSRegex(
        #"\b(?:color|emissive|groundColor|skyColor)\s*[:=]\s*["'`]#[0-9a-fA-F]{3,8}["'`]"#, caseInsensitive: true)
    static let castShadowAssign = JSRegex(#"\bcasts?Shadow\s*=\s*\{?\s*true\s*\}?"#)
    static let castShadowJsx = JSRegex(
        #"<(?:directional|spot|point)Light\b[^>]*\bcastShadow(?:\s*=\s*\{?\s*true\s*\}?)?(?=[\s/>])"#)
    static let emissiveIntensity = JSRegex(#"emissiveIntensity\s*[:=]\s*\{?\s*(\d+(?:\.\d+)?)"#)
    static let bloomIntensity = JSRegex(#"<Bloom\b[^>]*intensity\s*=\s*\{?\s*(\d+(?:\.\d+)?)"#)
    static let emissiveWord = JSRegex("emissive", caseInsensitive: true)
    static let neonHex = JSRegex(#"(?:0x00ffff|0xff00ff|#00ffff|#ff00ff)"#, caseInsensitive: true)

    // MARK: Helpers

    static func jsSort(_ items: [String]) -> [String] {
        items.sorted { $0.utf16.lexicographicallyPrecedes($1.utf16) }
    }

    /// Allowlist path matching: exact, `*`, glob (`*` → `.*`), or directory prefix.
    public static func matchesAllowlistPath(_ fileRel: String, _ pattern: String) -> Bool {
        if pattern == "*" || pattern == fileRel { return true }
        if pattern.contains("*") {
            let escaped = pattern.components(separatedBy: "*")
                .map { NSRegularExpression.escapedPattern(for: $0) }
                .joined(separator: ".*")
            return JSRegex("^\(escaped)$").fullMatch(fileRel)
        }
        return fileRel.hasPrefix(pattern.hasSuffix("/") ? pattern : "\(pattern)/")
    }

    static func lstatKind(_ p: String) -> mode_t? {
        var st = stat()
        guard lstat(p, &st) == 0 else { return nil }
        return st.st_mode & S_IFMT
    }

    static func collectFiles(_ absRoot: String, targets: [String]?) -> [String] {
        var results: [String] = []
        func walk(_ dir: String) {
            guard let entries = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return }
            for name in entries {
                let full = DWPath.join(dir, name)
                guard let kind = lstatKind(full) else { continue }
                if kind == S_IFDIR {
                    if ignoredDirs.contains(name) { continue }
                    walk(full)
                } else if kind == S_IFREG {
                    let ext = DWPath.extname(name).lowercased()
                    if webExts.contains(ext) || swiftExts.contains(ext) || sceneCandidateExts.contains(ext) {
                        results.append(full)
                    }
                }
            }
        }

        if let targets, !targets.isEmpty {
            for t in targets {
                let absTarget = t.hasPrefix("/") ? t : DWPath.resolve(absRoot, t)
                guard DWPath.exists(absTarget) else { continue }
                if DWPath.isRegularFile(absTarget) {
                    results.append(absTarget)
                } else if DWPath.isDirectory(absTarget) {
                    walk(absTarget)
                }
            }
        } else {
            walk(absRoot)
        }
        return jsSort(results)
    }

    static func loadAllowlist(_ absProject: String) -> [AllowlistEntry] {
        let p = DWPath.join(absProject, ".design-env", "allowlist.json")
        guard DWPath.exists(p),
              let result = try? SchemaValidator.load(p, validator: SchemaValidator.validateAllowlistSpec),
              let spec = result.value
        else { return [] }
        return spec.entries
    }

    static func loadLockedTokenText(_ absProject: String) -> String {
        let p = DWPath.join(absProject, ".design-env", "tokens.json")
        return ((try? DWFile.readText(p)) ?? "").uppercased()
    }

    static func isCommentLine(_ line: String) -> Bool {
        let trimmed = jsTrim(line)
        return trimmed.hasPrefix("//") || trimmed.hasPrefix("/*") || trimmed.hasPrefix("*") || trimmed.hasPrefix("<!--")
    }

    /// `content.split(/\r?\n/)`.
    static func splitLines(_ content: String) -> [String] {
        (content as NSString).components(separatedBy: "\n").map { line in
            line.hasSuffix("\r") ? String((line as NSString).substring(to: (line as NSString).length - 1)) : line
        }
    }

    // MARK: Rules

    static func lintWebFile(
        _ relPath: String, _ content: String, _ lines: [String], _ findings: inout [LintFinding], _ lockedUpper: String
    ) {
        for (idx, line) in lines.enumerated() {
            if isCommentLine(line) { continue }
            let lineNo = idx + 1

            if !hrefOrUrlHash.test(line) {
                let hexMatches = hexInCode.allMatches(line)
                if !hexMatches.isEmpty {
                    findings.append(LintFinding(
                        ruleId: "web-raw-hex", severity: .error, file: relPath, line: lineNo,
                        message: "Hardcoded raw hex color (\(hexMatches.joined(separator: ", "))) found. Use semantic CSS variables from .design-env/generated/web/tokens.css.",
                        snippet: jsTrim(line)))
                }
            }

            if transitionAllProp.test(line) || transitionAllUtility.test(line) {
                findings.append(LintFinding(
                    ruleId: "web-transition-all", severity: .error, file: relPath, line: lineNo,
                    message: "Avoid `transition: all` / `transition-all`; animate only explicit properties using design motion tokens.",
                    snippet: jsTrim(line)))
            }

            if purpleUtility.test(line) || (gradientWord.test(line) && purpleHex.test(line)) {
                findings.append(LintFinding(
                    ruleId: "slop-purple-hero-gradient", severity: .advisory, file: relPath, line: lineNo,
                    message: "Advisory: 1st-wave purple/indigo hero gradient detected. Confirm this is intentional for the product identity.",
                    snippet: jsTrim(line)))
            }
        }

        let upper = content.uppercased()
        if upper.contains("#F4F1EA") && upper.contains("#D97757")
            && !(lockedUpper.contains("#F4F1EA") && lockedUpper.contains("#D97757")) {
            let lineIdx = lines.firstIndex { $0.uppercased().contains("#F4F1EA") || $0.uppercased().contains("#D97757") } ?? -1
            findings.append(LintFinding(
                ruleId: "slop-warm-cream-terracotta", severity: .advisory, file: relPath, line: max(1, lineIdx + 1),
                message: "Advisory: Unrequested warm-cream (#F4F1EA) + terracotta (#D97757) AI cliché palette cluster detected."))
        }

        if step01.test(content) && step02.test(content) && step03.test(content) {
            let lineIdx = lines.firstIndex { $0.contains("01") } ?? -1
            findings.append(LintFinding(
                ruleId: "slop-decorative-step-markers", severity: .advisory, file: relPath, line: max(1, lineIdx + 1),
                message: "Advisory: Decorative `01 / 02 / 03` step badge sequence detected; replace with meaningful domain labels unless genuinely ordered."))
        }
    }

    static func lintSwiftFile(_ relPath: String, _ lines: [String], _ findings: inout [LintFinding]) {
        for (idx, line) in lines.enumerated() {
            if isCommentLine(line) { continue }
            let lineNo = idx + 1
            if appleRawColor.test(line) {
                findings.append(LintFinding(
                    ruleId: "apple-raw-color", severity: .error, file: relPath, line: lineNo,
                    message: "Raw SwiftUI/AppKit/UIKit color literal found. Use `DesignTokens.Colors` or generated Asset Catalog color sets.",
                    snippet: jsTrim(line)))
            }
            if appleFixedFont.test(line) {
                findings.append(LintFinding(
                    ruleId: "apple-fixed-font-size", severity: .error, file: relPath, line: lineNo,
                    message: "Fixed `.font(.system(size:))` breaks Dynamic Type. Use `DesignTokens.Typography` semantic text styles.",
                    snippet: jsTrim(line)))
            }
            if appleMagicFrame.test(line) {
                findings.append(LintFinding(
                    ruleId: "apple-magic-frame", severity: .error, file: relPath, line: lineNo,
                    message: "Hardcoded `.frame(width:height:)` magic geometry found. Prefer flexible layout (`minWidth`/`maxWidth`) or semantic spacing tokens.",
                    snippet: jsTrim(line)))
            }
        }
    }

    static func lint3DSceneFile(_ relPath: String, _ content: String, _ lines: [String], _ findings: inout [LintFinding]) {
        guard scene3DMarker.test(content) else { return }
        var shadowLightCount = 0
        var lastShadowLine = 1

        for (idx, line) in lines.enumerated() {
            if isCommentLine(line) { continue }
            let lineNo = idx + 1

            if hex0x.test(line) || hexColorProp.test(line) {
                findings.append(LintFinding(
                    ruleId: "3d-raw-hex", severity: .error, file: relPath, line: lineNo,
                    message: "Hardcoded hex color in 3D material/light. Reference `sceneTokens` or `RealitySceneTokens` instead.",
                    snippet: jsTrim(line)))
            }

            if castShadowAssign.test(line) || castShadowJsx.test(line) {
                shadowLightCount += 1
                lastShadowLine = lineNo
            }

            let emissive = emissiveIntensity.firstMatchGroups(line).flatMap { $0[1] }.flatMap(Double.init)
            let bloom = bloomIntensity.firstMatchGroups(line).flatMap { $0[1] }.flatMap(Double.init)
            if (emissive.map { $0 >= 1.5 } ?? false) || (bloom.map { $0 >= 1.2 } ?? false)
                || (emissiveWord.test(line) && neonHex.test(line)) {
                findings.append(LintFinding(
                    ruleId: "slop-3d-neon-bloom", severity: .advisory, file: relPath, line: lineNo,
                    message: "Advisory: Unmotivated 3D neon bloom or high emissive intensity detected. Ground emissive accents in physical references (<= 0.35).",
                    snippet: jsTrim(line)))
            }
        }

        if shadowLightCount > 2 {
            findings.append(LintFinding(
                ruleId: "3d-excessive-shadow-lights", severity: .error, file: relPath, line: lastShadowLine,
                message: "Found \(shadowLightCount) shadow-casting lights (hard cap is <= 2 to preserve frame budget)."))
        }

        if continuousLoop.test(content) && !reducedMotion.test(content) {
            let loopLine = (lines.firstIndex { !isCommentLine($0) && continuousLoop.test($0) } ?? -1) + 1
            findings.append(LintFinding(
                ruleId: "3d-missing-reduced-motion", severity: .error, file: relPath, line: max(1, loopLine),
                message: "Continuous 3D animation loop detected without reduced-motion guard (`prefers-reduced-motion`, `prefersReducedMotion3D`, or `accessibilityReduceMotion`)."))
        }
    }

    // MARK: Entry point

    public static func lintProject(_ options: LintOptions) -> LintReport {
        let absProject = DWPath.resolve(options.projectDir)
        var rawFindings: [LintFinding] = []
        let allowlist = loadAllowlist(absProject)
        let lockedUpper = loadLockedTokenText(absProject)

        if DWPath.exists(DWPath.join(absProject, ".design-env", "tokens.json")) {
            let sync = SyncChecker.checkDesignSync(projectDir: absProject)
            if !sync.ok {
                rawFindings.append(LintFinding(
                    ruleId: "design-md-sync", severity: .error, file: "DESIGN.md", line: 1, message: sync.message))
            }
        }

        let files = collectFiles(absProject, targets: options.targets)
        for absFile in files {
            let relPath = DWPath.relative(absProject, absFile)
            if relPath.hasPrefix(".design-env/generated/") { continue }
            guard let content = try? DWFile.readText(absFile) else { continue }
            let lines = splitLines(content)
            let ext = DWPath.extname(absFile).lowercased()
            if webExts.contains(ext) { lintWebFile(relPath, content, lines, &rawFindings, lockedUpper) }
            if swiftExts.contains(ext) { lintSwiftFile(relPath, lines, &rawFindings) }
            if sceneCandidateExts.contains(ext) { lint3DSceneFile(relPath, content, lines, &rawFindings) }
        }

        var usedIndices = Set<Int>()
        var errors: [LintFinding] = []
        var advisories: [LintFinding] = []
        var suppressed: [SuppressedFinding] = []
        for finding in rawFindings {
            if let matchIdx = allowlist.firstIndex(where: {
                $0.ruleId == finding.ruleId && matchesAllowlistPath(finding.file, $0.path)
            }) {
                usedIndices.insert(matchIdx)
                suppressed.append(SuppressedFinding(finding: finding, allowlist: allowlist[matchIdx]))
                continue
            }
            if finding.severity == .error { errors.append(finding) } else { advisories.append(finding) }
        }

        let unused = allowlist.enumerated().filter { !usedIndices.contains($0.offset) }.map(\.element)
        let shouldFail = !errors.isEmpty || (options.strictAdvisory && !advisories.isEmpty)
        return LintReport(
            projectDir: absProject, scannedFiles: files.count, errors: errors, advisories: advisories,
            suppressed: suppressed, unusedAllowlist: unused, exitCode: shouldFail ? 1 : 0)
    }
}

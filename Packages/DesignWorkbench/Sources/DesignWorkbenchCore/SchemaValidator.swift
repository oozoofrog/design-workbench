import Foundation

public struct ValidationFailure: Error, Sendable, Equatable, CustomStringConvertible {
    public let errors: [String]

    public init(errors: [String]) {
        self.errors = errors
    }

    public var description: String {
        "- " + errors.joined(separator: "\n- ")
    }
}

public typealias ValidationResult<T> = Result<T, ValidationFailure>

/// Structural validator with exact constraint parity to `src/schema.ts`.
///
/// The raw entry points accept Foundation JSON objects (`JSONSerialization` output). Typed
/// overloads encode the model and validate the resulting JSON, so both paths share one rule set.
public enum SchemaValidator {
    static let colorKeys = SemanticColorKey.allCases.map(\.rawValue)
    static let platforms: Set<String> = ["web", "apple", "3d"]
    static let appleFontDesigns: Set<String> = Set(AppleFontDesign.allCases.map(\.rawValue))
    static let lightingMoods: Set<String> = Set(LightingMood.allCases.map(\.rawValue))
    static let materialFeels: Set<String> = Set(MaterialFeel.allCases.map(\.rawValue))
    static let cameraPerspectives: Set<String> = Set(CameraPerspective.allCases.map(\.rawValue))
    static let motionBudgets: Set<String> = Set(MotionBudget3D.allCases.map(\.rawValue))
    static let layoutNavigationPatterns: Set<String> = Set(LayoutNavigationPattern.allCases.map(\.rawValue))
    static let layoutSurfaceTreatments: Set<String> = Set(LayoutSurfaceTreatment.allCases.map(\.rawValue))
    static let layoutContentPatterns: Set<String> = Set(LayoutContentPattern.allCases.map(\.rawValue))
    static let layoutViewportFocuses: Set<String> = Set(LayoutViewportFocus.allCases.map(\.rawValue))
    static let scenePresets: Set<String> = ["hardware-synth", "spatial-instrument", "architectural-object"]

    static let hexColorRegex = JSRegex("^#[0-9a-fA-F]{6}$")
    static let slugRegex = JSRegex("^[a-z0-9]+(?:-[a-z0-9]+)*$")
    public static let draftIdPattern = "^[a-zA-Z0-9][a-zA-Z0-9._-]*$"
    static let draftIdRegex = JSRegex(draftIdPattern)
    static let windowsDriveRegex = JSRegex("^[a-zA-Z]:")

    public static func isHexColor(_ value: String) -> Bool {
        hexColorRegex.fullMatch(value)
    }

    public static func isSlug(_ value: String) -> Bool {
        slugRegex.fullMatch(value)
    }

    public static func isDraftId(_ value: String) -> Bool {
        draftIdRegex.fullMatch(value)
    }

    // MARK: Primitive checks

    static func checkNonEmptyString(_ val: Any?, _ path: String, _ errors: inout [String]) {
        guard let s = RawJSON.string(val), !jsTrim(s).isEmpty else {
            errors.append("\(path) must be a non-empty string")
            return
        }
    }

    static func checkHexColor(_ val: Any?, _ path: String, _ errors: inout [String]) {
        guard let s = RawJSON.string(val), isHexColor(s) else {
            errors.append("\(path) must be a 6-digit hex color (#RRGGBB)")
            return
        }
    }

    static func checkNumberRange(_ val: Any?, _ min: Double, _ max: Double, _ path: String, _ errors: inout [String]) {
        guard let n = RawJSON.number(val), !n.isNaN, n >= min, n <= max else {
            errors.append("\(path) must be a number between \(cleanNumber(min)) and \(cleanNumber(max))")
            return
        }
    }

    static func checkStringArray(_ val: Any?, _ path: String, _ errors: inout [String], minLen: Int = 0) {
        guard let arr = RawJSON.array(val) else {
            errors.append("\(path) must be an array of strings")
            return
        }
        if arr.count < minLen {
            errors.append("\(path) must contain at least \(minLen) item(s)")
        }
        for (idx, item) in arr.enumerated() {
            if let s = RawJSON.string(item), !jsTrim(s).isEmpty { continue }
            errors.append("\(path)[\(idx)] must be a non-empty string")
        }
    }

    static func isPositiveInteger(_ val: Any?) -> Bool {
        guard let n = RawJSON.number(val), let i = Int(exactly: n), i >= 1 else { return false }
        return true
    }

    static func isVersionOne(_ val: Any?) -> Bool {
        RawJSON.number(val) == 1
    }

    // MARK: Composite checks

    static func validateColorScheme(_ val: Any?, _ path: String, _ errors: inout [String], partial: Bool = false) {
        guard let rec = RawJSON.record(val) else {
            errors.append("\(path) must be an object")
            return
        }
        for key in colorKeys {
            if !RawJSON.isDefined(rec, key) {
                if !partial { errors.append("\(path).\(key) is required") }
            } else {
                checkHexColor(rec[key], "\(path).\(key)", &errors)
            }
        }
    }

    static func validateDials(_ val: Any?, _ path: String, _ errors: inout [String]) {
        guard let rec = RawJSON.record(val) else {
            errors.append("\(path) must be an object")
            return
        }
        for key in ["density", "warmth", "borderClarity", "roundness", "motion"] {
            checkNumberRange(rec[key], 0, 100, "\(path).\(key)", &errors)
        }
    }

    static func validateDials3D(_ val: Any?, _ path: String, _ errors: inout [String]) {
        guard let rec = RawJSON.record(val) else {
            errors.append("\(path) must be an object")
            return
        }
        if !(RawJSON.string(rec["lightingMood"]).map(lightingMoods.contains) ?? false) {
            errors.append("\(path).lightingMood is invalid")
        }
        if !(RawJSON.string(rec["materialFeel"]).map(materialFeels.contains) ?? false) {
            errors.append("\(path).materialFeel is invalid")
        }
        if !(RawJSON.string(rec["cameraPerspective"]).map(cameraPerspectives.contains) ?? false) {
            errors.append("\(path).cameraPerspective is invalid")
        }
        if !(RawJSON.string(rec["motionBudget"]).map(motionBudgets.contains) ?? false) {
            errors.append("\(path).motionBudget is invalid")
        }
        checkHexColor(rec["baseMaterialColor"], "\(path).baseMaterialColor", &errors)
        checkHexColor(rec["accentMaterialColor"], "\(path).accentMaterialColor", &errors)
        checkHexColor(rec["backdropLight"], "\(path).backdropLight", &errors)
        checkHexColor(rec["backdropDark"], "\(path).backdropDark", &errors)
    }

    /// Returns whether platform `3d` is enabled.
    @discardableResult
    static func validateProjectInfo(_ val: Any?, _ path: String, _ errors: inout [String]) -> Bool {
        guard let rec = RawJSON.record(val) else {
            errors.append("\(path) must be an object")
            return false
        }
        checkNonEmptyString(rec["name"], "\(path).name", &errors)
        if !(RawJSON.string(rec["slug"]).map(isSlug) ?? false) {
            errors.append("\(path).slug must be kebab-case (e.g. harmonic-field)")
        }
        checkNonEmptyString(rec["oneLiner"], "\(path).oneLiner", &errors)
        checkNonEmptyString(rec["audience"], "\(path).audience", &errors)

        var has3d = false
        if let platformsArr = RawJSON.array(rec["platforms"]), !platformsArr.isEmpty {
            for (i, p) in platformsArr.enumerated() {
                guard let s = RawJSON.string(p), platforms.contains(s) else {
                    errors.append("\(path).platforms[\(i)] must be one of web, apple, 3d")
                    continue
                }
                if s == "3d" { has3d = true }
            }
        } else {
            errors.append("\(path).platforms must be a non-empty array")
        }
        checkStringArray(rec["references"], "\(path).references", &errors, minLen: 0)
        checkStringArray(rec["constraints"], "\(path).constraints", &errors, minLen: 0)
        return has3d
    }

    static func validateRealContent(_ val: Any?, _ path: String, _ errors: inout [String]) {
        guard let rec = RawJSON.record(val) else {
            errors.append("\(path) must be an object")
            return
        }
        checkNonEmptyString(rec["appTitle"], "\(path).appTitle", &errors)
        checkNonEmptyString(rec["primaryAction"], "\(path).primaryAction", &errors)
        checkNonEmptyString(rec["secondaryAction"], "\(path).secondaryAction", &errors)
        checkStringArray(rec["navItems"], "\(path).navItems", &errors, minLen: 1)

        if let metrics = RawJSON.array(rec["metrics"]), !metrics.isEmpty {
            for (i, m) in metrics.enumerated() {
                guard let mr = RawJSON.record(m) else {
                    errors.append("\(path).metrics[\(i)] must be an object")
                    continue
                }
                checkNonEmptyString(mr["label"], "\(path).metrics[\(i)].label", &errors)
                checkNonEmptyString(mr["value"], "\(path).metrics[\(i)].value", &errors)
                if RawJSON.isDefined(mr, "delta"), RawJSON.string(mr["delta"]) == nil {
                    errors.append("\(path).metrics[\(i)].delta must be a string")
                }
            }
        } else {
            errors.append("\(path).metrics must be a non-empty array")
        }

        checkNonEmptyString(rec["workspaceTitle"], "\(path).workspaceTitle", &errors)
        if let items = RawJSON.array(rec["workspaceItems"]), !items.isEmpty {
            for (i, item) in items.enumerated() {
                guard let ir = RawJSON.record(item) else {
                    errors.append("\(path).workspaceItems[\(i)] must be an object")
                    continue
                }
                for key in ["title", "subtitle", "status", "meta"] {
                    checkNonEmptyString(ir[key], "\(path).workspaceItems[\(i)].\(key)", &errors)
                }
            }
        } else {
            errors.append("\(path).workspaceItems must be a non-empty array")
        }

        checkNonEmptyString(rec["longStringSample"], "\(path).longStringSample", &errors)

        if let es = RawJSON.record(rec["emptyState"]) {
            checkNonEmptyString(es["title"], "\(path).emptyState.title", &errors)
            checkNonEmptyString(es["body"], "\(path).emptyState.body", &errors)
            checkNonEmptyString(es["action"], "\(path).emptyState.action", &errors)
        } else {
            errors.append("\(path).emptyState must be an object")
        }

        if let er = RawJSON.record(rec["errorState"]) {
            checkNonEmptyString(er["title"], "\(path).errorState.title", &errors)
            checkNonEmptyString(er["body"], "\(path).errorState.body", &errors)
            checkNonEmptyString(er["retryLabel"], "\(path).errorState.retryLabel", &errors)
        } else {
            errors.append("\(path).errorState must be an object")
        }

        if RawJSON.isDefined(rec, "sceneSubject") {
            if let ss = RawJSON.record(rec["sceneSubject"]) {
                checkNonEmptyString(ss["name"], "\(path).sceneSubject.name", &errors)
                checkNonEmptyString(ss["caption"], "\(path).sceneSubject.caption", &errors)
                if !(RawJSON.string(ss["presetKind"]).map(scenePresets.contains) ?? false) {
                    errors.append("\(path).sceneSubject.presetKind is invalid")
                }
            } else {
                errors.append("\(path).sceneSubject must be an object")
            }
        }
    }

    static func validateCandidate(_ val: Any?, _ path: String, has3d: Bool, _ errors: inout [String]) {
        guard let rec = RawJSON.record(val) else {
            errors.append("\(path) must be an object")
            return
        }
        for key in ["id", "name", "tagline", "rationale", "referenceMetaphor"] {
            checkNonEmptyString(rec[key], "\(path).\(key)", &errors)
        }

        if let palette = RawJSON.record(rec["palette"]) {
            validateColorScheme(palette["light"], "\(path).palette.light", &errors)
            validateColorScheme(palette["dark"], "\(path).palette.dark", &errors)
            if RawJSON.isDefined(palette, "highContrastLight") {
                validateColorScheme(palette["highContrastLight"], "\(path).palette.highContrastLight", &errors, partial: true)
            }
            if RawJSON.isDefined(palette, "highContrastDark") {
                validateColorScheme(palette["highContrastDark"], "\(path).palette.highContrastDark", &errors, partial: true)
            }
        } else {
            errors.append("\(path).palette must be an object")
        }

        if let typo = RawJSON.record(rec["typography"]) {
            checkNonEmptyString(typo["displayFont"], "\(path).typography.displayFont", &errors)
            checkNonEmptyString(typo["bodyFont"], "\(path).typography.bodyFont", &errors)
            checkNonEmptyString(typo["monoFont"], "\(path).typography.monoFont", &errors)
            if !(RawJSON.string(typo["appleFontDesign"]).map(appleFontDesigns.contains) ?? false) {
                errors.append("\(path).typography.appleFontDesign is invalid")
            }
            checkNumberRange(typo["baseSizePx"], 12, 20, "\(path).typography.baseSizePx", &errors)
            checkNumberRange(typo["scaleRatio"], 1.1, 1.5, "\(path).typography.scaleRatio", &errors)
        } else {
            errors.append("\(path).typography must be an object")
        }

        validateDials(rec["defaultDials"], "\(path).defaultDials", &errors)

        if has3d {
            if !RawJSON.isDefined(rec, "default3D") {
                errors.append("\(path).default3D is required when platform \"3d\" is enabled")
            } else {
                validateDials3D(rec["default3D"], "\(path).default3D", &errors)
            }
        } else if RawJSON.isDefined(rec, "default3D") {
            validateDials3D(rec["default3D"], "\(path).default3D", &errors)
        }

        if RawJSON.isDefined(rec, "layoutProfile") {
            validateLayoutProfile(rec["layoutProfile"], "\(path).layoutProfile", &errors)
        }
    }

    static func validateLayoutProfile(_ val: Any?, _ path: String, _ errors: inout [String]) {
        guard let rec = RawJSON.record(val) else {
            errors.append("\(path) must be an object")
            return
        }
        if !(RawJSON.string(rec["navigation"]).map(layoutNavigationPatterns.contains) ?? false) {
            errors.append("\(path).navigation is invalid")
        }
        if !(RawJSON.string(rec["surfaceTreatment"]).map(layoutSurfaceTreatments.contains) ?? false) {
            errors.append("\(path).surfaceTreatment is invalid")
        }
        if !(RawJSON.string(rec["contentLayout"]).map(layoutContentPatterns.contains) ?? false) {
            errors.append("\(path).contentLayout is invalid")
        }
        if !(RawJSON.string(rec["viewportFocus"]).map(layoutViewportFocuses.contains) ?? false) {
            errors.append("\(path).viewportFocus is invalid")
        }
    }

    static func validateRelativeSafePath(_ val: Any?, _ fieldPath: String, _ errors: inout [String]) {
        guard let s = RawJSON.string(val), !jsTrim(s).isEmpty else {
            errors.append("\(fieldPath) must be a non-empty string")
            return
        }
        if s.contains("\0") {
            errors.append("\(fieldPath) must not contain null bytes")
            return
        }
        if s.hasPrefix("/") || s.hasPrefix("\\") || windowsDriveRegex.test(s) {
            errors.append("\(fieldPath) must be a project-relative path")
            return
        }
        if splitPathSegments(s).contains("..") {
            errors.append("\(fieldPath) must not escape project directory with '..'")
        }
    }

    /// `value.split(/[\\/]/)`.
    static func splitPathSegments(_ value: String) -> [String] {
        value.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "/" || $0 == "\\" }).map(String.init)
    }

    static func normalizeDraftTargetKey(path: String, entryPoint: String?) -> String {
        let normPath = splitPathSegments(jsTrim(path)).filter { !$0.isEmpty && $0 != "." }.joined(separator: "/")
        let normEntry = entryPoint.map {
            splitPathSegments(jsTrim($0)).filter { !$0.isEmpty && $0 != "." }.joined(separator: "/")
        } ?? ""
        return "\(normPath)#\(normEntry)"
    }

    static func validateSessionDrafts(
        _ val: Any?,
        validCandidateIds: Set<String> = [],
        _ errors: inout [String]
    ) {
        guard let arr = RawJSON.array(val) else {
            errors.append("drafts must be an array")
            return
        }
        if arr.count > 16 {
            errors.append("drafts must contain at most 16 items")
        }
        var seenIds = Set<String>()
        var targetOwnerByKey: [String: String] = [:]
        for (idx, d) in arr.enumerated() {
            let p = "drafts[\(idx)]"
            guard let rec = RawJSON.record(d) else {
                errors.append("\(p) must be an object")
                continue
            }
            if let id = RawJSON.string(rec["id"]), isDraftId(id) {
                if seenIds.contains(id) {
                    errors.append("\(p).id \"\(id)\" is duplicated")
                } else {
                    seenIds.insert(id)
                }
            } else {
                errors.append("\(p).id must match \(draftIdPattern)")
            }
            checkNonEmptyString(rec["label"], "\(p).label", &errors)
            validateRelativeSafePath(rec["path"], "\(p).path", &errors)
            var candidateIdValue: String?
            if RawJSON.isDefined(rec, "candidateId") {
                checkNonEmptyString(rec["candidateId"], "\(p).candidateId", &errors)
                if let cid = RawJSON.string(rec["candidateId"]).map(jsTrim), !cid.isEmpty {
                    candidateIdValue = cid
                    if !validCandidateIds.isEmpty && !validCandidateIds.contains(cid) {
                        errors.append("\(p).candidateId \"\(cid)\" does not match any candidate id")
                    }
                }
            }
            if RawJSON.isDefined(rec, "entryPoint") {
                validateRelativeSafePath(rec["entryPoint"], "\(p).entryPoint", &errors)
            }
            if let cid = candidateIdValue, let rawPath = RawJSON.string(rec["path"]), !jsTrim(rawPath).isEmpty {
                let targetKey = normalizeDraftTargetKey(path: rawPath, entryPoint: RawJSON.string(rec["entryPoint"]))
                if let existingOwner = targetOwnerByKey[targetKey], existingOwner != cid {
                    errors.append(
                        "\(p) shares the same draft file (\(targetKey)) across distinct candidates \"\(existingOwner)\" and \"\(cid)\"; each candidate must render its own structural draft"
                    )
                } else {
                    targetOwnerByKey[targetKey] = cid
                }
            }
        }
    }

    // MARK: Inter-candidate structural diversity

    private struct CandidateDiversitySummary {
        let index: Int
        let id: String
        let density: Double
        let borderClarity: Double
        let roundness: Double
        let displayFontPrimary: String
        let bodyFontPrimary: String
        let appleFontDesign: String
        let baseSizePx: Double
        let scaleRatio: Double
        let layoutNav: String?
        let layoutSurface: String?
        let layoutContent: String?
        let layoutFocus: String?
        let lightingMood: String?
        let materialFeel: String?
        let cameraPerspective: String?

        var hasLayoutProfile: Bool {
            layoutNav != nil && layoutSurface != nil && layoutContent != nil && layoutFocus != nil
        }

        func sharesLayoutArchetype(with other: CandidateDiversitySummary) -> Bool {
            guard hasLayoutProfile && other.hasLayoutProfile else { return false }
            return layoutNav == other.layoutNav &&
                layoutContent == other.layoutContent &&
                layoutSurface == other.layoutSurface
        }

        func layoutProfileDiffers(from other: CandidateDiversitySummary) -> Bool {
            guard hasLayoutProfile && other.hasLayoutProfile else { return false }
            return layoutNav != other.layoutNav ||
                layoutSurface != other.layoutSurface ||
                layoutContent != other.layoutContent ||
                layoutFocus != other.layoutFocus
        }

        func spatialDialL1(from other: CandidateDiversitySummary) -> Double {
            abs(density - other.density) +
                abs(borderClarity - other.borderClarity) +
                abs(roundness - other.roundness)
        }

        func typographyDiffers(from other: CandidateDiversitySummary) -> Bool {
            if displayFontPrimary != other.displayFontPrimary { return true }
            if bodyFontPrimary != other.bodyFontPrimary { return true }
            if appleFontDesign != other.appleFontDesign { return true }
            if abs(scaleRatio - other.scaleRatio) >= 0.08 { return true }
            if abs(baseSizePx - other.baseSizePx) >= 2.0 { return true }
            return false
        }
    }

    static func normalizePrimaryFontFamily(_ raw: String) -> String {
        let first = raw.split(separator: ",", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? raw
        let stripped = first.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "'\"")))
        return stripped.lowercased()
    }

    private static func extractDiversitySummary(_ val: Any?, index: Int) -> CandidateDiversitySummary? {
        guard let rec = RawJSON.record(val),
              let id = RawJSON.string(rec["id"]), !jsTrim(id).isEmpty,
              let dials = RawJSON.record(rec["defaultDials"]),
              let density = RawJSON.number(dials["density"]),
              let borderClarity = RawJSON.number(dials["borderClarity"]),
              let roundness = RawJSON.number(dials["roundness"]),
              let typo = RawJSON.record(rec["typography"]),
              let displayFont = RawJSON.string(typo["displayFont"]),
              let bodyFont = RawJSON.string(typo["bodyFont"]),
              let appleDesign = RawJSON.string(typo["appleFontDesign"]),
              let baseSizePx = RawJSON.number(typo["baseSizePx"]),
              let scaleRatio = RawJSON.number(typo["scaleRatio"])
        else {
            return nil
        }
        let lp = RawJSON.record(rec["layoutProfile"])
        let d3 = RawJSON.record(rec["default3D"])
        return CandidateDiversitySummary(
            index: index,
            id: id,
            density: density,
            borderClarity: borderClarity,
            roundness: roundness,
            displayFontPrimary: normalizePrimaryFontFamily(displayFont),
            bodyFontPrimary: normalizePrimaryFontFamily(bodyFont),
            appleFontDesign: appleDesign,
            baseSizePx: baseSizePx,
            scaleRatio: scaleRatio,
            layoutNav: lp.flatMap { RawJSON.string($0["navigation"]) },
            layoutSurface: lp.flatMap { RawJSON.string($0["surfaceTreatment"]) },
            layoutContent: lp.flatMap { RawJSON.string($0["contentLayout"]) },
            layoutFocus: lp.flatMap { RawJSON.string($0["viewportFocus"]) },
            lightingMood: d3.flatMap { RawJSON.string($0["lightingMood"]) },
            materialFeel: d3.flatMap { RawJSON.string($0["materialFeel"]) },
            cameraPerspective: d3.flatMap { RawJSON.string($0["cameraPerspective"]) }
        )
    }

    static func candidateDiversityIssues(_ candidates: [Any], has3d: Bool) -> [String] {
        let summaries = candidates.enumerated().compactMap { extractDiversitySummary($1, index: $0) }
        guard summaries.count >= 2 else { return [] }
        var issues: [String] = []
        for i in 0..<summaries.count {
            for j in (i + 1)..<summaries.count {
                let a = summaries[i]
                let b = summaries[j]
                if a.sharesLayoutArchetype(with: b) {
                    issues.append(
                        "candidates[\(a.index)] (\"\(a.id)\") and candidates[\(b.index)] (\"\(b.id)\") share the same layoutProfile archetype (\(a.layoutNav ?? ""), \(a.layoutContent ?? ""), \(a.layoutSurface ?? "")); vary layout structure rather than only colors"
                    )
                } else {
                    let spatialL1 = a.spatialDialL1(from: b)
                    if !a.layoutProfileDiffers(from: b) && spatialL1 < 30 && !a.typographyDiffers(from: b) {
                        issues.append(
                            "candidates[\(a.index)] (\"\(a.id)\") and candidates[\(b.index)] (\"\(b.id)\") appear to be a palette-only swap (spatialDialL1=\(cleanNumber(spatialL1)) < 30 with identical typography and no layoutProfile divergence); vary layoutProfile, density/borderClarity/roundness, or typography"
                        )
                    }
                }
                if has3d,
                   let lmA = a.lightingMood, let lmB = b.lightingMood,
                   let mfA = a.materialFeel, let mfB = b.materialFeel,
                   let cpA = a.cameraPerspective, let cpB = b.cameraPerspective,
                   lmA == lmB && mfA == mfB && cpA == cpB {
                    issues.append(
                        "candidates[\(a.index)] (\"\(a.id)\") and candidates[\(b.index)] (\"\(b.id)\") share identical 3D structural axes (\(lmA), \(mfA), \(cpA)); vary at least one of lightingMood, materialFeel, or cameraPerspective"
                    )
                }
            }
        }
        return issues
    }

    /// Extracts structural HTML skeleton tokens (stripping `<style>`, `<script>`, comments, hex colors, and text nodes)
    /// for advisory similarity checks across distinct-candidate HTML drafts.
    static func extractHTMLStructureTokens(_ html: String) -> Set<String> {
        var cleaned = html
        for pattern in [
            "(?is)<style[^>]*>.*?</style>",
            "(?is)<script[^>]*>.*?</script>",
            "(?is)<!--.*?-->",
        ] {
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let range = NSRange(cleaned.startIndex..<cleaned.endIndex, in: cleaned)
                cleaned = regex.stringByReplacingMatches(in: cleaned, range: range, withTemplate: " ")
            }
        }
        guard let tagRegex = try? NSRegularExpression(pattern: "<([a-zA-Z][a-zA-Z0-9-]*)([^>]*)>") else {
            return []
        }
        let range = NSRange(cleaned.startIndex..<cleaned.endIndex, in: cleaned)
        let matches = tagRegex.matches(in: cleaned, range: range)
        let layoutKeywords: Set<String> = [
            "grid", "flex", "sidebar", "rail", "split", "tabs", "tabbar", "bento",
            "table", "inspector", "drawer", "toolbar", "canvas", "stage", "column",
            "header", "nav", "aside", "main", "section", "footer", "article", "form",
        ]
        var tokens: [String] = []
        for match in matches {
            guard let tagRange = Range(match.range(at: 1), in: cleaned) else { continue }
            let tag = cleaned[tagRange].lowercased()
            if ["meta", "link", "title", "head", "html", "br", "hr"].contains(tag) { continue }
            var layoutHints: [String] = []
            if let attrRange = Range(match.range(at: 2), in: cleaned) {
                let attrs = cleaned[attrRange].lowercased()
                let words = attrs.components(separatedBy: CharacterSet.alphanumerics.inverted)
                for word in words where layoutKeywords.contains(word) && !layoutHints.contains(word) {
                    layoutHints.append(word)
                }
            }
            if layoutHints.isEmpty {
                tokens.append(tag)
            } else {
                tokens.append("\(tag):\(layoutHints.sorted().joined(separator: "."))")
            }
        }
        var shingles = Set<String>()
        if tokens.count < 3 {
            return Set(tokens)
        }
        for i in 0...(tokens.count - 3) {
            shingles.insert("\(tokens[i])>\(tokens[i + 1])>\(tokens[i + 2])")
        }
        return shingles
    }

    static func jaccardSimilarity(_ a: Set<String>, _ b: Set<String>) -> Double {
        let union = a.union(b)
        guard !union.isEmpty else { return 0 }
        return Double(a.intersection(b).count) / Double(union.count)
    }

    /// Non-blocking structural diversity advisories (Round 2+ low divergence, HTML draft DOM clone check).
    public static func sessionAdvisories(_ raw: Any?, projectDir: String? = nil) -> [String] {
        guard let rec = RawJSON.record(raw) else { return [] }
        var advisories: [String] = []
        let parsedRound = RawJSON.number(rec["round"]).flatMap { Int(exactly: $0) }
        var dummyErrors: [String] = []
        let has3d = validateProjectInfo(rec["project"], "project", &dummyErrors)

        if let round = parsedRound, round >= 2,
           let candidates = RawJSON.array(rec["candidates"]), (2...3).contains(candidates.count) {
            for issue in candidateDiversityIssues(candidates, has3d: has3d) {
                advisories.append("Round \(round) advisory: \(issue)")
            }
        }

        if let projectDir, let drafts = RawJSON.array(rec["drafts"]), drafts.count >= 2 {
            var htmlTokensByCandidate: [(candidateId: String, draftId: String, tokens: Set<String>)] = []
            let absProject = DWPath.resolve(projectDir)
            let realProjectRoot = DWPath.realpath(absProject) ?? absProject
            let rootPrefix = realProjectRoot.hasSuffix("/") ? realProjectRoot : realProjectRoot + "/"
            for item in drafts {
                guard let drec = RawJSON.record(item),
                      let cid = RawJSON.string(drec["candidateId"]).map(jsTrim), !cid.isEmpty,
                      let did = RawJSON.string(drec["id"]),
                      let relPath = RawJSON.string(drec["path"]), !jsTrim(relPath).isEmpty
                else { continue }
                var pathErrors: [String] = []
                validateRelativeSafePath(relPath, "draft.path", &pathErrors)
                if let rawEntry = drec["entryPoint"], !(rawEntry is NSNull) {
                    validateRelativeSafePath(rawEntry, "draft.entryPoint", &pathErrors)
                }
                guard pathErrors.isEmpty else { continue }
                var candidatePath = DWPath.join(absProject, relPath)
                if let entry = RawJSON.string(drec["entryPoint"]), !jsTrim(entry).isEmpty {
                    candidatePath = DWPath.join(candidatePath, entry)
                } else if DWPath.isDirectory(candidatePath) {
                    candidatePath = DWPath.join(candidatePath, "index.html")
                }
                guard candidatePath.lowercased().hasSuffix(".html") || candidatePath.lowercased().hasSuffix(".htm"),
                      let realCandidate = DWPath.realpath(candidatePath),
                      realCandidate == realProjectRoot || realCandidate.hasPrefix(rootPrefix),
                      let html = try? DWFile.readText(realCandidate)
                else { continue }
                let tokens = extractHTMLStructureTokens(html)
                if tokens.count >= 6 {
                    htmlTokensByCandidate.append((cid, did, tokens))
                }
            }
            for i in 0..<htmlTokensByCandidate.count {
                for j in (i + 1)..<htmlTokensByCandidate.count {
                    let a = htmlTokensByCandidate[i]
                    let b = htmlTokensByCandidate[j]
                    guard a.candidateId != b.candidateId else { continue }
                    let sim = jaccardSimilarity(a.tokens, b.tokens)
                    if sim >= 0.92 {
                        let pct = Int((sim * 100).rounded())
                        advisories.append(
                            "Draft HTML structure advisory: \"\(a.draftId)\" (\(a.candidateId)) and \"\(b.draftId)\" (\(b.candidateId)) have \(pct)% DOM skeleton overlap; verify with the grayscale wireframe silhouette test and diverge layout topology"
                        )
                    }
                }
            }
        }
        return advisories
    }

    // MARK: Public raw validators

    public static func sessionErrors(_ raw: Any?) -> [String] {
        guard let rec = RawJSON.record(raw) else { return ["Session root must be an object"] }
        var errors: [String] = []
        if !isVersionOne(rec["version"]) { errors.append("version must be 1") }
        if !isPositiveInteger(rec["round"]) { errors.append("round must be a positive integer") }
        let has3d = validateProjectInfo(rec["project"], "project", &errors)
        validateRealContent(rec["realContent"], "realContent", &errors)

        var seenIds = Set<String>()
        if let candidates = RawJSON.array(rec["candidates"]), (2...3).contains(candidates.count) {
            for (idx, c) in candidates.enumerated() {
                validateCandidate(c, "candidates[\(idx)]", has3d: has3d, &errors)
                if let cr = RawJSON.record(c), let cid = RawJSON.string(cr["id"]) {
                    if seenIds.contains(cid) {
                        errors.append("candidates[\(idx)].id \"\(cid)\" is duplicated")
                    }
                    seenIds.insert(cid)
                }
            }
            if RawJSON.number(rec["round"]).flatMap({ Int(exactly: $0) }) == 1 {
                errors.append(contentsOf: candidateDiversityIssues(candidates, has3d: has3d))
            }
        } else {
            errors.append("candidates must contain 2 or 3 contrasting directions")
        }

        if RawJSON.isDefined(rec, "drafts") {
            validateSessionDrafts(rec["drafts"], validCandidateIds: seenIds, &errors)
        }
        return errors
    }

    public static func feedbackErrors(_ raw: Any?) -> [String] {
        guard let rec = RawJSON.record(raw) else { return ["Feedback root must be an object"] }
        var errors: [String] = []
        if !isVersionOne(rec["version"]) { errors.append("version must be 1") }
        if !isPositiveInteger(rec["round"]) { errors.append("round must be a positive integer") }
        checkNonEmptyString(rec["timestamp"], "timestamp", &errors)
        checkNonEmptyString(rec["selectedCandidateId"], "selectedCandidateId", &errors)
        validateDials(rec["dials"], "dials", &errors)
        if RawJSON.isDefined(rec, "dials3D") {
            validateDials3D(rec["dials3D"], "dials3D", &errors)
        }
        if let rejected = RawJSON.array(rec["rejectedPatterns"]) {
            for (idx, r) in rejected.enumerated() where RawJSON.string(r) == nil {
                errors.append("rejectedPatterns[\(idx)] must be a string")
            }
        } else {
            errors.append("rejectedPatterns must be an array")
        }
        if RawJSON.string(rec["notes"]) == nil {
            errors.append("notes must be a string")
        }
        appendDecisionIntentError(rec, &errors)
        return errors
    }

    static func appendDecisionIntentError(_ rec: [String: Any], _ errors: inout [String]) {
        guard RawJSON.isDefined(rec, "decision") else { return }
        let value = RawJSON.string(rec["decision"])
        if value != "revise" && value != "reject" && value != "hold" {
            errors.append("decision must be \"revise\", \"reject\", or \"hold\"")
        }
    }

    public static func decisionsErrors(_ raw: Any?) -> [String] {
        guard let rec = RawJSON.record(raw) else { return ["Decisions root must be an object"] }
        var errors: [String] = []
        if !isVersionOne(rec["version"]) { errors.append("version must be 1") }
        checkNonEmptyString(rec["lockedAt"], "lockedAt", &errors)
        let has3d = validateProjectInfo(rec["project"], "project", &errors)
        validateCandidate(rec["selectedCandidate"], "selectedCandidate", has3d: has3d, &errors)
        validateDials(rec["dials"], "dials", &errors)
        if has3d {
            if !RawJSON.isDefined(rec, "dials3D") {
                errors.append("dials3D is required when platform \"3d\" is enabled")
            } else {
                validateDials3D(rec["dials3D"], "dials3D", &errors)
            }
        } else if RawJSON.isDefined(rec, "dials3D") {
            validateDials3D(rec["dials3D"], "dials3D", &errors)
        }
        if RawJSON.array(rec["rejectedPatterns"]) == nil {
            errors.append("rejectedPatterns must be an array")
        }
        if RawJSON.string(rec["notes"]) == nil {
            errors.append("notes must be a string")
        }
        appendDecisionIntentError(rec, &errors)
        validateRealContent(rec["realContent"], "realContent", &errors)
        return errors
    }

    enum LeafKind: String {
        case string, number, boolean, vec3
    }

    static func validateDtcgLeaf(_ val: Any?, _ kind: LeafKind, _ path: String, _ errors: inout [String]) {
        guard let rec = RawJSON.record(val) else {
            errors.append("\(path) must be a DTCG token object")
            return
        }
        if !(RawJSON.string(rec["$type"]).map { !jsTrim($0).isEmpty } ?? false) {
            errors.append("\(path).$type must be a non-empty string")
        }
        switch kind {
        case .vec3:
            let arr = RawJSON.array(rec["$value"])
            let ok = arr.map { a in a.count == 3 && a.allSatisfy { RawJSON.number($0).map { !$0.isNaN } ?? false } } ?? false
            if !ok { errors.append("\(path).$value must be a 3-number tuple") }
        case .string:
            if RawJSON.string(rec["$value"]) == nil { errors.append("\(path).$value must be of type string") }
        case .number:
            if RawJSON.number(rec["$value"]) == nil { errors.append("\(path).$value must be of type number") }
        case .boolean:
            if RawJSON.bool(rec["$value"]) == nil { errors.append("\(path).$value must be of type boolean") }
        }
    }

    public static func dtcgTokenErrors(_ raw: Any?) -> [String] {
        guard let rec = RawJSON.record(raw) else { return ["tokens.json root must be an object"] }
        var errors: [String] = []
        if let meta = RawJSON.record(rec["meta"]) {
            for key in ["project", "slug", "directionId", "directionName"] {
                checkNonEmptyString(meta[key], "meta.\(key)", &errors)
            }
        } else {
            errors.append("meta must be an object")
        }

        if let color = RawJSON.record(rec["color"]) {
            for mode in ["light", "dark", "highContrastLight", "highContrastDark"] {
                guard let scheme = RawJSON.record(color[mode]) else {
                    errors.append("color.\(mode) must be an object")
                    continue
                }
                for key in colorKeys {
                    let leaf = scheme[key]
                    validateDtcgLeaf(leaf, .string, "color.\(mode).\(key)", &errors)
                    if let lr = RawJSON.record(leaf) {
                        checkHexColor(lr["$value"], "color.\(mode).\(key).$value", &errors)
                    }
                }
            }
        } else {
            errors.append("color must be an object")
        }

        if let typo = RawJSON.record(rec["typography"]) {
            if let ff = RawJSON.record(typo["fontFamily"]) {
                for key in ["display", "body", "mono"] {
                    validateDtcgLeaf(ff[key], .string, "typography.fontFamily.\(key)", &errors)
                }
            } else {
                errors.append("typography.fontFamily must be an object")
            }
            validateDtcgLeaf(typo["appleDesign"], .string, "typography.appleDesign", &errors)
            if let size = RawJSON.record(typo["size"]) {
                for key in ["caption", "body", "callout", "headline", "title", "display"] {
                    validateDtcgLeaf(size[key], .string, "typography.size.\(key)", &errors)
                }
            } else {
                errors.append("typography.size must be an object")
            }
            if let lh = RawJSON.record(typo["lineHeight"]) {
                for key in ["tight", "normal", "relaxed"] {
                    validateDtcgLeaf(lh[key], .number, "typography.lineHeight.\(key)", &errors)
                }
            } else {
                errors.append("typography.lineHeight must be an object")
            }
        } else {
            errors.append("typography must be an object")
        }

        let groups: [(String, [String])] = [
            ("spacing", ["xs", "sm", "md", "lg", "xl", "xxl", "panelPadding", "rowGap"]),
            ("radius", ["none", "sm", "md", "lg", "pill"]),
            ("border", ["width", "strongWidth", "focusRingWidth"]),
        ]
        for (group, keys) in groups {
            guard let g = RawJSON.record(rec[group]) else {
                errors.append("\(group) must be an object")
                continue
            }
            for key in keys {
                validateDtcgLeaf(g[key], .string, "\(group).\(key)", &errors)
            }
        }

        if let motion = RawJSON.record(rec["motion"]) {
            validateDtcgLeaf(motion["durationFast"], .string, "motion.durationFast", &errors)
            validateDtcgLeaf(motion["durationBase"], .string, "motion.durationBase", &errors)
            validateDtcgLeaf(motion["durationSlow"], .string, "motion.durationSlow", &errors)
            validateDtcgLeaf(motion["easing"], .string, "motion.easing", &errors)
            validateDtcgLeaf(motion["springResponse"], .number, "motion.springResponse", &errors)
            validateDtcgLeaf(motion["springDamping"], .number, "motion.springDamping", &errors)
            validateDtcgLeaf(motion["reducedMotionPolicy"], .string, "motion.reducedMotionPolicy", &errors)
        } else {
            errors.append("motion must be an object")
        }
        return errors
    }

    static func validateLightRig(_ val: Any?, _ path: String, _ errors: inout [String]) {
        guard let rec = RawJSON.record(val) else {
            errors.append("\(path) must be an object")
            return
        }
        validateDtcgLeaf(rec["color"], .string, "\(path).color", &errors)
        if let c = RawJSON.record(rec["color"]) {
            checkHexColor(c["$value"], "\(path).color.$value", &errors)
        }
        validateDtcgLeaf(rec["intensity"], .number, "\(path).intensity", &errors)
        validateDtcgLeaf(rec["position"], .vec3, "\(path).position", &errors)
        validateDtcgLeaf(rec["castShadow"], .boolean, "\(path).castShadow", &errors)
    }

    static func validatePbrMaterial(_ val: Any?, _ path: String, _ errors: inout [String]) {
        guard let rec = RawJSON.record(val) else {
            errors.append("\(path) must be an object")
            return
        }
        validateDtcgLeaf(rec["color"], .string, "\(path).color", &errors)
        if let c = RawJSON.record(rec["color"]) {
            checkHexColor(c["$value"], "\(path).color.$value", &errors)
        }
        for key in ["roughness", "metalness", "ior", "envIntensity", "transmission", "clearcoat"] {
            validateDtcgLeaf(rec[key], .number, "\(path).\(key)", &errors)
        }
        validateDtcgLeaf(rec["wireframe"], .boolean, "\(path).wireframe", &errors)
        validateDtcgLeaf(rec["emissive"], .string, "\(path).emissive", &errors)
        if let e = RawJSON.record(rec["emissive"]) {
            checkHexColor(e["$value"], "\(path).emissive.$value", &errors)
        }
        validateDtcgLeaf(rec["emissiveIntensity"], .number, "\(path).emissiveIntensity", &errors)
    }

    public static func tokens3DErrors(_ raw: Any?) -> [String] {
        guard let rec = RawJSON.record(raw) else { return ["tokens.3d.json root must be an object"] }
        var errors: [String] = []
        if let meta = RawJSON.record(rec["meta"]) {
            for key in ["project", "slug", "directionId"] {
                checkNonEmptyString(meta[key], "meta.\(key)", &errors)
            }
            if !(RawJSON.string(meta["lightingMood"]).map(lightingMoods.contains) ?? false) {
                errors.append("meta.lightingMood is invalid")
            }
            if !(RawJSON.string(meta["materialFeel"]).map(materialFeels.contains) ?? false) {
                errors.append("meta.materialFeel is invalid")
            }
            if !(RawJSON.string(meta["cameraPerspective"]).map(cameraPerspectives.contains) ?? false) {
                errors.append("meta.cameraPerspective is invalid")
            }
            if !(RawJSON.string(meta["motionBudget"]).map(motionBudgets.contains) ?? false) {
                errors.append("meta.motionBudget is invalid")
            }
        } else {
            errors.append("meta must be an object")
        }

        if let lighting = RawJSON.record(rec["lighting"]) {
            validateDtcgLeaf(lighting["ambientIntensity"], .number, "lighting.ambientIntensity", &errors)
            validateDtcgLeaf(lighting["envMapIntensity"], .number, "lighting.envMapIntensity", &errors)
            validateDtcgLeaf(lighting["maxShadowCastingLights"], .number, "lighting.maxShadowCastingLights", &errors)
            if let msl = RawJSON.record(lighting["maxShadowCastingLights"]),
               let v = RawJSON.number(msl["$value"]), v > 2 {
                errors.append("lighting.maxShadowCastingLights.$value must be <= 2")
            }
            validateLightRig(lighting["key"], "lighting.key", &errors)
            validateLightRig(lighting["fill"], "lighting.fill", &errors)
            validateLightRig(lighting["rim"], "lighting.rim", &errors)
        } else {
            errors.append("lighting must be an object")
        }

        if let materials = RawJSON.record(rec["materials"]) {
            for key in ["primary", "secondary", "accent", "ground"] {
                validatePbrMaterial(materials[key], "materials.\(key)", &errors)
            }
        } else {
            errors.append("materials must be an object")
        }

        if let camera = RawJSON.record(rec["camera"]) {
            validateDtcgLeaf(camera["projection"], .string, "camera.projection", &errors)
            validateDtcgLeaf(camera["fovDeg"], .number, "camera.fovDeg", &errors)
            validateDtcgLeaf(camera["near"], .number, "camera.near", &errors)
            validateDtcgLeaf(camera["far"], .number, "camera.far", &errors)
            validateDtcgLeaf(camera["position"], .vec3, "camera.position", &errors)
            validateDtcgLeaf(camera["target"], .vec3, "camera.target", &errors)
        } else {
            errors.append("camera must be an object")
        }

        if let env = RawJSON.record(rec["environment"]) {
            validateDtcgLeaf(env["backdropLight"], .string, "environment.backdropLight", &errors)
            validateDtcgLeaf(env["backdropDark"], .string, "environment.backdropDark", &errors)
            validateDtcgLeaf(env["fogEnabled"], .boolean, "environment.fogEnabled", &errors)
            validateDtcgLeaf(env["fogNear"], .number, "environment.fogNear", &errors)
            validateDtcgLeaf(env["fogFar"], .number, "environment.fogFar", &errors)
            validateDtcgLeaf(env["groundGridVisible"], .boolean, "environment.groundGridVisible", &errors)
        } else {
            errors.append("environment must be an object")
        }

        if let budgets = RawJSON.record(rec["budgets"]) {
            for key in ["targetFps", "idleFps", "maxDrawCalls", "maxTriangles", "maxTextureMemoryMb"] {
                validateDtcgLeaf(budgets[key], .number, "budgets.\(key)", &errors)
            }
            validateDtcgLeaf(budgets["reducedMotionFallback"], .string, "budgets.reducedMotionFallback", &errors)
        } else {
            errors.append("budgets must be an object")
        }
        return errors
    }

    public static func allowlistErrors(_ raw: Any?) -> [String] {
        guard let rec = RawJSON.record(raw) else { return ["allowlist.json root must be an object"] }
        var errors: [String] = []
        if !isVersionOne(rec["version"]) { errors.append("version must be 1") }
        if let entries = RawJSON.array(rec["entries"]) {
            for (idx, entry) in entries.enumerated() {
                guard let er = RawJSON.record(entry) else {
                    errors.append("entries[\(idx)] must be an object")
                    continue
                }
                checkNonEmptyString(er["ruleId"], "entries[\(idx)].ruleId", &errors)
                checkNonEmptyString(er["path"], "entries[\(idx)].path", &errors)
                checkNonEmptyString(er["reason"], "entries[\(idx)].reason", &errors)
            }
        } else {
            errors.append("entries must be an array")
        }
        return errors
    }

    // MARK: Typed validation results

    static func finish<T: Decodable>(_ type: T.Type, _ raw: Any?, _ errors: [String]) -> ValidationResult<T> {
        if !errors.isEmpty { return .failure(ValidationFailure(errors: errors)) }
        guard let raw else { return .failure(ValidationFailure(errors: ["Missing JSON value"])) }
        do {
            return .success(try DWJSON.decode(type, fromRaw: raw))
        } catch {
            return .failure(ValidationFailure(errors: ["Failed to decode \(T.self): \(error)"]))
        }
    }

    public static func validateSessionSpec(_ raw: Any?) -> ValidationResult<SessionSpec> {
        finish(SessionSpec.self, raw, sessionErrors(raw))
    }

    public static func validateFeedbackSpec(_ raw: Any?) -> ValidationResult<FeedbackSpec> {
        finish(FeedbackSpec.self, raw, feedbackErrors(raw))
    }

    public static func validateDecisionsSpec(_ raw: Any?) -> ValidationResult<DecisionsSpec> {
        finish(DecisionsSpec.self, raw, decisionsErrors(raw))
    }

    public static func validateDtcgTokens(_ raw: Any?) -> ValidationResult<DtcgTokens> {
        finish(DtcgTokens.self, raw, dtcgTokenErrors(raw))
    }

    public static func validateTokens3D(_ raw: Any?) -> ValidationResult<Tokens3D> {
        finish(Tokens3D.self, raw, tokens3DErrors(raw))
    }

    public static func validateAllowlistSpec(_ raw: Any?) -> ValidationResult<AllowlistSpec> {
        finish(AllowlistSpec.self, raw, allowlistErrors(raw))
    }

    /// Validates a typed model by round-tripping it through JSON.
    public static func validate<T: Encodable>(_ value: T, with check: (Any?) -> [String]) -> [String] {
        do {
            return check(try DWJSON.rawObject(value))
        } catch {
            return ["Failed to encode \(T.self): \(error)"]
        }
    }

    public static func validate(_ session: SessionSpec) -> ValidationResult<SessionSpec> {
        let errors = validate(session, with: sessionErrors)
        return errors.isEmpty ? .success(session) : .failure(ValidationFailure(errors: errors))
    }

    public static func validate(_ decisions: DecisionsSpec) -> ValidationResult<DecisionsSpec> {
        let errors = validate(decisions, with: decisionsErrors)
        return errors.isEmpty ? .success(decisions) : .failure(ValidationFailure(errors: errors))
    }

    public static func validate(_ feedback: FeedbackSpec) -> ValidationResult<FeedbackSpec> {
        let errors = validate(feedback, with: feedbackErrors)
        return errors.isEmpty ? .success(feedback) : .failure(ValidationFailure(errors: errors))
    }

    public static func validate(_ tokens: DtcgTokens) -> ValidationResult<DtcgTokens> {
        let errors = validate(tokens, with: dtcgTokenErrors)
        return errors.isEmpty ? .success(tokens) : .failure(ValidationFailure(errors: errors))
    }

    public static func validate(_ tokens: Tokens3D) -> ValidationResult<Tokens3D> {
        let errors = validate(tokens, with: tokens3DErrors)
        return errors.isEmpty ? .success(tokens) : .failure(ValidationFailure(errors: errors))
    }

    public static func validate(_ allowlist: AllowlistSpec) -> ValidationResult<AllowlistSpec> {
        let errors = validate(allowlist, with: allowlistErrors)
        return errors.isEmpty ? .success(allowlist) : .failure(ValidationFailure(errors: errors))
    }

    // MARK: File helpers

    /// Reads, parses, and validates a JSON file.
    public static func load<T>(
        _ path: String, validator: (Any?) -> ValidationResult<T>
    ) throws -> ValidationResult<T> {
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        return validator(try DWJSON.parse(data))
    }
}

extension Result where Failure == ValidationFailure {
    public var value: Success? {
        if case .success(let v) = self { return v }
        return nil
    }

    public var errors: [String] {
        if case .failure(let f) = self { return f.errors }
        return []
    }

    public var isOK: Bool { value != nil }
}

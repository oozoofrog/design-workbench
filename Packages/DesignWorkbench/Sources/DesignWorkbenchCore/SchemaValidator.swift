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
        guard let n = RawJSON.number(val), n.isFinite, n == n.rounded(), n >= 1 else { return false }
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

    static func validateSessionDrafts(_ val: Any?, _ errors: inout [String]) {
        guard let arr = RawJSON.array(val) else {
            errors.append("drafts must be an array")
            return
        }
        if arr.count > 16 {
            errors.append("drafts must contain at most 16 items")
        }
        var seenIds = Set<String>()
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
            if RawJSON.isDefined(rec, "candidateId") {
                checkNonEmptyString(rec["candidateId"], "\(p).candidateId", &errors)
            }
            if RawJSON.isDefined(rec, "entryPoint") {
                validateRelativeSafePath(rec["entryPoint"], "\(p).entryPoint", &errors)
            }
        }
    }

    // MARK: Public raw validators

    public static func sessionErrors(_ raw: Any?) -> [String] {
        guard let rec = RawJSON.record(raw) else { return ["Session root must be an object"] }
        var errors: [String] = []
        if !isVersionOne(rec["version"]) { errors.append("version must be 1") }
        if !isPositiveInteger(rec["round"]) { errors.append("round must be a positive integer") }
        let has3d = validateProjectInfo(rec["project"], "project", &errors)
        validateRealContent(rec["realContent"], "realContent", &errors)

        if let candidates = RawJSON.array(rec["candidates"]), (2...3).contains(candidates.count) {
            var seenIds = Set<String>()
            for (idx, c) in candidates.enumerated() {
                validateCandidate(c, "candidates[\(idx)]", has3d: has3d, &errors)
                if let cr = RawJSON.record(c), let cid = RawJSON.string(cr["id"]) {
                    if seenIds.contains(cid) {
                        errors.append("candidates[\(idx)].id \"\(cid)\" is duplicated")
                    }
                    seenIds.insert(cid)
                }
            }
        } else {
            errors.append("candidates must contain 2 or 3 contrasting directions")
        }

        if RawJSON.isDefined(rec, "drafts") {
            validateSessionDrafts(rec["drafts"], &errors)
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

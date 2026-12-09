import Foundation

public struct CompileResult: Sendable, Equatable {
    public var projectDir: String
    public var writtenFiles: [String]
    public var tokens: DtcgTokens
    public var tokens3d: Tokens3D?
}

public struct DesignWorkbenchError: Error, Sendable, Equatable, CustomStringConvertible, LocalizedError {
    public let message: String

    public init(_ message: String) {
        self.message = message
    }

    public var description: String { message }
    public var errorDescription: String? { message }
}

/// Deterministic design environment compiler (`src/compiler/compile.ts`).
public enum DesignCompiler {
    public static func compileDesignEnvironment(
        projectDir: String, decisionsOverride: DecisionsSpec? = nil
    ) throws -> CompileResult {
        let absProject = DWPath.resolve(projectDir)
        let envDir = DWPath.join(absProject, ".design-env")
        let decisionsPath = DWPath.join(envDir, "decisions.json")

        let decisions: DecisionsSpec
        if let override = decisionsOverride {
            switch SchemaValidator.validate(override) {
            case .success(let v): decisions = v
            case .failure(let f):
                throw DesignWorkbenchError("Invalid decisions object:\n\(f.description)")
            }
        } else {
            guard DWPath.exists(decisionsPath) else {
                throw DesignWorkbenchError(
                    "Missing \(decisionsPath). Complete co-design in Studio or write decisions.json first.")
            }
            switch try SchemaValidator.load(decisionsPath, validator: SchemaValidator.validateDecisionsSpec) {
            case .success(let v): decisions = v
            case .failure(let f):
                throw DesignWorkbenchError("Invalid .design-env/decisions.json:\n\(f.description)")
            }
        }

        let tokens = TokenResolver.resolveDtcgTokens(decisions)
        if case .failure(let f) = SchemaValidator.validate(tokens) {
            throw DesignWorkbenchError("Internal error: generated tokens.json invalid:\n\(f.description)")
        }
        let tokens3d = TokenResolver.resolveTokens3D(decisions)
        if let tokens3d, case .failure(let f) = SchemaValidator.validate(tokens3d) {
            throw DesignWorkbenchError("Internal error: generated tokens.3d.json invalid:\n\(f.description)")
        }

        var written: [String] = []
        func record(_ path: String, _ content: String) throws {
            try DWFile.writeText(path, content)
            written.append(DWPath.relative(absProject, path))
        }

        // 1. Canonical JSON tokens
        try record(DWPath.join(envDir, "tokens.json"), DWJSON.prettyString(tokens))
        if let tokens3d {
            try record(DWPath.join(envDir, "tokens.3d.json"), DWJSON.prettyString(tokens3d))
        }

        let platforms = decisions.project.platforms

        // 2. Web platform code
        if platforms.contains(.web) {
            let webDir = DWPath.join(envDir, "generated", "web")
            try record(DWPath.join(webDir, "tokens.css"), EmitWeb.tokensCss(tokens))
            try record(DWPath.join(webDir, "tailwind-theme.css"), EmitWeb.tailwindThemeCss(tokens))
        }

        // 3. Apple native platform code + Assets.xcassets
        if platforms.contains(.apple) {
            let appleDir = DWPath.join(envDir, "generated", "apple")
            try record(DWPath.join(appleDir, "DesignTokens.swift"), EmitApple.designTokensSwift(tokens))
            let catalog = try EmitApple.assetCatalog(tokens)
            let catalogDir = DWPath.join(appleDir, "Assets.xcassets")
            try record(DWPath.join(catalogDir, "Contents.json"), catalog.rootContentsJson)
            for colorSet in catalog.colorSets {
                try record(DWPath.join(catalogDir, colorSet.folderName, "Contents.json"), colorSet.contentsJson)
            }
        }

        // 4. 3D platform code
        if platforms.contains(.threeD), let tokens3d {
            let dir3d = DWPath.join(envDir, "generated", "3d")
            try record(DWPath.join(dir3d, "scene-tokens.ts"), Emit3D.webSceneTokensTs(tokens3d))
            try record(DWPath.join(dir3d, "RealitySceneTokens.swift"), Emit3D.realitySceneTokensSwift(tokens3d))
        }

        // 5. PRODUCT.md & DESIGN.md (preserving human prose outside markers)
        try record(DWPath.join(absProject, "PRODUCT.md"), EmitDocs.productMd(decisions))
        let designMdPath = DWPath.join(absProject, "DESIGN.md")
        let existingDesignMd = DWPath.exists(designMdPath) ? try DWFile.readText(designMdPath) : nil
        try record(designMdPath, EmitDocs.designMd(decisions, tokens, tokens3d, existing: existingDesignMd))

        // 6. Allowlist (create if missing; preserve existing valid allowlist)
        let allowlistPath = DWPath.join(envDir, "allowlist.json")
        var preserveExisting = false
        if DWPath.exists(allowlistPath) {
            preserveExisting = (try? SchemaValidator.load(allowlistPath, validator: SchemaValidator.validateAllowlistSpec).isOK) ?? false
        }
        if !preserveExisting {
            try record(allowlistPath, DWJSON.prettyString(AllowlistSpec(version: 1, entries: [])))
        }

        // 7. Project-specific compiled design skill
        let skillPath = DWPath.join(absProject, ".agents", "skills", "\(decisions.project.slug)-design", "SKILL.md")
        try record(skillPath, EmitSkill.projectDesignSkillMd(decisions, tokens, tokens3d))

        // 8. Optional vector canvas artifact compilation (.design-env/canvas.json)
        let canvasPath = DWPath.join(envDir, "canvas.json")
        if DWPath.exists(canvasPath) {
            let canvasDoc: CanvasDocumentModel
            switch try CanvasValidator.loadAndValidate(at: canvasPath) {
            case .success(let doc):
                canvasDoc = doc
            case .failure(let failure):
                throw DesignWorkbenchError("Invalid .design-env/canvas.json:\n\(failure.description)")
            }
            let canvasOutDir = DWPath.join(envDir, "generated", "canvas")
            try record(DWPath.join(canvasOutDir, "canvas.svg"), CanvasCodegen.exportSVG(canvasDoc, tokens: tokens))
            if platforms.contains(.apple) {
                try record(DWPath.join(canvasOutDir, "GeneratedCanvasView.swift"), CanvasCodegen.exportSwiftUI(canvasDoc, tokens: tokens))
            }
            if platforms.contains(.web) {
                let webCanvas = CanvasCodegen.exportCSS(canvasDoc, tokens: tokens)
                try record(DWPath.join(canvasOutDir, "canvas.html"), webCanvas.html)
                try record(DWPath.join(canvasOutDir, "canvas.css"), webCanvas.css)
            }
        }

        return CompileResult(projectDir: absProject, writtenFiles: written, tokens: tokens, tokens3d: tokens3d)
    }
}

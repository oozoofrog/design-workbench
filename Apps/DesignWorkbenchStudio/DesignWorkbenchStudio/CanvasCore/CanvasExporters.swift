import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Multi-Format Exporters (SVG, PNG, PDF, SwiftUI, CSS)

enum CanvasExporters {
    enum ExportFormat: String, CaseIterable, Identifiable, Sendable {
        case svg = "SVG"
        case png = "PNG"
        case pdf = "PDF"
        case swiftUI = "SwiftUI"
        case css = "CSS / HTML"

        var id: String { rawValue }
    }

    enum ExporterError: LocalizedError {
        case emptySelection
        case graphicsContextFailed
        case encodeFailed

        var errorDescription: String? {
            switch self {
            case .emptySelection: "내보낼 도형이나 프레임이 없습니다."
            case .graphicsContextFailed: "그래픽 렌더링 컨텍스트를 생성하지 못했습니다."
            case .encodeFailed: "파일 데이터 인코딩에 실패했습니다."
            }
        }
    }

    // MARK: - Bounding Box Selection Helpers

    static func exportBounds(page: CanvasPage, nodeIds: Set<UUID>?) -> CanvasRect? {
        let targets: Set<UUID> = if let nodeIds, !nodeIds.isEmpty {
            Set(CanvasSceneOps.topLevelSelected(nodeIds, in: page))
        } else {
            Set(page.rootNodeIds.filter { page.nodes[$0]?.visible == true })
        }
        return CanvasSceneOps.selectionBoundingRect(for: targets, in: page)
    }

    // MARK: - PNG (@1x / @2x / @3x)

    static func exportPNG(
        page: CanvasPage,
        nodeIds: Set<UUID>?,
        theme: ResolvedStudioTheme?,
        scale: Double = 2.0
    ) throws -> Data {
        guard let bounds = exportBounds(page: page, nodeIds: nodeIds) else {
            throw ExporterError.emptySelection
        }
        let s = max(1.0, min(4.0, scale))
        let pxW = max(1, Int(ceil(bounds.width * s)))
        let pxH = max(1, Int(ceil(bounds.height * s)))

        guard let ctx = CGContext(
            data: nil,
            width: pxW,
            height: pxH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CanvasRGBA.sRGBColorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw ExporterError.graphicsContextFailed
        }

        ctx.interpolationQuality = .high
        ctx.setShouldAntialias(true)
        ctx.setAllowsAntialiasing(true)
        ctx.clear(CGRect(x: 0, y: 0, width: pxW, height: pxH))

        // Flip outer bitmap context so `(0, 0)` is top-left (+y down), matching SwiftUI Canvas!
        ctx.translateBy(x: 0, y: CGFloat(pxH))
        ctx.scaleBy(x: CGFloat(s), y: CGFloat(-s))
        ctx.translateBy(x: CGFloat(-bounds.x), y: CGFloat(-bounds.y))

        let onlyRoots = nodeIds.flatMap { $0.isEmpty ? nil : Set(CanvasSceneOps.topLevelSelected($0, in: page)) }
        CanvasRenderer.renderPage(
            page,
            in: ctx,
            visibleWorldRect: nil,
            zoom: s,
            drawGrid: false,
            drawArtboardTitles: false,
            theme: theme,
            onlyRootIds: onlyRoots,
            flippedShadowScaleY: -1.0
        )

        guard let cgImage = ctx.makeImage(),
              let outData = CFDataCreateMutable(nil, 0),
              let dest = CGImageDestinationCreateWithData(outData, UTType.png.identifier as CFString, 1, nil) else {
            throw ExporterError.encodeFailed
        }
        CGImageDestinationAddImage(dest, cgImage, nil)
        guard CGImageDestinationFinalize(dest) else {
            throw ExporterError.encodeFailed
        }
        return outData as Data
    }

    // MARK: - Vector PDF

    static func exportPDF(
        page: CanvasPage,
        nodeIds: Set<UUID>?,
        theme: ResolvedStudioTheme?
    ) throws -> Data {
        guard let bounds = exportBounds(page: page, nodeIds: nodeIds) else {
            throw ExporterError.emptySelection
        }
        var mediaBox = CGRect(x: 0, y: 0, width: max(1, bounds.width), height: max(1, bounds.height))
        let pdfData = NSMutableData()
        guard let consumer = CGDataConsumer(data: pdfData as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw ExporterError.graphicsContextFailed
        }

        ctx.beginPDFPage(nil)
        ctx.translateBy(x: 0, y: mediaBox.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.translateBy(x: CGFloat(-bounds.x), y: CGFloat(-bounds.y))

        let onlyRoots = nodeIds.flatMap { $0.isEmpty ? nil : Set(CanvasSceneOps.topLevelSelected($0, in: page)) }
        CanvasRenderer.renderPage(
            page,
            in: ctx,
            visibleWorldRect: nil,
            zoom: 1.0,
            drawGrid: false,
            drawArtboardTitles: false,
            theme: theme,
            onlyRootIds: onlyRoots,
            flippedShadowScaleY: -1.0
        )
        ctx.endPDFPage()
        ctx.closePDF()
        return pdfData as Data
    }

    // MARK: - Vector SVG 1.1

    static func exportSVG(
        page: CanvasPage,
        nodeIds: Set<UUID>?,
        theme: ResolvedStudioTheme?
    ) -> String {
        guard let bounds = exportBounds(page: page, nodeIds: nodeIds) else {
            return "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"1\" height=\"1\" viewBox=\"0 0 1 1\"></svg>\n"
        }

        var workingPage = page
        AutoLayoutEngine.layoutPage(&workingPage, theme: theme)

        var defs: [String] = []
        var defIndex = 0
        func nextDefId(_ prefix: String) -> String {
            defIndex += 1
            return "\(prefix)-\(defIndex)"
        }

        let roots: [UUID] = if let nodeIds, !nodeIds.isEmpty {
            CanvasSceneOps.topLevelSelected(nodeIds, in: workingPage)
        } else {
            workingPage.rootNodeIds.filter { workingPage.nodes[$0]?.visible == true }
        }

        let bodyLines = roots.compactMap { id -> String? in
            guard let node = workingPage.nodes[id], node.visible else { return nil }
            return svgElement(
                for: node,
                in: workingPage,
                offsetX: -bounds.x,
                offsetY: -bounds.y,
                theme: theme,
                defs: &defs,
                nextDefId: nextDefId,
                indent: "  "
            )
        }

        var svg = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(fmt(bounds.width))\" height=\"\(fmt(bounds.height))\" viewBox=\"0 0 \(fmt(bounds.width)) \(fmt(bounds.height))\">\n"
        if !defs.isEmpty {
            svg += "  <defs>\n"
            for d in defs {
                svg += "    \(d)\n"
            }
            svg += "  </defs>\n"
        }
        svg += bodyLines.joined(separator: "\n")
        if !bodyLines.isEmpty { svg += "\n" }
        svg += "</svg>\n"
        return svg
    }

    private static func svgElement(
        for rawNode: CanvasNode,
        in page: CanvasPage,
        offsetX: Double,
        offsetY: Double,
        theme: ResolvedStudioTheme?,
        defs: inout [String],
        nextDefId: (String) -> String,
        indent: String
    ) -> String {
        guard rawNode.visible else { return "" }

        var localPage = page
        let node: CanvasNode
        if case .componentInstance = rawNode.kind {
            node = ComponentResolver.effectiveStyleNode(for: rawNode, in: page, theme: theme)
            let (children, map) = ComponentResolver.expandedDescendantsMap(for: rawNode, in: page)
            for (k, v) in map { localPage.nodes[k] = v }
            var patched = node
            patched.childIds = children.map(\.id)
            localPage.nodes[patched.id] = patched
            AutoLayoutEngine.layoutPage(&localPage, theme: theme)
        } else {
            node = rawNode
        }
        let n = localPage.nodes[node.id] ?? node

        let tx = n.frame.x + offsetX
        let ty = n.frame.y + offsetY
        var transforms = ["translate(\(fmt(tx)) \(fmt(ty)))"]
        if abs(n.rotation) > 0.01 {
            transforms.append("rotate(\(fmt(n.rotation)) \(fmt(n.frame.width / 2)) \(fmt(n.frame.height / 2)))")
        }

        var gAttrs = ["id=\"\(xmlEscape(n.name))\"", "transform=\"\(transforms.joined(separator: " "))\""]
        if n.opacity < 0.999 {
            gAttrs.append("opacity=\"\(fmt(n.opacity))\"")
        }

        let path = VectorGeometry.cgPath(for: n, in: localPage, theme: theme)
        let dStr = svgPathData(from: path)
        let fills = CanvasTokenBinding.resolvedFills(for: n, theme: theme)
        let strokes = CanvasTokenBinding.resolvedStrokes(for: n, theme: theme)

        var inner: [String] = []
        if case let .text(textData) = n.kind {
            let resolved = CanvasTokenBinding.resolvedTypography(for: textData, theme: theme)
            let color = fills.first.map { CanvasRenderer.firstColor(of: $0) } ?? .black
            let anchor = resolved.horizontalAlign == .center ? "middle" : (resolved.horizontalAlign == .trailing ? "end" : "start")
            let textX = resolved.horizontalAlign == .center ? n.frame.width / 2 : (resolved.horizontalAlign == .trailing ? n.frame.width : 0)
            let textY = resolved.fontSize
            inner.append("\(indent)  <text x=\"\(fmt(textX))\" y=\"\(fmt(textY))\" font-family=\"\(xmlEscape(resolved.fontFamily)), sans-serif\" font-size=\"\(fmt(resolved.fontSize))\" font-weight=\"\(resolved.fontWeight.rawValue)\" text-anchor=\"\(anchor)\" fill=\"\(color.hexString)\" fill-opacity=\"\(fmt(color.a))\">\(xmlEscape(resolved.content))</text>")
        } else {
            let fillRuleAttr = (isEvenOdd(n.kind)) ? " fill-rule=\"evenodd\"" : ""
            for fill in fills {
                let (fillAttr, fillOpacityAttr) = svgPaintAttributes(fill, defs: &defs, nextDefId: nextDefId)
                inner.append("\(indent)  <path d=\"\(dStr)\" fill=\"\(fillAttr)\"\(fillOpacityAttr)\(fillRuleAttr)/>")
            }
            if n.kind.isContainer, !isBoolean(n.kind) {
                var clipAttr = ""
                if n.clipsContent {
                    let clipId = nextDefId("clip")
                    defs.append("<clipPath id=\"\(clipId)\"><path d=\"\(dStr)\"/></clipPath>")
                    clipAttr = " clip-path=\"url(#\(clipId))\""
                }
                let childrenSVG = n.childIds.compactMap { cid -> String? in
                    guard let child = localPage.nodes[cid], child.visible else { return nil }
                    return svgElement(
                        for: child,
                        in: localPage,
                        offsetX: 0,
                        offsetY: 0,
                        theme: theme,
                        defs: &defs,
                        nextDefId: nextDefId,
                        indent: indent + "  "
                    )
                }
                if !childrenSVG.isEmpty {
                    if clipAttr.isEmpty {
                        inner.append(contentsOf: childrenSVG)
                    } else {
                        inner.append("\(indent)  <g\(clipAttr)>")
                        inner.append(contentsOf: childrenSVG.map { "  " + $0 })
                        inner.append("\(indent)  </g>")
                    }
                }
            }
            for stroke in strokes where stroke.width > 0.01 {
                let color = CanvasRenderer.firstColor(of: stroke.paint)
                let dashAttr = stroke.dashPattern.isEmpty ? "" : " stroke-dasharray=\"\(stroke.dashPattern.map(fmt).joined(separator: " "))\""
                inner.append("\(indent)  <path d=\"\(dStr)\" fill=\"none\" stroke=\"\(color.hexString)\" stroke-opacity=\"\(fmt(color.a))\" stroke-width=\"\(fmt(stroke.width))\" stroke-linecap=\"\(stroke.cap.rawValue)\" stroke-linejoin=\"\(stroke.join.rawValue)\"\(dashAttr)/>")
            }
        }

        if inner.isEmpty {
            return "\(indent)<g \(gAttrs.joined(separator: " "))/>"
        }
        return "\(indent)<g \(gAttrs.joined(separator: " "))>\n\(inner.joined(separator: "\n"))\n\(indent)</g>"
    }

    private static func svgPaintAttributes(
        _ paint: PaintLayer,
        defs: inout [String],
        nextDefId: (String) -> String
    ) -> (String, String) {
        switch paint.kind {
        case let .solid(rgba):
            let c = rgba.withAlpha(paint.opacity)
            return (c.hexString, c.a < 0.999 ? " fill-opacity=\"\(fmt(c.a))\"" : "")
        case let .linearGradient(grad):
            let id = nextDefId("lin")
            let stops = grad.stops.map { s in
                let c = s.color.withAlpha(paint.opacity)
                return "<stop offset=\"\(fmt(s.position * 100))%\" stop-color=\"\(c.hexString)\" stop-opacity=\"\(fmt(c.a))\"/>"
            }.joined()
            defs.append("<linearGradient id=\"\(id)\" x1=\"\(fmt(grad.start.x * 100))%\" y1=\"\(fmt(grad.start.y * 100))%\" x2=\"\(fmt(grad.end.x * 100))%\" y2=\"\(fmt(grad.end.y * 100))%\">\(stops)</linearGradient>")
            return ("url(#\(id))", "")
        case let .radialGradient(grad):
            let id = nextDefId("rad")
            let stops = grad.stops.map { s in
                let c = s.color.withAlpha(paint.opacity)
                return "<stop offset=\"\(fmt(s.position * 100))%\" stop-color=\"\(c.hexString)\" stop-opacity=\"\(fmt(c.a))\"/>"
            }.joined()
            defs.append("<radialGradient id=\"\(id)\" cx=\"\(fmt(grad.center.x * 100))%\" cy=\"\(fmt(grad.center.y * 100))%\" r=\"\(fmt(grad.radius * 100))%\">\(stops)</radialGradient>")
            return ("url(#\(id))", "")
        }
    }

    static func svgPathData(from path: CGPath) -> String {
        var commands: [String] = []
        path.applyWithBlock { ptr in
            let el = ptr.pointee
            switch el.type {
            case .moveToPoint:
                commands.append("M\(fmt(el.points[0].x)) \(fmt(el.points[0].y))")
            case .addLineToPoint:
                commands.append("L\(fmt(el.points[0].x)) \(fmt(el.points[0].y))")
            case .addQuadCurveToPoint:
                commands.append("Q\(fmt(el.points[0].x)) \(fmt(el.points[0].y)) \(fmt(el.points[1].x)) \(fmt(el.points[1].y))")
            case .addCurveToPoint:
                commands.append("C\(fmt(el.points[0].x)) \(fmt(el.points[0].y)) \(fmt(el.points[1].x)) \(fmt(el.points[1].y)) \(fmt(el.points[2].x)) \(fmt(el.points[2].y))")
            case .closeSubpath:
                commands.append("Z")
            @unknown default:
                break
            }
        }
        return commands.joined(separator: " ")
    }

    // MARK: - SwiftUI Codegen

    static func exportSwiftUI(page: CanvasPage, nodeIds: Set<UUID>?, theme: ResolvedStudioTheme?) -> String {
        var workingPage = page
        AutoLayoutEngine.layoutPage(&workingPage, theme: theme)
        let roots: [UUID] = if let nodeIds, !nodeIds.isEmpty {
            CanvasSceneOps.topLevelSelected(nodeIds, in: workingPage)
        } else {
            workingPage.rootNodeIds.filter { workingPage.nodes[$0]?.visible == true }
        }
        let body = roots.compactMap { id -> String? in
            guard let node = workingPage.nodes[id], node.visible else { return nil }
            return swiftUINode(node, in: workingPage, theme: theme, indent: "        ")
        }.joined(separator: "\n")

        return """
        import SwiftUI

        struct GeneratedCanvasView: View {
            var body: some View {
                ZStack(alignment: .topLeading) {
        \(body.isEmpty ? "            EmptyView()" : body)
                }
            }
        }
        """
    }

    private static func swiftUINode(
        _ rawNode: CanvasNode,
        in page: CanvasPage,
        theme: ResolvedStudioTheme?,
        indent: String
    ) -> String {
        var localPage = page
        let node: CanvasNode
        if case .componentInstance = rawNode.kind {
            node = ComponentResolver.effectiveStyleNode(for: rawNode, in: page, theme: theme)
            let (children, map) = ComponentResolver.expandedDescendantsMap(for: rawNode, in: page)
            for (k, v) in map { localPage.nodes[k] = v }
            var patched = node
            patched.childIds = children.map(\.id)
            localPage.nodes[patched.id] = patched
            AutoLayoutEngine.layoutPage(&localPage, theme: theme)
        } else {
            node = rawNode
        }
        let n = localPage.nodes[node.id] ?? node

        var lines: [String] = []
        if case let .text(textData) = n.kind {
            let escaped = textData.content.replacingOccurrences(of: "\"", with: "\\\"")
            lines.append("\(indent)Text(\"\(escaped)\")")
            if let tok = textData.textStyleTokenRef {
                lines.append("\(indent)    .font(.system(size: \(Int(CanvasTokenBinding.resolvedTypography(for: textData, theme: theme).fontSize)), weight: .\(textData.fontWeight.rawValue))) // token: \(tok.rawValue)")
            } else {
                lines.append("\(indent)    .font(.system(size: \(Int(textData.fontSize)), weight: .\(textData.fontWeight.rawValue)))")
            }
            if let fill = n.fills.first {
                lines.append("\(indent)    .foregroundStyle(\(swiftUIColorExpr(fill, theme: theme)))")
            }
        } else if n.kind.isContainer, let al = n.autoLayout {
            let stackName = al.axis == .horizontal ? "HStack" : "VStack"
            let alignExpr: String = if al.axis == .horizontal {
                al.crossAlign == .center ? ".center" : (al.crossAlign == .end ? ".bottom" : ".top")
            } else {
                al.crossAlign == .center ? ".center" : (al.crossAlign == .end ? ".trailing" : ".leading")
            }
            let gapExpr = al.spacingTokenRef.map { "DesignTokens.Spacing.\($0.rawValue)" } ?? fmt(al.gap)
            lines.append("\(indent)\(stackName)(alignment: \(alignExpr), spacing: \(gapExpr)) {")
            for cid in n.childIds {
                if let child = localPage.nodes[cid], child.visible {
                    lines.append(swiftUINode(child, in: localPage, theme: theme, indent: indent + "    "))
                }
            }
            lines.append("\(indent)}")
            lines.append("\(indent).padding(.init(top: \(fmt(al.padding.top)), leading: \(fmt(al.padding.left)), bottom: \(fmt(al.padding.bottom)), trailing: \(fmt(al.padding.right))))")
        } else if n.kind.isContainer {
            lines.append("\(indent)ZStack(alignment: .topLeading) {")
            for cid in n.childIds {
                if let child = localPage.nodes[cid], child.visible {
                    lines.append(swiftUINode(child, in: localPage, theme: theme, indent: indent + "    "))
                }
            }
            lines.append("\(indent)}")
        } else if case .ellipse = n.kind {
            if let fill = n.fills.first {
                lines.append("\(indent)Ellipse().fill(\(swiftUIColorExpr(fill, theme: theme)))")
            } else {
                lines.append("\(indent)Ellipse().stroke(\(n.strokes.first.map { swiftUIColorExpr($0.paint, theme: theme) } ?? ".primary"), lineWidth: \(fmt(n.strokes.first?.width ?? 1)))")
            }
        } else {
            let rExpr = n.radiusTokenRef.map { "DesignTokens.Radius.\($0.rawValue)" } ?? fmt(n.cornerRadius.topLeft)
            lines.append("\(indent)RoundedRectangle(cornerRadius: \(rExpr), style: .continuous)")
            if let fill = n.fills.first {
                lines.append("\(indent)    .fill(\(swiftUIColorExpr(fill, theme: theme)))")
            } else {
                lines.append("\(indent)    .fill(.clear)")
            }
        }

        if let al = n.autoLayout, n.kind.isContainer, let fill = n.fills.first {
            let rExpr = n.radiusTokenRef.map { "DesignTokens.Radius.\($0.rawValue)" } ?? fmt(n.cornerRadius.topLeft)
            lines.append("\(indent).background(\(swiftUIColorExpr(fill, theme: theme)), in: RoundedRectangle(cornerRadius: \(rExpr), style: .continuous))")
            _ = al
        }
        if let stroke = n.strokes.first, stroke.enabled {
            let rExpr = n.radiusTokenRef.map { "DesignTokens.Radius.\($0.rawValue)" } ?? fmt(n.cornerRadius.topLeft)
            lines.append("\(indent).overlay(RoundedRectangle(cornerRadius: \(rExpr), style: .continuous).stroke(\(swiftUIColorExpr(stroke.paint, theme: theme)), lineWidth: \(fmt(stroke.width))))")
        }
        lines.append("\(indent).frame(width: \(fmt(n.frame.width)), height: \(fmt(n.frame.height)))")
        if n.parentId == nil {
            lines.append("\(indent).offset(x: \(fmt(n.frame.x)), y: \(fmt(n.frame.y)))")
        }
        return lines.joined(separator: "\n")
    }

    private static func swiftUIColorExpr(_ paint: PaintLayer, theme: ResolvedStudioTheme?) -> String {
        if let token = paint.tokenRef {
            return "DesignTokens.Colors.\(token.rawValue)"
        }
        let c = CanvasRenderer.firstColor(of: CanvasTokenBinding.resolvePaint(paint, theme: theme))
        return "Color(red: \(fmt(c.r)), green: \(fmt(c.g)), blue: \(fmt(c.b)), opacity: \(fmt(c.a)))"
    }

    // MARK: - CSS & HTML Codegen

    static func exportCSS(page: CanvasPage, nodeIds: Set<UUID>?, theme: ResolvedStudioTheme?) -> (html: String, css: String) {
        var workingPage = page
        AutoLayoutEngine.layoutPage(&workingPage, theme: theme)
        let roots: [UUID] = if let nodeIds, !nodeIds.isEmpty {
            CanvasSceneOps.topLevelSelected(nodeIds, in: workingPage)
        } else {
            workingPage.rootNodeIds.filter { workingPage.nodes[$0]?.visible == true }
        }

        var cssBlocks: [String] = [
            ".dw-canvas-root { position: relative; }",
        ]
        var htmlLines: [String] = ["<div class=\"dw-canvas-root\">"]
        var counter = 0

        func emit(_ rawNode: CanvasNode, inParentAutoLayout: Bool, indent: String) {
            var localPage = workingPage
            let n: CanvasNode
            if case .componentInstance = rawNode.kind {
                var eff = ComponentResolver.effectiveStyleNode(for: rawNode, in: workingPage, theme: theme)
                let (children, map) = ComponentResolver.expandedDescendantsMap(for: rawNode, in: workingPage)
                for (k, v) in map { localPage.nodes[k] = v }
                eff.childIds = children.map(\.id)
                localPage.nodes[eff.id] = eff
                AutoLayoutEngine.layoutPage(&localPage, theme: theme)
                n = localPage.nodes[eff.id] ?? eff
            } else {
                n = rawNode
            }

            counter += 1
            let slug = n.name.lowercased().replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
                .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            let cls = "dw-\(slug.isEmpty ? "node" : slug)-\(counter)"

            var decls: [String] = []
            if !inParentAutoLayout {
                decls.append("position: absolute; left: \(fmt(n.frame.x))px; top: \(fmt(n.frame.y))px;")
            }
            decls.append("width: \(fmt(n.frame.width))px; height: \(fmt(n.frame.height))px;")
            if let al = n.autoLayout {
                let dir = al.axis == .horizontal ? "row" : "column"
                let gapVal = al.spacingTokenRef.map { "var(--dw-space-\($0.rawValue))" } ?? "\(fmt(al.gap))px"
                decls.append("display: flex; flex-direction: \(dir); gap: \(gapVal); padding: \(fmt(al.padding.top))px \(fmt(al.padding.right))px \(fmt(al.padding.bottom))px \(fmt(al.padding.left))px; box-sizing: border-box;")
            }
            if case let .text(t) = n.kind {
                let resolved = CanvasTokenBinding.resolvedTypography(for: t, theme: theme)
                if let fill = n.fills.first {
                    decls.append("color: \(cssColorExpr(fill, theme: theme));")
                }
                decls.append("font-size: \(fmt(resolved.fontSize))px; font-weight: \(t.fontWeight.rawValue); line-height: \(fmt(resolved.lineHeightMultiple));")
                cssBlocks.append(".\(cls) { \(decls.joined(separator: " ")) }")
                htmlLines.append("\(indent)<div class=\"\(cls)\">\(xmlEscape(t.content))</div>")
                return
            }

            if let fill = n.fills.first, fill.enabled {
                decls.append("background: \(cssColorExpr(fill, theme: theme));")
            }
            if let stroke = n.strokes.first, stroke.enabled {
                decls.append("border: \(fmt(stroke.width))px solid \(cssColorExpr(stroke.paint, theme: theme));")
            }
            if let rTok = n.radiusTokenRef {
                decls.append("border-radius: var(--dw-radius-\(rTok.rawValue));")
            } else if n.cornerRadius.topLeft > 0 {
                decls.append("border-radius: \(fmt(n.cornerRadius.topLeft))px;")
            }
            if case .ellipse = n.kind {
                decls.append("border-radius: 9999px;")
            }
            cssBlocks.append(".\(cls) { \(decls.joined(separator: " ")) }")

            if n.kind.isContainer {
                htmlLines.append("\(indent)<div class=\"\(cls)\">")
                for cid in n.childIds {
                    if let child = localPage.nodes[cid], child.visible {
                        emit(child, inParentAutoLayout: n.autoLayout != nil, indent: indent + "  ")
                    }
                }
                htmlLines.append("\(indent)</div>")
            } else {
                htmlLines.append("\(indent)<div class=\"\(cls)\"></div>")
            }
        }

        for id in roots {
            if let root = workingPage.nodes[id], root.visible {
                emit(root, inParentAutoLayout: false, indent: "  ")
            }
        }
        htmlLines.append("</div>")
        return (htmlLines.joined(separator: "\n") + "\n", cssBlocks.joined(separator: "\n") + "\n")
    }

    private static func cssColorExpr(_ paint: PaintLayer, theme: ResolvedStudioTheme?) -> String {
        if let token = paint.tokenRef {
            return "var(--dw-\(token.rawValue))"
        }
        let c = CanvasRenderer.firstColor(of: CanvasTokenBinding.resolvePaint(paint, theme: theme))
        return c.hexString
    }

    private static func isEvenOdd(_ kind: CanvasNodeKind) -> Bool {
        switch kind {
        case .boolean: true
        case let .vector(v): v.fillRule == .evenOdd
        case let .ellipse(_, _, inner): inner > 0.001
        default: false
        }
    }

    private static func isBoolean(_ kind: CanvasNodeKind) -> Bool {
        if case .boolean = kind { return true }
        return false
    }

    private static func fmt(_ v: Double) -> String {
        if v == v.rounded(), abs(v) < 1e9 {
            return String(Int64(v))
        }
        return String(format: "%.2f", v)
    }

    private static func fmt(_ v: CGFloat) -> String {
        fmt(Double(v))
    }

    private static func xmlEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

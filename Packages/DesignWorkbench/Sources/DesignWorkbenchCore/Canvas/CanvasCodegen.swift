import Foundation

// MARK: - Headless Canvas Exporters (SVG, SwiftUI, CSS/HTML) for CLI & DesignCompiler

public enum CanvasCodegen {
    public static func exportSVG(_ doc: CanvasDocumentModel, tokens: DtcgTokens? = nil) -> String {
        let page = doc.activePage
        let roots = page.rootNodeIds.compactMap { page.nodes[$0] }.filter(\.visible)
        guard !roots.isEmpty else {
            return "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"1\" height=\"1\" viewBox=\"0 0 1 1\"></svg>\n"
        }

        let minX = roots.map(\.frame.x).min() ?? 0
        let minY = roots.map(\.frame.y).min() ?? 0
        let maxX = roots.map { $0.frame.x + $0.frame.width }.max() ?? 100
        let maxY = roots.map { $0.frame.y + $0.frame.height }.max() ?? 100
        let totalW = max(1, maxX - minX)
        let totalH = max(1, maxY - minY)

        var body: [String] = []
        for root in roots {
            body.append(svgNode(root, in: page, ox: -minX, oy: -minY, tokens: tokens, indent: "  "))
        }

        return "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(fmt(totalW))\" height=\"\(fmt(totalH))\" viewBox=\"0 0 \(fmt(totalW)) \(fmt(totalH))\">\n"
            + body.joined(separator: "\n") + "\n</svg>\n"
    }

    private static func svgNode(
        _ node: CanvasNodeModel,
        in page: CanvasPageModel,
        ox: Double,
        oy: Double,
        tokens: DtcgTokens?,
        indent: String
    ) -> String {
        guard node.visible else { return "" }
        let tx = node.frame.x + ox
        let ty = node.frame.y + oy
        var transform = "translate(\(fmt(tx)) \(fmt(ty)))"
        if abs(node.rotation) > 0.01 {
            transform += " rotate(\(fmt(node.rotation)) \(fmt(node.frame.width / 2)) \(fmt(node.frame.height / 2)))"
        }

        var lines: [String] = ["\(indent)<g id=\"\(xmlEscape(node.name))\" transform=\"\(transform)\">"]
        let w = max(0, node.frame.width)
        let h = max(0, node.frame.height)
        let fillHex = firstColorHex(for: node.fills, tokens: tokens) ?? "none"
        let strokeHex = node.strokes.first(where: \.enabled).flatMap { firstColorHex(for: [$0.paint], tokens: tokens) }
        let strokeW = node.strokes.first(where: \.enabled)?.width ?? 0

        switch node.kind {
        case let .text(t):
            let textColor = firstColorHex(for: node.fills, tokens: tokens) ?? "#111827"
            let anchor = t.horizontalAlign == .center ? "middle" : (t.horizontalAlign == .trailing ? "end" : "start")
            let textX = t.horizontalAlign == .center ? w / 2 : (t.horizontalAlign == .trailing ? w : 0)
            lines.append(
                "\(indent)  <text x=\"\(fmt(textX))\" y=\"\(fmt(t.fontSize))\" font-family=\"\(xmlEscape(t.fontFamily))\" font-size=\"\(fmt(t.fontSize))\" font-weight=\"\(t.fontWeight.rawValue)\" fill=\"\(textColor)\" text-anchor=\"\(anchor)\">\(xmlEscape(t.content))</text>"
            )

        case let .vector(vec):
            let d = svgPath(vec)
            if !d.isEmpty {
                let sAttr = strokeHex.map { " stroke=\"\($0)\" stroke-width=\"\(fmt(strokeW))\"" } ?? ""
                lines.append("\(indent)  <path d=\"\(d)\" fill=\"\(fillHex)\"\(sAttr)/>")
            }

        case .ellipse:
            let cx = fmt(w / 2), cy = fmt(h / 2), rx = fmt(w / 2), ry = fmt(h / 2)
            let sAttr = strokeHex.map { " stroke=\"\($0)\" stroke-width=\"\(fmt(strokeW))\"" } ?? ""
            lines.append("\(indent)  <ellipse cx=\"\(cx)\" cy=\"\(cy)\" rx=\"\(rx)\" ry=\"\(ry)\" fill=\"\(fillHex)\"\(sAttr)/>")

        case .line:
            lines.append("\(indent)  <line x1=\"0\" y1=\"0\" x2=\"\(fmt(w))\" y2=\"\(fmt(h))\" stroke=\"\(strokeHex ?? "#111827")\" stroke-width=\"\(fmt(max(1, strokeW)))\"/>")

        case let .polygon(sides, innerRatio):
            let pts = polygonSVGPoints(w: w, h: h, sides: max(3, sides), innerRatio: innerRatio)
            let sAttr = strokeHex.map { " stroke=\"\($0)\" stroke-width=\"\(fmt(strokeW))\"" } ?? ""
            lines.append("\(indent)  <polygon points=\"\(pts)\" fill=\"\(fillHex)\"\(sAttr)/>")

        default:
            let rx = resolvedRadius(for: node, tokens: tokens)
            let rAttr = rx > 0 ? " rx=\"\(fmt(rx))\" ry=\"\(fmt(rx))\"" : ""
            let sAttr = strokeHex.map { " stroke=\"\($0)\" stroke-width=\"\(fmt(strokeW))\"" } ?? ""
            lines.append("\(indent)  <rect x=\"0\" y=\"0\" width=\"\(fmt(w))\" height=\"\(fmt(h))\"\(rAttr) fill=\"\(fillHex)\"\(sAttr)/>")

            if node.kind.isContainer {
                let childIds: [UUID] = {
                    if case let .componentInstance(inst) = node.kind,
                       let master = page.nodes[inst.masterId] {
                        return master.childIds
                    }
                    return node.childIds
                }()
                for cid in childIds {
                    if let child = page.nodes[cid], child.visible {
                        lines.append(svgNode(child, in: page, ox: 0, oy: 0, tokens: tokens, indent: indent + "  "))
                    }
                }
            }
        }

        lines.append("\(indent)</g>")
        return lines.joined(separator: "\n")
    }

    public static func exportSwiftUI(_ doc: CanvasDocumentModel, tokens: DtcgTokens? = nil) -> String {
        let page = doc.activePage
        let roots = page.rootNodeIds.compactMap { page.nodes[$0] }.filter(\.visible)
        let body = roots.map { swiftUINode($0, in: page, tokens: tokens, indent: "        ") }.joined(separator: "\n")

        return """
            import SwiftUI

            // Generated by design-workbench from .design-env/canvas.json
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
        _ node: CanvasNodeModel,
        in page: CanvasPageModel,
        tokens: DtcgTokens?,
        indent: String
    ) -> String {
        var lines: [String] = []
        if case let .text(t) = node.kind {
            let escaped = t.content.replacingOccurrences(of: "\"", with: "\\\"")
            lines.append("\(indent)Text(\"\(escaped)\")")
            if let tok = t.textStyleTokenRef {
                lines.append("\(indent)    .font(DesignTokens.Typography.\(tok.rawValue))")
            } else {
                lines.append("\(indent)    .font(.system(size: \(Int(t.fontSize)), weight: .\(t.fontWeight.rawValue)))")
            }
            if let fill = node.fills.first(where: \.enabled) {
                lines.append("\(indent)    .foregroundStyle(\(swiftUIColorExpr(fill, tokens: tokens)))")
            }
        } else if node.kind.isContainer, let al = node.autoLayout {
            let stack = al.axis == .horizontal ? "HStack" : "VStack"
            let gapExpr = al.spacingTokenRef.map { "DesignTokens.Spacing.\($0.rawValue)" } ?? fmt(al.gap)
            lines.append("\(indent)\(stack)(spacing: \(gapExpr)) {")
            let cids = resolvedChildIds(for: node, in: page)
            for cid in cids {
                if let child = page.nodes[cid], child.visible {
                    lines.append(swiftUINode(child, in: page, tokens: tokens, indent: indent + "    "))
                }
            }
            lines.append("\(indent)}")
            lines.append("\(indent).padding(EdgeInsets(top: \(fmt(al.padding.top)), leading: \(fmt(al.padding.left)), bottom: \(fmt(al.padding.bottom)), trailing: \(fmt(al.padding.right))))")
            lines.append("\(indent).frame(width: \(fmt(node.frame.width)), height: \(fmt(node.frame.height)))")
            if let fill = node.fills.first(where: \.enabled) {
                let rExpr = node.radiusTokenRef.map { "DesignTokens.Radius.\($0.rawValue)" } ?? fmt(resolvedRadius(for: node, tokens: tokens))
                lines.append("\(indent).background(\(swiftUIColorExpr(fill, tokens: tokens)), in: RoundedRectangle(cornerRadius: \(rExpr)))")
            }
        } else if case .ellipse = node.kind {
            let expr = node.fills.first(where: \.enabled).map { swiftUIColorExpr($0, tokens: tokens) } ?? ".clear"
            lines.append("\(indent)Ellipse()")
            lines.append("\(indent)    .fill(\(expr))")
            lines.append("\(indent)    .frame(width: \(fmt(node.frame.width)), height: \(fmt(node.frame.height)))")
        } else {
            let rExpr = node.radiusTokenRef.map { "DesignTokens.Radius.\($0.rawValue)" } ?? fmt(resolvedRadius(for: node, tokens: tokens))
            let expr = node.fills.first(where: \.enabled).map { swiftUIColorExpr($0, tokens: tokens) } ?? ".clear"
            lines.append("\(indent)RoundedRectangle(cornerRadius: \(rExpr))")
            lines.append("\(indent)    .fill(\(expr))")
            lines.append("\(indent)    .frame(width: \(fmt(node.frame.width)), height: \(fmt(node.frame.height)))")
        }

        if node.parentId == nil {
            lines.append("\(indent).offset(x: \(fmt(node.frame.x)), y: \(fmt(node.frame.y)))")
        }
        return lines.joined(separator: "\n")
    }

    public static func exportCSS(_ doc: CanvasDocumentModel, tokens: DtcgTokens? = nil) -> (html: String, css: String) {
        let page = doc.activePage
        let roots = page.rootNodeIds.compactMap { page.nodes[$0] }.filter(\.visible)
        var cssBlocks = [".dw-canvas-root { position: relative; }"]
        var htmlLines = ["<div class=\"dw-canvas-root\">"]
        var counter = 0

        func emit(_ node: CanvasNodeModel, inAutoLayout: Bool, indent: String) {
            counter += 1
            let cls = "dw-node-\(counter)"
            var decls: [String] = []
            if !inAutoLayout {
                decls.append("position: absolute; left: \(fmt(node.frame.x))px; top: \(fmt(node.frame.y))px;")
            }
            decls.append("width: \(fmt(node.frame.width))px; height: \(fmt(node.frame.height))px;")
            if let al = node.autoLayout {
                let dir = al.axis == .horizontal ? "row" : "column"
                let gapVal = al.spacingTokenRef.map { "var(--dw-space-\($0.rawValue))" } ?? "\(fmt(al.gap))px"
                decls.append("display: flex; flex-direction: \(dir); gap: \(gapVal); padding: \(fmt(al.padding.top))px \(fmt(al.padding.right))px \(fmt(al.padding.bottom))px \(fmt(al.padding.left))px; box-sizing: border-box;")
            }
            if case let .text(t) = node.kind {
                if let f = node.fills.first(where: \.enabled) {
                    decls.append("color: \(cssColorExpr(f, tokens: tokens));")
                }
                decls.append("font-size: \(fmt(t.fontSize))px; font-weight: \(t.fontWeight.rawValue);")
                cssBlocks.append(".\(cls) { \(decls.joined(separator: " ")) }")
                htmlLines.append("\(indent)<div class=\"\(cls)\">\(xmlEscape(t.content))</div>")
                return
            }
            if let f = node.fills.first(where: \.enabled) {
                decls.append("background: \(cssColorExpr(f, tokens: tokens));")
            }
            if let st = node.strokes.first(where: \.enabled) {
                decls.append("border: \(fmt(st.width))px solid \(cssColorExpr(st.paint, tokens: tokens));")
            }
            if let rt = node.radiusTokenRef {
                decls.append("border-radius: var(--dw-radius-\(rt.rawValue));")
            } else if node.cornerRadius.topLeft > 0 {
                decls.append("border-radius: \(fmt(node.cornerRadius.topLeft))px;")
            }
            cssBlocks.append(".\(cls) { \(decls.joined(separator: " ")) }")

            if node.kind.isContainer {
                htmlLines.append("\(indent)<div class=\"\(cls)\">")
                for cid in resolvedChildIds(for: node, in: page) {
                    if let child = page.nodes[cid], child.visible {
                        emit(child, inAutoLayout: node.autoLayout != nil, indent: indent + "  ")
                    }
                }
                htmlLines.append("\(indent)</div>")
            } else {
                htmlLines.append("\(indent)<div class=\"\(cls)\"></div>")
            }
        }

        for r in roots {
            emit(r, inAutoLayout: false, indent: "  ")
        }
        htmlLines.append("</div>")
        return (htmlLines.joined(separator: "\n") + "\n", cssBlocks.joined(separator: "\n") + "\n")
    }

    // MARK: - Helpers

    private static func resolvedChildIds(for node: CanvasNodeModel, in page: CanvasPageModel) -> [UUID] {
        if case let .componentInstance(inst) = node.kind, let master = page.nodes[inst.masterId] {
            return master.childIds
        }
        return node.childIds
    }

    private static func firstColorHex(for fills: [CanvasPaintLayer], tokens: DtcgTokens?) -> String? {
        guard let paint = fills.first(where: \.enabled) else { return nil }
        if let tok = paint.tokenRef, let tokens {
            return tokens.color.light[tok].value
        }
        switch paint.kind {
        case let .solid(rgba): return rgba.hexString
        case let .linearGradient(g): return g.stops.first?.color.hexString
        case let .radialGradient(g): return g.stops.first?.color.hexString
        }
    }

    private static func swiftUIColorExpr(_ paint: CanvasPaintLayer, tokens: DtcgTokens?) -> String {
        if let tok = paint.tokenRef {
            return "DesignTokens.Colors.\(tok.rawValue)"
        }
        if case let .solid(c) = paint.kind {
            return "Color(red: \(fmt(c.r)), green: \(fmt(c.g)), blue: \(fmt(c.b)), opacity: \(fmt(c.a)))"
        }
        if let hex = firstColorHex(for: [paint], tokens: tokens), let c = CanvasRGBA(hex: hex) {
            return "Color(red: \(fmt(c.r)), green: \(fmt(c.g)), blue: \(fmt(c.b)), opacity: \(fmt(c.a)))"
        }
        return ".clear"
    }

    private static func cssColorExpr(_ paint: CanvasPaintLayer, tokens: DtcgTokens?) -> String {
        if let tok = paint.tokenRef {
            return "var(--dw-color-\(EmitWeb.toKebab(tok.rawValue)))"
        }
        return firstColorHex(for: [paint], tokens: tokens) ?? "#000000"
    }

    private static func resolvedRadius(for node: CanvasNodeModel, tokens: DtcgTokens?) -> Double {
        if let ref = node.radiusTokenRef, let tokens {
            let leaf: StringLeaf = switch ref {
            case .sm: tokens.radius.sm
            case .md: tokens.radius.md
            case .lg: tokens.radius.lg
            }
            return EmitApple.parseLeadingFloat(leaf.value) ?? node.cornerRadius.topLeft
        }
        return node.cornerRadius.topLeft
    }

    private static func svgPath(_ vec: CanvasVectorPathData) -> String {
        var cmds: [String] = []
        for sub in vec.subpaths where !sub.points.isEmpty {
            let pts = sub.points
            cmds.append("M\(fmt(pts[0].position.x)) \(fmt(pts[0].position.y))")
            for i in 1..<pts.count {
                cmds.append(segmentCommand(from: pts[i - 1], to: pts[i]))
            }
            if sub.isClosed, pts.count >= 2 {
                cmds.append(segmentCommand(from: pts[pts.count - 1], to: pts[0]))
                cmds.append("Z")
            }
        }
        return cmds.joined(separator: " ")
    }

    private static func segmentCommand(from a: CanvasVectorPoint, to b: CanvasVectorPoint) -> String {
        if a.handleOut != nil || b.handleIn != nil {
            let c1 = CanvasPoint(x: a.position.x + (a.handleOut?.x ?? 0), y: a.position.y + (a.handleOut?.y ?? 0))
            let c2 = CanvasPoint(x: b.position.x + (b.handleIn?.x ?? 0), y: b.position.y + (b.handleIn?.y ?? 0))
            return "C\(fmt(c1.x)) \(fmt(c1.y)) \(fmt(c2.x)) \(fmt(c2.y)) \(fmt(b.position.x)) \(fmt(b.position.y))"
        }
        return "L\(fmt(b.position.x)) \(fmt(b.position.y))"
    }

    private static func polygonSVGPoints(w: Double, h: Double, sides: Int, innerRatio: Double?) -> String {
        let cx = w / 2, cy = h / 2, rx = w / 2, ry = h / 2
        var pts: [String] = []
        if let ratio = innerRatio {
            let total = sides * 2
            let inner = Swift.max(0.1, Swift.min(0.95, ratio))
            for i in 0..<total {
                let ang = -.pi / 2.0 + (Double(i) / Double(total)) * 2.0 * .pi
                let sc = (i % 2 == 0) ? 1.0 : inner
                pts.append("\(fmt(cx + rx * sc * cos(ang))),\(fmt(cy + ry * sc * sin(ang)))")
            }
        } else {
            for i in 0..<sides {
                let ang = -.pi / 2.0 + (Double(i) / Double(sides)) * 2.0 * .pi
                pts.append("\(fmt(cx + rx * cos(ang))),\(fmt(cy + ry * sin(ang)))")
            }
        }
        return pts.joined(separator: " ")
    }

    private static func fmt(_ v: Double) -> String {
        if v == v.rounded(), abs(v) < 1e9 {
            return String(Int64(v))
        }
        return String(format: "%.2f", v)
    }

    private static func xmlEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

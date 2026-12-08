import CoreGraphics
import CoreImage
import CoreText
import Foundation
import ImageIO
#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

// MARK: - CoreGraphics Vector Canvas Renderer (Screen + PNG + PDF parity)

final class CanvasImageDecodeCache: @unchecked Sendable {
    static let shared = CanvasImageDecodeCache()
    private let lock = NSLock()
    private var cache: [Int: CGImage] = [:]

    func image(forBase64 raw: String) -> CGImage? {
        let key = raw.hashValue
        if let existing = lock.withLock({ cache[key] }) {
            return existing
        }
        guard let data = Data(base64Encoded: raw),
              let src = CGImageSourceCreateWithData(data as CFData, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            return nil
        }
        lock.withLock {
            if cache.count > 64 { cache.removeAll() }
            cache[key] = img
        }
        return img
    }
}

enum CanvasRenderer {
    static func renderPage(
        _ page: CanvasPage,
        in cg: CGContext,
        visibleWorldRect: CanvasRect?,
        zoom: Double,
        drawGrid: Bool,
        drawArtboardTitles: Bool,
        theme: ResolvedStudioTheme?,
        onlyRootIds: Set<UUID>? = nil,
        flippedShadowScaleY: CGFloat = 1.0
    ) {
        if drawGrid {
            drawBackgroundGrid(in: cg, visibleRect: visibleWorldRect, zoom: zoom, pageBackground: page.backgroundColor)
        }

        let rootsToDraw: [UUID]
        if let onlyRootIds, !onlyRootIds.isEmpty {
            rootsToDraw = page.rootNodeIds.filter { onlyRootIds.contains($0) }
        } else {
            rootsToDraw = page.rootNodeIds
        }

        for rootId in rootsToDraw {
            guard let node = page.nodes[rootId], node.visible else { continue }
            drawNode(
                node,
                in: page,
                cg: cg,
                visibleWorldRect: visibleWorldRect,
                zoom: zoom,
                drawArtboardTitles: drawArtboardTitles && node.parentId == nil,
                theme: theme,
                flippedShadowScaleY: flippedShadowScaleY
            )
        }
    }

    private static func drawBackgroundGrid(
        in cg: CGContext,
        visibleRect: CanvasRect?,
        zoom: Double,
        pageBackground: CanvasRGBA
    ) {
        guard let visibleRect, zoom >= 0.25 else { return }
        // Choose crisp step: 8px when zoomed in, 32px or 64px when zoomed out.
        let step: Double = zoom >= 1.8 ? 8.0 : (zoom >= 0.75 ? 24.0 : 64.0)
        let r = pageBackground.r * 0.299 + pageBackground.g * 0.587 + pageBackground.b * 0.114
        let dotColor = r > 0.5
            ? CanvasRGBA(r: 0.1, g: 0.12, b: 0.18, a: 0.14).cgColor
            : CanvasRGBA(r: 0.9, g: 0.93, b: 1.0, a: 0.16).cgColor

        let startX = floor(visibleRect.minX / step) * step
        let endX = ceil(visibleRect.maxX / step) * step
        let startY = floor(visibleRect.minY / step) * step
        let endY = ceil(visibleRect.maxY / step) * step

        cg.saveGState()
        cg.setFillColor(dotColor)
        let dotRadius = CGFloat(max(0.6, min(1.3, 1.0 / zoom)))
        var x = startX
        var count = 0
        while x <= endX && count < 4500 {
            var y = startY
            while y <= endY && count < 4500 {
                cg.fillEllipse(in: CGRect(
                    x: CGFloat(x) - dotRadius,
                    y: CGFloat(y) - dotRadius,
                    width: dotRadius * 2,
                    height: dotRadius * 2
                ))
                y += step
                count += 1
            }
            x += step
        }
        cg.restoreGState()
    }

    static func drawNode(
        _ rawNode: CanvasNode,
        in page: CanvasPage,
        cg: CGContext,
        visibleWorldRect: CanvasRect?,
        zoom: Double,
        drawArtboardTitles: Bool,
        theme: ResolvedStudioTheme?,
        flippedShadowScaleY: CGFloat
    ) {
        guard rawNode.visible else { return }

        if let visibleWorldRect {
            let worldBox = CanvasSceneOps.worldRect(of: rawNode.id, in: page)
            // Expand slightly so drop shadows remain visible near viewport edge.
            let padded = CanvasRect(
                x: worldBox.x - 60, y: worldBox.y - 60,
                width: worldBox.width + 120, height: worldBox.height + 120
            )
            if !padded.intersects(visibleWorldRect) {
                return
            }
        }

        var workingPage = page
        let node: CanvasNode
        if case .componentInstance = rawNode.kind {
            node = ComponentResolver.effectiveStyleNode(for: rawNode, in: page, theme: theme)
            let (children, map) = ComponentResolver.expandedDescendantsMap(for: rawNode, in: page)
            for (k, v) in map { workingPage.nodes[k] = v }
            var patched = node
            patched.childIds = children.map(\.id)
            workingPage.nodes[patched.id] = patched
            AutoLayoutEngine.layoutPage(&workingPage, theme: theme)
        } else {
            node = rawNode
        }

        cg.saveGState()

        // Apply node transform (translation + center rotation).
        let xform = BooleanOpsEngine.childToParentTransform(frame: node.frame, rotationDeg: node.rotation)
        cg.concatenate(xform)

        if drawArtboardTitles {
            switch node.kind {
            case .frame, .componentMaster, .componentInstance:
                drawArtboardHeader(node: workingPage.nodes[node.id] ?? node, cg: cg, zoom: zoom)
            default:
                break
            }
        }

        let needsTransparencyLayer = node.opacity < 0.999 || node.blendMode != .normal
        if needsTransparencyLayer {
            cg.setAlpha(CGFloat(max(0, min(1, node.opacity))))
            cg.setBlendMode(node.blendMode.cgBlendMode)
            cg.beginTransparencyLayer(auxiliaryInfo: nil)
        }

        let resolvedNode = workingPage.nodes[node.id] ?? node
        let path = VectorGeometry.cgPath(for: resolvedNode, in: workingPage, theme: theme)
        let fills = CanvasTokenBinding.resolvedFills(for: resolvedNode, theme: theme)
        let strokes = CanvasTokenBinding.resolvedStrokes(for: resolvedNode, theme: theme)
        let fillRule: CGPathFillRule = {
            if case let .vector(vec) = resolvedNode.kind {
                return vec.fillRule == .evenOdd ? .evenOdd : .winding
            }
            if case let .ellipse(_, _, inner) = resolvedNode.kind, inner > 0.001 {
                return .evenOdd
            }
            if case .boolean = resolvedNode.kind {
                return .evenOdd
            }
            return .winding
        }()

        let dropShadows: [ShadowSpec] = resolvedNode.effects.compactMap { effect in
            guard effect.enabled, case let .dropShadow(s) = effect.kind else { return nil }
            return s
        }

        // 1. Node Fills / Images / Text (drop shadows cast from actual alpha silhouette via transparency layer when needed)
        if case let .image(imgData) = resolvedNode.kind {
            if let s = dropShadows.first {
                cg.saveGState()
                let sColor = CanvasTokenBinding.resolveColor(token: s.tokenRef, fallback: s.color, theme: theme)
                cg.setShadow(
                    offset: CGSize(width: s.offsetX, height: s.offsetY * flippedShadowScaleY),
                    blur: CGFloat(max(0, s.blur)),
                    color: sColor.cgColor
                )
                cg.beginTransparencyLayer(auxiliaryInfo: nil)
                drawImageNode(imgData, bounds: CGRect(x: 0, y: 0, width: resolvedNode.frame.width, height: resolvedNode.frame.height), clipPath: path, fills: fills, cg: cg)
                cg.endTransparencyLayer()
                cg.restoreGState()
            } else {
                drawImageNode(imgData, bounds: CGRect(x: 0, y: 0, width: resolvedNode.frame.width, height: resolvedNode.frame.height), clipPath: path, fills: fills, cg: cg)
            }
        } else if case let .text(textData) = resolvedNode.kind {
            drawTextNode(textData, fills: fills, dropShadows: dropShadows, frameSize: resolvedNode.frame.size, theme: theme, flippedShadowScaleY: flippedShadowScaleY, cg: cg)
        } else if !fills.isEmpty {
            if dropShadows.isEmpty {
                for paint in fills {
                    fillPath(path, with: paint, fillRule: fillRule, nodeSize: resolvedNode.frame.size, cg: cg)
                }
            } else {
                for shadow in dropShadows.dropLast() {
                    let sColor = CanvasTokenBinding.resolveColor(token: shadow.tokenRef, fallback: shadow.color, theme: theme)
                    cg.saveGState()
                    cg.setShadow(
                        offset: CGSize(width: shadow.offsetX, height: shadow.offsetY * flippedShadowScaleY),
                        blur: CGFloat(max(0, shadow.blur)),
                        color: sColor.cgColor
                    )
                    cg.beginTransparencyLayer(auxiliaryInfo: nil)
                    fillPath(path, with: fills[0], fillRule: fillRule, nodeSize: resolvedNode.frame.size, cg: cg)
                    cg.endTransparencyLayer()
                    cg.restoreGState()
                }
                if let lastShadow = dropShadows.last {
                    let sColor = CanvasTokenBinding.resolveColor(token: lastShadow.tokenRef, fallback: lastShadow.color, theme: theme)
                    cg.saveGState()
                    cg.setShadow(
                        offset: CGSize(width: lastShadow.offsetX, height: lastShadow.offsetY * flippedShadowScaleY),
                        blur: CGFloat(max(0, lastShadow.blur)),
                        color: sColor.cgColor
                    )
                    cg.beginTransparencyLayer(auxiliaryInfo: nil)
                    for paint in fills {
                        fillPath(path, with: paint, fillRule: fillRule, nodeSize: resolvedNode.frame.size, cg: cg)
                    }
                    cg.endTransparencyLayer()
                    cg.restoreGState()
                }
            }
        } else if !dropShadows.isEmpty, !strokes.isEmpty {
            // Wireframe / outline-only shape with drop shadow casts shadow from stroke silhouette
            let shadow = dropShadows[0]
            let sColor = CanvasTokenBinding.resolveColor(token: shadow.tokenRef, fallback: shadow.color, theme: theme)
            cg.saveGState()
            cg.setShadow(
                offset: CGSize(width: shadow.offsetX, height: shadow.offsetY * flippedShadowScaleY),
                blur: CGFloat(max(0, shadow.blur)),
                color: sColor.cgColor
            )
            cg.beginTransparencyLayer(auxiliaryInfo: nil)
            for stroke in strokes where stroke.width > 0.01 {
                drawStroke(stroke, path: path, nodeSize: resolvedNode.frame.size, fillRule: fillRule, cg: cg)
            }
            cg.endTransparencyLayer()
            cg.restoreGState()
        }

        // 3. Inner Shadows
        for effect in resolvedNode.effects where effect.enabled {
            if case let .innerShadow(shadow) = effect.kind {
                drawInnerShadow(shadow, path: path, bounds: CGRect(x: 0, y: 0, width: resolvedNode.frame.width, height: resolvedNode.frame.height), fillRule: fillRule, theme: theme, flippedShadowScaleY: flippedShadowScaleY, cg: cg)
            }
        }

        // 4. Child Layers (for Frames, Groups, Component Masters & Instances)
        if resolvedNode.kind.isContainer, !(isBooleanNode(resolvedNode.kind)) {
            if resolvedNode.clipsContent {
                cg.saveGState()
                cg.addPath(path)
                cg.clip(using: fillRule)
            }
            for childId in resolvedNode.childIds {
                if let child = workingPage.nodes[childId], child.visible {
                    drawNode(
                        child,
                        in: workingPage,
                        cg: cg,
                        visibleWorldRect: nil,
                        zoom: zoom,
                        drawArtboardTitles: false,
                        theme: theme,
                        flippedShadowScaleY: flippedShadowScaleY
                    )
                }
            }
            if resolvedNode.clipsContent {
                cg.restoreGState()
            }
        }

        // 5. Strokes (Inside / Center / Outside)
        for stroke in strokes where stroke.width > 0.01 {
            drawStroke(stroke, path: path, nodeSize: resolvedNode.frame.size, fillRule: fillRule, cg: cg)
        }

        if needsTransparencyLayer {
            cg.endTransparencyLayer()
        }

        cg.restoreGState()
    }

    private static func isBooleanNode(_ kind: CanvasNodeKind) -> Bool {
        if case .boolean = kind { return true }
        return false
    }

    private static func drawArtboardHeader(node: CanvasNode, cg: CGContext, zoom: Double) {
        let isComponent = node.kind.isComponent
        let titleColor = isComponent
            ? CanvasRGBA(r: 0.59, g: 0.28, b: 1.0, a: 0.92).cgColor
            : CanvasRGBA(r: 0.42, g: 0.46, b: 0.54, a: 0.90).cgColor
        let fontSize = CGFloat(max(9.0, min(14.0, 11.5 / max(0.35, zoom))))
        let yOffset = CGFloat(-fontSize - 5.0)
        let label = isComponent ? "◇ \(node.name)" : node.name
        let font = AutoLayoutEngine.makeCTFont(family: "SF Pro Text", weight: .medium, size: fontSize)
        let attrStr = NSAttributedString(
            string: label,
            attributes: [.font: font, .foregroundColor: titleColor]
        )
        let line = CTLineCreateWithAttributedString(attrStr)
        cg.saveGState()
        cg.translateBy(x: 0, y: yOffset + fontSize)
        cg.scaleBy(x: 1, y: -1)
        cg.textPosition = .zero
        CTLineDraw(line, cg)
        cg.restoreGState()
    }

    private static func fillPath(
        _ path: CGPath,
        with paint: PaintLayer,
        fillRule: CGPathFillRule,
        nodeSize: CanvasSize,
        cg: CGContext
    ) {
        let alpha = max(0, min(1, paint.opacity))
        guard alpha > 0 else { return }
        cg.saveGState()
        cg.addPath(path)
        cg.clip(using: fillRule)

        switch paint.kind {
        case let .solid(rgba):
            cg.setFillColor(rgba.withAlpha(alpha).cgColor)
            cg.fill(CGRect(x: -4, y: -4, width: nodeSize.width + 8, height: nodeSize.height + 8))

        case let .linearGradient(grad):
            let colors = grad.stops.map { $0.color.withAlpha(alpha).cgColor } as CFArray
            let locs = grad.stops.map { CGFloat(max(0, min(1, $0.position))) }
            if let cgGrad = CGGradient(colorsSpace: CanvasRGBA.sRGBColorSpace, colors: colors, locations: locs) {
                let start = CGPoint(x: grad.start.x * nodeSize.width, y: grad.start.y * nodeSize.height)
                let end = CGPoint(x: grad.end.x * nodeSize.width, y: grad.end.y * nodeSize.height)
                cg.drawLinearGradient(cgGrad, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }

        case let .radialGradient(grad):
            let colors = grad.stops.map { $0.color.withAlpha(alpha).cgColor } as CFArray
            let locs = grad.stops.map { CGFloat(max(0, min(1, $0.position))) }
            if let cgGrad = CGGradient(colorsSpace: CanvasRGBA.sRGBColorSpace, colors: colors, locations: locs) {
                let center = CGPoint(x: grad.center.x * nodeSize.width, y: grad.center.y * nodeSize.height)
                let r = CGFloat(max(1, grad.radius * max(nodeSize.width, nodeSize.height)))
                cg.drawRadialGradient(
                    cgGrad,
                    startCenter: center,
                    startRadius: 0,
                    endCenter: center,
                    endRadius: r,
                    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
                )
            }
        }
        cg.restoreGState()
    }

    private static func drawStroke(
        _ stroke: StrokeLayer,
        path: CGPath,
        nodeSize: CanvasSize,
        fillRule: CGPathFillRule,
        cg: CGContext
    ) {
        let color = firstColor(of: stroke.paint)
        cg.saveGState()

        let effectiveWidth: CGFloat
        switch stroke.align {
        case .center:
            effectiveWidth = CGFloat(stroke.width)
        case .inside:
            cg.addPath(path)
            cg.clip(using: fillRule)
            effectiveWidth = CGFloat(stroke.width * 2.0)
        case .outside:
            let outer = CGRect(
                x: -stroke.width - 4,
                y: -stroke.width - 4,
                width: nodeSize.width + stroke.width * 2 + 8,
                height: nodeSize.height + stroke.width * 2 + 8
            )
            let inverseClip = CGMutablePath()
            inverseClip.addRect(outer)
            inverseClip.addPath(path)
            cg.addPath(inverseClip)
            cg.clip(using: .evenOdd)
            effectiveWidth = CGFloat(stroke.width * 2.0)
        }

        cg.addPath(path)
        cg.setStrokeColor(color.cgColor)
        cg.setLineWidth(effectiveWidth)
        cg.setLineCap(stroke.cap.cgLineCap)
        cg.setLineJoin(stroke.join.cgLineJoin)
        if !stroke.dashPattern.isEmpty {
            cg.setLineDash(phase: 0, lengths: stroke.dashPattern.map { CGFloat($0) })
        }
        cg.strokePath()
        cg.restoreGState()
    }

    private static func drawInnerShadow(
        _ shadow: ShadowSpec,
        path: CGPath,
        bounds: CGRect,
        fillRule: CGPathFillRule,
        theme: ResolvedStudioTheme?,
        flippedShadowScaleY: CGFloat,
        cg: CGContext
    ) {
        let sColor = CanvasTokenBinding.resolveColor(token: shadow.tokenRef, fallback: shadow.color, theme: theme)
        cg.saveGState()
        cg.addPath(path)
        cg.clip(using: fillRule)

        let pad = CGFloat(max(24.0, shadow.blur * 2 + abs(shadow.offsetX) + abs(shadow.offsetY) + 12))
        let outer = bounds.insetBy(dx: -pad, dy: -pad)
        let holePath = CGMutablePath()
        holePath.addRect(outer)
        holePath.addPath(path)

        cg.setShadow(
            offset: CGSize(width: shadow.offsetX, height: shadow.offsetY * flippedShadowScaleY),
            blur: CGFloat(max(0, shadow.blur)),
            color: sColor.cgColor
        )
        cg.addPath(holePath)
        cg.setFillColor(CanvasRGBA.black.cgColor)
        cg.fillPath(using: .evenOdd)
        cg.restoreGState()
    }

    private static func drawTextNode(
        _ data: TextNodeData,
        fills: [PaintLayer],
        dropShadows: [ShadowSpec],
        frameSize: CanvasSize,
        theme: ResolvedStudioTheme?,
        flippedShadowScaleY: CGFloat,
        cg: CGContext
    ) {
        let resolved = CanvasTokenBinding.resolvedTypography(for: data, theme: theme)
        let color = fills.first.map { firstColor(of: $0) } ?? CanvasRGBA.black
        let font = AutoLayoutEngine.makeCTFont(family: resolved.fontFamily, weight: resolved.fontWeight, size: CGFloat(max(6, resolved.fontSize)))

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineHeightMultiple = CGFloat(max(0.8, resolved.lineHeightMultiple))
        switch resolved.horizontalAlign {
        case .leading: paragraph.alignment = .left
        case .center: paragraph.alignment = .center
        case .trailing: paragraph.alignment = .right
        }

        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color.cgColor,
            .kern: CGFloat(resolved.letterSpacing),
            .paragraphStyle: paragraph,
        ]
        let str = resolved.content.isEmpty ? " " : resolved.content
        let attrString = NSAttributedString(string: str, attributes: attrs)
        let framesetter = CTFramesetterCreateWithAttributedString(attrString)
        var fitRange = CFRange()
        let maxSize = CGSize(width: CGFloat(max(4, frameSize.width)), height: CGFloat(max(4, frameSize.height)))
        let textSize = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter,
            CFRange(location: 0, length: attrString.length),
            nil,
            CGSize(width: maxSize.width, height: CGFloat(100_000)),
            &fitRange
        )

        let yStartInYDown: Double = switch resolved.verticalAlign {
        case .top: 0
        case .center: max(0, (frameSize.height - Double(textSize.height)) / 2.0)
        case .bottom: max(0, frameSize.height - Double(textSize.height))
        }

        cg.saveGState()
        if let shadow = dropShadows.first {
            let sColor = CanvasTokenBinding.resolveColor(token: shadow.tokenRef, fallback: shadow.color, theme: theme)
            cg.setShadow(
                offset: CGSize(width: shadow.offsetX, height: shadow.offsetY * flippedShadowScaleY),
                blur: CGFloat(max(0, shadow.blur)),
                color: sColor.cgColor
            )
        }
        cg.clip(to: CGRect(x: 0, y: 0, width: frameSize.width, height: frameSize.height))
        // Flip Y locally so CoreText renders right-side-up inside our Y-down canvas space.
        cg.translateBy(x: 0, y: CGFloat(frameSize.height))
        cg.scaleBy(x: 1, y: -1)
        cg.textMatrix = .identity

        let rectTopInCT = frameSize.height - yStartInYDown
        let rectH = max(Double(textSize.height) + 2, rectTopInCT)
        let textRect = CGRect(
            x: 0,
            y: CGFloat(rectTopInCT - rectH),
            width: maxSize.width,
            height: CGFloat(rectH)
        )
        let framePath = CGPath(rect: textRect, transform: nil)
        let ctFrame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: attrString.length), framePath, nil)
        CTFrameDraw(ctFrame, cg)
        cg.restoreGState()
    }

    private static func drawImageNode(
        _ data: ImageNodeData,
        bounds: CGRect,
        clipPath: CGPath,
        fills: [PaintLayer],
        cg: CGContext
    ) {
        cg.saveGState()
        cg.addPath(clipPath)
        cg.clip()

        for paint in fills {
            fillPath(clipPath, with: paint, fillRule: .winding, nodeSize: CanvasSize(width: bounds.width, height: bounds.height), cg: cg)
        }

        if let b64 = data.base64Data, let image = CanvasImageDecodeCache.shared.image(forBase64: b64) {
            let iw = Double(image.width)
            let ih = Double(image.height)
            let targetRect: CGRect
            if iw > 0 && ih > 0 && bounds.width > 0 && bounds.height > 0 {
                switch data.scaleMode {
                case .stretch:
                    targetRect = bounds
                case .fit:
                    let s = min(Double(bounds.width) / iw, Double(bounds.height) / ih)
                    let dw = iw * s
                    let dh = ih * s
                    targetRect = CGRect(x: (Double(bounds.width) - dw) / 2.0, y: (Double(bounds.height) - dh) / 2.0, width: dw, height: dh)
                case .fill:
                    let s = max(Double(bounds.width) / iw, Double(bounds.height) / ih)
                    let dw = iw * s
                    let dh = ih * s
                    targetRect = CGRect(x: (Double(bounds.width) - dw) / 2.0, y: (Double(bounds.height) - dh) / 2.0, width: dw, height: dh)
                }
            } else {
                targetRect = bounds
            }
            // Flip locally so CGContext.draw renders image upright in Y-down coordinates.
            cg.saveGState()
            cg.translateBy(x: 0, y: bounds.height)
            cg.scaleBy(x: 1, y: -1)
            let flippedTarget = CGRect(
                x: targetRect.minX,
                y: bounds.height - targetRect.maxY,
                width: targetRect.width,
                height: targetRect.height
            )
            cg.draw(image, in: flippedTarget)
            cg.restoreGState()
        } else {
            // Subtle placeholder checkerboard crosshair
            cg.setStrokeColor(CanvasRGBA(r: 0.5, g: 0.55, b: 0.65, a: 0.45).cgColor)
            cg.setLineWidth(1)
            cg.move(to: CGPoint(x: bounds.minX, y: bounds.minY))
            cg.addLine(to: CGPoint(x: bounds.maxX, y: bounds.maxY))
            cg.move(to: CGPoint(x: bounds.maxX, y: bounds.minY))
            cg.addLine(to: CGPoint(x: bounds.minX, y: bounds.maxY))
            cg.strokePath()
        }
        cg.restoreGState()
    }

    static func firstColor(of paint: PaintLayer) -> CanvasRGBA {
        let base: CanvasRGBA = switch paint.kind {
        case let .solid(rgba): rgba
        case let .linearGradient(g): g.stops.first?.color ?? .black
        case let .radialGradient(g): g.stops.first?.color ?? .black
        }
        return base.withAlpha(paint.opacity)
    }
}

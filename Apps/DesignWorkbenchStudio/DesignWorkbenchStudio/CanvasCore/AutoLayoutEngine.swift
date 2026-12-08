import CoreGraphics
import CoreText
import Foundation
#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

// MARK: - Component Resolution & Sync

enum ComponentResolver {
    /// Expands a `.componentInstance` node's children using its `.componentMaster` plus per-descendant overrides.
    static func resolvedChildren(
        for instance: CanvasNode,
        in page: CanvasPage,
        visitedMasters: Set<UUID> = []
    ) -> [CanvasNode] {
        guard case let .componentInstance(instanceData) = instance.kind else {
            return page.childNodes(of: instance.id)
        }
        let masterId = instanceData.masterId
        guard !visitedMasters.contains(masterId),
              let master = page.nodes[masterId] else {
            return []
        }

        var nextVisited = visitedMasters
        nextVisited.insert(masterId)

        let scaleX = master.frame.width > 0.001 ? instance.frame.width / master.frame.width : 1.0
        let scaleY = master.frame.height > 0.001 ? instance.frame.height / master.frame.height : 1.0

        return master.childIds.compactMap { childId -> CanvasNode? in
            guard let child = page.nodes[childId] else { return nil }
            var copy = applyOverrides(node: child, overrides: instanceData.overrides)
            // Scale position/size proportionally unless the instance has its own Auto Layout pass run later.
            copy.frame.x *= scaleX
            copy.frame.y *= scaleY
            copy.frame.width *= scaleX
            copy.frame.height *= scaleY
            copy.parentId = instance.id
            return copy
        }
    }

    static func effectiveStyleNode(
        for instance: CanvasNode,
        in page: CanvasPage,
        theme: ResolvedStudioTheme?
    ) -> CanvasNode {
        guard case let .componentInstance(data) = instance.kind,
              let master = page.nodes[data.masterId] else {
            return instance
        }
        var copy = instance
        if copy.fills.isEmpty { copy.fills = master.fills }
        if copy.strokes.isEmpty { copy.strokes = master.strokes }
        if copy.effects.isEmpty { copy.effects = master.effects }
        if copy.cornerRadius == .zero && copy.radiusTokenRef == nil {
            copy.cornerRadius = master.cornerRadius
            copy.radiusTokenRef = master.radiusTokenRef
        }
        if copy.autoLayout == nil {
            copy.autoLayout = master.autoLayout
        }
        if let rootOverride = data.overrides[master.id] {
            applyOverride(rootOverride, to: &copy)
        }
        copy.clipsContent = master.clipsContent || copy.clipsContent
        return copy
    }

    static func expandedDescendantsMap(
        for instance: CanvasNode,
        in page: CanvasPage,
        overrides: [UUID: NodeOverride] = [:],
        visitedMasters: Set<UUID> = []
    ) -> ([CanvasNode], [UUID: CanvasNode]) {
        guard case let .componentInstance(data) = instance.kind,
              !visitedMasters.contains(data.masterId),
              let master = page.nodes[data.masterId] else {
            return ([], [:])
        }
        var nextVisited = visitedMasters
        nextVisited.insert(data.masterId)

        let combinedOverrides = data.overrides.merging(overrides) { _, newer in newer }
        var map: [UUID: CanvasNode] = [:]

        func cloneSubtree(masterChildId: UUID, newParentId: UUID, sx: Double, sy: Double) -> CanvasNode? {
            guard var child = page.nodes[masterChildId] else { return nil }
            child = applyOverrides(node: child, overrides: combinedOverrides)
            child.parentId = newParentId
            child.frame.x *= sx
            child.frame.y *= sy
            child.frame.width *= sx
            child.frame.height *= sy

            if case let .componentInstance(nestedData) = child.kind,
               let nestedMaster = page.nodes[nestedData.masterId],
               !nextVisited.contains(nestedData.masterId) {
                var nestedCopy = child
                if nestedCopy.fills.isEmpty { nestedCopy.fills = nestedMaster.fills }
                if nestedCopy.strokes.isEmpty { nestedCopy.strokes = nestedMaster.strokes }
                if nestedCopy.cornerRadius == .zero && nestedCopy.radiusTokenRef == nil {
                    nestedCopy.cornerRadius = nestedMaster.cornerRadius
                    nestedCopy.radiusTokenRef = nestedMaster.radiusTokenRef
                }
                if nestedCopy.autoLayout == nil { nestedCopy.autoLayout = nestedMaster.autoLayout }
                let (nestedRoots, nestedMap) = expandedDescendantsMap(
                    for: nestedCopy,
                    in: page,
                    overrides: combinedOverrides,
                    visitedMasters: nextVisited
                )
                for (k, v) in nestedMap { map[k] = v }
                nestedCopy.childIds = nestedRoots.map(\.id)
                map[nestedCopy.id] = nestedCopy
                return nestedCopy
            }

            let clonedChildIds = child.childIds.compactMap { cid -> UUID? in
                guard let cloned = cloneSubtree(masterChildId: cid, newParentId: child.id, sx: sx, sy: sy) else {
                    return nil
                }
                return cloned.id
            }
            child.childIds = clonedChildIds
            map[child.id] = child
            return child
        }

        let sx = master.frame.width > 0.001 ? instance.frame.width / master.frame.width : 1.0
        let sy = master.frame.height > 0.001 ? instance.frame.height / master.frame.height : 1.0
        let rootChildren = master.childIds.compactMap {
            cloneSubtree(masterChildId: $0, newParentId: instance.id, sx: sx, sy: sy)
        }
        return (rootChildren, map)
    }

    static func applyOverrides(node: CanvasNode, overrides: [UUID: NodeOverride]) -> CanvasNode {
        var copy = node
        if let ov = overrides[node.id] {
            applyOverride(ov, to: &copy)
        }
        return copy
    }

    private static func applyOverride(_ ov: NodeOverride, to node: inout CanvasNode) {
        if let name = ov.name { node.name = name }
        if let visible = ov.visible { node.visible = visible }
        if let opacity = ov.opacity { node.opacity = opacity }
        if let fills = ov.fills { node.fills = fills }
        if let strokes = ov.strokes { node.strokes = strokes }
        if let textContent = ov.textContent, case var .text(t) = node.kind {
            t.content = textContent
            node.kind = .text(t)
        }
    }
}

// MARK: - Auto Layout & Constraints Engine

enum AutoLayoutEngine {
    /// Measures text bounds using CoreText for `.hug` text nodes and Text Auto-Sizing.
    static func measureTextSize(
        _ data: TextNodeData,
        constrainedWidth: Double?,
        theme: ResolvedStudioTheme?
    ) -> CanvasSize {
        let resolved = CanvasTokenBinding.resolvedTypography(for: data, theme: theme)
        let font = makeCTFont(family: resolved.fontFamily, weight: resolved.fontWeight, size: CGFloat(max(6, resolved.fontSize)))
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineHeightMultiple = CGFloat(max(0.8, resolved.lineHeightMultiple))
        switch resolved.horizontalAlign {
        case .leading: paragraphStyle.alignment = .left
        case .center: paragraphStyle.alignment = .center
        case .trailing: paragraphStyle.alignment = .right
        }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .kern: CGFloat(resolved.letterSpacing),
            .paragraphStyle: paragraphStyle,
        ]
        let attrStr = NSAttributedString(string: resolved.content.isEmpty ? " " : resolved.content, attributes: attrs)
        let framesetter = CTFramesetterCreateWithAttributedString(attrStr)
        let targetW = constrainedWidth.map { CGFloat(max(12, $0)) } ?? CGFloat(100_000)
        var fitRange = CFRange()
        let suggested = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter,
            CFRange(location: 0, length: attrStr.length),
            nil,
            CGSize(width: targetW, height: CGFloat(100_000)),
            &fitRange
        )
        return CanvasSize(
            width: ceil(Double(max(12, suggested.width))),
            height: ceil(Double(max(resolved.fontSize * resolved.lineHeightMultiple, suggested.height)))
        )
    }

    static func makeCTFont(family: String, weight: TextFontWeight, size: CGFloat) -> CTFont {
        let symbolicWeight: CGFloat = switch weight {
        case .regular: 0.0
        case .medium: 0.23
        case .semibold: 0.30
        case .bold: 0.40
        }
        let lower = family.lowercased()
        let baseFont: CTFont
        if lower.contains("mono") {
            baseFont = CTFontCreateUIFontForLanguage(.userFixedPitch, size, nil) ?? CTFontCreateWithName("Menlo" as CFString, size, nil)
        } else if lower.contains("new york") || lower.contains("serif") {
            baseFont = CTFontCreateWithName("Georgia" as CFString, size, nil)
        } else {
            baseFont = CTFontCreateUIFontForLanguage(.system, size, nil) ?? CTFontCreateWithName("HelveticaNeue" as CFString, size, nil)
        }
        if symbolicWeight == 0 {
            return baseFont
        }
        let traits: [CFString: Any] = [kCTFontWeightTrait: symbolicWeight]
        let desc = CTFontDescriptorCreateWithAttributes([kCTFontTraitsAttribute: traits] as CFDictionary)
        return CTFontCreateCopyWithAttributes(baseFont, size, nil, desc)
    }

    /// Runs a full bottom-up hug pass and top-down auto-layout distribution pass across `page`.
    static func layoutPage(_ page: inout CanvasPage, theme: ResolvedStudioTheme?) {
        // First materialize component master intrinsic sizes so instances know master proportions.
        for rootId in page.rootNodeIds {
            if let root = page.nodes[rootId], case .componentMaster = root.kind {
                layoutSubtree(nodeId: rootId, page: &page, theme: theme, availableWidth: nil)
            }
        }
        for rootId in page.rootNodeIds {
            if let root = page.nodes[rootId], case .componentMaster = root.kind { continue }
            layoutSubtree(nodeId: rootId, page: &page, theme: theme, availableWidth: nil)
        }
    }

    private static func layoutSubtree(
        nodeId: UUID,
        page: inout CanvasPage,
        theme: ResolvedStudioTheme?,
        availableWidth: Double?
    ) {
        guard var node = page.nodes[nodeId] else { return }

        // Handle component instance: run layout over cloned subtree first so Hug instances size tightly.
        if case .componentInstance = node.kind {
            layoutComponentInstance(instance: &node, page: &page, theme: theme)
            page.nodes[nodeId] = node
            return
        }

        // Recurse bottom-up on children first.
        for childId in node.childIds {
            layoutSubtree(nodeId: childId, page: &page, theme: theme, availableWidth: nil)
        }

        // Hug text leaf measurement
        if case let .text(textData) = node.kind {
            if node.layoutSizing.horizontal == .hug {
                let measured = measureTextSize(textData, constrainedWidth: nil, theme: theme)
                node.frame.width = measured.width
                if node.layoutSizing.vertical == .hug {
                    node.frame.height = measured.height
                }
            } else if node.layoutSizing.vertical == .hug {
                let measured = measureTextSize(textData, constrainedWidth: availableWidth ?? node.frame.width, theme: theme)
                node.frame.height = measured.height
            }
            page.nodes[nodeId] = node
            return
        }

        guard let config = CanvasTokenBinding.resolvedAutoLayout(for: node, theme: theme) else {
            page.nodes[nodeId] = node
            return
        }

        let visibleChildIds = node.childIds.filter { page.nodes[$0]?.visible == true }
        let pad = config.padding
        let gap = max(0, config.gap)

        // Pass 1: Compute intrinsic Hug dimensions if requested on parent.
        let childSizes: [CanvasSize] = visibleChildIds.compactMap { cid in
            page.nodes[cid]?.frame.size
        }

        if node.layoutSizing.horizontal == .hug {
            let contentW: Double = switch config.axis {
            case .horizontal:
                childSizes.reduce(0) { $0 + $1.width } + Double(max(0, childSizes.count - 1)) * gap
            case .vertical:
                childSizes.map(\.width).max() ?? 0
            }
            node.frame.width = max(16, contentW + pad.left + pad.right)
        }

        if node.layoutSizing.vertical == .hug {
            if config.wrap && config.axis == .horizontal {
                let availW = max(16, node.frame.width - pad.left - pad.right)
                let lines = wrapLines(childIds: visibleChildIds, page: page, maxPrimary: availW, gap: gap)
                let totalH = lines.reduce(0.0) { $0 + ($1.crossSize) } + Double(max(0, lines.count - 1)) * gap
                node.frame.height = max(16, totalH + pad.top + pad.bottom)
            } else {
                let contentH: Double = switch config.axis {
                case .vertical:
                    childSizes.reduce(0) { $0 + $1.height } + Double(max(0, childSizes.count - 1)) * gap
                case .horizontal:
                    childSizes.map(\.height).max() ?? 0
                }
                node.frame.height = max(16, contentH + pad.top + pad.bottom)
            }
        }

        page.nodes[nodeId] = node

        // Pass 2: Distribute Fill sizes and position children inside inner content box.
        let innerW = max(0, node.frame.width - pad.left - pad.right)
        let innerH = max(0, node.frame.height - pad.top - pad.bottom)

        if visibleChildIds.isEmpty { return }

        if config.wrap && config.axis == .horizontal {
            let lines = wrapLines(childIds: visibleChildIds, page: page, maxPrimary: innerW, gap: gap)
            var yCursor = pad.top
            for line in lines {
                var xCursor = pad.left
                let itemSum = line.ids.reduce(0.0) { $0 + (page.nodes[$1]?.frame.width ?? 0) }
                let remaining = max(0, innerW - itemSum - Double(max(0, line.ids.count - 1)) * gap)
                var effectiveGap = gap
                switch config.primaryAlign {
                case .start:
                    break
                case .center:
                    xCursor += remaining / 2.0
                case .end:
                    xCursor += remaining
                case .spaceBetween:
                    if line.ids.count > 1 {
                        effectiveGap += remaining / Double(line.ids.count - 1)
                    }
                }
                for cid in line.ids {
                    guard var child = page.nodes[cid] else { continue }
                    if child.layoutSizing.vertical == .fill || config.crossAlign == .stretch {
                        child.frame.height = line.crossSize
                    }
                    let yOffset: Double = switch config.crossAlign {
                    case .start, .stretch: 0
                    case .center: (line.crossSize - child.frame.height) / 2.0
                    case .end: line.crossSize - child.frame.height
                    }
                    child.frame.x = xCursor
                    child.frame.y = yCursor + yOffset
                    page.nodes[cid] = child
                    xCursor += child.frame.width + effectiveGap
                    if child.autoLayout != nil {
                        layoutSubtree(nodeId: cid, page: &page, theme: theme, availableWidth: child.frame.width)
                    }
                }
                yCursor += line.crossSize + gap
            }
            return
        }

        let isHorizontal = (config.axis == .horizontal)
        let primaryAvail = isHorizontal ? innerW : innerH
        let crossAvail = isHorizontal ? innerH : innerW

        var fixedPrimarySum = 0.0
        var fillCount = 0
        for cid in visibleChildIds {
            guard let child = page.nodes[cid] else { continue }
            let primaryMode = isHorizontal ? child.layoutSizing.horizontal : child.layoutSizing.vertical
            if primaryMode == .fill {
                fillCount += 1
            } else {
                fixedPrimarySum += isHorizontal ? child.frame.width : child.frame.height
            }
        }

        let gapsTotal = Double(max(0, visibleChildIds.count - 1)) * gap
        let freePrimary = max(0, primaryAvail - fixedPrimarySum - gapsTotal)
        let fillEach = fillCount > 0 ? freePrimary / Double(fillCount) : 0

        for cid in visibleChildIds {
            guard var child = page.nodes[cid] else { continue }
            let primaryMode = isHorizontal ? child.layoutSizing.horizontal : child.layoutSizing.vertical
            let crossMode = isHorizontal ? child.layoutSizing.vertical : child.layoutSizing.horizontal

            if primaryMode == .fill {
                if isHorizontal {
                    child.frame.width = fillEach
                } else {
                    child.frame.height = fillEach
                }
            }
            if crossMode == .fill || config.crossAlign == .stretch {
                if isHorizontal {
                    child.frame.height = crossAvail
                } else {
                    child.frame.width = crossAvail
                }
            }
            // Re-measure wrapped text if horizontal Fill changed its width!
            if case let .text(tData) = child.kind, child.layoutSizing.vertical == .hug {
                let m = measureTextSize(tData, constrainedWidth: child.frame.width, theme: theme)
                child.frame.height = m.height
            }
            page.nodes[cid] = child
            if child.autoLayout != nil {
                layoutSubtree(nodeId: cid, page: &page, theme: theme, availableWidth: child.frame.width)
            }
        }

        let actualPrimarySum = visibleChildIds.reduce(0.0) { sum, cid in
            guard let c = page.nodes[cid] else { return sum }
            return sum + (isHorizontal ? c.frame.width : c.frame.height)
        }
        let leftover = max(0, primaryAvail - actualPrimarySum - gapsTotal)
        var cursor: Double = isHorizontal ? pad.left : pad.top
        var spacingGap = gap

        switch config.primaryAlign {
        case .start:
            break
        case .center:
            cursor += leftover / 2.0
        case .end:
            cursor += leftover
        case .spaceBetween:
            if visibleChildIds.count > 1 {
                spacingGap += leftover / Double(visibleChildIds.count - 1)
            }
        }

        for cid in visibleChildIds {
            guard var child = page.nodes[cid] else { continue }
            let childCross = isHorizontal ? child.frame.height : child.frame.width
            let crossSlack = crossAvail - childCross
            let crossOffset: Double = switch config.crossAlign {
            case .start, .stretch: 0
            case .center: crossSlack / 2.0
            case .end: crossSlack
            }

            if isHorizontal {
                child.frame.x = cursor
                child.frame.y = pad.top + crossOffset
                cursor += child.frame.width + spacingGap
            } else {
                child.frame.x = pad.left + crossOffset
                child.frame.y = cursor
                cursor += child.frame.height + spacingGap
            }
            page.nodes[cid] = child
        }
    }

    private struct WrappedLine {
        var ids: [UUID]
        var crossSize: Double
    }

    private static func wrapLines(childIds: [UUID], page: CanvasPage, maxPrimary: Double, gap: Double) -> [WrappedLine] {
        var lines: [WrappedLine] = []
        var currentIds: [UUID] = []
        var currentWidth = 0.0
        var currentMaxHeight = 0.0

        for cid in childIds {
            guard let child = page.nodes[cid] else { continue }
            let added = currentIds.isEmpty ? child.frame.width : gap + child.frame.width
            if !currentIds.isEmpty && currentWidth + added > maxPrimary + 0.5 {
                lines.append(WrappedLine(ids: currentIds, crossSize: currentMaxHeight))
                currentIds = [cid]
                currentWidth = child.frame.width
                currentMaxHeight = child.frame.height
            } else {
                currentIds.append(cid)
                currentWidth += added
                currentMaxHeight = max(currentMaxHeight, child.frame.height)
            }
        }
        if !currentIds.isEmpty {
            lines.append(WrappedLine(ids: currentIds, crossSize: currentMaxHeight))
        }
        return lines
    }

    private static func layoutComponentInstance(
        instance: inout CanvasNode,
        page: inout CanvasPage,
        theme: ResolvedStudioTheme?
    ) {
        guard case let .componentInstance(data) = instance.kind,
              let master = page.nodes[data.masterId] else {
            return
        }
        var effective = ComponentResolver.effectiveStyleNode(for: instance, in: page, theme: theme)
        guard let config = CanvasTokenBinding.resolvedAutoLayout(for: effective, theme: theme) else {
            return
        }
        let (children, childMap) = ComponentResolver.expandedDescendantsMap(for: instance, in: page)
        if children.isEmpty { return }

        var scratchPage = CanvasPage(name: "Scratch", rootNodeIds: [instance.id], nodes: childMap)
        effective.childIds = children.map(\.id)
        scratchPage.nodes[instance.id] = effective
        layoutSubtree(nodeId: instance.id, page: &scratchPage, theme: theme, availableWidth: nil)

        if let laidOut = scratchPage.nodes[instance.id] {
            if instance.layoutSizing.horizontal == .hug {
                instance.frame.width = laidOut.frame.width
            }
            if instance.layoutSizing.vertical == .hug {
                instance.frame.height = laidOut.frame.height
            }
        } else {
            _ = master
            _ = config
        }
    }

    /// Applies Figma-style positional & dimensional constraints when a parent frame resizes.
    static func applyConstraints(
        oldParentSize old: CanvasSize,
        newParentSize new: CanvasSize,
        to child: inout CanvasNode
    ) {
        let dx = new.width - old.width
        let dy = new.height - old.height

        switch child.constraints.horizontal {
        case .min:
            break
        case .max:
            child.frame.x += dx
        case .center:
            child.frame.x += dx / 2.0
        case .minMax:
            child.frame.width = max(1, child.frame.width + dx)
        case .scale:
            if old.width > 0.001 {
                let s = new.width / old.width
                child.frame.x *= s
                child.frame.width *= s
            }
        }

        switch child.constraints.vertical {
        case .min:
            break
        case .max:
            child.frame.y += dy
        case .center:
            child.frame.y += dy / 2.0
        case .minMax:
            child.frame.height = max(1, child.frame.height + dy)
        case .scale:
            if old.height > 0.001 {
                let s = new.height / old.height
                child.frame.y *= s
                child.frame.height *= s
            }
        }
    }
}

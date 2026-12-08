import CoreGraphics
import Foundation

// MARK: - Selection, Snap & Measurement Types

enum NodeAlignment: String, Sendable, CaseIterable {
    case left
    case centerHorizontal
    case right
    case top
    case centerVertical
    case bottom
}

enum ResizeHandleKind: String, CaseIterable, Sendable {
    case topLeft, top, topRight
    case left, right
    case bottomLeft, bottom, bottomRight
}

struct SnapGuide: Sendable, Equatable, Identifiable {
    let id = UUID()
    let isHorizontal: Bool
    let position: Double
    let start: Double
    let end: Double
}

struct SpacingMeasurement: Sendable, Equatable, Identifiable {
    let id = UUID()
    let from: CanvasPoint
    let to: CanvasPoint
    let value: Int
}

struct SnapResult: Sendable, Equatable {
    var delta: CanvasPoint
    var guides: [SnapGuide]
    var measurements: [SpacingMeasurement]
}

// MARK: - Coalescing Undo / Redo History Stack

struct CanvasHistoryFrame: Sendable {
    var document: CanvasDocument
    var label: String
    var coalesceKey: String?
}

struct CanvasHistoryStack: Sendable {
    private(set) var undoStack: [CanvasHistoryFrame] = []
    private(set) var redoStack: [CanvasHistoryFrame] = []
    let maxDepth: Int

    init(maxDepth: Int = 100) {
        self.maxDepth = maxDepth
    }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var undoLabel: String? { undoStack.last?.label }
    var redoLabel: String? { redoStack.last?.label }

    mutating func pushBeforeChange(_ document: CanvasDocument, label: String, coalesceKey: String? = nil) {
        if let coalesceKey, let last = undoStack.last, last.coalesceKey == coalesceKey {
            // Keep initial snapshot before continuous drag/slider gesture began.
            return
        }
        undoStack.append(CanvasHistoryFrame(document: document, label: label, coalesceKey: coalesceKey))
        if undoStack.count > maxDepth {
            undoStack.removeFirst(undoStack.count - maxDepth)
        }
        redoStack.removeAll()
    }

    mutating func clearCoalescing() {
        if !undoStack.isEmpty {
            undoStack[undoStack.count - 1].coalesceKey = nil
        }
    }

    mutating func undo(current: CanvasDocument) -> CanvasDocument? {
        guard let frame = undoStack.popLast() else { return nil }
        redoStack.append(CanvasHistoryFrame(document: current, label: frame.label, coalesceKey: nil))
        return frame.document
    }

    mutating func redo(current: CanvasDocument) -> CanvasDocument? {
        guard let frame = redoStack.popLast() else { return nil }
        undoStack.append(CanvasHistoryFrame(document: current, label: frame.label, coalesceKey: nil))
        return frame.document
    }

    mutating func reset() {
        undoStack.removeAll()
        redoStack.removeAll()
    }
}

// MARK: - Scene Graph Transforms & Operations

enum CanvasSceneOps {
    static func ancestorChain(of nodeId: UUID, in page: CanvasPage) -> [UUID] {
        var chain: [UUID] = []
        var visited = Set<UUID>()
        var current = page.nodes[nodeId]?.parentId
        while let pid = current, !visited.contains(pid), let parent = page.nodes[pid] {
            visited.insert(pid)
            chain.append(pid)
            current = parent.parentId
        }
        return chain.reversed()
    }

    static func parentWorldTransform(of nodeId: UUID, in page: CanvasPage) -> CGAffineTransform {
        var t = CGAffineTransform.identity
        for pid in ancestorChain(of: nodeId, in: page) {
            guard let parent = page.nodes[pid] else { continue }
            t = BooleanOpsEngine.childToParentTransform(frame: parent.frame, rotationDeg: parent.rotation).concatenating(t)
        }
        return t
    }

    static func worldTransform(of nodeId: UUID, in page: CanvasPage) -> CGAffineTransform {
        guard let node = page.nodes[nodeId] else { return .identity }
        let localToParent = BooleanOpsEngine.childToParentTransform(frame: node.frame, rotationDeg: node.rotation)
        return localToParent.concatenating(parentWorldTransform(of: nodeId, in: page))
    }

    static func worldRect(of nodeId: UUID, in page: CanvasPage) -> CanvasRect {
        guard let node = page.nodes[nodeId] else { return .zero }
        let localRect = CGRect(x: 0, y: 0, width: node.frame.width, height: node.frame.height)
        return CanvasRect(localRect.applying(worldTransform(of: nodeId, in: page)))
    }

    static func selectionBoundingRect(for selection: Set<UUID>, in page: CanvasPage) -> CanvasRect? {
        let rects = selection.compactMap { id -> CGRect? in
            guard page.nodes[id] != nil else { return nil }
            return worldRect(of: id, in: page).cgRect
        }
        guard let first = rects.first else { return nil }
        return CanvasRect(rects.dropFirst().reduce(first) { $0.union($1) })
    }

    // MARK: CRUD & Reparenting

    static func insertNode(_ node: CanvasNode, into parentId: UUID? = nil, at index: Int? = nil, in page: inout CanvasPage) {
        var inserted = node
        inserted.parentId = parentId
        page.nodes[inserted.id] = inserted

        if let parentId, var parent = page.nodes[parentId] {
            parent.childIds.removeAll { $0 == inserted.id }
            let idx = max(0, min(index ?? parent.childIds.count, parent.childIds.count))
            parent.childIds.insert(inserted.id, at: idx)
            page.nodes[parentId] = parent
        } else {
            page.rootNodeIds.removeAll { $0 == inserted.id }
            let idx = max(0, min(index ?? page.rootNodeIds.count, page.rootNodeIds.count))
            page.rootNodeIds.insert(inserted.id, at: idx)
        }
    }

    static func deleteNodes(_ ids: Set<UUID>, in page: inout CanvasPage) {
        let topIds = topLevelSelected(ids, in: page)
        for id in topIds {
            guard let node = page.nodes[id] else { continue }
            detachFromParentList(id: id, parentId: node.parentId, in: &page)
            removeSubtree(id: id, in: &page)
        }
    }

    private static func removeSubtree(id: UUID, in page: inout CanvasPage) {
        guard let node = page.nodes.removeValue(forKey: id) else { return }
        for cid in node.childIds {
            removeSubtree(id: cid, in: &page)
        }
    }

    private static func detachFromParentList(id: UUID, parentId: UUID?, in page: inout CanvasPage) {
        if let parentId, var parent = page.nodes[parentId] {
            parent.childIds.removeAll { $0 == id }
            page.nodes[parentId] = parent
        } else {
            page.rootNodeIds.removeAll { $0 == id }
        }
    }

    static func duplicateNodes(
        _ ids: Set<UUID>,
        offset: CanvasPoint = CanvasPoint(x: 24, y: 24),
        in page: inout CanvasPage
    ) -> [UUID] {
        let topIds = topLevelSelected(ids, in: page)
        var created: [UUID] = []

        func cloneTree(originalId: UUID, newParentId: UUID?, isTop: Bool) -> UUID? {
            guard var orig = page.nodes[originalId] else { return nil }
            let newId = UUID()
            orig.id = newId
            orig.parentId = newParentId
            if isTop {
                orig.name = "\(orig.name) Copy"
                orig.frame.x += offset.x
                orig.frame.y += offset.y
            }
            if case .componentMaster = orig.kind {
                // Duplicating a master creates an Instance next to it so masters stay single source of truth unless detached.
                let inst = CanvasNode(
                    id: newId,
                    name: "\(orig.name.replacingOccurrences(of: " Copy", with: ""))",
                    kind: .componentInstance(ComponentInstanceData(masterId: originalId)),
                    parentId: newParentId,
                    frame: orig.frame,
                    layoutSizing: orig.layoutSizing
                )
                page.nodes[newId] = inst
                return newId
            }

            let oldChildren = orig.childIds
            orig.childIds = []
            page.nodes[newId] = orig
            var newChildIds: [UUID] = []
            for cid in oldChildren {
                if let clonedChildId = cloneTree(originalId: cid, newParentId: newId, isTop: false) {
                    newChildIds.append(clonedChildId)
                }
            }
            orig.childIds = newChildIds
            page.nodes[newId] = orig
            return newId
        }

        for id in topIds {
            let parentId = page.nodes[id]?.parentId
            if let clonedId = cloneTree(originalId: id, newParentId: parentId, isTop: true) {
                if let parentId, var parent = page.nodes[parentId] {
                    if let idx = parent.childIds.firstIndex(of: id) {
                        parent.childIds.insert(clonedId, at: idx + 1)
                    } else {
                        parent.childIds.append(clonedId)
                    }
                    page.nodes[parentId] = parent
                } else if let idx = page.rootNodeIds.firstIndex(of: id) {
                    page.rootNodeIds.insert(clonedId, at: idx + 1)
                } else {
                    page.rootNodeIds.append(clonedId)
                }
                created.append(clonedId)
            }
        }
        return created
    }

    static func reparentNodes(
        _ ids: [UUID],
        to newParentId: UUID?,
        at index: Int? = nil,
        in page: inout CanvasPage
    ) {
        if let newParentId, !(page.nodes[newParentId]?.kind.isContainer ?? false) {
            return
        }
        let targetParentWorldInv = newParentId.map { worldTransform(of: $0, in: page).inverted() } ?? .identity

        for id in ids {
            if let newParentId {
                if newParentId == id || isDescendant(candidate: newParentId, of: id, in: page) {
                    continue
                }
            }
            guard var node = page.nodes[id] else { continue }
            let oldWorldT = worldTransform(of: id, in: page)
            detachFromParentList(id: id, parentId: node.parentId, in: &page)

            let localOriginInNewParent = CGPoint.zero.applying(oldWorldT.concatenating(targetParentWorldInv))
            node.frame.x = Double(localOriginInNewParent.x)
            node.frame.y = Double(localOriginInNewParent.y)
            node.parentId = newParentId
            page.nodes[id] = node

            if let newParentId, var parent = page.nodes[newParentId] {
                let idx = max(0, min(index ?? parent.childIds.count, parent.childIds.count))
                parent.childIds.insert(id, at: idx)
                page.nodes[newParentId] = parent
            } else {
                let idx = max(0, min(index ?? page.rootNodeIds.count, page.rootNodeIds.count))
                page.rootNodeIds.insert(id, at: idx)
            }
        }
    }

    static func reorderLayer(nodeId: UUID, delta: Int, in page: inout CanvasPage) {
        guard let node = page.nodes[nodeId] else { return }
        if let pid = node.parentId, var parent = page.nodes[pid] {
            reorder(&parent.childIds, item: nodeId, delta: delta)
            page.nodes[pid] = parent
        } else {
            reorder(&page.rootNodeIds, item: nodeId, delta: delta)
        }
    }

    private static func reorder(_ list: inout [UUID], item: UUID, delta: Int) {
        guard let idx = list.firstIndex(of: item) else { return }
        list.remove(at: idx)
        let target: Int = if delta >= 10_000 {
            list.count
        } else if delta <= -10_000 {
            0
        } else {
            max(0, min(list.count, idx + delta))
        }
        list.insert(item, at: target)
    }

    static func isDescendant(candidate: UUID, of ancestor: UUID, in page: CanvasPage) -> Bool {
        var cur = page.nodes[candidate]?.parentId
        var seen = Set<UUID>()
        while let id = cur, !seen.contains(id) {
            if id == ancestor { return true }
            seen.insert(id)
            cur = page.nodes[id]?.parentId
        }
        return false
    }

    static func topLevelSelected(_ ids: Set<UUID>, in page: CanvasPage) -> [UUID] {
        let filtered = ids.filter { id in
            guard page.nodes[id] != nil else { return false }
            for anc in ancestorChain(of: id, in: page) where ids.contains(anc) {
                return false
            }
            return true
        }
        // Deterministic ordering matching hierarchy order.
        var ordered: [UUID] = []
        func walk(_ list: [UUID]) {
            for cid in list {
                if filtered.contains(cid) {
                    ordered.append(cid)
                } else if let children = page.nodes[cid]?.childIds {
                    walk(children)
                }
            }
        }
        walk(page.rootNodeIds)
        return ordered
    }

    // MARK: Grouping, Auto Layout, Boolean, Flatten & Components

    static func groupSelection(
        _ ids: Set<UUID>,
        as kind: CanvasNodeKind = .group,
        name: String = "Group",
        in page: inout CanvasPage
    ) -> UUID? {
        let ordered = topLevelSelected(ids, in: page)
        guard !ordered.isEmpty,
              let bounds = selectionBoundingRect(for: Set(ordered), in: page) else {
            return nil
        }

        let commonParent = page.nodes[ordered[0]]?.parentId
        let allSameParent = ordered.allSatisfy { page.nodes[$0]?.parentId == commonParent }
        let targetParent = allSameParent ? commonParent : nil

        let parentWorldInv = targetParent.map { worldTransform(of: $0, in: page).inverted() } ?? .identity
        let localBoundsOrigin = CGPoint(x: bounds.x, y: bounds.y).applying(parentWorldInv)

        let groupId = UUID()
        let groupNode = CanvasNode(
            id: groupId,
            name: name,
            kind: kind,
            parentId: targetParent,
            childIds: [],
            frame: CanvasRect(
                x: Double(localBoundsOrigin.x),
                y: Double(localBoundsOrigin.y),
                width: max(1, bounds.width),
                height: max(1, bounds.height)
            )
        )

        // Insert group at highest sibling index of selected nodes.
        let siblingList = targetParent.flatMap { page.nodes[$0]?.childIds } ?? page.rootNodeIds
        let insertIndex = ordered.compactMap { siblingList.firstIndex(of: $0) }.max().map { $0 + 1 }
        insertNode(groupNode, into: targetParent, at: insertIndex, in: &page)
        reparentNodes(ordered, to: groupId, in: &page)
        return groupId
    }

    static func ungroupNode(_ id: UUID, in page: inout CanvasPage) -> [UUID] {
        guard let node = page.nodes[id], node.kind.isContainer else { return [] }
        let children = node.childIds
        let targetParent = node.parentId
        let siblingList = targetParent.flatMap { page.nodes[$0]?.childIds } ?? page.rootNodeIds
        let baseIndex = siblingList.firstIndex(of: id) ?? siblingList.count

        reparentNodes(children, to: targetParent, at: baseIndex, in: &page)
        detachFromParentList(id: id, parentId: targetParent, in: &page)
        page.nodes.removeValue(forKey: id)
        return children
    }

    static func wrapInAutoLayout(
        _ ids: Set<UUID>,
        in page: inout CanvasPage,
        theme: ResolvedStudioTheme? = nil
    ) -> UUID? {
        let ordered = topLevelSelected(ids, in: page)
        guard !ordered.isEmpty else { return nil }
        if ordered.count == 1, let single = page.nodes[ordered[0]], case .frame = single.kind {
            var updated = single
            if updated.autoLayout == nil {
                updated.autoLayout = AutoLayoutConfig(
                    axis: inferAutoLayoutAxis(childIds: single.childIds, in: page),
                    gap: 12,
                    padding: .all(16),
                    primaryAlign: .start,
                    crossAlign: .start
                )
            }
            page.nodes[single.id] = updated
            AutoLayoutEngine.layoutPage(&page, theme: theme)
            return single.id
        }

        let inferredAxis = inferAutoLayoutAxis(childIds: ordered, in: page)
        guard let frameId = groupSelection(ids, as: .frame(preset: nil), name: "Auto Layout", in: &page),
              var frameNode = page.nodes[frameId] else {
            return nil
        }
        frameNode.autoLayout = AutoLayoutConfig(
            axis: inferredAxis,
            gap: 12,
            padding: .all(16),
            primaryAlign: .start,
            crossAlign: .start
        )
        frameNode.layoutSizing = LayoutSizing(horizontal: .hug, vertical: .hug)
        page.nodes[frameId] = frameNode
        AutoLayoutEngine.layoutPage(&page, theme: theme)
        return frameId
    }

    private static func inferAutoLayoutAxis(childIds: [UUID], in page: CanvasPage) -> AutoLayoutAxis {
        let rects = childIds.compactMap { page.nodes[$0]?.frame }
        guard rects.count >= 2 else { return .vertical }
        let xSpan = (rects.map(\.midX).max() ?? 0) - (rects.map(\.midX).min() ?? 0)
        let ySpan = (rects.map(\.midY).max() ?? 0) - (rects.map(\.midY).min() ?? 0)
        return xSpan > ySpan ? .horizontal : .vertical
    }

    static func createBooleanGroup(
        _ op: BooleanOpKind,
        from ids: Set<UUID>,
        in page: inout CanvasPage,
        theme: ResolvedStudioTheme? = nil
    ) -> UUID? {
        let ordered = topLevelSelected(ids, in: page)
        guard ordered.count >= 2 else { return nil }
        let firstStyle = page.nodes[ordered[0]]
        guard let boolId = groupSelection(Set(ordered), as: .boolean(op), name: op.displayTitle, in: &page),
              var boolNode = page.nodes[boolId] else {
            return nil
        }
        boolNode.fills = firstStyle?.fills ?? [.solid(CanvasRGBA(hex: "#6B7280")!)]
        boolNode.strokes = firstStyle?.strokes ?? []
        boolNode.opacity = firstStyle?.opacity ?? 1.0
        page.nodes[boolId] = boolNode

        let cgPath = BooleanOpsEngine.evaluatePath(for: boolNode, in: page, theme: theme)
        let bbox = cgPath.boundingBoxOfPath
        if !bbox.isEmpty && !bbox.isNull {
            let dx = Double(bbox.origin.x)
            let dy = Double(bbox.origin.y)
            boolNode.frame = CanvasRect(
                x: boolNode.frame.x + dx,
                y: boolNode.frame.y + dy,
                width: max(1, Double(bbox.width)),
                height: max(1, Double(bbox.height))
            )
            page.nodes[boolId] = boolNode
            for cid in boolNode.childIds {
                if var c = page.nodes[cid] {
                    c.frame.x -= dx
                    c.frame.y -= dy
                    page.nodes[cid] = c
                }
            }
        }
        return boolId
    }

    /// Flattens any primitive, shape, or Boolean compound node into an editable `.vector(VectorPathData)` node.
    static func flattenToVector(
        _ id: UUID,
        in page: inout CanvasPage,
        theme: ResolvedStudioTheme? = nil
    ) -> UUID? {
        guard var node = page.nodes[id] else { return nil }
        let rawPath = VectorGeometry.cgPath(for: node, in: page, theme: theme)
        let bbox = rawPath.boundingBoxOfPath
        var shift = bbox.isEmpty || bbox.isNull
            ? CGAffineTransform.identity
            : CGAffineTransform(translationX: -bbox.origin.x, y: -bbox.origin.y)
        let shiftedPath = rawPath.copy(using: &shift) ?? rawPath
        let vectorData = BooleanOpsEngine.vectorPathData(from: shiftedPath, fillRule: .evenOdd)

        if !bbox.isEmpty && !bbox.isNull {
            node.frame.x += Double(bbox.origin.x)
            node.frame.y += Double(bbox.origin.y)
            node.frame.width = max(1, Double(bbox.width))
            node.frame.height = max(1, Double(bbox.height))
        }
        // Delete child operands when flattening a boolean group.
        let childrenToRemove = node.childIds
        node.childIds = []
        node.kind = .vector(vectorData)
        page.nodes[id] = node
        for cid in childrenToRemove {
            removeSubtree(id: cid, in: &page)
        }
        return id
    }

    static func createComponentMaster(from ids: Set<UUID>, in page: inout CanvasPage) -> UUID? {
        let ordered = topLevelSelected(ids, in: page)
        guard !ordered.isEmpty else { return nil }
        if ordered.count == 1, let single = page.nodes[ordered[0]], case .frame = single.kind {
            var master = single
            master.kind = .componentMaster
            page.nodes[single.id] = master
            return single.id
        }
        return groupSelection(Set(ordered), as: .componentMaster, name: "Component", in: &page)
    }

    static func instantiateComponent(masterId: UUID, at position: CanvasPoint, in page: inout CanvasPage) -> UUID? {
        guard let master = page.nodes[masterId], case .componentMaster = master.kind else {
            return nil
        }
        let id = UUID()
        let inst = CanvasNode(
            id: id,
            name: master.name,
            kind: .componentInstance(ComponentInstanceData(masterId: masterId)),
            parentId: nil,
            frame: CanvasRect(
                x: position.x,
                y: position.y,
                width: master.frame.width,
                height: master.frame.height
            ),
            layoutSizing: master.layoutSizing
        )
        insertNode(inst, into: nil, at: nil, in: &page)
        return id
    }

    static func detachInstance(_ instanceId: UUID, in page: inout CanvasPage, theme: ResolvedStudioTheme? = nil) -> UUID? {
        guard let instance = page.nodes[instanceId],
              case let .componentInstance(data) = instance.kind,
              let master = page.nodes[data.masterId] else {
            return nil
        }
        let effective = ComponentResolver.effectiveStyleNode(for: instance, in: page, theme: theme)
        let (children, childMap) = ComponentResolver.expandedDescendantsMap(for: instance, in: page)
        var frameNode = effective
        frameNode.kind = .frame(preset: nil)

        var idRemap: [UUID: UUID] = [instanceId: instanceId]
        for key in childMap.keys {
            idRemap[key] = UUID()
        }

        func insertMaterialized(_ originalId: UUID, parentId: UUID) {
            guard var child = childMap[originalId], let newId = idRemap[originalId] else { return }
            let origChildIds = child.childIds
            child.id = newId
            child.parentId = parentId
            child.childIds = origChildIds.compactMap { idRemap[$0] }
            page.nodes[newId] = child
            for ocid in origChildIds {
                insertMaterialized(ocid, parentId: newId)
            }
        }

        frameNode.childIds = children.compactMap { idRemap[$0.id] }
        page.nodes[instanceId] = frameNode
        for child in children {
            insertMaterialized(child.id, parentId: instanceId)
        }
        _ = master
        return instanceId
    }

    static func resetInstanceOverrides(_ instanceId: UUID, in page: inout CanvasPage) {
        guard var inst = page.nodes[instanceId],
              case var .componentInstance(data) = inst.kind,
              let master = page.nodes[data.masterId] else {
            return
        }
        data.overrides = [:]
        inst.kind = .componentInstance(data)
        inst.frame.width = master.frame.width
        inst.frame.height = master.frame.height
        page.nodes[instanceId] = inst
    }

    // MARK: Alignment, Distribution & Node Transforms

    static func alignNodes(_ ids: Set<UUID>, alignment: NodeAlignment, in page: inout CanvasPage) {
        let top = topLevelSelected(ids, in: page)
        guard !top.isEmpty else { return }
        if top.count == 1, let pid = page.nodes[top[0]]?.parentId {
            let pRect = worldRect(of: pid, in: page)
            let cRect = worldRect(of: top[0], in: page)
            let delta = alignmentDelta(rect: cRect, target: pRect, alignment: alignment)
            moveNodes([top[0]], deltaWorld: delta, in: &page)
            return
        }
        guard top.count >= 2, let bounds = selectionBoundingRect(for: Set(top), in: page) else { return }
        for id in top {
            let r = worldRect(of: id, in: page)
            let delta = alignmentDelta(rect: r, target: bounds, alignment: alignment)
            moveNodes([id], deltaWorld: delta, in: &page)
        }
    }

    private static func alignmentDelta(rect: CanvasRect, target: CanvasRect, alignment: NodeAlignment) -> CanvasPoint {
        switch alignment {
        case .left: CanvasPoint(x: target.minX - rect.minX, y: 0)
        case .centerHorizontal: CanvasPoint(x: target.midX - rect.midX, y: 0)
        case .right: CanvasPoint(x: target.maxX - rect.maxX, y: 0)
        case .top: CanvasPoint(x: 0, y: target.minY - rect.minY)
        case .centerVertical: CanvasPoint(x: 0, y: target.midY - rect.midY)
        case .bottom: CanvasPoint(x: 0, y: target.maxY - rect.maxY)
        }
    }

    static func distributeNodes(_ ids: Set<UUID>, axis: AutoLayoutAxis, in page: inout CanvasPage) {
        let top = topLevelSelected(ids, in: page)
        guard top.count >= 3 else { return }
        let items = top.map { (id: $0, rect: worldRect(of: $0, in: page)) }
        switch axis {
        case .horizontal:
            let sorted = items.sorted { $0.rect.minX < $1.rect.minX }
            let totalWidth = sorted.reduce(0.0) { $0 + $1.rect.width }
            let span = (sorted.last!.rect.maxX - sorted.first!.rect.minX)
            let gap = (span - totalWidth) / Double(sorted.count - 1)
            var cursor = sorted[0].rect.maxX + gap
            for item in sorted.dropFirst().dropLast() {
                let dx = cursor - item.rect.minX
                moveNodes([item.id], deltaWorld: CanvasPoint(x: dx, y: 0), in: &page)
                cursor += item.rect.width + gap
            }
        case .vertical:
            let sorted = items.sorted { $0.rect.minY < $1.rect.minY }
            let totalHeight = sorted.reduce(0.0) { $0 + $1.rect.height }
            let span = (sorted.last!.rect.maxY - sorted.first!.rect.minY)
            let gap = (span - totalHeight) / Double(sorted.count - 1)
            var cursor = sorted[0].rect.maxY + gap
            for item in sorted.dropFirst().dropLast() {
                let dy = cursor - item.rect.minY
                moveNodes([item.id], deltaWorld: CanvasPoint(x: 0, y: dy), in: &page)
                cursor += item.rect.height + gap
            }
        }
    }

    static func moveNodes(_ ids: Set<UUID>, deltaWorld: CanvasPoint, in page: inout CanvasPage) {
        let top = topLevelSelected(ids, in: page)
        for id in top {
            guard var node = page.nodes[id] else { continue }
            let pT = parentWorldTransform(of: id, in: page)
            // Transform vector delta through parent inverse rotation if parent is rotated.
            let inv = pT.inverted()
            let v0 = CGPoint.zero.applying(inv)
            let v1 = deltaWorld.cgPoint.applying(inv)
            node.frame.x += Double(v1.x - v0.x)
            node.frame.y += Double(v1.y - v0.y)
            page.nodes[id] = node
        }
    }

    static func resizeNode(
        _ id: UUID,
        toNewLocalFrame newFrame: CanvasRect,
        applyChildConstraints: Bool = true,
        in page: inout CanvasPage
    ) {
        guard var node = page.nodes[id] else { return }
        let oldSize = node.frame.size
        let clampedNew = CanvasRect(
            x: newFrame.x,
            y: newFrame.y,
            width: max(1, newFrame.width),
            height: max(1, newFrame.height)
        )

        if case var .vector(vec) = node.kind, oldSize.width > 0.5, oldSize.height > 0.5 {
            let sx = clampedNew.width / oldSize.width
            let sy = clampedNew.height / oldSize.height
            vec.subpaths = vec.subpaths.map { sub in
                var sc = sub
                sc.points = sub.points.map { pt in
                    var pc = pt
                    pc.position.x *= sx
                    pc.position.y *= sy
                    pc.handleIn = pc.handleIn.map { CanvasPoint(x: $0.x * sx, y: $0.y * sy) }
                    pc.handleOut = pc.handleOut.map { CanvasPoint(x: $0.x * sx, y: $0.y * sy) }
                    return pc
                }
                return sc
            }
            node.kind = .vector(vec)
        }

        node.frame = clampedNew
        page.nodes[id] = node

        if applyChildConstraints, node.autoLayout == nil {
            for cid in node.childIds {
                if var child = page.nodes[cid] {
                    AutoLayoutEngine.applyConstraints(oldParentSize: oldSize, newParentSize: clampedNew.size, to: &child)
                    page.nodes[cid] = child
                }
            }
        }
    }

    // MARK: Vector Point & Handle Mutations

    static func updateVectorPoint(
        nodeId: UUID,
        subpathId: UUID,
        pointId: UUID,
        position: CanvasPoint? = nil,
        handleIn: CanvasPoint?? = nil,
        handleOut: CanvasPoint?? = nil,
        handleMode: HandleMode? = nil,
        in page: inout CanvasPage
    ) {
        guard var node = page.nodes[nodeId],
              case var .vector(vec) = node.kind,
              let sIdx = vec.subpaths.firstIndex(where: { $0.id == subpathId }),
              let pIdx = vec.subpaths[sIdx].points.firstIndex(where: { $0.id == pointId }) else {
            return
        }
        var pt = vec.subpaths[sIdx].points[pIdx]
        if let position { pt.position = position }
        if let handleMode { pt.handleMode = handleMode }

        if let handleInOpt = handleIn {
            pt.handleIn = handleInOpt
            if let hin = handleInOpt {
                switch pt.handleMode {
                case .mirrored:
                    pt.handleOut = CanvasPoint(x: -hin.x, y: -hin.y)
                case .asymmetric:
                    let inLen = hypot(hin.x, hin.y)
                    let outLen = pt.handleOut.map { hypot($0.x, $0.y) } ?? inLen
                    if inLen > 0.001 {
                        pt.handleOut = CanvasPoint(x: -hin.x / inLen * outLen, y: -hin.y / inLen * outLen)
                    }
                case .sharp, .disconnected:
                    break
                }
            }
        }

        if let handleOutOpt = handleOut {
            pt.handleOut = handleOutOpt
            if let hout = handleOutOpt {
                switch pt.handleMode {
                case .mirrored:
                    pt.handleIn = CanvasPoint(x: -hout.x, y: -hout.y)
                case .asymmetric:
                    let outLen = hypot(hout.x, hout.y)
                    let inLen = pt.handleIn.map { hypot($0.x, $0.y) } ?? outLen
                    if outLen > 0.001 {
                        pt.handleIn = CanvasPoint(x: -hout.x / outLen * inLen, y: -hout.y / outLen * inLen)
                    }
                case .sharp, .disconnected:
                    break
                }
            }
        }

        vec.subpaths[sIdx].points[pIdx] = pt
        node.kind = .vector(vec)
        page.nodes[nodeId] = node
        normalizeVectorBounds(nodeId: nodeId, in: &page)
    }

    static func insertPointOnSegment(
        nodeId: UUID,
        subpathId: UUID,
        segmentIndex: Int,
        t: Double,
        in page: inout CanvasPage
    ) -> UUID? {
        guard var node = page.nodes[nodeId],
              case var .vector(vec) = node.kind,
              let sIdx = vec.subpaths.firstIndex(where: { $0.id == subpathId }) else {
            return nil
        }
        var pts = vec.subpaths[sIdx].points
        guard segmentIndex >= 0, segmentIndex < pts.count else { return nil }
        let nextIdx = (segmentIndex + 1) % pts.count
        guard nextIdx != segmentIndex else { return nil }

        let a = pts[segmentIndex]
        let b = pts[nextIdx]
        let c1 = a.position + (a.handleOut ?? .zero)
        let c2 = b.position + (b.handleIn ?? .zero)
        let split = VectorGeometry.splitCubic(p0: a.position, c1: c1, c2: c2, p1: b.position, t: max(0.01, min(0.99, t)))

        let hasCurve = a.handleOut != nil || b.handleIn != nil
        pts[segmentIndex].handleOut = hasCurve ? (split.leftC1 - a.position) : nil
        pts[nextIdx].handleIn = hasCurve ? (split.rightC2 - b.position) : nil

        let newPoint = VectorPoint(
            id: UUID(),
            position: split.midPoint,
            handleIn: hasCurve ? (split.leftC2 - split.midPoint) : nil,
            handleOut: hasCurve ? (split.rightC1 - split.midPoint) : nil,
            handleMode: hasCurve ? .asymmetric : .sharp
        )
        pts.insert(newPoint, at: segmentIndex + 1)
        vec.subpaths[sIdx].points = pts
        node.kind = .vector(vec)
        page.nodes[nodeId] = node
        normalizeVectorBounds(nodeId: nodeId, in: &page)
        return newPoint.id
    }

    static func deleteVectorPoint(nodeId: UUID, subpathId: UUID, pointId: UUID, in page: inout CanvasPage) {
        guard var node = page.nodes[nodeId],
              case var .vector(vec) = node.kind,
              let sIdx = vec.subpaths.firstIndex(where: { $0.id == subpathId }) else {
            return
        }
        vec.subpaths[sIdx].points.removeAll { $0.id == pointId }
        if vec.subpaths[sIdx].points.count < 2 {
            vec.subpaths[sIdx].isClosed = false
        }
        node.kind = .vector(vec)
        page.nodes[nodeId] = node
        normalizeVectorBounds(nodeId: nodeId, in: &page)
    }

    static func normalizeVectorBounds(nodeId: UUID, in page: inout CanvasPage) {
        guard var node = page.nodes[nodeId],
              case var .vector(vec) = node.kind else {
            return
        }
        let allPoints = vec.subpaths.flatMap { sub in
            sub.points.flatMap { pt -> [CanvasPoint] in
                var list = [pt.position]
                if let hin = pt.handleIn { list.append(pt.position + hin) }
                if let hout = pt.handleOut { list.append(pt.position + hout) }
                return list
            }
        }
        let anchors = vec.subpaths.flatMap(\.points).map(\.position)
        guard !anchors.isEmpty else { return }
        _ = allPoints
        let minX = anchors.map(\.x).min() ?? 0
        let maxX = anchors.map(\.x).max() ?? 0
        let minY = anchors.map(\.y).min() ?? 0
        let maxY = anchors.map(\.y).max() ?? 0

        if abs(minX) > 0.001 || abs(minY) > 0.001 {
            vec.subpaths = vec.subpaths.map { sub in
                var sc = sub
                sc.points = sub.points.map { pt in
                    var pc = pt
                    pc.position.x -= minX
                    pc.position.y -= minY
                    return pc
                }
                return sc
            }
            node.frame.x += minX
            node.frame.y += minY
            node.kind = .vector(vec)
        }
        node.frame.width = max(1, maxX - minX)
        node.frame.height = max(1, maxY - minY)
        page.nodes[nodeId] = node
    }
}

// MARK: - Hit Testing & Smart Snapping

enum CanvasHitTester {
    static func topNode(
        at worldPoint: CanvasPoint,
        in page: CanvasPage,
        preferDirectChild: Bool,
        theme: ResolvedStudioTheme? = nil
    ) -> UUID? {
        func hit(list: [UUID]) -> UUID? {
            for nodeId in list.reversed() {
                guard let node = page.nodes[nodeId], node.visible, !node.locked else { continue }
                let localPoint = CanvasPoint(worldPoint.cgPoint.applying(CanvasSceneOps.worldTransform(of: nodeId, in: page).inverted()))
                let insideBox = expandedHitRect(for: node).contains(localPoint.cgPoint)

                if node.kind.isContainer {
                    if case .componentInstance = node.kind {
                        if insideBox { return nodeId }
                        continue
                    }
                    let allowChildScan = !node.clipsContent || insideBox
                    if allowChildScan {
                        if case .boolean = node.kind {
                            let path = VectorGeometry.cgPath(for: node, in: page, theme: theme)
                            if path.contains(localPoint.cgPoint, using: .evenOdd) {
                                return nodeId
                            }
                            continue
                        }
                        if let hitChild = hit(list: node.childIds) {
                            if case .group = node.kind, !preferDirectChild {
                                return nodeId
                            }
                            return hitChild
                        }
                    }
                    if insideBox {
                        // Top-level Frames act like Figma artboards: clicking empty background selects Frame when it has a visible fill or children.
                        let hasFill = !node.fills.filter(\.enabled).isEmpty
                        if hasFill || (node.parentId == nil && !node.childIds.isEmpty) {
                            return nodeId
                        }
                    }
                } else if insideBox {
                    if case .ellipse = node.kind {
                        let path = VectorGeometry.cgPath(for: node, in: page, theme: theme)
                        if path.contains(localPoint.cgPoint, using: .evenOdd) {
                            return nodeId
                        }
                    } else {
                        return nodeId
                    }
                }
            }
            return nil
        }
        return hit(list: page.rootNodeIds)
    }

    private static func expandedHitRect(for node: CanvasNode) -> CGRect {
        let minPad: Double = (node.frame.width < 8 || node.frame.height < 8) ? 6.0 : 0.0
        return CGRect(
            x: -minPad,
            y: -minPad,
            width: node.frame.width + minPad * 2,
            height: node.frame.height + minPad * 2
        )
    }

    static func nodes(intersecting marqueeWorldRect: CanvasRect, in page: CanvasPage) -> Set<UUID> {
        let target = marqueeWorldRect.standardized
        var result = Set<UUID>()
        for rootId in page.rootNodeIds {
            guard let node = page.nodes[rootId], node.visible, !node.locked else { continue }
            let wr = CanvasSceneOps.worldRect(of: rootId, in: page)
            if wr.intersects(target) {
                result.insert(rootId)
            }
        }
        return result
    }

    static func resizeHandlesWorldPoints(for rect: CanvasRect) -> [(ResizeHandleKind, CanvasPoint)] {
        [
            (.topLeft, CanvasPoint(x: rect.minX, y: rect.minY)),
            (.top, CanvasPoint(x: rect.midX, y: rect.minY)),
            (.topRight, CanvasPoint(x: rect.maxX, y: rect.minY)),
            (.left, CanvasPoint(x: rect.minX, y: rect.midY)),
            (.right, CanvasPoint(x: rect.maxX, y: rect.midY)),
            (.bottomLeft, CanvasPoint(x: rect.minX, y: rect.maxY)),
            (.bottom, CanvasPoint(x: rect.midX, y: rect.maxY)),
            (.bottomRight, CanvasPoint(x: rect.maxX, y: rect.maxY)),
        ]
    }

    static func hitTestResizeHandle(
        at worldPoint: CanvasPoint,
        selectionRect: CanvasRect,
        zoom: Double
    ) -> ResizeHandleKind? {
        let hitRadius = 9.0 / max(0.1, zoom)
        for (kind, pt) in resizeHandlesWorldPoints(for: selectionRect) {
            if pt.distance(to: worldPoint) <= hitRadius {
                return kind
            }
        }
        return nil
    }
}

enum SnapEngine {
    static func snapMovingRect(
        _ rect: CanvasRect,
        excluding: Set<UUID>,
        in page: CanvasPage,
        parentId: UUID?,
        zoom: Double
    ) -> SnapResult {
        let threshold = 6.0 / max(0.1, zoom)
        var candidateXAnchors: [Double] = []
        var candidateYAnchors: [Double] = []
        var candidateRects: [CanvasRect] = []

        let siblingIds = parentId.flatMap { page.nodes[$0]?.childIds } ?? page.rootNodeIds
        for sid in siblingIds where !excluding.contains(sid) {
            guard let node = page.nodes[sid], node.visible else { continue }
            let wr = CanvasSceneOps.worldRect(of: sid, in: page)
            candidateRects.append(wr)
            candidateXAnchors.append(contentsOf: [wr.minX, wr.midX, wr.maxX])
            candidateYAnchors.append(contentsOf: [wr.minY, wr.midY, wr.maxY])
        }
        if let parentId {
            let pr = CanvasSceneOps.worldRect(of: parentId, in: page)
            candidateXAnchors.append(contentsOf: [pr.minX, pr.midX, pr.maxX])
            candidateYAnchors.append(contentsOf: [pr.minY, pr.midY, pr.maxY])
        }

        let movingXs = [rect.minX, rect.midX, rect.maxX]
        let movingYs = [rect.minY, rect.midY, rect.maxY]

        var bestDX: (dist: Double, delta: Double, anchor: Double)?
        for mx in movingXs {
            for target in candidateXAnchors {
                let delta = target - mx
                let d = abs(delta)
                if d <= threshold && (bestDX == nil || d < bestDX!.dist) {
                    bestDX = (d, delta, target)
                }
            }
        }

        var bestDY: (dist: Double, delta: Double, anchor: Double)?
        for my in movingYs {
            for target in candidateYAnchors {
                let delta = target - my
                let d = abs(delta)
                if d <= threshold && (bestDY == nil || d < bestDY!.dist) {
                    bestDY = (d, delta, target)
                }
            }
        }

        let dx = bestDX?.delta ?? 0
        let dy = bestDY?.delta ?? 0
        let snappedRect = CanvasRect(x: rect.x + dx, y: rect.y + dy, width: rect.width, height: rect.height)

        var guides: [SnapGuide] = []
        if let bx = bestDX {
            let matchingRects = candidateRects.filter {
                abs($0.minX - bx.anchor) < 0.5 || abs($0.midX - bx.anchor) < 0.5 || abs($0.maxX - bx.anchor) < 0.5
            }
            let minY = min(snappedRect.minY, matchingRects.map(\.minY).min() ?? snappedRect.minY)
            let maxY = max(snappedRect.maxY, matchingRects.map(\.maxY).max() ?? snappedRect.maxY)
            guides.append(SnapGuide(isHorizontal: false, position: bx.anchor, start: minY - 12, end: maxY + 12))
        }
        if let by = bestDY {
            let matchingRects = candidateRects.filter {
                abs($0.minY - by.anchor) < 0.5 || abs($0.midY - by.anchor) < 0.5 || abs($0.maxY - by.anchor) < 0.5
            }
            let minX = min(snappedRect.minX, matchingRects.map(\.minX).min() ?? snappedRect.minX)
            let maxX = max(snappedRect.maxX, matchingRects.map(\.maxX).max() ?? snappedRect.maxX)
            guides.append(SnapGuide(isHorizontal: true, position: by.anchor, start: minX - 12, end: maxX + 12))
        }

        var measurements: [SpacingMeasurement] = []
        if let nearestSibling = candidateRects
            .sorted(by: { hypot($0.midX - snappedRect.midX, $0.midY - snappedRect.midY) < hypot($1.midX - snappedRect.midX, $1.midY - snappedRect.midY) })
            .first {
            if snappedRect.maxX < nearestSibling.minX {
                let gap = Int((nearestSibling.minX - snappedRect.maxX).rounded())
                let y = (max(snappedRect.minY, nearestSibling.minY) + min(snappedRect.maxY, nearestSibling.maxY)) / 2.0
                measurements.append(SpacingMeasurement(
                    from: CanvasPoint(x: snappedRect.maxX, y: y),
                    to: CanvasPoint(x: nearestSibling.minX, y: y),
                    value: gap
                ))
            } else if nearestSibling.maxX < snappedRect.minX {
                let gap = Int((snappedRect.minX - nearestSibling.maxX).rounded())
                let y = (max(snappedRect.minY, nearestSibling.minY) + min(snappedRect.maxY, nearestSibling.maxY)) / 2.0
                measurements.append(SpacingMeasurement(
                    from: CanvasPoint(x: nearestSibling.maxX, y: y),
                    to: CanvasPoint(x: snappedRect.minX, y: y),
                    value: gap
                ))
            }
        }

        return SnapResult(delta: CanvasPoint(x: dx, y: dy), guides: guides, measurements: measurements)
    }
}

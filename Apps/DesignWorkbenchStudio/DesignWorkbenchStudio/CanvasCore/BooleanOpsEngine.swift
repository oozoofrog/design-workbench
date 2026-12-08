import CoreGraphics
import Foundation

// MARK: - CoreGraphics CSG Boolean Operations & CGPath Flatten Converter

enum BooleanOpsEngine {
    static func evaluatePath(
        for node: CanvasNode,
        in page: CanvasPage,
        theme: ResolvedStudioTheme? = nil,
        visitedIds: Set<UUID> = []
    ) -> CGPath {
        guard case let .boolean(opKind) = node.kind,
              !visitedIds.contains(node.id) else {
            return CGPath(rect: CGRect(x: 0, y: 0, width: node.frame.width, height: node.frame.height), transform: nil)
        }
        var nextVisited = visitedIds
        nextVisited.insert(node.id)

        var operandPaths: [CGPath] = []
        for childId in node.childIds {
            guard let child = page.nodes[childId], child.visible else { continue }
            var childPath: CGPath
            if case .boolean = child.kind {
                childPath = evaluatePath(for: child, in: page, theme: theme, visitedIds: nextVisited)
            } else {
                childPath = VectorGeometry.cgPath(for: child, in: page, theme: theme)
            }
            if case .line = child.kind {
                let width = CGFloat(max(1.0, child.strokes.first?.width ?? 2.0))
                childPath = childPath.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 4)
            } else if case let .vector(vec) = child.kind,
                      vec.subpaths.allSatisfy({ !$0.isClosed }),
                      child.fills.isEmpty {
                let width = CGFloat(max(1.0, child.strokes.first?.width ?? 2.0))
                childPath = childPath.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 4)
            }

            var transform = childToParentTransform(frame: child.frame, rotationDeg: child.rotation)
            if let transformed = childPath.copy(using: &transform) {
                operandPaths.append(transformed)
            }
        }

        guard let first = operandPaths.first else {
            return CGPath(rect: CGRect(x: 0, y: 0, width: node.frame.width, height: node.frame.height), transform: nil)
        }

        var accumulated = first
        for operand in operandPaths.dropFirst() {
            switch opKind {
            case .union:
                accumulated = accumulated.union(operand, using: .winding)
            case .subtract:
                accumulated = accumulated.subtracting(operand, using: .winding)
            case .intersect:
                accumulated = accumulated.intersection(operand, using: .winding)
            case .exclude:
                accumulated = accumulated.symmetricDifference(operand, using: .evenOdd)
            }
        }
        return accumulated
    }

    static func childToParentTransform(frame: CanvasRect, rotationDeg: Double) -> CGAffineTransform {
        var t = CGAffineTransform(translationX: frame.x, y: frame.y)
        if abs(rotationDeg) > 0.0001 {
            let cx = frame.width / 2.0
            let cy = frame.height / 2.0
            t = t
                .translatedBy(x: cx, y: cy)
                .rotated(by: rotationDeg * .pi / 180.0)
                .translatedBy(x: -cx, y: -cy)
        }
        return t
    }

    /// Converts any `CGPath` (including CoreGraphics Boolean outputs or primitives for Flatten) into editable cubic Bezier `VectorPathData`.
    static func vectorPathData(
        from cgPath: CGPath,
        fillRule: VectorFillRule = .nonZero
    ) -> VectorPathData {
        final class Collector {
            var subpaths: [VectorSubpath] = []
            var currentPoints: [VectorPoint] = []
            var currentPoint: CGPoint = .zero

            func finishCurrent(closed: Bool) {
                guard !currentPoints.isEmpty else { return }
                var pts = currentPoints
                if closed && pts.count >= 2 {
                    let first = pts[0]
                    let last = pts[pts.count - 1]
                    if first.position.distance(to: last.position) < 0.05 {
                        // Transfer closing handleIn onto first point before dropping redundant duplicate point.
                        var head = pts[0]
                        head.handleIn = last.handleIn
                        if head.handleIn != nil && head.handleOut != nil {
                            head.handleMode = .disconnected
                        }
                        pts[0] = head
                        pts.removeLast()
                    }
                }
                if !pts.isEmpty {
                    subpaths.append(VectorSubpath(points: pts, isClosed: closed))
                }
                currentPoints = []
            }
        }

        let collector = Collector()
        cgPath.applyWithBlock { elementPtr in
            let el = elementPtr.pointee
            switch el.type {
            case .moveToPoint:
                collector.finishCurrent(closed: false)
                let pt = el.points[0]
                collector.currentPoint = pt
                collector.currentPoints = [VectorPoint(position: CanvasPoint(pt))]

            case .addLineToPoint:
                let pt = el.points[0]
                collector.currentPoint = pt
                collector.currentPoints.append(VectorPoint(position: CanvasPoint(pt)))

            case .addQuadCurveToPoint:
                // Exact degree elevation from quadratic Bezier [p0, q, p1] to cubic Bezier!
                let p0 = CanvasPoint(collector.currentPoint)
                let q = CanvasPoint(el.points[0])
                let p1 = CanvasPoint(el.points[1])
                let c1 = CanvasPoint(x: p0.x + (2.0 / 3.0) * (q.x - p0.x), y: p0.y + (2.0 / 3.0) * (q.y - p0.y))
                let c2 = CanvasPoint(x: p1.x + (2.0 / 3.0) * (q.x - p1.x), y: p1.y + (2.0 / 3.0) * (q.y - p1.y))
                if let lastIdx = collector.currentPoints.indices.last {
                    collector.currentPoints[lastIdx].handleOut = c1 - p0
                    collector.currentPoints[lastIdx].handleMode = .disconnected
                }
                collector.currentPoint = el.points[1]
                collector.currentPoints.append(
                    VectorPoint(position: p1, handleIn: c2 - p1, handleOut: nil, handleMode: .disconnected)
                )

            case .addCurveToPoint:
                let p0 = CanvasPoint(collector.currentPoint)
                let c1 = CanvasPoint(el.points[0])
                let c2 = CanvasPoint(el.points[1])
                let p1 = CanvasPoint(el.points[2])
                if let lastIdx = collector.currentPoints.indices.last {
                    collector.currentPoints[lastIdx].handleOut = c1 - p0
                    collector.currentPoints[lastIdx].handleMode = .disconnected
                }
                collector.currentPoint = el.points[2]
                collector.currentPoints.append(
                    VectorPoint(position: p1, handleIn: c2 - p1, handleOut: nil, handleMode: .disconnected)
                )

            case .closeSubpath:
                collector.finishCurrent(closed: true)

            @unknown default:
                break
            }
        }
        collector.finishCurrent(closed: false)
        return VectorPathData(subpaths: collector.subpaths, fillRule: fillRule)
    }
}

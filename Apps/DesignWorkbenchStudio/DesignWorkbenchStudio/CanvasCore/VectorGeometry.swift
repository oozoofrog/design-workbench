import CoreGraphics
import Foundation

// MARK: - Bezier & Primitive CGPath Geometry

enum VectorGeometry {
    static func cgPath(for node: CanvasNode, in page: CanvasPage? = nil, theme: ResolvedStudioTheme? = nil) -> CGPath {
        let radii = CanvasTokenBinding.resolvedCornerRadii(for: node, theme: theme)
        let w = max(0, node.frame.width)
        let h = max(0, node.frame.height)
        let rect = CGRect(x: 0, y: 0, width: w, height: h)

        switch node.kind {
        case .frame, .rectangle, .group, .image, .componentMaster, .componentInstance:
            return roundedRectPath(rect: rect, radii: radii)

        case let .ellipse(startDeg, endDeg, innerRatio):
            return ellipsePath(rect: rect, startDeg: startDeg, endDeg: endDeg, innerRadiusRatio: innerRatio)

        case .line:
            let path = CGMutablePath()
            path.move(to: .zero)
            path.addLine(to: CGPoint(x: w, y: h))
            return path

        case let .polygon(sides, starInnerRatio):
            return polygonPath(rect: rect, sides: max(3, sides), starInnerRatio: starInnerRatio)

        case let .vector(data):
            return vectorCGPath(from: data)

        case .boolean:
            if let page {
                return BooleanOpsEngine.evaluatePath(for: node, in: page, theme: theme)
            }
            return CGPath(rect: rect, transform: nil)

        case .text:
            return CGPath(rect: rect, transform: nil)
        }
    }

    static func roundedRectPath(rect: CGRect, radii: CornerRadii) -> CGPath {
        let w = Double(rect.width)
        let h = Double(rect.height)
        guard w > 0, h > 0 else { return CGPath(rect: rect, transform: nil) }
        let maxR = min(w, h) / 2.0
        let tl = min(maxR, max(0, radii.topLeft))
        let tr = min(maxR, max(0, radii.topRight))
        let br = min(maxR, max(0, radii.bottomRight))
        let bl = min(maxR, max(0, radii.bottomLeft))

        if tl == 0 && tr == 0 && br == 0 && bl == 0 {
            return CGPath(rect: rect, transform: nil)
        }

        let k = 0.5522847498307936
        let path = CGMutablePath()
        let x0 = Double(rect.minX)
        let y0 = Double(rect.minY)
        let x1 = Double(rect.maxX)
        let y1 = Double(rect.maxY)

        path.move(to: CGPoint(x: x0 + tl, y: y0))
        path.addLine(to: CGPoint(x: x1 - tr, y: y0))
        if tr > 0 {
            path.addCurve(
                to: CGPoint(x: x1, y: y0 + tr),
                control1: CGPoint(x: x1 - tr + tr * k, y: y0),
                control2: CGPoint(x: x1, y: y0 + tr - tr * k)
            )
        }
        path.addLine(to: CGPoint(x: x1, y: y1 - br))
        if br > 0 {
            path.addCurve(
                to: CGPoint(x: x1 - br, y: y1),
                control1: CGPoint(x: x1, y: y1 - br + br * k),
                control2: CGPoint(x: x1 - br + br * k, y: y1)
            )
        }
        path.addLine(to: CGPoint(x: x0 + bl, y: y1))
        if bl > 0 {
            path.addCurve(
                to: CGPoint(x: x0, y: y1 - bl),
                control1: CGPoint(x: x0 + bl - bl * k, y: y1),
                control2: CGPoint(x: x0, y: y1 - bl + bl * k)
            )
        }
        path.addLine(to: CGPoint(x: x0, y: y0 + tl))
        if tl > 0 {
            path.addCurve(
                to: CGPoint(x: x0 + tl, y: y0),
                control1: CGPoint(x: x0, y: y0 + tl - tl * k),
                control2: CGPoint(x: x0 + tl - tl * k, y: y0)
            )
        }
        path.closeSubpath()
        return path
    }

    static func ellipsePath(
        rect: CGRect,
        startDeg: Double,
        endDeg: Double,
        innerRadiusRatio: Double
    ) -> CGPath {
        let sweep = endDeg - startDeg
        let inner = max(0, min(0.98, innerRadiusRatio))
        if abs(sweep) >= 359.99 && inner <= 0.001 {
            return CGPath(ellipseIn: rect, transform: nil)
        }

        let rx = Double(rect.width) / 2.0
        let ry = Double(rect.height) / 2.0
        guard rx > 0, ry > 0 else { return CGPath(rect: rect, transform: nil) }
        let cx = Double(rect.midX)
        let cy = Double(rect.midY)

        if abs(sweep) >= 359.99 && inner > 0.001 {
            let path = CGMutablePath()
            path.addEllipse(in: rect)
            let insetX = rx * (1.0 - inner)
            let insetY = ry * (1.0 - inner)
            let innerRect = CGRect(
                x: cx - insetX,
                y: cy - insetY,
                width: insetX * 2,
                height: insetY * 2
            )
            // Reverse winding on inner ring so non-zero & even-odd both cut cleanly!
            path.addEllipse(in: innerRect)
            return path
        }

        let steps = max(16, Int((abs(sweep) / 360.0 * 64.0).rounded()))
        let sRad = startDeg * .pi / 180.0
        let eRad = endDeg * .pi / 180.0
        let path = CGMutablePath()

        for i in 0...steps {
            let t = Double(i) / Double(steps)
            let ang = sRad + (eRad - sRad) * t
            let pt = CGPoint(x: cx + rx * cos(ang), y: cy + ry * sin(ang))
            if i == 0 {
                path.move(to: pt)
            } else {
                path.addLine(to: pt)
            }
        }
        if inner > 0.001 {
            for i in (0...steps).reversed() {
                let t = Double(i) / Double(steps)
                let ang = sRad + (eRad - sRad) * t
                let pt = CGPoint(x: cx + rx * inner * cos(ang), y: cy + ry * inner * sin(ang))
                path.addLine(to: pt)
            }
        } else {
            path.addLine(to: CGPoint(x: cx, y: cy))
        }
        path.closeSubpath()
        return path
    }

    static func polygonPath(rect: CGRect, sides: Int, starInnerRatio: Double?) -> CGPath {
        let rx = Double(rect.width) / 2.0
        let ry = Double(rect.height) / 2.0
        let cx = Double(rect.midX)
        let cy = Double(rect.midY)
        guard rx > 0, ry > 0 else { return CGPath(rect: rect, transform: nil) }

        let path = CGMutablePath()
        if let ratio = starInnerRatio {
            let inner = max(0.1, min(0.95, ratio))
            let total = sides * 2
            for i in 0..<total {
                let ang = -.pi / 2.0 + (Double(i) / Double(total)) * 2.0 * .pi
                let scale = (i % 2 == 0) ? 1.0 : inner
                let pt = CGPoint(x: cx + rx * scale * cos(ang), y: cy + ry * scale * sin(ang))
                if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
        } else {
            for i in 0..<sides {
                let ang = -.pi / 2.0 + (Double(i) / Double(sides)) * 2.0 * .pi
                let pt = CGPoint(x: cx + rx * cos(ang), y: cy + ry * sin(ang))
                if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
        }
        path.closeSubpath()
        return path
    }

    static func vectorCGPath(from data: VectorPathData) -> CGPath {
        let path = CGMutablePath()
        for sub in data.subpaths where !sub.points.isEmpty {
            let pts = sub.points
            path.move(to: pts[0].position.cgPoint)
            for i in 1..<pts.count {
                let prev = pts[i - 1]
                let cur = pts[i]
                appendSegment(from: prev, to: cur, onto: path)
            }
            if sub.isClosed, pts.count >= 2 {
                appendSegment(from: pts[pts.count - 1], to: pts[0], onto: path)
                path.closeSubpath()
            }
        }
        return path
    }

    private static func appendSegment(from p0: VectorPoint, to p1: VectorPoint, onto path: CGMutablePath) {
        if let hOut = p0.handleOut, let hIn = p1.handleIn {
            path.addCurve(
                to: p1.position.cgPoint,
                control1: (p0.position + hOut).cgPoint,
                control2: (p1.position + hIn).cgPoint
            )
        } else if let hOut = p0.handleOut {
            path.addCurve(
                to: p1.position.cgPoint,
                control1: (p0.position + hOut).cgPoint,
                control2: p1.position.cgPoint
            )
        } else if let hIn = p1.handleIn {
            path.addCurve(
                to: p1.position.cgPoint,
                control1: p0.position.cgPoint,
                control2: (p1.position + hIn).cgPoint
            )
        } else {
            path.addLine(to: p1.position.cgPoint)
        }
    }

    // MARK: - Cubic Bezier Math & Subdivision

    static func evalCubic(p0: CanvasPoint, c1: CanvasPoint, c2: CanvasPoint, p1: CanvasPoint, t: Double) -> CanvasPoint {
        let mt = 1.0 - t
        let a = mt * mt * mt
        let b = 3.0 * mt * mt * t
        let c = 3.0 * mt * t * t
        let d = t * t * t
        return CanvasPoint(
            x: a * p0.x + b * c1.x + c * c2.x + d * p1.x,
            y: a * p0.y + b * c1.y + c * c2.y + d * p1.y
        )
    }

    /// Splits the cubic segment `[p0, c1, c2, p1]` at `t` using de Casteljau's algorithm.
    static func splitCubic(
        p0: CanvasPoint,
        c1: CanvasPoint,
        c2: CanvasPoint,
        p1: CanvasPoint,
        t: Double
    ) -> (
        leftC1: CanvasPoint, leftC2: CanvasPoint,
        midPoint: CanvasPoint,
        rightC1: CanvasPoint, rightC2: CanvasPoint
    ) {
        func lerp(_ a: CanvasPoint, _ b: CanvasPoint) -> CanvasPoint {
            CanvasPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
        }
        let q0 = lerp(p0, c1)
        let q1 = lerp(c1, c2)
        let q2 = lerp(c2, p1)
        let r0 = lerp(q0, q1)
        let r1 = lerp(q1, q2)
        let mid = lerp(r0, r1)
        return (q0, r0, mid, r1, q2)
    }

    static func hitTestSegment(
        localPoint: CanvasPoint,
        in subpath: VectorSubpath,
        maxDistance: Double
    ) -> (segmentIndex: Int, t: Double, point: CanvasPoint)? {
        let pts = subpath.points
        guard pts.count >= 2 else { return nil }
        let segmentCount = subpath.isClosed ? pts.count : pts.count - 1

        var best: (Int, Double, CanvasPoint, Double)?
        for idx in 0..<segmentCount {
            let a = pts[idx]
            let b = pts[(idx + 1) % pts.count]
            let c1 = a.position + (a.handleOut ?? .zero)
            let c2 = b.position + (b.handleIn ?? .zero)
            let samples = 24
            for s in 0...samples {
                let t = Double(s) / Double(samples)
                let p = evalCubic(p0: a.position, c1: c1, c2: c2, p1: b.position, t: t)
                let dist = p.distance(to: localPoint)
                if dist <= maxDistance && (best == nil || dist < best!.3) {
                    best = (idx, t, p, dist)
                }
            }
        }
        return best.map { ($0.0, $0.1, $0.2) }
    }

    // MARK: - Freehand Pencil Simplification & Smooth Bezier Fitting

    /// Simplifies a polyline via Ramer-Douglas-Peucker and fits smooth Catmull-Rom cubic handles
    /// so Pencil tool strokes convert cleanly into light, editable vector curves.
    static func fitBezierPath(rawPoints: [CanvasPoint], tolerance: Double = 2.5, closed: Bool = false) -> VectorPathData {
        guard !rawPoints.isEmpty else {
            return VectorPathData(subpaths: [], fillRule: .nonZero)
        }
        if rawPoints.count == 1 {
            return VectorPathData(
                subpaths: [VectorSubpath(points: [VectorPoint(position: rawPoints[0])], isClosed: false)],
                fillRule: .nonZero
            )
        }

        let simplified = ramerDouglasPeucker(rawPoints, epsilon: max(0.5, tolerance))
        var vertices = simplified.map { VectorPoint(position: $0, handleIn: nil, handleOut: nil, handleMode: .mirrored) }

        if vertices.count >= 3 {
            let n = vertices.count
            for i in 0..<n {
                let prev = closed ? vertices[(i - 1 + n) % n].position : (i > 0 ? vertices[i - 1].position : vertices[0].position)
                let cur = vertices[i].position
                let next = closed ? vertices[(i + 1) % n].position : (i + 1 < n ? vertices[i + 1].position : vertices[n - 1].position)

                if !closed && (i == 0 || i == n - 1) {
                    vertices[i].handleMode = .sharp
                    continue
                }
                let tangent = CanvasPoint(x: next.x - prev.x, y: next.y - prev.y)
                let tangentLen = hypot(tangent.x, tangent.y)
                if tangentLen < 0.001 {
                    vertices[i].handleMode = .sharp
                    continue
                }
                let dir = CanvasPoint(x: tangent.x / tangentLen, y: tangent.y / tangentLen)
                let dPrev = cur.distance(to: prev) * 0.28
                let dNext = cur.distance(to: next) * 0.28
                vertices[i].handleIn = dir * (-dPrev)
                vertices[i].handleOut = dir * dNext
                vertices[i].handleMode = .asymmetric
            }
        }

        return VectorPathData(
            subpaths: [VectorSubpath(points: vertices, isClosed: closed)],
            fillRule: .nonZero
        )
    }

    static func ramerDouglasPeucker(_ points: [CanvasPoint], epsilon: Double) -> [CanvasPoint] {
        guard points.count > 2 else { return points }
        var dMax = 0.0
        var index = 0
        let first = points[0]
        let last = points[points.count - 1]

        for i in 1..<(points.count - 1) {
            let d = perpendicularDistance(points[i], lineStart: first, lineEnd: last)
            if d > dMax {
                index = i
                dMax = d
            }
        }

        if dMax > epsilon {
            let left = ramerDouglasPeucker(Array(points[...index]), epsilon: epsilon)
            let right = ramerDouglasPeucker(Array(points[index...]), epsilon: epsilon)
            return Array(left.dropLast()) + right
        }
        return [first, last]
    }

    private static func perpendicularDistance(_ p: CanvasPoint, lineStart a: CanvasPoint, lineEnd b: CanvasPoint) -> Double {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let lenSq = dx * dx + dy * dy
        if lenSq < 1e-9 { return p.distance(to: a) }
        return abs(dy * p.x - dx * p.y + b.x * a.y - b.y * a.x) / sqrt(lenSq)
    }
}

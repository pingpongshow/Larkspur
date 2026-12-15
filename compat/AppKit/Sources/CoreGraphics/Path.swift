import Foundation

public enum CGPathElementType: Int32, Sendable { case moveToPoint, addLineToPoint, addQuadCurveToPoint, addCurveToPoint, closeSubpath }

/// A path of lines and curves. Arcs and ellipses are stored as cubic curves.
public class CGPath: Equatable, @unchecked Sendable {
    public enum Element: Equatable, Sendable {
        case move(CGPoint), line(CGPoint), quad(CGPoint, CGPoint), cubic(CGPoint, CGPoint, CGPoint), close
    }
    public fileprivate(set) var elements: [Element] = []
    fileprivate var start = CGPoint.zero
    public fileprivate(set) var currentPoint = CGPoint.zero

    public init() {}
    public convenience init(rect: CGRect, transform: UnsafePointer<CGAffineTransform>?) {
        self.init()
        let m = CGMutablePath(); m.addRect(rect, transform: transform?.pointee ?? .identity); elements = m.elements
    }
    public convenience init(ellipseIn rect: CGRect, transform: UnsafePointer<CGAffineTransform>?) {
        self.init()
        let m = CGMutablePath(); m.addEllipse(in: rect, transform: transform?.pointee ?? .identity); elements = m.elements
    }
    public convenience init(roundedRect rect: CGRect, cornerWidth: CGFloat, cornerHeight: CGFloat, transform: UnsafePointer<CGAffineTransform>?) {
        self.init()
        let m = CGMutablePath(); m.addRoundedRect(in: rect, cornerWidth: cornerWidth, cornerHeight: cornerHeight, transform: transform?.pointee ?? .identity); elements = m.elements
    }
    public var isEmpty: Bool { elements.isEmpty }
    public static func == (a: CGPath, b: CGPath) -> Bool { a.elements == b.elements }

    public func copy() -> CGPath? { let p = CGPath(); p.elements = elements; p.currentPoint = currentPoint; return p }
    public func mutableCopy() -> CGMutablePath? { let p = CGMutablePath(); p.elements = elements; p.currentPoint = currentPoint; return p }
    public func copy(using transform: UnsafePointer<CGAffineTransform>?) -> CGPath? {
        guard let t = transform?.pointee else { return copy() }
        return applying(t)
    }

    public func applying(_ t: CGAffineTransform) -> CGPath {
        let p = CGPath()
        p.elements = elements.map {
            switch $0 {
            case .move(let a): .move(a.applying(t))
            case .line(let a): .line(a.applying(t))
            case .quad(let a, let b): .quad(a.applying(t), b.applying(t))
            case .cubic(let a, let b, let c): .cubic(a.applying(t), b.applying(t), c.applying(t))
            case .close: .close
            }
        }
        p.currentPoint = currentPoint.applying(t)
        return p
    }

    /// The smallest rectangle around all points, control points included.
    public var boundingBox: CGRect {
        var xs: [CGFloat] = [], ys: [CGFloat] = []
        for e in elements {
            switch e {
            case .move(let a), .line(let a): xs.append(a.x); ys.append(a.y)
            case .quad(let a, let b): xs += [a.x, b.x]; ys += [a.y, b.y]
            case .cubic(let a, let b, let c): xs += [a.x, b.x, c.x]; ys += [a.y, b.y, c.y]
            case .close: break
            }
        }
        guard let x0 = xs.min(), let y0 = ys.min() else { return .null }
        return CGRect(x: x0, y: y0, width: xs.max()! - x0, height: ys.max()! - y0)
    }
    public var boundingBoxOfPath: CGRect { boundingBox }

    /// Whether the point is inside, by the even-odd or the nonzero rule.
    public func contains(_ point: CGPoint, using rule: CGPathFillRule = .winding, transform: CGAffineTransform = .identity) -> Bool {
        var winding = 0, crossings = 0
        for (a, b) in polygonEdges(transform) where (a.y <= point.y) != (b.y <= point.y) {
            let x = a.x + (point.y - a.y) / (b.y - a.y) * (b.x - a.x)
            if x > point.x { crossings += 1; winding += b.y > a.y ? 1 : -1 }
        }
        return rule == .evenOdd ? crossings % 2 == 1 : winding != 0
    }
    /// The path as straight edges, curves divided finely.
    func polygonEdges(_ t: CGAffineTransform) -> [(CGPoint, CGPoint)] {
        var edges: [(CGPoint, CGPoint)] = []
        var start = CGPoint.zero, current = CGPoint.zero
        func to(_ p: CGPoint) { edges.append((current, p)); current = p }
        for e in applying(t).elements {
            switch e {
            case .move(let a): if current != start { edges.append((current, start)) }; start = a; current = a
            case .line(let a): to(a)
            case .quad(let c, let a):
                let p0 = current
                for i in 1...12 { let s = CGFloat(i) / 12; to(CGPoint(x: (1 - s) * (1 - s) * p0.x + 2 * (1 - s) * s * c.x + s * s * a.x, y: (1 - s) * (1 - s) * p0.y + 2 * (1 - s) * s * c.y + s * s * a.y)) }
            case .cubic(let c1, let c2, let a):
                let p0 = current
                for i in 1...16 {
                    let s = CGFloat(i) / 16, u = 1 - s
                    to(CGPoint(x: u * u * u * p0.x + 3 * u * u * s * c1.x + 3 * u * s * s * c2.x + s * s * s * a.x,
                               y: u * u * u * p0.y + 3 * u * u * s * c1.y + 3 * u * s * s * c2.y + s * s * s * a.y))
                }
            case .close: to(start)
            }
        }
        if current != start { edges.append((current, start)) }
        return edges
    }

    /// The path in the notation of SVG, which Larkspur's drawing reads.
    public var svg: String {
        func n(_ v: CGFloat) -> String { String(format: "%.3f", Double(v)) }
        func p(_ a: CGPoint) -> String { "\(n(a.x)) \(n(a.y))" }
        return elements.map {
            switch $0 {
            case .move(let a): "M\(p(a))"
            case .line(let a): "L\(p(a))"
            case .quad(let a, let b): "Q\(p(a)) \(p(b))"
            case .cubic(let a, let b, let c): "C\(p(a)) \(p(b)) \(p(c))"
            case .close: "Z"
            }
        }.joined(separator: " ")
    }

    public func applyWithBlock(_ block: (UnsafePointer<CGPathElement>) -> Void) {
        for e in elements {
            var points: [CGPoint]
            let type: CGPathElementType
            switch e {
            case .move(let a): (type, points) = (.moveToPoint, [a])
            case .line(let a): (type, points) = (.addLineToPoint, [a])
            case .quad(let a, let b): (type, points) = (.addQuadCurveToPoint, [a, b])
            case .cubic(let a, let b, let c): (type, points) = (.addCurveToPoint, [a, b, c])
            case .close: (type, points) = (.closeSubpath, [])
            }
            points.withUnsafeMutableBufferPointer { buffer in
                var element = CGPathElement(type: type, points: buffer.baseAddress ?? UnsafeMutablePointer<CGPoint>(bitPattern: 1)!)
                withUnsafePointer(to: &element) { block($0) }
            }
        }
    }
}
public struct CGPathElement {
    public var type: CGPathElementType
    public var points: UnsafeMutablePointer<CGPoint>
}

public final class CGMutablePath: CGPath, @unchecked Sendable {
    public override init() { super.init() }
    public func move(to p: CGPoint, transform t: CGAffineTransform = .identity) {
        let a = p.applying(t); elements.append(.move(a)); start = a; currentPoint = a
    }
    public func addLine(to p: CGPoint, transform t: CGAffineTransform = .identity) {
        if elements.isEmpty { move(to: p, transform: t); return }
        let a = p.applying(t); elements.append(.line(a)); currentPoint = a
    }
    public func addLines(between points: [CGPoint], transform t: CGAffineTransform = .identity) {
        guard let first = points.first else { return }
        move(to: first, transform: t)
        for p in points.dropFirst() { addLine(to: p, transform: t) }
    }
    public func addQuadCurve(to p: CGPoint, control c: CGPoint, transform t: CGAffineTransform = .identity) {
        let a = p.applying(t); elements.append(.quad(c.applying(t), a)); currentPoint = a
    }
    public func addCurve(to p: CGPoint, control1 c1: CGPoint, control2 c2: CGPoint, transform t: CGAffineTransform = .identity) {
        let a = p.applying(t); elements.append(.cubic(c1.applying(t), c2.applying(t), a)); currentPoint = a
    }
    public func closeSubpath() { if !elements.isEmpty { elements.append(.close); currentPoint = start } }
    public func addRect(_ r: CGRect, transform t: CGAffineTransform = .identity) {
        move(to: CGPoint(x: r.minX, y: r.minY), transform: t)
        addLine(to: CGPoint(x: r.maxX, y: r.minY), transform: t)
        addLine(to: CGPoint(x: r.maxX, y: r.maxY), transform: t)
        addLine(to: CGPoint(x: r.minX, y: r.maxY), transform: t)
        closeSubpath()
    }
    public func addRects(_ rects: [CGRect], transform t: CGAffineTransform = .identity) { for r in rects { addRect(r, transform: t) } }
    public func addEllipse(in r: CGRect, transform t: CGAffineTransform = .identity) {
        let k: CGFloat = 0.5522847498
        let (cx, cy, rx, ry) = (r.midX, r.midY, r.width / 2, r.height / 2)
        move(to: CGPoint(x: cx + rx, y: cy), transform: t)
        addCurve(to: CGPoint(x: cx, y: cy + ry), control1: CGPoint(x: cx + rx, y: cy + k * ry), control2: CGPoint(x: cx + k * rx, y: cy + ry), transform: t)
        addCurve(to: CGPoint(x: cx - rx, y: cy), control1: CGPoint(x: cx - k * rx, y: cy + ry), control2: CGPoint(x: cx - rx, y: cy + k * ry), transform: t)
        addCurve(to: CGPoint(x: cx, y: cy - ry), control1: CGPoint(x: cx - rx, y: cy - k * ry), control2: CGPoint(x: cx - k * rx, y: cy - ry), transform: t)
        addCurve(to: CGPoint(x: cx + rx, y: cy), control1: CGPoint(x: cx + k * rx, y: cy - ry), control2: CGPoint(x: cx + rx, y: cy - k * ry), transform: t)
        closeSubpath()
    }
    public func addRoundedRect(in r: CGRect, cornerWidth: CGFloat, cornerHeight: CGFloat, transform t: CGAffineTransform = .identity) {
        let rx = min(cornerWidth, r.width / 2), ry = min(cornerHeight, r.height / 2)
        guard rx > 0, ry > 0 else { addRect(r, transform: t); return }
        let k: CGFloat = 0.5522847498
        move(to: CGPoint(x: r.minX + rx, y: r.minY), transform: t)
        addLine(to: CGPoint(x: r.maxX - rx, y: r.minY), transform: t)
        addCurve(to: CGPoint(x: r.maxX, y: r.minY + ry), control1: CGPoint(x: r.maxX - rx + k * rx, y: r.minY), control2: CGPoint(x: r.maxX, y: r.minY + ry - k * ry), transform: t)
        addLine(to: CGPoint(x: r.maxX, y: r.maxY - ry), transform: t)
        addCurve(to: CGPoint(x: r.maxX - rx, y: r.maxY), control1: CGPoint(x: r.maxX, y: r.maxY - ry + k * ry), control2: CGPoint(x: r.maxX - rx + k * rx, y: r.maxY), transform: t)
        addLine(to: CGPoint(x: r.minX + rx, y: r.maxY), transform: t)
        addCurve(to: CGPoint(x: r.minX, y: r.maxY - ry), control1: CGPoint(x: r.minX + rx - k * rx, y: r.maxY), control2: CGPoint(x: r.minX, y: r.maxY - ry + k * ry), transform: t)
        addLine(to: CGPoint(x: r.minX, y: r.minY + ry), transform: t)
        addCurve(to: CGPoint(x: r.minX + rx, y: r.minY), control1: CGPoint(x: r.minX, y: r.minY + ry - k * ry), control2: CGPoint(x: r.minX + rx - k * rx, y: r.minY), transform: t)
        closeSubpath()
    }
    /// An arc around `center`, as Core Graphics draws it: angles in radians, from the x axis towards y.
    public func addArc(center: CGPoint, radius: CGFloat, startAngle: CGFloat, endAngle: CGFloat, clockwise: Bool, transform t: CGAffineTransform = .identity) {
        var sweep = endAngle - startAngle
        // Core Graphics' "clockwise" is in a y-up space: it is the negative direction.
        if clockwise { while sweep > 0 { sweep -= 2 * .pi } } else { while sweep < 0 { sweep += 2 * .pi } }
        if abs(endAngle - startAngle) >= 2 * .pi { sweep = clockwise ? -2 * .pi : 2 * .pi }
        let startPoint = CGPoint(x: center.x + radius * cos(startAngle), y: center.y + radius * sin(startAngle))
        if elements.isEmpty || elements.last == .close { move(to: startPoint, transform: t) } else { addLine(to: startPoint, transform: t) }
        let pieces = max(1, Int((abs(sweep) / (.pi / 2)).rounded(.up)))
        let step = sweep / CGFloat(pieces)
        var a = startAngle
        for _ in 0..<pieces {
            let b = a + step, k = 4.0 / 3.0 * tan(step / 4)
            let p1 = CGPoint(x: center.x + radius * (cos(a) - k * sin(a)), y: center.y + radius * (sin(a) + k * cos(a)))
            let p2 = CGPoint(x: center.x + radius * (cos(b) + k * sin(b)), y: center.y + radius * (sin(b) - k * cos(b)))
            addCurve(to: CGPoint(x: center.x + radius * cos(b), y: center.y + radius * sin(b)), control1: p1, control2: p2, transform: t)
            a = b
        }
    }
    public func addArc(tangent1End p1: CGPoint, tangent2End p2: CGPoint, radius: CGFloat, transform t: CGAffineTransform = .identity) {
        let p0 = currentPoint.applying(t.inverted())
        let v1 = CGPoint(x: p0.x - p1.x, y: p0.y - p1.y), v2 = CGPoint(x: p2.x - p1.x, y: p2.y - p1.y)
        let l1 = hypot(v1.x, v1.y), l2 = hypot(v2.x, v2.y)
        guard l1 > 0, l2 > 0, radius > 0 else { addLine(to: p1, transform: t); return }
        let angle = acos(max(-1, min(1, (v1.x * v2.x + v1.y * v2.y) / (l1 * l2))))
        guard angle > 1e-6, angle < .pi - 1e-6 else { addLine(to: p1, transform: t); return }
        let d = radius / tan(angle / 2)
        let a = CGPoint(x: p1.x + v1.x / l1 * d, y: p1.y + v1.y / l1 * d), b = CGPoint(x: p1.x + v2.x / l2 * d, y: p1.y + v2.y / l2 * d)
        let k = 4.0 / 3.0 * tan((.pi - angle) / 4)
        addLine(to: a, transform: t)
        addCurve(to: b, control1: CGPoint(x: a.x - v1.x / l1 * k * radius, y: a.y - v1.y / l1 * k * radius),
                 control2: CGPoint(x: b.x - v2.x / l2 * k * radius, y: b.y - v2.y / l2 * k * radius), transform: t)
    }
    public func addPath(_ path: CGPath, transform t: CGAffineTransform = .identity) {
        let p = path.applying(t)
        elements += p.elements
        currentPoint = p.currentPoint
    }
}

import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// What can be drawn on: a picture, or each page of a PDF document.
protocol Drawable: AnyObject {
    func drawn(_ page: Int) -> [Drawn]
    func setDrawn(_ title: String, _ all: [Drawn], on page: Int)
    var canDraw: Bool { get }
}

/// Something drawn onto a picture or a page. It can be moved, and changed in colour, until the picture
/// is cut or turned, or the document saved. Places are in pixels of the picture, or points of the page.
struct Drawn: Equatable {
    enum Kind: CaseIterable { case pen, line, arrow, box, roundedBox, oval, bubble, star, polygon, highlight, loupe, text, signature, note }
    var kind: Kind, points: [Point], color: Color, width: Double, text = ""
    /// Inside closed shapes; none where nil.
    var fill: Color?
    /// Of text; where 0, it follows the width of lines, as before there was a choice.
    var textSize = 0.0
    /// A signature's strokes, each point from 0 to 1 across its box.
    var strokes: [[Point]] = []

    static let noteSide = 18.0
    /// How much larger a loupe shows what lies below it.
    static let loupeZoom = 2.0
    var isClosed: Bool { [.box, .roundedBox, .oval, .bubble, .star, .polygon].contains(kind) }
    var fontSize: Double { textSize > 0 ? textSize : width * 6 }

    var bounds: Rect {
        switch kind {
        case .text: let layout = layout; return Rect(points[0].x, points[0].y, max(4, layout.width), layout.height)
        case .note: return Rect(points[0].x, points[0].y, Self.noteSide, Self.noteSide)
        default:
            let x = points.map(\.x), y = points.map(\.y)
            return Rect(x.min()!, y.min()!, x.max()! - x.min()!, y.max()! - y.min()!)
        }
    }
    private var layout: TextLayout { TextLayout(text, font: Font(size: fontSize, weight: 600), color: color, alignment: .left) }
    func moved(_ dx: Double, _ dy: Double) -> Drawn { var new = self; new.points = points.map { Point($0.x + dx, $0.y + dy) }; return new }
    /// The same with each point elsewhere, as on a page that is turned.
    func mapped(_ f: (Point) -> Point) -> Drawn { var new = self; new.points = points.map(f); return new }
    /// Stretched to another box, by its corners.
    func fitted(to r: Rect) -> Drawn {
        let old = bounds
        guard old.width > 0, old.height > 0, kind != .text, kind != .note else { return moved(r.x - old.x, r.y - old.y) }
        return mapped { Point(r.x + ($0.x - old.x) / old.width * r.width, r.y + ($0.y - old.y) / old.height * r.height) }
    }

    private static func n(_ v: Double) -> String { String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), v) }
    private static func path(_ points: [Point], closed: Bool = false) -> String {
        points.enumerated().map { ($0 == 0 ? "M" : "L") + n($1.x) + " " + n($1.y) }.joined(separator: " ") + (closed ? " Z" : "")
    }
    /// Through the middles of the lines between the points, which leaves no corners.
    private static func smooth(_ points: [Point]) -> String {
        guard points.count > 2 else { return path(points.count == 1 ? [points[0], Point(points[0].x + 0.01, points[0].y)] : points) }
        var d = "M\(n(points[0].x)) \(n(points[0].y))"
        for (a, b) in zip(points.dropFirst(), points.dropFirst(2)) { d += " Q\(n(a.x)) \(n(a.y)) \(n((a.x + b.x) / 2)) \(n((a.y + b.y) / 2))" }
        return d + " L\(n(points.last!.x)) \(n(points.last!.y))"
    }
    /// The outline of a closed shape.
    private var outline: String {
        let r = bounds, (x, y, w, h) = (r.x, r.y, r.width, r.height), n = Self.n
        switch kind {
        case .roundedBox:
            let c = min(w, h) * 0.18
            return "M\(n(x + c)) \(n(y)) H\(n(x + w - c)) Q\(n(x + w)) \(n(y)) \(n(x + w)) \(n(y + c)) V\(n(y + h - c)) Q\(n(x + w)) \(n(y + h)) \(n(x + w - c)) \(n(y + h)) H\(n(x + c)) Q\(n(x)) \(n(y + h)) \(n(x)) \(n(y + h - c)) V\(n(y + c)) Q\(n(x)) \(n(y)) \(n(x + c)) \(n(y)) Z"
        case .oval:
            let (rx, ry) = (w / 2, h / 2)
            return "M\(n(x)) \(n(y + ry)) A\(n(rx)) \(n(ry)) 0 1 1 \(n(x + w)) \(n(y + ry)) A\(n(rx)) \(n(ry)) 0 1 1 \(n(x)) \(n(y + ry)) Z"
        case .bubble:
            // A rounded box, its tail at the lower left.
            let body = h * 0.78, c = min(w, body) * 0.25
            return "M\(n(x + c)) \(n(y)) H\(n(x + w - c)) Q\(n(x + w)) \(n(y)) \(n(x + w)) \(n(y + c)) V\(n(y + body - c)) Q\(n(x + w)) \(n(y + body)) \(n(x + w - c)) \(n(y + body)) "
                + "H\(n(x + w * 0.36)) L\(n(x + w * 0.16)) \(n(y + h)) L\(n(x + w * 0.2)) \(n(y + body)) H\(n(x + c)) Q\(n(x)) \(n(y + body)) \(n(x)) \(n(y + body - c)) V\(n(y + c)) Q\(n(x)) \(n(y)) \(n(x + c)) \(n(y)) Z"
        case .star:
            let c = Point(x + w / 2, y + h / 2)
            let all = (0..<10).map { i -> Point in
                let angle = Double(i) * .pi / 5 - .pi / 2, k = i % 2 == 0 ? 1.0 : 0.42
                return Point(c.x + cos(angle) * w / 2 * k, c.y + sin(angle) * h / 2 * k + h * 0.05)
            }
            return Self.path(all, closed: true)
        case .polygon:
            let c = Point(x + w / 2, y + h / 2)
            return Self.path((0..<6).map { i in let a = Double(i) * .pi / 3; return Point(c.x + cos(a) * w / 2, c.y + sin(a) * h / 2) }, closed: true)
        default:
            return "M\(n(x)) \(n(y)) H\(n(x + w)) V\(n(y + h)) H\(n(x)) Z"
        }
    }

    /// `under` draws what lies below, for a loupe, in the same units.
    func draw(_ canvas: Canvas, under: ((Canvas) -> Void)? = nil) {
        let r = bounds
        switch kind {
        case .loupe:
            let side = min(r.width, r.height), middle = Point(r.x + r.width / 2, r.y + r.height / 2), round = Rect(middle.x - side / 2, middle.y - side / 2, side, side)
            canvas.shadow(round, radius: side / 2, blur: max(2, side * 0.04), Color(0, 0, 0, 0.35))
            canvas.clipped(to: round, radius: side / 2) {
                canvas.fill(round, Color(1, 1, 1))
                canvas.scaled(Self.loupeZoom, around: middle) { under?(canvas) }
            }
            canvas.stroke(round, radius: side / 2, width: max(1, width), color)
        case .pen: canvas.stroke(Shape(Self.smooth(points)), width: width, color)
        case .line: canvas.stroke(Shape(Self.path(points)), width: width, color)
        case .arrow:
            let (a, b) = (points[0], points[1]), length = max(0.01, hypot(b.x - a.x, b.y - a.y)), ux = (b.x - a.x) / length, uy = (b.y - a.y) / length
            let head = min(length, width * 4.5), wide = head * 0.45, base = Point(b.x - ux * head, b.y - uy * head)
            canvas.stroke(Shape(Self.path([a, Point(b.x - ux * head * 0.8, b.y - uy * head * 0.8)])), width: width, color)
            canvas.fill(Shape(Self.path([b, Point(base.x - uy * wide, base.y + ux * wide), Point(base.x + uy * wide, base.y - ux * wide)], closed: true)), color)
        case .box, .roundedBox, .oval, .bubble, .star, .polygon:
            let shape = Shape(outline)
            if let fill { canvas.fill(shape, fill) }
            if width > 0 { canvas.stroke(shape, width: width, color) }
        case .highlight: canvas.fill(r, color.opacity(0.38))
        case .text: canvas.draw(layout, at: points[0])
        case .signature:
            // As thick as the pen was for its size, however large it is made.
            let pen = max(0.5, min(r.width, r.height * 3) * 0.012)
            for stroke in strokes { canvas.stroke(Shape(Self.smooth(stroke.map { Point(r.x + $0.x * r.width, r.y + $0.y * r.height) })), width: pen, color) }
        case .note:
            // A small sheet with its corner turned, as notes on paper are shown.
            let s = Self.noteSide, x = r.x, y = r.y, n = Self.n, fold = s * 0.3
            let sheet = Shape("M\(n(x)) \(n(y)) H\(n(x + s - fold)) L\(n(x + s)) \(n(y + fold)) V\(n(y + s)) H\(n(x)) Z")
            canvas.fill(sheet, color)
            canvas.stroke(sheet, width: 0.6, Color(0, 0, 0, 0.35))
            canvas.fill(Shape("M\(n(x + s - fold)) \(n(y)) V\(n(y + fold)) H\(n(x + s)) Z"), Color(0, 0, 0, 0.18))
            for k in 1...3 { canvas.fill(Rect(x + 3, y + Double(k) * s / 4.4 + 1, s - 7, 0.9), Color(0, 0, 0, 0.35)) }
        }
    }
    /// Whether a click here means it.
    func isHit(_ p: Point, reach: Double) -> Bool {
        let near = width / 2 + reach
        func distance(_ a: Point, _ b: Point) -> Double {
            let (dx, dy) = (b.x - a.x, b.y - a.y), t = dx == 0 && dy == 0 ? 0 : max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / (dx * dx + dy * dy)))
            return hypot(p.x - a.x - dx * t, p.y - a.y - dy * t)
        }
        let r = bounds
        switch kind {
        case .pen, .line, .arrow: return points.count == 1 ? distance(points[0], points[0]) <= near : zip(points, points.dropFirst()).contains { distance($0, $1) <= near }
        case .text, .highlight, .signature, .note, .loupe: return r.insetBy(-reach).contains(p)
        case .box, .roundedBox, .bubble, .star, .polygon:
            if fill != nil { return r.insetBy(-reach).contains(p) }
            return r.insetBy(-near).contains(p) && !(r.width > near * 2 && r.height > near * 2 && r.insetBy(near).contains(p))
        case .oval:
            let (rx, ry) = (max(0.5, r.width / 2), max(0.5, r.height / 2)), d = hypot((p.x - r.x - rx) / rx, (p.y - r.y - ry) / ry)
            return fill != nil ? d <= 1 + near / min(rx, ry) : abs(d - 1) * min(rx, ry) <= near
        }
    }

    /// What a quick stroke of the Sketch tool was meant to be: a line, a box or an oval, if it looks
    /// enough like one; else it stays as it was drawn.
    func recognized() -> Drawn {
        guard kind == .pen, points.count >= 6 else { return self }
        let r = bounds, size = max(r.width, r.height)
        guard size > 0 else { return self }
        let first = points[0], last = points.last!, length = zip(points, points.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
        // Nearly straight: a line.
        if hypot(last.x - first.x, last.y - first.y) > length * 0.92 { var out = self; (out.kind, out.points) = (.line, [first, last]); return out }
        // Closed: as far from the middle as an ellipse would be, or reaching into the corners as a box does.
        guard hypot(last.x - first.x, last.y - first.y) < size * 0.3, r.width > 4, r.height > 4 else { return self }
        let c = Point(r.x + r.width / 2, r.y + r.height / 2)
        let ellipseError = points.map { abs(hypot(($0.x - c.x) / (r.width / 2), ($0.y - c.y) / (r.height / 2)) - 1) }.reduce(0, +) / Double(points.count)
        let boxError = points.map { p in min(abs(p.x - r.x), abs(p.x - r.x - r.width)) / r.width + 0 * p.y }.enumerated().map { i, dx in min(dx, min(abs(points[i].y - r.y), abs(points[i].y - r.y - r.height)) / r.height) }.reduce(0, +) / Double(points.count)
        var out = self
        out.points = [Point(r.x, r.y), Point(r.x + r.width, r.y + r.height)]
        if boxError < 0.06, boxError < ellipseError { out.kind = .box; return out }
        if ellipseError < 0.16 { out.kind = .oval; return out }
        return self
    }
}

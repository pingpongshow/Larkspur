import Foundation
@_spi(Shell) @_spi(Compat) import LarkspurKit

/// Core Graphics drawing on LarkspurKit's canvas.
final class KitBackend: CGContextBackend {
    let canvas: Canvas
    init(_ canvas: Canvas) { self.canvas = canvas }
    func save() { canvas.save() }
    func restore() { canvas.restore() }
    func clip(_ rect: CGRect, radius: CGFloat) { canvas.clip(rect.kit, radius: Double(radius)) }
    func fill(_ rect: CGRect, radius: CGFloat, color: CGColor) { canvas.fill(rect.standardized.kit, radius: Double(radius), color.kit) }
    func fill(_ path: CGPath, color: CGColor, evenOdd: Bool) { guard !path.isEmpty else { return }; canvas.fill(Shape(path.svg), color.kit) }
    func stroke(_ path: CGPath, width: CGFloat, color: CGColor) { guard !path.isEmpty else { return }; canvas.stroke(Shape(path.svg), width: Double(width), color.kit) }
    func fillGradient(_ rect: CGRect, radius: CGFloat, top: CGColor, bottom: CGColor) { canvas.fill(rect.kit, radius: Double(radius), from: top.kit, to: bottom.kit) }
    func draw(_ image: CGImage, in rect: CGRect, opacity: CGFloat) {
        guard let kit = Drawing.kitImage(image) else { return }
        canvas.draw(kit, in: rect.standardized.kit, opacity: Double(opacity))
    }
    func beginGroup(opacity: CGFloat) { canvas.saveGroup(opacity: Double(opacity)) }
    func beginShadow(offset: CGSize, blur: CGFloat, color: CGColor) { canvas.saveShadow(y: Double(offset.height), blur: Double(blur), color.kit) }
}

/// Keeps what a bitmap context draws, to draw it into pixels when they are wanted.
final class RecordingBackend: CGContextBackend {
    var commands: [(Canvas) -> Void] = []
    func save() { commands.append { $0.save() } }
    func restore() { commands.append { $0.restore() } }
    func clip(_ rect: CGRect, radius: CGFloat) { commands.append { $0.clip(rect.kit, radius: Double(radius)) } }
    func fill(_ rect: CGRect, radius: CGFloat, color: CGColor) { commands.append { $0.fill(rect.standardized.kit, radius: Double(radius), color.kit) } }
    func fill(_ path: CGPath, color: CGColor, evenOdd: Bool) { let svg = path.svg; commands.append { $0.fill(Shape(svg), color.kit) } }
    func stroke(_ path: CGPath, width: CGFloat, color: CGColor) { let svg = path.svg; commands.append { $0.stroke(Shape(svg), width: Double(width), color.kit) } }
    func fillGradient(_ rect: CGRect, radius: CGFloat, top: CGColor, bottom: CGColor) { commands.append { $0.fill(rect.kit, radius: Double(radius), from: top.kit, to: bottom.kit) } }
    func draw(_ image: CGImage, in rect: CGRect, opacity: CGFloat) {
        guard let kit = Drawing.kitImage(image) else { return }
        commands.append { $0.draw(kit, in: rect.standardized.kit, opacity: Double(opacity)) }
    }
    func beginGroup(opacity: CGFloat) { commands.append { $0.saveGroup(opacity: Double(opacity)) } }
    func beginShadow(offset: CGSize, blur: CGFloat, color: CGColor) { commands.append { $0.saveShadow(y: Double(offset.height), blur: Double(blur), color.kit) } }
    func replay(_ canvas: Canvas) { for c in commands { c(canvas) } }
}

extension CGColor { var kit: Color { Color(Double(red), Double(green), Double(blue), Double(alpha)) } }

enum Drawing {
    static func registerBitmaps() {
        CGContext.bitmapBackend = { _, _ in RecordingBackend() }
        CGContext.bitmapImage = { backend, w, h in
            guard let r = backend as? RecordingBackend else { return nil }
            return render(width: w, height: h) { r.replay($0) }
        }
        CGImage.readPixels = { image in
            guard let kit = image.native as? Image else { return nil }
            return render(width: image.width, height: image.height) { $0.draw(kit, in: Rect(0, 0, Double(image.width), Double(image.height))) }?.rgba
        }
    }

    /// Draws into new pixels, kept both as RGBA and as LarkspurKit's image.
    static func render(width: Int, height: Int, _ draw: (Canvas) -> Void) -> CGImage? {
        guard width > 0, height > 0, let bgra = Image.render(width: width, height: height, draw) else { return nil }
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        for i in 0..<(width * height) {
            let p = bgra[i]
            let (b, g, r, a) = (UInt8(p & 0xff), UInt8((p >> 8) & 0xff), UInt8((p >> 16) & 0xff), UInt8(p >> 24))
            if a == 0 { continue }
            rgba[i * 4] = UInt8(min(255, Int(r) * 255 / Int(a)))
            rgba[i * 4 + 1] = UInt8(min(255, Int(g) * 255 / Int(a)))
            rgba[i * 4 + 2] = UInt8(min(255, Int(b) * 255 / Int(a)))
            rgba[i * 4 + 3] = a
        }
        let kit = bgra.withUnsafeBytes { Image(pixels: $0, width: width, height: height) }
        return CGImage(width: width, height: height, rgba: rgba, native: kit)
    }

    /// LarkspurKit's form of an image, made once.
    static func kitImage(_ image: CGImage) -> Image? {
        if let kit = image.native as? Image { return kit }
        guard let rgba = image.rgba else { return nil }
        var bgra = [UInt8](repeating: 0, count: rgba.count)
        for i in stride(from: 0, to: rgba.count, by: 4) {
            let a = Int(rgba[i + 3])
            bgra[i] = UInt8(Int(rgba[i + 2]) * a / 255); bgra[i + 1] = UInt8(Int(rgba[i + 1]) * a / 255)
            bgra[i + 2] = UInt8(Int(rgba[i]) * a / 255); bgra[i + 3] = UInt8(a)
        }
        let kit = bgra.withUnsafeBytes { Image(pixels: $0, width: image.width, height: image.height) }
        image.native = kit
        return kit
    }

    /// Text in the current context, with its box at `point` (its top left in a flipped view, bottom left otherwise).
    static func text(_ layout: TextLayout, at point: CGPoint) {
        guard let context = NSGraphicsContext.current?.cgContext, let kit = context.backend as? KitBackend else { return }
        let box = CGRect(x: point.x, y: point.y, width: CGFloat(layout.width), height: CGFloat(layout.height)).applying(context.ctm)
        kit.canvas.draw(layout, at: Point(Double(box.minX), Double(box.minY)))
    }
    /// Text from the top of `rect`, cut off at its edges.
    static func text(_ layout: TextLayout, in rect: CGRect) {
        guard let context = NSGraphicsContext.current?.cgContext, let kit = context.backend as? KitBackend else { return }
        let box = rect.applying(context.ctm)
        kit.canvas.save()
        kit.canvas.clip(box.kit)
        kit.canvas.draw(layout, at: Point(Double(box.minX), Double(box.minY)))
        kit.canvas.restore()
    }
    /// A kit image upright in a rectangle of the current context.
    static func image(_ image: Image, in rect: CGRect, opacity: CGFloat) {
        guard let context = NSGraphicsContext.current?.cgContext, let kit = context.backend as? KitBackend else { return }
        kit.canvas.draw(image, in: rect.applying(context.ctm).kit, opacity: Double(opacity * context.state.alpha))
    }
    static func symbol(_ symbol: Symbol, in rect: CGRect, color: NSColor) {
        guard let context = NSGraphicsContext.current?.cgContext, let kit = context.backend as? KitBackend else { return }
        let r = rect.applying(context.ctm)
        kit.canvas.draw(symbol, in: r.kit, size: Double(min(r.width, r.height)), color.kit)
    }
}

/// Where drawing goes now: a view while it draws, or a bitmap.
open class NSGraphicsContext: NSObject, @unchecked Sendable {
    public let cgContext: CGContext
    public let isFlipped: Bool
    public var imageInterpolation = NSImageInterpolation.default
    public var shouldAntialias = true
    public var compositingOperation = NSCompositingOperation.sourceOver
    public var colorRenderingIntent = NSColorRenderingIntent.default
    public var patternPhase = NSPoint.zero
    public let attributes: [NSGraphicsContext.AttributeKey: Any]?
    var bitmap: NSBitmapImageRep?

    public init(cgContext: CGContext, flipped: Bool) { (self.cgContext, isFlipped, attributes) = (cgContext, flipped, nil) }
    public convenience init?(bitmapImageRep rep: NSBitmapImageRep) {
        guard let ctx = CGContext(data: nil, width: rep.pixelsWide, height: rep.pixelsHigh, bitsPerComponent: 8, bytesPerRow: rep.pixelsWide * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: CGFloat(rep.pixelsWide) / max(1, rep.size.width), y: CGFloat(rep.pixelsHigh) / max(1, rep.size.height))
        self.init(cgContext: ctx, flipped: false)
        bitmap = rep
    }
    public convenience init?(attributes: [NSGraphicsContext.AttributeKey: Any]) { return nil }
    public struct AttributeKey: RawRepresentable, Hashable, Sendable { public let rawValue: String; public init(rawValue: String) { self.rawValue = rawValue } }

    nonisolated(unsafe) private static var stack: [NSGraphicsContext?] = []
    nonisolated(unsafe) private static var now: NSGraphicsContext?
    public class var current: NSGraphicsContext? { get { now } set { now = newValue } }
    public class func currentContextDrawingToScreen() -> Bool { now?.bitmap == nil }
    public class func saveGraphicsState() { stack.append(now); now?.saveGraphicsState() }
    public class func restoreGraphicsState() {
        guard let last = stack.popLast() else { return }
        now = last
        now?.restoreGraphicsState()
    }
    public func saveGraphicsState() { cgContext.saveGState() }
    public func restoreGraphicsState() { cgContext.restoreGState() }
    public func flushGraphics() {
        if let bitmap, let image = cgContext.makeImage() { bitmap.cgImage = image }
    }
    public var isDrawingToScreen: Bool { bitmap == nil }
    public var graphicsPort: CGContext { cgContext }

    /// Runs `body` with a context that draws on a kit canvas whose area is `size`.
    static func making<T>(canvas: Canvas, size: NSSize, flipped: Bool, _ body: () -> T) -> T {
        let base = flipped ? CGAffineTransform.identity : CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: size.height)
        return NSGraphicsContext(cgContext: CGContext(backend: KitBackend(canvas), base: base, size: size), flipped: flipped).making(body)
    }
    /// Runs `body` with this as the current context.
    func making<T>(_ body: () -> T) -> T {
        let old = NSGraphicsContext.now
        NSGraphicsContext.now = self
        defer { NSGraphicsContext.now = old }
        return body()
    }
}
public enum NSImageInterpolation: UInt, Sendable { case `default`, none, low, medium, high }
public enum NSColorRenderingIntent: Int, Sendable { case `default`, absoluteColorimetric, relativeColorimetric, perceptual, saturation }
public enum NSCompositingOperation: UInt, Sendable {
    case clear, copy, sourceOver, sourceIn, sourceOut, sourceAtop, destinationOver, destinationIn, destinationOut, destinationAtop, xor, plusDarker, highlight, plusLighter
    case multiply, screen, overlay, darken, lighten, colorDodge, colorBurn, softLight, hardLight, difference, exclusion, hue, saturation, color, luminosity
}

public func NSRectFill(_ rect: NSRect) { NSGraphicsContext.current?.cgContext.fill(rect) }
public func NSRectFillList(_ rects: UnsafePointer<NSRect>, _ count: Int) { for i in 0..<count { NSRectFill(rects[i]) } }
public func NSRectFillUsingOperation(_ rect: NSRect, _ op: NSCompositingOperation) {
    if op == .clear || op == .copy { NSGraphicsContext.current?.cgContext.clear(rect) }
    if op != .clear { NSRectFill(rect) }
}
public func NSFrameRect(_ rect: NSRect) { NSFrameRectWithWidth(rect, 1) }
public func NSFrameRectWithWidth(_ rect: NSRect, _ width: CGFloat) {
    guard let c = NSGraphicsContext.current?.cgContext else { return }
    c.fill(NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: width))
    c.fill(NSRect(x: rect.minX, y: rect.maxY - width, width: rect.width, height: width))
    c.fill(NSRect(x: rect.minX, y: rect.minY + width, width: width, height: rect.height - 2 * width))
    c.fill(NSRect(x: rect.maxX - width, y: rect.minY + width, width: width, height: rect.height - 2 * width))
}
public func NSRectClip(_ rect: NSRect) { NSGraphicsContext.current?.cgContext.clip(to: rect) }
public func NSEraseRect(_ rect: NSRect) { NSGraphicsContext.current?.cgContext.clear(rect) }
public func NSDrawWindowBackground(_ rect: NSRect) { NSColor.windowBackgroundColor.setFill(); NSRectFill(rect) }

/// Lines and curves to fill or stroke, in the coordinates of the current view.
open class NSBezierPath: NSObject, NSCopying, @unchecked Sendable {
    public enum ElementType: UInt, Sendable { case moveTo, lineTo, curveTo, closePath, quadraticCurveTo, cubicCurveTo }
    public enum LineCapStyle: UInt, Sendable { case butt, round, square }
    public enum LineJoinStyle: UInt, Sendable { case miter, round, bevel }
    public enum WindingRule: UInt, Sendable { case nonZero, evenOdd }

    var path = CGMutablePath()
    /// Set while the path is one rounded rectangle, which clips exactly.
    private var roundedRect: (CGRect, CGFloat)?
    open var lineWidth: CGFloat = NSBezierPath.defaultLineWidth
    open var lineCapStyle = NSBezierPath.defaultLineCapStyle
    open var lineJoinStyle = NSBezierPath.defaultLineJoinStyle
    open var windingRule = NSBezierPath.defaultWindingRule
    open var miterLimit: CGFloat = 10
    open var flatness: CGFloat = 0.6
    private var dash: [CGFloat] = [], dashPhase: CGFloat = 0

    nonisolated(unsafe) public static var defaultLineWidth: CGFloat = 1
    nonisolated(unsafe) public static var defaultLineCapStyle = LineCapStyle.butt
    nonisolated(unsafe) public static var defaultLineJoinStyle = LineJoinStyle.miter
    nonisolated(unsafe) public static var defaultWindingRule = WindingRule.nonZero
    nonisolated(unsafe) public static var defaultMiterLimit: CGFloat = 10
    nonisolated(unsafe) public static var defaultFlatness: CGFloat = 0.6

    public override init() { super.init() }
    public convenience init(rect: NSRect) { self.init(); appendRect(rect) }
    public convenience init(ovalIn rect: NSRect) { self.init(); appendOval(in: rect) }
    public convenience init(roundedRect rect: NSRect, xRadius: CGFloat, yRadius: CGFloat) {
        self.init()
        appendRoundedRect(rect, xRadius: xRadius, yRadius: yRadius)
        roundedRect = (rect, min(xRadius, yRadius))
    }
    public convenience init(cgPath: CGPath) { self.init(); path.addPath(cgPath) }
    public func copy(with zone: NSZone? = nil) -> Any {
        let c = NSBezierPath()
        c.path.addPath(path)
        (c.roundedRect, c.lineWidth, c.lineCapStyle, c.lineJoinStyle, c.windingRule, c.miterLimit, c.dash, c.dashPhase) = (roundedRect, lineWidth, lineCapStyle, lineJoinStyle, windingRule, miterLimit, dash, dashPhase)
        return c
    }
    private func changed() { roundedRect = nil }

    public var cgPath: CGPath { path.copy()! }
    public var isEmpty: Bool { path.isEmpty }
    public var currentPoint: NSPoint { path.currentPoint }
    public var bounds: NSRect { path.isEmpty ? .zero : path.boundingBox }
    public var controlPointBounds: NSRect { bounds }
    public var elementCount: Int { path.elements.count }

    open func move(to p: NSPoint) { changed(); path.move(to: p) }
    open func line(to p: NSPoint) { changed(); path.addLine(to: p) }
    open func curve(to p: NSPoint, controlPoint1 c1: NSPoint, controlPoint2 c2: NSPoint) { changed(); path.addCurve(to: p, control1: c1, control2: c2) }
    open func curve(to p: NSPoint, controlPoint c: NSPoint) { changed(); path.addQuadCurve(to: p, control: c) }
    open func close() { changed(); path.closeSubpath() }
    open func relativeMove(to p: NSPoint) { move(to: NSPoint(x: currentPoint.x + p.x, y: currentPoint.y + p.y)) }
    open func relativeLine(to p: NSPoint) { line(to: NSPoint(x: currentPoint.x + p.x, y: currentPoint.y + p.y)) }
    open func relativeCurve(to p: NSPoint, controlPoint1 c1: NSPoint, controlPoint2 c2: NSPoint) {
        let o = currentPoint
        curve(to: NSPoint(x: o.x + p.x, y: o.y + p.y), controlPoint1: NSPoint(x: o.x + c1.x, y: o.y + c1.y), controlPoint2: NSPoint(x: o.x + c2.x, y: o.y + c2.y))
    }
    open func removeAllPoints() { path = CGMutablePath(); roundedRect = nil }
    open func appendRect(_ r: NSRect) { changed(); path.addRect(r) }
    open func appendRects(_ rects: UnsafePointer<NSRect>, count: Int) { for i in 0..<count { appendRect(rects[i]) } }
    open func appendOval(in r: NSRect) { changed(); path.addEllipse(in: r) }
    open func appendRoundedRect(_ r: NSRect, xRadius: CGFloat, yRadius: CGFloat) { changed(); path.addRoundedRect(in: r, cornerWidth: xRadius, cornerHeight: yRadius) }
    /// Angles in degrees, counterclockwise by default, as AppKit has them.
    open func appendArc(withCenter c: NSPoint, radius: CGFloat, startAngle: CGFloat, endAngle: CGFloat, clockwise: Bool = false) {
        changed()
        path.addArc(center: c, radius: radius, startAngle: startAngle * .pi / 180, endAngle: endAngle * .pi / 180, clockwise: clockwise)
    }
    open func appendArc(from p1: NSPoint, to p2: NSPoint, radius: CGFloat) { changed(); path.addArc(tangent1End: p1, tangent2End: p2, radius: radius) }
    open func append(_ other: NSBezierPath) { changed(); path.addPath(other.path) }
    open func appendPoints(_ points: UnsafeMutablePointer<NSPoint>, count: Int) {
        guard count > 0 else { return }
        if path.isEmpty { move(to: points[0]) } else { line(to: points[0]) }
        for i in 1..<count { line(to: points[i]) }
    }
    open func transform(using t: AffineTransform) {
        changed()
        let cg = CGAffineTransform(a: t.m11, b: t.m12, c: t.m21, d: t.m22, tx: t.tX, ty: t.tY)
        let p = CGMutablePath(); p.addPath(path, transform: cg); path = p
    }
    open func contains(_ point: NSPoint) -> Bool { path.contains(point, using: windingRule == .evenOdd ? .evenOdd : .winding) }
    open func setLineDash(_ pattern: UnsafePointer<CGFloat>?, count: Int, phase: CGFloat) {
        dash = pattern.map { p in (0..<count).map { p[$0] } } ?? []
        dashPhase = phase
    }
    open func getLineDash(_ pattern: UnsafeMutablePointer<CGFloat>?, count: UnsafeMutablePointer<Int>?, phase: UnsafeMutablePointer<CGFloat>?) {
        count?.pointee = dash.count
        phase?.pointee = dashPhase
        if let pattern { for (i, v) in dash.enumerated() { pattern[i] = v } }
    }
    public func element(at index: Int) -> ElementType {
        switch path.elements[index] {
        case .move: .moveTo
        case .line: .lineTo
        case .quad: .quadraticCurveTo
        case .cubic: .curveTo
        case .close: .closePath
        }
    }
    public var reversed: NSBezierPath {
        let r = NSBezierPath()
        var subpaths: [[CGPoint]] = [[]]
        for e in path.elements {
            switch e {
            case .move(let a): subpaths.append([a])
            case .line(let a), .quad(_, let a), .cubic(_, _, let a): subpaths[subpaths.count - 1].append(a)
            case .close: break
            }
        }
        for s in subpaths where !s.isEmpty {
            let rev = Array(s.reversed())
            r.move(to: rev[0])
            for p in rev.dropFirst() { r.line(to: p) }
        }
        return r
    }

    open func fill() {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        c.saveGState()
        c.beginPath(); c.addPath(path)
        c.fillPath(using: windingRule == .evenOdd ? .evenOdd : .winding)
        c.restoreGState()
    }
    open func stroke() {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        c.saveGState()
        c.setLineWidth(lineWidth == 0 ? 1 : lineWidth)
        c.setLineDash(phase: dashPhase, lengths: dash)
        c.beginPath(); c.addPath(path)
        c.strokePath()
        c.restoreGState()
    }
    /// Clips the current state to this path: a rounded rectangle exactly, other shapes to their bounds.
    open func addClip() {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        if let (r, radius) = roundedRect { c.clip(path: CGPath(rect: r, transform: nil), radius: radius) } else { c.clip(path: path) }
    }
    open func setClip() { addClip() }

    public class func fill(_ rect: NSRect) { NSRectFill(rect) }
    public class func stroke(_ rect: NSRect) { NSBezierPath(rect: rect).stroke() }
    public class func clip(_ rect: NSRect) { NSRectClip(rect) }
    public class func strokeLine(from a: NSPoint, to b: NSPoint) { let p = NSBezierPath(); p.move(to: a); p.line(to: b); p.stroke() }
    public class func fillRect(_ rect: NSRect) { NSRectFill(rect) }
    public class func strokeRect(_ rect: NSRect) { stroke(rect) }
}

/// A transform as AppKit's object.
open class NSAffineTransform: NSObject, NSCopying, @unchecked Sendable {
    open var transformStruct: AffineTransform
    public override init() { transformStruct = .identity }
    public init(transform: NSAffineTransform) { transformStruct = transform.transformStruct }
    public func copy(with zone: NSZone? = nil) -> Any { NSAffineTransform(transform: self) }
    open func translateX(by x: CGFloat, yBy y: CGFloat) { transformStruct.translate(x: x, y: y) }
    open func rotate(byDegrees d: CGFloat) { transformStruct.rotate(byDegrees: d) }
    open func rotate(byRadians r: CGFloat) { transformStruct.rotate(byRadians: r) }
    open func scale(by s: CGFloat) { transformStruct.scale(s) }
    open func scaleX(by x: CGFloat, yBy y: CGFloat) { transformStruct.scale(x: x, y: y) }
    open func invert() { transformStruct.invert() }
    open func append(_ t: NSAffineTransform) { transformStruct.append(t.transformStruct) }
    open func prepend(_ t: NSAffineTransform) { transformStruct.prepend(t.transformStruct) }
    open func transform(_ p: NSPoint) -> NSPoint { transformStruct.transform(p) }
    open func transform(_ s: NSSize) -> NSSize { transformStruct.transform(s) }
    open func transform(_ path: NSBezierPath) -> NSBezierPath { let c = path.copy() as! NSBezierPath; c.transform(using: transformStruct); return c }
    var cg: CGAffineTransform { let t = transformStruct; return CGAffineTransform(a: t.m11, b: t.m12, c: t.m21, d: t.m22, tx: t.tX, ty: t.tY) }
    /// Applies the transform to the current drawing.
    open func concat() { NSGraphicsContext.current?.cgContext.concatenate(cg) }
    open func set() {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        c.concatenate(c.ctm.inverted())
        c.concatenate(cg)
    }
}

/// Colors that blend into each other.
open class NSGradient: NSObject, NSCopying, @unchecked Sendable {
    public let colors: [NSColor], locations: [CGFloat]
    public init?(colors: [NSColor], atLocations locations: UnsafePointer<CGFloat>?, colorSpace: NSColorSpace) {
        guard colors.count >= 2 else { return nil }
        self.colors = colors
        self.locations = locations.map { l in (0..<colors.count).map { l[$0] } } ?? (0..<colors.count).map { CGFloat($0) / CGFloat(colors.count - 1) }
    }
    public convenience init?(colors: [NSColor]) { self.init(colors: colors, atLocations: nil, colorSpace: .sRGB) }
    public convenience init?(starting a: NSColor, ending b: NSColor) { self.init(colors: [a, b]) }
    public convenience init?(colorsAndLocations pairs: (NSColor, CGFloat)...) {
        let locations = pairs.map(\.1)
        self.init(colors: pairs.map(\.0), atLocations: locations, colorSpace: .sRGB)
    }
    public func copy(with zone: NSZone? = nil) -> Any { self }
    public var numberOfColorStops: Int { colors.count }
    public var colorSpace: NSColorSpace { .sRGB }
    var cg: CGGradient { CGGradient(colorsSpace: nil, colors: colors.map(\.cgColor), locations: locations)! }
    public func interpolatedColor(atLocation t: CGFloat) -> NSColor { NSColor(cgColor: cg.color(at: t)) }

    public func draw(in rect: NSRect, angle: CGFloat) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        let a = angle * .pi / 180
        let (dx, dy) = (cos(a), sin(a))
        let half = (abs(rect.width * dx) + abs(rect.height * dy)) / 2
        let start = NSPoint(x: rect.midX - dx * half, y: rect.midY - dy * half), end = NSPoint(x: rect.midX + dx * half, y: rect.midY + dy * half)
        c.saveGState()
        c.clip(to: rect)
        c.drawLinearGradient(cg, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        c.restoreGState()
    }
    public func draw(in path: NSBezierPath, angle: CGFloat) {
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        draw(in: path.bounds, angle: angle)
        NSGraphicsContext.restoreGraphicsState()
    }
    public func draw(from start: NSPoint, to end: NSPoint, options: NSGradient.DrawingOptions) {
        NSGraphicsContext.current?.cgContext.drawLinearGradient(cg, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
    public func draw(in rect: NSRect, relativeCenterPosition: NSPoint) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        let center = NSPoint(x: rect.midX + relativeCenterPosition.x * rect.width / 2, y: rect.midY + relativeCenterPosition.y * rect.height / 2)
        c.saveGState(); c.clip(to: rect)
        c.drawRadialGradient(cg, startCenter: center, startRadius: 0, endCenter: center, endRadius: hypot(rect.width, rect.height) / 2, options: [])
        c.restoreGState()
    }
    public struct DrawingOptions: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let drawsBeforeStartingLocation = DrawingOptions(rawValue: 1), drawsAfterEndingLocation = DrawingOptions(rawValue: 2)
    }
}

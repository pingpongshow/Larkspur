import Foundation

/// What a context draws on, in its own coordinates (device space). AppKit puts
/// LarkspurKit's canvas behind the contexts of views, and a recorder behind bitmaps.
public protocol CGContextBackend: AnyObject {
    func save()
    func restore()
    /// Limits drawing to a rectangle with rounded corners, until the matching restore.
    func clip(_ rect: CGRect, radius: CGFloat)
    func fill(_ rect: CGRect, radius: CGFloat, color: CGColor)
    func fill(_ path: CGPath, color: CGColor, evenOdd: Bool)
    func stroke(_ path: CGPath, width: CGFloat, color: CGColor)
    /// A vertical gradient filling `rect`, top color first.
    func fillGradient(_ rect: CGRect, radius: CGFloat, top: CGColor, bottom: CGColor)
    func draw(_ image: CGImage, in rect: CGRect, opacity: CGFloat)
    /// What is drawn until the matching restore fades as one picture.
    func beginGroup(opacity: CGFloat)
    func beginShadow(offset: CGSize, blur: CGFloat, color: CGColor)
}

public struct CGBitmapInfo: OptionSet, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let byteOrder32Little = CGBitmapInfo(rawValue: 2 << 12)
    public static let byteOrder32Big = CGBitmapInfo(rawValue: 4 << 12)
}
public enum CGImageAlphaInfo: UInt32, Sendable { case none, premultipliedLast, premultipliedFirst, last, first, noneSkipLast, noneSkipFirst, alphaOnly }

/// A drawing state and the commands of Core Graphics, sent to a backend in its coordinates.
open class CGContext {
    public struct State {
        public var ctm: CGAffineTransform
        public var fill = CGColor.black, stroke = CGColor.black
        public var lineWidth: CGFloat = 1, alpha: CGFloat = 1
        public var lineCap = CGLineCap.butt, lineJoin = CGLineJoin.miter, miterLimit: CGFloat = 10
        public var dash: (phase: CGFloat, lengths: [CGFloat]) = (0, [])
        public var clip: CGRect?
        public var shadow: (offset: CGSize, blur: CGFloat, color: CGColor?)?
        public var font: CGFloat = 12
        public var textMatrix = CGAffineTransform.identity
        public var interpolation = CGInterpolationQuality.default
        public var shouldAntialias = true, blendMode = CGBlendMode.normal
    }
    public let backend: CGContextBackend
    public private(set) var state: State
    private var saved: [State] = []
    /// The size of what is drawn on, for bitmaps.
    public let width: Int, height: Int
    public let bytesPerRow: Int, bitsPerComponent: Int, bitsPerPixel: Int
    public let colorSpace: CGColorSpace?
    public let bitmapInfo: CGBitmapInfo
    /// For bitmaps: their pixels, which `makeImage` fills in.
    public let data: UnsafeMutableRawPointer?
    private let ownsData: Bool
    public var path = CGMutablePath()

    /// For AppKit: a context on `backend`, where user space becomes device space by `base`.
    public init(backend: CGContextBackend, base: CGAffineTransform, size: CGSize) {
        self.backend = backend
        state = State(ctm: base)
        (width, height, bytesPerRow, bitsPerComponent, bitsPerPixel) = (Int(size.width), Int(size.height), Int(size.width) * 4, 8, 32)
        (colorSpace, bitmapInfo, data, ownsData) = (CGColorSpaceCreateDeviceRGB(), [], nil, false)
    }

    /// Made by AppKit: what draws a bitmap, and turns it into an image afterwards.
    nonisolated(unsafe) public static var bitmapBackend: ((Int, Int) -> CGContextBackend)?
    nonisolated(unsafe) public static var bitmapImage: ((CGContextBackend, Int, Int) -> CGImage?)?

    public init?(data: UnsafeMutableRawPointer?, width: Int, height: Int, bitsPerComponent: Int, bytesPerRow: Int, space: CGColorSpace, bitmapInfo: UInt32) {
        guard width > 0, height > 0, let backend = CGContext.bitmapBackend?(width, height) else { return nil }
        self.backend = backend
        // A bitmap's origin is at its bottom left.
        state = State(ctm: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(height)))
        (self.width, self.height, self.bitsPerComponent, self.bitsPerPixel) = (width, height, bitsPerComponent, bitsPerComponent * 4)
        self.bytesPerRow = bytesPerRow > 0 ? bytesPerRow : width * 4
        (colorSpace, self.bitmapInfo) = (space, CGBitmapInfo(rawValue: bitmapInfo))
        if let data { (self.data, ownsData) = (data, false) } else {
            let d = UnsafeMutableRawPointer.allocate(byteCount: self.bytesPerRow * height, alignment: 16)
            d.initializeMemory(as: UInt8.self, repeating: 0, count: self.bytesPerRow * height)
            (self.data, ownsData) = (d, true)
        }
    }
    deinit { if ownsData { data?.deallocate() } }

    /// The bitmap as it is drawn so far.
    public func makeImage() -> CGImage? {
        guard data != nil, let image = CGContext.bitmapImage?(backend, width, height) else { return nil }
        // Also into `data`, for those that read the pixels.
        if let data, let pixels = image.rgba {
            let premultiplied = bitmapInfo.rawValue & 0x1f == CGImageAlphaInfo.premultipliedLast.rawValue || bitmapInfo.rawValue & 0x1f == CGImageAlphaInfo.premultipliedFirst.rawValue
            let first = bitmapInfo.rawValue & 0x1f == CGImageAlphaInfo.premultipliedFirst.rawValue || bitmapInfo.rawValue & 0x1f == CGImageAlphaInfo.first.rawValue || bitmapInfo.rawValue & 0x1f == CGImageAlphaInfo.noneSkipFirst.rawValue
            let little = bitmapInfo.contains(.byteOrder32Little)
            for y in 0..<height {
                let row = data.advanced(by: y * bytesPerRow).assumingMemoryBound(to: UInt8.self)
                for x in 0..<width {
                    let i = (y * width + x) * 4
                    var (r, g, b, a) = (pixels[i], pixels[i + 1], pixels[i + 2], pixels[i + 3])
                    if premultiplied { (r, g, b) = (UInt8(Int(r) * Int(a) / 255), UInt8(Int(g) * Int(a) / 255), UInt8(Int(b) * Int(a) / 255)) }
                    var px: [UInt8] = first ? [a, r, g, b] : [r, g, b, a]
                    if little { px.reverse() }
                    for k in 0..<4 { row[x * 4 + k] = px[k] }
                }
            }
        }
        return image
    }

    // MARK: State

    public func saveGState() { saved.append(state); backend.save() }
    public func restoreGState() {
        guard let last = saved.popLast() else { return }
        state = last
        backend.restore()
    }
    public var ctm: CGAffineTransform { state.ctm }
    public var userSpaceToDeviceSpaceTransform: CGAffineTransform { state.ctm }
    public func concatenate(_ t: CGAffineTransform) { state.ctm = t.concatenating(state.ctm) }
    public func translateBy(x: CGFloat, y: CGFloat) { concatenate(CGAffineTransform(translationX: x, y: y)) }
    public func scaleBy(x: CGFloat, y: CGFloat) { concatenate(CGAffineTransform(scaleX: x, y: y)) }
    public func rotate(by angle: CGFloat) { concatenate(CGAffineTransform(rotationAngle: angle)) }
    public func convertToUserSpace(_ p: CGPoint) -> CGPoint { p.applying(state.ctm.inverted()) }
    public func convertToDeviceSpace(_ p: CGPoint) -> CGPoint { p.applying(state.ctm) }

    public func setFillColor(_ color: CGColor) { state.fill = color }
    public func setStrokeColor(_ color: CGColor) { state.stroke = color }
    public func setFillColor(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) { state.fill = CGColor(red: red, green: green, blue: blue, alpha: alpha) }
    public func setStrokeColor(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) { state.stroke = CGColor(red: red, green: green, blue: blue, alpha: alpha) }
    public func setFillColor(gray: CGFloat, alpha: CGFloat) { state.fill = CGColor(gray: gray, alpha: alpha) }
    public func setStrokeColor(gray: CGFloat, alpha: CGFloat) { state.stroke = CGColor(gray: gray, alpha: alpha) }
    public func setLineWidth(_ width: CGFloat) { state.lineWidth = width }
    public func setLineCap(_ cap: CGLineCap) { state.lineCap = cap }
    public func setLineJoin(_ join: CGLineJoin) { state.lineJoin = join }
    public func setMiterLimit(_ limit: CGFloat) { state.miterLimit = limit }
    public func setLineDash(phase: CGFloat, lengths: [CGFloat]) { state.dash = (phase, lengths) }
    public func setAlpha(_ alpha: CGFloat) { state.alpha = alpha }
    public func setShouldAntialias(_ on: Bool) { state.shouldAntialias = on }
    public func setAllowsAntialiasing(_ on: Bool) {}
    public func setBlendMode(_ mode: CGBlendMode) { state.blendMode = mode }
    public var interpolationQuality: CGInterpolationQuality { get { state.interpolation } set { state.interpolation = newValue } }
    public var textMatrix: CGAffineTransform { get { state.textMatrix } set { state.textMatrix = newValue } }
    public func setShadow(offset: CGSize, blur: CGFloat, color: CGColor?) { state.shadow = (offset, blur, color ?? CGColor(gray: 0, alpha: 1.0 / 3)) }
    public func setShadow(offset: CGSize, blur: CGFloat) { setShadow(offset: offset, blur: blur, color: nil) }
    public func flush() {}
    public func synchronize() {}

    // MARK: Paths

    public func beginPath() { path = CGMutablePath() }
    public func move(to p: CGPoint) { path.move(to: p) }
    public func addLine(to p: CGPoint) { path.addLine(to: p) }
    public func addLines(between points: [CGPoint]) { path.addLines(between: points) }
    public func addCurve(to p: CGPoint, control1: CGPoint, control2: CGPoint) { path.addCurve(to: p, control1: control1, control2: control2) }
    public func addQuadCurve(to p: CGPoint, control: CGPoint) { path.addQuadCurve(to: p, control: control) }
    public func addRect(_ r: CGRect) { path.addRect(r) }
    public func addRects(_ rects: [CGRect]) { path.addRects(rects) }
    public func addEllipse(in r: CGRect) { path.addEllipse(in: r) }
    public func addArc(center: CGPoint, radius: CGFloat, startAngle: CGFloat, endAngle: CGFloat, clockwise: Bool) {
        path.addArc(center: center, radius: radius, startAngle: startAngle, endAngle: endAngle, clockwise: clockwise)
    }
    public func addArc(tangent1End: CGPoint, tangent2End: CGPoint, radius: CGFloat) { path.addArc(tangent1End: tangent1End, tangent2End: tangent2End, radius: radius) }
    public func addPath(_ p: CGPath) { path.addPath(p) }
    public func closePath() { path.closeSubpath() }
    public var isPathEmpty: Bool { path.isEmpty }
    public var currentPointOfPath: CGPoint { path.currentPoint }
    public var boundingBoxOfPath: CGRect { path.boundingBox }

    // MARK: Painting

    private func color(_ c: CGColor) -> CGColor { state.alpha == 1 ? c : CGColor(red: c.red, green: c.green, blue: c.blue, alpha: c.alpha * state.alpha) }
    private func shadowed(_ body: () -> Void) {
        guard let shadow = state.shadow, let c = shadow.color, c.alpha > 0 else { body(); return }
        let offset = CGSize(width: shadow.offset.width, height: shadow.offset.height).applying(state.ctm)
        backend.beginShadow(offset: offset, blur: shadow.blur * state.ctm.scale, color: c)
        body()
        backend.restore()
    }

    public func fill(_ rect: CGRect) {
        shadowed {
            if state.ctm.keepsAxes { backend.fill(rect.applying(state.ctm), radius: 0, color: color(state.fill)) }
            else { backend.fill(CGPath(rect: rect, transform: nil).applying(state.ctm), color: color(state.fill), evenOdd: false) }
        }
    }
    public func fill(_ rects: [CGRect]) { for r in rects { fill(r) } }
    public func clear(_ rect: CGRect) { backend.fill(rect.applying(state.ctm), radius: 0, color: CGColor(gray: 1, alpha: 0)) }
    public func stroke(_ rect: CGRect) { stroke(rect, width: state.lineWidth) }
    public func stroke(_ rect: CGRect, width: CGFloat) {
        let p = CGMutablePath(); p.addRect(rect)
        shadowed { backend.stroke(p.applying(state.ctm), width: width * state.ctm.scale, color: color(state.stroke)) }
    }
    public func fillEllipse(in rect: CGRect) { let p = CGMutablePath(); p.addEllipse(in: rect); fill(p, rule: .winding) }
    public func strokeEllipse(in rect: CGRect) { let p = CGMutablePath(); p.addEllipse(in: rect); stroke(p) }
    public func strokeLineSegments(between points: [CGPoint]) {
        let p = CGMutablePath()
        var i = 0
        while i + 1 < points.count { p.move(to: points[i]); p.addLine(to: points[i + 1]); i += 2 }
        stroke(p)
    }
    private func fill(_ p: CGPath, rule: CGPathFillRule) {
        shadowed { backend.fill(p.applying(state.ctm), color: color(state.fill), evenOdd: rule == .evenOdd) }
    }
    private func stroke(_ p: CGPath) {
        let device = dashed(p).applying(state.ctm)
        shadowed { backend.stroke(device, width: state.lineWidth * state.ctm.scale, color: color(state.stroke)) }
    }
    /// The path cut into dashes, if a dash is set.
    private func dashed(_ p: CGPath) -> CGPath {
        let lengths = state.dash.lengths.filter { $0 > 0 }
        guard !lengths.isEmpty else { return p }
        let out = CGMutablePath()
        var index = 0, left = lengths[0], on = true
        var phase = state.dash.phase
        while phase > 0 { let step = min(phase, left); left -= step; phase -= step; if left == 0 { index = (index + 1) % lengths.count; left = lengths[index]; on.toggle() } }
        var lastOn = false
        for (a, b) in p.polygonEdges(.identity) {
            var start = a
            var remaining = hypot(b.x - a.x, b.y - a.y)
            guard remaining > 0 else { continue }
            let (dx, dy) = ((b.x - a.x) / remaining, (b.y - a.y) / remaining)
            while remaining > 0 {
                let step = min(left, remaining)
                let end = CGPoint(x: start.x + dx * step, y: start.y + dy * step)
                if on { if !lastOn || out.currentPoint != start { out.move(to: start) }; out.addLine(to: end) }
                lastOn = on
                start = end; remaining -= step; left -= step
                if left <= 0 { index = (index + 1) % lengths.count; left = lengths[index]; on.toggle() }
            }
        }
        return out
    }
    public func fillPath(using rule: CGPathFillRule = .winding) { fill(path, rule: rule); beginPath() }
    public func strokePath() { stroke(path); beginPath() }
    public func drawPath(using mode: CGPathDrawingMode) {
        switch mode {
        case .fill: fill(path, rule: .winding)
        case .eoFill: fill(path, rule: .evenOdd)
        case .stroke: stroke(path)
        case .fillStroke: fill(path, rule: .winding); stroke(path)
        case .eoFillStroke: fill(path, rule: .evenOdd); stroke(path)
        }
        beginPath()
    }

    // MARK: Clipping

    /// Larkspur's drawing clips to rectangles, with rounded corners at most; other
    /// shapes clip to the rectangle around them.
    public func clip(to rect: CGRect) {
        let r = rect.applying(state.ctm)
        state.clip = state.clip.map { $0.intersection(r) } ?? r
        backend.clip(r, radius: 0)
    }
    public func clip(to rects: [CGRect]) {
        guard let first = rects.first else { return }
        clip(to: rects.dropFirst().reduce(first) { $0.union($1) })
    }
    public func clip(using rule: CGPathFillRule = .winding) {
        clip(path: path)
        beginPath()
    }
    /// Clips to a path; a rounded rectangle exactly, anything else to its bounds.
    public func clip(path p: CGPath, radius: CGFloat = 0) {
        let r = p.boundingBox.applying(state.ctm)
        state.clip = state.clip.map { $0.intersection(r) } ?? r
        backend.clip(r, radius: radius * state.ctm.scale)
    }
    public var boundingBoxOfClipPath: CGRect { (state.clip ?? CGRect(x: -1e7, y: -1e7, width: 2e7, height: 2e7)).applying(state.ctm.inverted()) }
    public func resetClip() {}

    // MARK: Pictures and gradients

    public func draw(_ image: CGImage, in rect: CGRect, byTiling: Bool = false) {
        // Core Graphics draws images upright in its y-up space; a flipped context shows them flipped.
        let r = rect.applying(state.ctm)
        shadowed {
            if state.ctm.d > 0 {
                backend.draw(image.flippedVertically, in: r, opacity: state.alpha)
            } else {
                backend.draw(image, in: r, opacity: state.alpha)
            }
        }
    }
    public func drawLinearGradient(_ gradient: CGGradient, start: CGPoint, end: CGPoint, options: CGGradientDrawingOptions) {
        let (s, e) = (start.applying(state.ctm), end.applying(state.ctm))
        let area = state.clip ?? CGRect(x: min(s.x, e.x) - 1e4, y: min(s.y, e.y) - 1e4, width: 2e4, height: 2e4)
        // Vertical in device space: one gradient. Otherwise bands across the axis.
        if abs(s.x - e.x) < 0.01, area.height < 1e4 {
            let top = s.y < e.y ? gradient.color(at: (area.minY - s.y) / (e.y - s.y)) : gradient.color(at: (area.minY - s.y) / (e.y - s.y))
            let bottom = gradient.color(at: (area.maxY - s.y) / (e.y - s.y))
            backend.fillGradient(area, radius: 0, top: color(top), bottom: color(bottom))
            return
        }
        let length = hypot(e.x - s.x, e.y - s.y)
        guard length > 0 else { return }
        let bands = max(2, min(256, Int(length / 2)))
        let (dx, dy) = ((e.x - s.x) / length, (e.y - s.y) / length)
        let reach: CGFloat = 4096
        for i in 0..<bands {
            let t0 = CGFloat(i) / CGFloat(bands), t1 = CGFloat(i + 1) / CGFloat(bands) + 0.002
            let a = CGPoint(x: s.x + dx * length * t0, y: s.y + dy * length * t0), b = CGPoint(x: s.x + dx * length * t1, y: s.y + dy * length * t1)
            let band = CGMutablePath()
            band.addLines(between: [CGPoint(x: a.x - dy * reach, y: a.y + dx * reach), CGPoint(x: b.x - dy * reach, y: b.y + dx * reach),
                                    CGPoint(x: b.x + dy * reach, y: b.y - dx * reach), CGPoint(x: a.x + dy * reach, y: a.y - dx * reach)])
            band.closeSubpath()
            backend.fill(band, color: color(gradient.color(at: (t0 + t1) / 2)), evenOdd: false)
        }
    }
    public func drawRadialGradient(_ gradient: CGGradient, startCenter: CGPoint, startRadius: CGFloat, endCenter: CGPoint, endRadius: CGFloat, options: CGGradientDrawingOptions) {
        let rings = 64
        for i in (0..<rings).reversed() {
            let t = CGFloat(i + 1) / CGFloat(rings)
            let c = CGPoint(x: startCenter.x + (endCenter.x - startCenter.x) * t, y: startCenter.y + (endCenter.y - startCenter.y) * t)
            let r = startRadius + (endRadius - startRadius) * t
            let p = CGMutablePath(); p.addEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            backend.fill(p.applying(state.ctm), color: color(gradient.color(at: t)), evenOdd: false)
        }
    }
    public func beginTransparencyLayer(auxiliaryInfo: Any?) { saved.append(state); backend.beginGroup(opacity: state.alpha); state.alpha = 1 }
    public func endTransparencyLayer() { if let last = saved.popLast() { state = last }; backend.restore() }
}

/// Pixels, kept as RGBA with 8 bits each, not premultiplied, top row first.
public final class CGImage: @unchecked Sendable {
    public let width: Int, height: Int
    /// The pixels, if this image has them in memory. AppKit may keep its own form instead.
    public let rgba: [UInt8]?
    /// Whatever AppKit keeps for drawing it.
    public var native: AnyObject?
    public var bitsPerComponent: Int { 8 }
    public var bitsPerPixel: Int { 32 }
    public var bytesPerRow: Int { width * 4 }
    public var colorSpace: CGColorSpace? { CGColorSpaceCreateDeviceRGB() }
    public var alphaInfo: CGImageAlphaInfo { .last }

    public init(width: Int, height: Int, rgba: [UInt8]?, native: AnyObject? = nil) {
        (self.width, self.height, self.rgba, self.native) = (width, height, rgba, native)
    }
    /// Makes the pixels from an image that AppKit drew, when they are needed.
    nonisolated(unsafe) public static var readPixels: ((CGImage) -> [UInt8]?)?
    public var pixels: [UInt8]? { rgba ?? CGImage.readPixels?(self) }

    var flippedVertically: CGImage {
        guard let p = pixels else { return self }
        var out = [UInt8](repeating: 0, count: p.count)
        let row = width * 4
        for y in 0..<height { out[(height - 1 - y) * row ..< (height - y) * row] = p[y * row ..< (y + 1) * row] }
        return CGImage(width: width, height: height, rgba: out)
    }
    public func cropping(to rect: CGRect) -> CGImage? {
        guard let p = pixels else { return nil }
        let r = rect.integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard !r.isEmpty else { return nil }
        let (x0, y0, w, h) = (Int(r.minX), Int(r.minY), Int(r.width), Int(r.height))
        var out = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h { out[y * w * 4 ..< (y + 1) * w * 4] = p[((y0 + y) * width + x0) * 4 ..< ((y0 + y) * width + x0 + w) * 4] }
        return CGImage(width: w, height: h, rgba: out)
    }
}

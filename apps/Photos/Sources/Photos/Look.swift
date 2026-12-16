import Foundation
import LarkspurSystem
import LarkspurKit

/// Light and colours, each from -1 to 1.
struct Tone: Codable, Equatable {
    var light = 0.0, contrast = 0.0, highlights = 0.0, shadows = 0.0, colour = 0.0, warmth = 0.0, tint = 0.0
    /// Black becomes grey, from 0 to 1.
    var fade = 0.0
    static let keys: [(name: String, symbol: String, key: WritableKeyPath<Tone, Double>)] = [
        (tr("Light"), "light", \.light), (tr("Contrast"), "contrast", \.contrast), (tr("Highlights"), "highlights", \.highlights), (tr("Shadows"), "shadows", \.shadows),
        (tr("Color"), "colour", \.colour), (tr("Warmth"), "warmth", \.warmth), (tr("Tint"), "tint", \.tint)]
}

enum Filter: String, Codable, CaseIterable {
    case none, vivid, warm, cool, soft, faded, mono, silver, noir
    var title: String { switch self { case .none: tr("Original"); default: rawValue.prefix(1).uppercased() + rawValue.dropFirst() } }
    var tone: Tone {
        switch self {
        case .none: Tone()
        case .vivid: Tone(contrast: 0.28, shadows: 0.1, colour: 0.35)
        case .warm: Tone(light: 0.04, contrast: 0.1, colour: 0.12, warmth: 0.42, tint: 0.06)
        case .cool: Tone(contrast: 0.12, colour: 0.04, warmth: -0.4)
        case .soft: Tone(light: 0.12, contrast: -0.22, highlights: -0.1, shadows: 0.18, colour: -0.14, warmth: 0.08)
        case .faded: Tone(contrast: -0.12, colour: -0.28, warmth: 0.1, fade: 0.55)
        case .mono: Tone(colour: -1)
        case .silver: Tone(light: 0.1, contrast: -0.1, shadows: 0.2, colour: -1, fade: 0.25)
        case .noir: Tone(light: -0.1, contrast: 0.65, shadows: -0.2, colour: -1)
        }
    }
}

/// All that is changed about a photo. The original stays, so that everything can be changed again.
struct Look: Codable, Equatable {
    var tone = Tone(), filter = Filter.none
    /// To the right, after it was flipped.
    var quarters = 0, isFlipped = false
    /// Degrees by which it is made straight. It grows so that no corner is empty.
    var angle = 0.0
    /// What is left of it, as parts of its width and height, after it was turned.
    var x = 0.0, y = 0.0, width = 1.0, height = 1.0

    var isNothing: Bool { self == Look() }
    var orientation: Orientation { Orientation(quarters, flipped: isFlipped) }
    var isCut: Bool { x > 0.0005 || y > 0.0005 || width < 0.9995 || height < 0.9995 }
    /// The camera's pixels stay; only which side is up changes.
    var isOnlyTurned: Bool { tone == Tone() && filter == .none && angle == 0 && !isCut }
    var crop: Rect { get { Rect(x, y, width, height) } set { (x, y, width, height) = (newValue.x, newValue.y, newValue.width, newValue.height) } }

    /// Turns what is seen, with the part that is left of it.
    mutating func turn(_ o: Orientation) {
        var r = crop
        if o.isFlipped { r = Rect(1 - r.x - r.width, r.y, r.width, r.height); angle = -angle }
        for _ in 0..<o.quarters { r = Rect(1 - r.y - r.height, r.x, r.height, r.width) }
        crop = r
        let new = orientation.then(o)
        (quarters, isFlipped) = (new.quarters, new.isFlipped)
    }
    /// By how much a picture grows that is turned by the angle, to still fill its area.
    static func growth(_ w: Double, _ h: Double, _ degrees: Double) -> Double {
        let a = abs(degrees) * .pi / 180
        return max(cos(a) + sin(a) * h / w, cos(a) + sin(a) * w / h)
    }
}

/// Makes the pixels.
enum Render {
    static func make(_ from: Raster, _ look: Look, cuts: Bool = true) -> Raster {
        var r = from
        if look.orientation != .upright { r = r.turned(look.orientation) }
        if look.angle != 0 { r = straightened(r, look.angle, look.crop, cuts) }
        else if cuts, look.isCut {
            let w = Double(r.width), h = Double(r.height), x = Int((look.x * w).rounded()), y = Int((look.y * h).rounded())
            r = r.cropped(x: x, y: y, width: max(1, Int(((look.x + look.width) * w).rounded()) - x), height: max(1, Int(((look.y + look.height) * h).rounded()) - y)) ?? r
        }
        return coloured(r, [look.tone, look.filter.tone])
    }

    /// Turned around its middle, with each new pixel mixed from the four it lies between.
    private static func straightened(_ from: Raster, _ degrees: Double, _ crop: Rect, _ cuts: Bool) -> Raster {
        let w = Double(from.width), h = Double(from.height), grow = Look.growth(w, h, degrees), area = cuts ? crop : Rect(0, 0, 1, 1)
        // As many pixels as there are in that part of the picture.
        let scale = cuts ? 1 / grow : 1, outW = max(1, Int((area.width * w * scale).rounded())), outH = max(1, Int((area.height * h * scale).rounded()))
        let a = degrees * .pi / 180, (c, s) = (cos(a) / grow / scale, sin(a) / grow / scale)
        let (left, top) = ((area.x * w - w / 2) * scale, (area.y * h - h / 2) * scale)
        let (stride, pixels) = (from.width, from.pixels), (maxX, maxY) = (from.width - 1, from.height - 1)
        return Raster(width: outW, height: outH) { rows, out in
            for row in rows {
                let dy = top + Double(row) + 0.5, o = out + row * outW
                for column in 0..<outW {
                    let dx = left + Double(column) + 0.5
                    let sx = min(max(dx * c + dy * s + w / 2 - 0.5, 0), Double(maxX)), sy = min(max(dy * c - dx * s + h / 2 - 0.5, 0), Double(maxY))
                    let x0 = Int(sx), y0 = Int(sy), x1 = min(x0 + 1, maxX), y1 = min(y0 + 1, maxY), fx = UInt32((sx - Double(x0)) * 256), fy = UInt32((sy - Double(y0)) * 256)
                    let (p, q) = (mix(pixels[y0 * stride + x0], pixels[y0 * stride + x1], fx), mix(pixels[y1 * stride + x0], pixels[y1 * stride + x1], fx))
                    o[column] = mix(p, q, fy)
                }
            }
        }
    }
    /// `part` of 256 is from `b`.
    @inline(__always) private static func mix(_ a: UInt32, _ b: UInt32, _ part: UInt32) -> UInt32 {
        let rest = 256 - part
        let even = ((a & 0xff00ff) * rest + (b & 0xff00ff) * part + 0x800080) >> 8 & 0xff00ff
        let odd = ((a >> 8 & 0xff00ff) * rest + (b >> 8 & 0xff00ff) * part + 0x800080) & 0xff00ff00
        return even | odd
    }

    /// What becomes of a brightness from 0 to 1.
    static func curve(_ v: Double, _ t: Tone) -> Double {
        var v = min(max(v, 0), 1)
        if t.light != 0 { v = pow(v, exp2(-t.light)) }
        if t.shadows != 0 { v += t.shadows * 1.7 * v * pow(1 - v, 3) * (t.shadows < 0 ? 0.55 : 1) }
        if t.highlights != 0 { v += t.highlights * 1.7 * (1 - v) * pow(v, 3) * (t.highlights > 0 ? 0.55 : 1) }
        if t.contrast > 0 { let s = v * v * (3 - 2 * v); v += (s - v) * t.contrast * 1.2 } else if t.contrast < 0 { v = 0.5 + (v - 0.5) * (1 + t.contrast * 0.55) }
        if t.fade > 0 { v = t.fade * 0.2 + v * (1 - t.fade * 0.26) }
        return min(max(v, 0), 1)
    }
    static func coloured(_ from: Raster, _ tones: [Tone]) -> Raster {
        let tones = tones.filter { $0 != Tone() }
        guard !tones.isEmpty else { return from }
        // One table for red, green and blue each, from all tones after each other.
        func table(_ gain: (Tone) -> Double) -> [Float] {
            (0..<256).map { i in var v = Double(i) / 255; for t in tones { v = curve(min(1, v * gain(t)), t) }; return Float(v * 255) }
        }
        let red = table { (1 + 0.2 * $0.warmth) * (1 + 0.06 * $0.tint) }, green = table { (1 + 0.02 * $0.warmth) * (1 - 0.1 * $0.tint) }, blue = table { (1 - 0.2 * $0.warmth) * (1 + 0.06 * $0.tint) }
        let colour = Float(tones.reduce(1) { $0 * (1 + $1.colour) }), (w, pixels) = (from.width, from.pixels)
        return Raster(width: w, height: from.height) { rows, out in
            red.withUnsafeBufferPointer { red in green.withUnsafeBufferPointer { green in blue.withUnsafeBufferPointer { blue in
                for i in (rows.lowerBound * w)..<(rows.upperBound * w) {
                    let p = pixels[i], alpha = p >> 24
                    guard alpha > 0 else { out[i] = 0; continue }
                    var (r, g, b) = (Int(p >> 16 & 255), Int(p >> 8 & 255), Int(p & 255))
                    if alpha < 255 { let a = Int(alpha); (r, g, b) = (min(255, r * 255 / a), min(255, g * 255 / a), min(255, b * 255 / a)) }
                    var (x, y, z) = (red[r], green[g], blue[b])
                    if colour != 1 {
                        let grey = x * 0.2126 + y * 0.7152 + z * 0.0722
                        (x, y, z) = (grey + (x - grey) * colour, grey + (y - grey) * colour, grey + (z - grey) * colour)
                    }
                    @inline(__always) func whole(_ v: Float) -> UInt32 { UInt32(min(max(v + 0.5, 0), 255)) }
                    var (u, v, t) = (whole(x), whole(y), whole(z))
                    if alpha < 255 { (u, v, t) = (u * alpha / 255, v * alpha / 255, t * alpha / 255) }
                    out[i] = alpha << 24 | u << 16 | v << 8 | t
                }
            } } }
        }
    }

    /// What most people would change about it.
    static func better(_ r: Raster) -> Tone {
        var bins = [Int](repeating: 0, count: 256), all = 0, colourful = 0.0
        let step = max(1, r.width * r.height / 60_000)
        for i in stride(from: 0, to: r.width * r.height, by: step) {
            let p = r.pixels[i], (x, y, z) = (Int(p >> 16 & 255), Int(p >> 8 & 255), Int(p & 255))
            bins[(x * 54 + y * 183 + z * 19) >> 8] += 1
            colourful += Double(max(x, y, z) - min(x, y, z)) / 255
            all += 1
        }
        func level(_ part: Double) -> Double { var sum = 0; for (i, n) in bins.enumerated() { sum += n; if Double(sum) >= part * Double(all) { return Double(i) / 255 } }; return 1 }
        let (low, middle, high) = (level(0.01), min(max(level(0.5), 0.02), 0.98), level(0.99))
        var t = Tone()
        func rounded(_ v: Double) -> Double { (v * 100).rounded() / 100 }
        t.light = rounded(min(max(-log2(log(0.46) / log(middle)) * 0.55, -0.4), 0.55))
        t.contrast = rounded(min(max((0.92 - (high - low)) * 0.9, 0.04), 0.45))
        t.shadows = rounded(level(0.2) < 0.12 ? 0.22 : 0.06)
        t.highlights = rounded(level(0.9) > 0.93 ? -0.25 : 0)
        t.colour = rounded(colourful / Double(max(1, all)) < 0.02 ? 0 : min(max(0.3 - colourful / Double(all) * 0.8, 0), 0.22))
        return t
    }
}

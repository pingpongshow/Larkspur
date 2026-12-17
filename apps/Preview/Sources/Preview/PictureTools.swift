import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Tools › Adjust Color: light, colour and sharpness of a picture, as on the Mac.
struct ColorAdjustment: Equatable {
    var exposure = 0.0, contrast = 0.0, highlights = 0.0, shadows = 0.0, saturation = 0.0, temperature = 0.0, tint = 0.0, sepia = 0.0, sharpness = 0.0
    var isNeutral: Bool { self == ColorAdjustment() }

    /// The pixels are premultiplied BGRA, A in the highest byte.
    func applied(to source: Raster) -> Raster {
        let w = source.width, h = source.height, from = source.pixels, me = self
        let gain = pow(2, exposure), stretch = 1 + contrast, colourful = 1 + saturation
        return Raster(width: w, height: h) { rows, out in
            func channels(_ p: UInt32) -> (Double, Double, Double, Double) {
                let a = Double(p >> 24) / 255
                guard a > 0 else { return (0, 0, 0, 0) }
                return (Double(p >> 16 & 255) / 255 / a, Double(p >> 8 & 255) / 255 / a, Double(p & 255) / 255 / a, a)
            }
            for y in rows {
                for x in 0..<w {
                    let p = from[y * w + x]
                    var (r, g, b, a) = channels(p)
                    guard a > 0 else { out[y * w + x] = 0; continue }
                    if me.sharpness > 0, x > 0, y > 0, x < w - 1, y < h - 1 {
                        // Away from the mean of the neighbours: edges stand out.
                        var (sr, sg, sb) = (0.0, 0.0, 0.0)
                        for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1)] {
                            let n = channels(from[(y + dy) * w + x + dx])
                            (sr, sg, sb) = (sr + n.0, sg + n.1, sb + n.2)
                        }
                        let k = me.sharpness * 1.5
                        (r, g, b) = (r + k * (r - sr / 4), g + k * (g - sg / 4), b + k * (b - sb / 4))
                    }
                    (r, g, b) = (r * gain, g * gain, b * gain)
                    let light = 0.2126 * r + 0.7152 * g + 0.0722 * b
                    if me.shadows != 0 { let lift = me.shadows * 0.5 * pow(max(0, 1 - light), 3); (r, g, b) = (r + lift, g + lift, b + lift) }
                    if me.highlights != 0 { let lift = me.highlights * 0.5 * pow(max(0, min(1, light)), 3); (r, g, b) = (r + lift, g + lift, b + lift) }
                    (r, g, b) = ((r - 0.5) * stretch + 0.5, (g - 0.5) * stretch + 0.5, (b - 0.5) * stretch + 0.5)
                    let grey = 0.2126 * r + 0.7152 * g + 0.0722 * b
                    (r, g, b) = (grey + (r - grey) * colourful, grey + (g - grey) * colourful, grey + (b - grey) * colourful)
                    (r, b) = (r + me.temperature * 0.12, b - me.temperature * 0.12)
                    g -= me.tint * 0.1
                    if me.sepia > 0 {
                        let (sr, sg, sb) = (0.393 * r + 0.769 * g + 0.189 * b, 0.349 * r + 0.686 * g + 0.168 * b, 0.272 * r + 0.534 * g + 0.131 * b)
                        (r, g, b) = (r + (sr - r) * me.sepia, g + (sg - g) * me.sepia, b + (sb - b) * me.sepia)
                    }
                    func byte(_ v: Double) -> UInt32 { UInt32(max(0, min(1, v)) * a * 255 + 0.5) }
                    out[y * w + x] = p & 0xFF00_0000 | byte(r) << 16 | byte(g) << 8 | byte(b)
                }
            }
        }
    }
}

/// Tools › Instant Alpha: the area of about the same colour around a place, made transparent.
enum InstantAlpha {
    /// Which pixels belong to it: those reached from `seed` without crossing one that differs by more
    /// than `tolerance`, from 0 to 1.
    static func region(_ raster: Raster, seed: (x: Int, y: Int), tolerance: Double) -> [Bool] {
        let w = raster.width, h = raster.height, pixels = raster.pixels
        var inside = [Bool](repeating: false, count: w * h)
        guard (0..<w).contains(seed.x), (0..<h).contains(seed.y) else { return inside }
        func colour(_ p: UInt32) -> (Double, Double, Double, Double) {
            let a = Double(p >> 24) / 255
            guard a > 0 else { return (0, 0, 0, 0) }
            return (Double(p >> 16 & 255) / 255 / a, Double(p >> 8 & 255) / 255 / a, Double(p & 255) / 255 / a, a)
        }
        let target = colour(pixels[seed.y * w + seed.x]), limit = tolerance * tolerance * 3
        func near(_ i: Int) -> Bool {
            let c = colour(pixels[i]), (dr, dg, db, da) = (c.0 - target.0, c.1 - target.1, c.2 - target.2, c.3 - target.3)
            return dr * dr + dg * dg + db * db + da * da * 3 <= limit
        }
        // Line by line, which keeps the stack small.
        var stack = [(seed.x, seed.y)]
        while let (sx, y) = stack.popLast() {
            var x = sx
            guard !inside[y * w + x] else { continue }
            while x > 0, !inside[y * w + x - 1], near(y * w + x - 1) { x -= 1 }
            var above = false, below = false
            while x < w, !inside[y * w + x], near(y * w + x) {
                inside[y * w + x] = true
                if y > 0 { let i = (y - 1) * w + x, fits = !inside[i] && near(i); if fits, !above { stack.append((x, y - 1)) }; above = fits }
                if y < h - 1 { let i = (y + 1) * w + x, fits = !inside[i] && near(i); if fits, !below { stack.append((x, y + 1)) }; below = fits }
                x += 1
            }
        }
        return inside
    }
    static func cleared(_ raster: Raster, _ inside: [Bool]) -> Raster {
        let w = raster.width, from = raster.pixels
        return Raster(width: w, height: raster.height) { rows, out in
            for i in rows.lowerBound * w..<rows.upperBound * w { out[i] = inside[i] ? 0 : from[i] }
        }
    }
    /// The area, tinted, for showing it while it is chosen.
    static func tint(_ inside: [Bool], width: Int, height: Int) -> Image? {
        let raster = Raster(width: width, height: height) { rows, out in
            for i in rows.lowerBound * width..<rows.upperBound * width { out[i] = inside[i] ? 0x8C_8C_14_1E : 0 }
        }
        return raster.image
    }
}

extension PictureDocument {
    /// A smaller copy, quick enough to choose with while the mouse moves.
    func sample(most: Int) -> Raster? {
        guard let raster = shownRaster else { return nil }
        let fit = Double(most) / Double(max(raster.width, raster.height))
        return fit >= 1 ? raster : raster.scaled(to: max(1, Int(Double(raster.width) * fit)), max(1, Int(Double(raster.height) * fit)))
    }
    func instantAlpha(at p: Point, tolerance: Double) {
        withAllPixels { [weak self] raster in
            Application.shared.loop.inBackground({ () -> Raster in
                InstantAlpha.cleared(raster, InstantAlpha.region(raster, seed: (Int(p.x), Int(p.y)), tolerance: tolerance))
            }) { self?.replaceKeepingDrawn(tr("Instant Alpha", context: "undo"), with: $0) }
        }
    }
}

/// The panel of Adjust Color. What it does shows at once; it becomes one step that can be undone when
/// the panel is closed.
final class AdjustColorPanel {
    private static var open: AdjustColorPanel?
    private let window: Window, picture: PictureDocument
    private var now = ColorAdjustment() { didSet { if now != oldValue { picture.preview(now) } } }
    private var sliders: [(Slider, WritableKeyPath<ColorAdjustment, Double>)] = []
    static func show(_ picture: PictureDocument) {
        if let open, open.picture === picture { return open.window.activate() }
        open?.window.close()
        open = AdjustColorPanel(picture)
        open!.window.activate()
    }
    static func closeIfFor(_ picture: PictureDocument) { if let open, open.picture === picture { open.window.close() } }
    private init(_ picture: PictureDocument) {
        self.picture = picture
        window = Window(title: tr("Adjust Color"), size: Size(330, 500), minimumSize: Size(300, 500), kind: .panel)
        let all: [(String, WritableKeyPath<ColorAdjustment, Double>, ClosedRange<Double>)] = [
            (tr("Exposure"), \.exposure, -2...2), (tr("Contrast"), \.contrast, -1...1), (tr("Highlights"), \.highlights, -1...1), (tr("Shadows"), \.shadows, -1...1),
            (tr("Saturation"), \.saturation, -1...1), (tr("Temperature"), \.temperature, -1...1), (tr("Tint"), \.tint, -1...1), (tr("Sepia"), \.sepia, 0...1), (tr("Sharpness"), \.sharpness, 0...1),
        ]
        var rows: [View] = []
        for (name, path, range) in all {
            let slider = Slider(0, in: range)
            slider.accessibilityLabel = name
            slider.origin = range.contains(0) && range.lowerBound < 0 ? 0 : nil
            sliders.append((slider, path))
            rows.append(Row(name, Sized(slider, Size(170, 24))))
        }
        let reset = Button(tr("Reset All")) {}, done = Button(tr("Done"), style: .prominent) {}
        window.content.addSubview(Filling(Stack(.vertical, spacing: 12, insets: Insets(top: 14, left: 16, bottom: 16, right: 16), alignment: .fill, [
            Card(rows), Stack(.horizontal, spacing: 8, [reset, Spacer(), done]),
        ])))
        for (slider, path) in sliders { slider.onChange = { [unowned self] value in now[keyPath: path] = value } }
        reset.action = { [unowned self] in for (slider, _) in sliders { slider.set(0) }; now = ColorAdjustment() }
        done.action = { [unowned self] in window.close() }
        done.isDefault = true
        window.onClose = { [unowned self] in
            picture.commit(now)
            if Self.open === self { Self.open = nil }
        }
    }
}

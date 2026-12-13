import Foundation
@_spi(Shell) import LarkspurKit

/// Drawings of our own, each on a square of 100 by 100.
enum Artwork {
    /// Where an icon's body lies in its square. The rest is room for its shadow.
    static let body = Rect(8, 7, 84, 84)
    static let radius = 19.0

    private static let folderBack = Shape("M8 27 A7 7 0 0 1 15 20 H36 C39 20 40.5 21 42.5 23.5 L45.5 27 H85 A7 7 0 0 1 92 34 V76 A7 7 0 0 1 85 83 H15 A7 7 0 0 1 8 76 Z")
    private static let folderFront = Shape("M8 40 A6 6 0 0 1 14 34 H86 A6 6 0 0 1 92 40 V76 A7 7 0 0 1 85 83 H15 A7 7 0 0 1 8 76 Z")
    private static let page = Shape("M22 14 A6 6 0 0 1 28 8 H58 L78 28 V86 A6 6 0 0 1 72 92 H28 A6 6 0 0 1 22 86 Z")
    private static let corner = Shape("M58 8 L78 28 H64 A6 6 0 0 1 58 22 Z")
    private static let can = Shape("M20 24 H80 L74.6 85 A8 8 0 0 1 66.6 92 H33.4 A8 8 0 0 1 25.4 85 Z")
    private static let rim = Shape("M18 24 A32 6 0 0 1 82 24 A32 6 0 0 1 18 24 Z")
    private static let inside = Shape("M22.5 24 A27.5 4.2 0 0 1 77.5 24 A27.5 4.2 0 0 1 22.5 24 Z")
    private static let ribs = Shape("M33 33 L36.5 84 M44.5 34 L45.8 86 M55.5 34 L54.2 86 M67 33 L63.5 84")
    private static let paperA = Shape("M30 25 L33 12 L41 15 L47 8 L54 13 L60 24 Z")
    private static let paperB = Shape("M46 25 L52 14 L61 11 L70 16 L71 24 Z")

    static func folder(_ canvas: Canvas) {
        canvas.shadow(Rect(10, 36, 80, 48), radius: 7, blur: 7, Color(0, 0, 0, 0.22))
        canvas.fill(folderBack, from: Color(hex: 0x3E8FD6), to: Color(hex: 0x2F78BF))
        canvas.fill(folderFront, from: Color(hex: 0x7CC0F3), to: Color(hex: 0x4FA0E4))
        canvas.fill(Rect(12, 34, 76, 1), Color(1, 1, 1, 0.45))
    }

    /// A sheet of paper with the ending of the file's name.
    static func document(_ canvas: Canvas, _ ending: String) {
        canvas.shadow(Rect(23, 11, 54, 82), radius: 6, blur: 7, Color(0, 0, 0, 0.28))
        canvas.fill(page, from: Color(hex: 0xFFFFFF), to: Color(hex: 0xF0F1F4))
        canvas.fill(corner, from: Color(hex: 0xD5D8DE), to: Color(hex: 0xE9EBEF))
        canvas.stroke(page, width: 0.7, Color(0, 0, 0, 0.16))
        guard !ending.isEmpty, ending.count <= 6 else { return }
        let text = TextLayout(ending.uppercased(), font: Font(size: ending.count > 4 ? 12 : 15, weight: 700), color: Color(hex: 0x8A909C),
                              alignment: .center, maxWidth: 56)
        canvas.draw(text, at: Point(22, 78 - text.height / 2 - 4))
    }

    static func trash(_ canvas: Canvas, isFull: Bool) {
        canvas.shadow(Rect(26, 76, 48, 16), radius: 8, blur: 8, Color(0, 0, 0, 0.3))
        canvas.fill(can, from: Color(hex: 0xF2F4F7, 0.92), to: Color(hex: 0xC3C9D2, 0.94))
        canvas.stroke(ribs, width: 2.4, Color(hex: 0x8C95A3, 0.38))
        canvas.fill(rim, from: Color(hex: 0xFDFDFE), to: Color(hex: 0xD3D8E0))
        canvas.fill(inside, from: Color(hex: 0x6C7583), to: Color(hex: 0x98A1AE))
        if isFull {
            canvas.fill(paperB, from: Color(hex: 0xE4E7EC), to: Color(hex: 0xC9CED6))
            canvas.fill(paperA, from: Color(hex: 0xFFFFFF), to: Color(hex: 0xDDE1E7))
            canvas.stroke(paperA, width: 0.6, Color(0, 0, 0, 0.14))
        }
        canvas.stroke(rim, width: 0.8, Color(0, 0, 0, 0.12))
    }

    /// The common shape of app icons.
    static func tile(_ canvas: Canvas, from top: Color, to bottom: Color) {
        canvas.shadow(body.offsetBy(0, 1.5), radius: radius, blur: 5, Color(0, 0, 0, 0.3))
        canvas.fill(body, radius: radius, from: top, to: bottom)
    }
    static func tileEdge(_ canvas: Canvas) { canvas.stroke(body, radius: radius, width: 0.8, Color(0, 0, 0, 0.10)) }

    /// For an app that has no icon: its first letter, in a colour of its own.
    static func letter(_ canvas: Canvas, _ name: String) {
        let colors: [(UInt32, UInt32)] = [(0x6EA8FF, 0x2F66DB), (0xFF9A76, 0xE2543B), (0x7FD8A4, 0x2E9E66), (0xC79BFF, 0x7E4BD0),
                                          (0xFFC861, 0xE08A1E), (0x74D4E6, 0x2389A8), (0xFF9CC2, 0xD3487F), (0xA7B1C2, 0x5E6A7E)]
        // The same on every computer, unlike Swift's own hash.
        let hash = name.unicodeScalars.reduce(UInt32(5381)) { $0 &* 33 &+ $1.value }
        let (top, bottom) = colors[Int(hash % UInt32(colors.count))]
        tile(canvas, from: Color(hex: top), to: Color(hex: bottom))
        let text = TextLayout(name.first.map { String($0).uppercased() } ?? "?", font: Font(size: 48, weight: 600), color: Color(1, 1, 1), alignment: .center, maxWidth: 84)
        canvas.draw(text, at: Point(8, 49 - text.height / 2))
    }
}

/// Makes the pictures of apps and files, in the background.
final class Icons {
    static let shared = Icons()
    enum Subject: Hashable {
        case app(id: String, icon: String, name: String)
        case folder, trash(isFull: Bool)
        case file(path: String, isFolder: Bool, changed: Double)
    }
    private struct Key: Hashable { var subject: Subject, pixels: Int }
    private var known: [Key: Image] = [:], order: [Key] = []
    private var waiting: [Key: [(Image) -> Void]] = [:]

    /// The picture if it is ready. Otherwise the latest one of another size, or
    /// nil, and `ready` runs once it is.
    func image(_ subject: Subject, pixels: Int, ready: @escaping (Image) -> Void) -> Image? {
        let key = Key(subject: subject, pixels: pixels)
        if let image = known[key] { return image }
        if waiting[key]?.append(ready) == nil {
            waiting[key] = [ready]
            let theme = IconTheme.shared
            Application.shared.loop.inBackground({ Self.make(subject, pixels, theme) }) { [self] image in
                let waiters = waiting.removeValue(forKey: key) ?? []
                guard let image else { return }
                known[key] = image
                order.append(key)
                if order.count > 400 { known[order.removeFirst()] = nil }
                for waiter in waiters { waiter(image) }
            }
        }
        return order.last { $0.subject == subject }.flatMap { known[$0] }
    }

    private static func make(_ subject: Subject, _ pixels: Int, _ theme: IconTheme) -> Image? {
        func drawn(_ draw: (Canvas) -> Void) -> Image? { Image(width: pixels, height: pixels, scale: Double(pixels) / 100, draw) }
        switch subject {
        case .app(_, let icon, let name):
            guard let path = lock.withLock({ theme.find(icon, pixels: pixels) }), let image = Image(path: path, fitting: pixels, pixels) else {
                return drawn { Artwork.letter($0, name) }
            }
            return drawn { framed($0, image) }
        case .folder: return drawn(Artwork.folder)
        case .trash(let isFull): return drawn { Artwork.trash($0, isFull: isFull) }
        case .file(let path, let isFolder, _):
            if isFolder { return drawn(Artwork.folder) }
            let ending = URL(fileURLWithPath: path).pathExtension.lowercased()
            if ending == "desktop", let entry = (try? String(contentsOfFile: path, encoding: .utf8)).flatMap({ DesktopEntry.parse($0, id: "") }) {
                return make(.app(id: "", icon: entry.icon, name: entry.name), pixels, theme)
            }
            if Thumbnail.endings.contains(ending), let picture = Thumbnail.make(path, pixels: pixels) {
                return drawn { canvas in
                    let fit = 84 / Double(max(picture.width, picture.height)), (w, h) = (Double(picture.width) * fit, Double(picture.height) * fit)
                    let r = Rect((100 - w) / 2, (100 - h) / 2, w, h)
                    canvas.shadow(r.offsetBy(0, 1.5), radius: 3, blur: 6, Color(0, 0, 0, 0.35))
                    canvas.draw(picture, in: r, radius: 3)
                    canvas.stroke(r, radius: 3, width: 0.6, Color(1, 1, 1, 0.5))
                }
            }
            return drawn { Artwork.document($0, ending) }
        }
    }
    private static let lock = NSLock()

    /// Icons of Linux apps come in all shapes. One that fills a rounded square
    /// is made as large as ours; any other one is put on a tile, so that a row
    /// of them looks even.
    private static func framed(_ canvas: Canvas, _ image: Image) {
        let side = 64
        let fit = Double(side) / Double(max(image.width, image.height))
        let (w, h) = (Double(image.width) * fit, Double(image.height) * fit)
        let pixels = Image.render(width: side, height: side) { $0.draw(image, in: Rect((Double(side) - w) / 2, (Double(side) - h) / 2, w, h)) } ?? []
        let shape = IconShape(pixels, side: side)
        let s = 100 / Double(side), all = Rect((100 - w * s) / 2, (100 - h * s) / 2, w * s, h * s)
        guard let frame = shape.frame else { return Artwork.letter(canvas, "?") }
        // The part that is not empty, in the picture's own place.
        let seen = Rect(frame.x * s, frame.y * s, frame.width * s, frame.height * s)
        func place(in target: Rect) -> Rect {
            let grow = min(target.width / seen.width, target.height / seen.height)
            let (x, y) = (target.x + target.width / 2, target.y + target.height / 2)
            return Rect(x - (seen.x + seen.width / 2 - all.x) * grow, y - (seen.y + seen.height / 2 - all.y) * grow, all.width * grow, all.height * grow)
        }
        if shape.isTile {
            canvas.shadow(Artwork.body.offsetBy(0, 1.5), radius: Artwork.radius, blur: 5, Color(0, 0, 0, 0.3))
            canvas.clipped(to: Artwork.body, radius: Artwork.radius) { canvas.draw(image, in: place(in: Artwork.body.insetBy(-0.6))) }
        } else {
            // Dark pictures need a light tile, and the few white ones a dark one.
            let isLight = shape.brightness > 0.86
            Artwork.tile(canvas, from: Color(hex: isLight ? 0x5A6272 : 0xFFFFFF), to: Color(hex: isLight ? 0x343A46 : 0xE9EBF0))
            canvas.draw(image, in: place(in: Artwork.body.insetBy(11)))
            Artwork.tileEdge(canvas)
        }
    }
}

/// What shape the visible part of an icon has.
struct IconShape {
    /// The smallest rectangle around it; nil if there is nothing to see.
    private(set) var frame: Rect?
    /// It fills a rounded square.
    private(set) var isTile = false
    /// From 0, black, to 1, white.
    private(set) var brightness = 0.0

    /// `pixels` are premultiplied BGRA.
    init(_ pixels: [UInt32], side: Int) {
        guard pixels.count == side * side else { return }
        var left = side, top = side, right = -1, bottom = -1, light = 0.0, weight = 0.0
        for y in 0..<side {
            for x in 0..<side {
                let p = pixels[y * side + x], alpha = Double(p >> 24) / 255
                guard alpha > 0.35 else { continue } // Without shadows.
                (left, top, right, bottom) = (min(left, x), min(top, y), max(right, x), max(bottom, y))
                light += (Double(p >> 16 & 255) * 0.299 + Double(p >> 8 & 255) * 0.587 + Double(p & 255) * 0.114) / 255
                weight += alpha
            }
        }
        guard right >= left, bottom >= top else { return }
        let (w, h) = (right - left + 1, bottom - top + 1)
        frame = Rect(Double(left), Double(top), Double(w), Double(h))
        brightness = weight > 0 ? light / weight : 0
        guard abs(w - h) * 12 <= max(w, h), w * 2 > side else { return }
        // The middle of each edge is there, and so is what our own corners keep.
        var inside = 0, filled = 0
        let r = Double(w) * Artwork.radius / Artwork.body.width * 1.25
        for y in 0..<h {
            for x in 0..<w {
                let dx = max(r - Double(x) - 0.5, Double(x) + 0.5 - (Double(w) - r), 0), dy = max(r - Double(y) - 0.5, Double(y) + 0.5 - (Double(h) - r), 0)
                guard dx * dx + dy * dy < (r - 1) * (r - 1) || dx == 0 || dy == 0 else { continue }
                inside += 1
                if pixels[(top + y) * side + left + x] >> 24 > 230 { filled += 1 }
            }
        }
        isTile = Double(filled) > Double(inside) * 0.97
    }
}

extension RunningApp {
    /// For its icon.
    var subject: Icons.Subject {
        let entry = DesktopEntry.find(id)
        return .app(id: entry?.id ?? id, icon: entry?.icon ?? id, name: name)
    }
}

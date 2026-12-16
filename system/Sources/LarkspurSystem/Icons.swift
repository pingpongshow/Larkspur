import Foundation
@_spi(Shell) import LarkspurKit

/// What is drawn around icons, or instead of one, on a square of 100 by 100. The
/// icons themselves are in `artwork`.
public enum Artwork {
    /// Where an icon's body lies in its square. The rest is room for its shadow.
    public static let body = Rect(8, 7, 84, 84)
    public static let radius = 19.0

    /// The common shape of app icons.
    public static func tile(_ canvas: Canvas, from top: Color, to bottom: Color) {
        canvas.shadow(body.offsetBy(0, 1.5), radius: radius, blur: 5, Color(0, 0, 0, 0.3))
        canvas.fill(body, radius: radius, from: top, to: bottom)
    }
    public static func tileEdge(_ canvas: Canvas) { canvas.stroke(body, radius: radius, width: 0.8, Color(0, 0, 0, 0.10)) }

    /// For an app that has no icon: its first letter, in a colour of its own.
    public static func letter(_ canvas: Canvas, _ name: String) {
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
public final class Icons {
    public static let shared = Icons()
    public enum Subject: Hashable {
        case app(id: String, icon: String, name: String)
        case folder, trash(isFull: Bool), disk, innerDisk, server
        case file(path: String, isFolder: Bool, changed: Double)
        /// One with a colour, an emoji or a symbol of its own.
        case dressedFolder(path: String, look: FolderLook)
    }
    private struct Key: Hashable { var subject: Subject, pixels: Int, date: [String] }
    /// The calendar's icon shows which day it is.
    public static func isDated(_ subject: Subject) -> Bool { if case .app(_, "org.larkspur.Calendar", _) = subject { true } else { false } }
    private var date: [String] = []
    private let days = Observers()
    /// `action` runs when a new day begins, after which a dated icon looks different.
    public func observeDay(_ action: @escaping () -> Void) -> Observation { days.add(action) }
    /// Looks whether it is another day, or written in another way.
    public func checkDay() {
        let new = Self.today()
        guard new != date else { return }
        date = new
        days.tell()
    }
    private static func today() -> [String] { let now = Date(); return [DateWords.text(now, "ccc"), DateWords.text(now, "d")] }
    private var known: [Key: Image] = [:], order: [Key] = []
    private var waiting: [Key: [(Image) -> Void]] = [:]

    /// The picture if it is ready. Otherwise the latest one of another size, or
    /// nil, and `ready` runs once it is.
    public func image(_ subject: Subject, pixels: Int, ready: @escaping (Image) -> Void) -> Image? {
        let isDated = Self.isDated(subject)
        if isDated { date = Self.today() }
        let key = Key(subject: subject, pixels: pixels, date: isDated ? date : [])
        if let image = known[key] { return image }
        if waiting[key]?.append(ready) == nil {
            waiting[key] = [ready]
            let theme = IconTheme.shared
            Application.shared.loop.inBackground({ Self.make(subject, pixels, theme, key.date) }) { [self] image in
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

    private static func make(_ subject: Subject, _ pixels: Int, _ theme: IconTheme, _ date: [String] = []) -> Image? {
        func drawn(_ draw: (Canvas) -> Void) -> Image? { Image(width: pixels, height: pixels, scale: Double(pixels) / 100, draw) }
        func own(_ names: [String]) -> Image? {
            lock.withLock { theme.findOwn(names) }.flatMap { Image(path: $0, fitting: pixels, pixels) }
        }
        switch subject {
        case .app(_, let icon, let name):
            if date.count == 2, let page = own([icon + "-page"]) {
                return drawn { canvas in
                    canvas.draw(page, in: Rect(0, 0, 100, 100))
                    let day = TextLayout(date[0].uppercased(), font: Font(size: 15, weight: 700), color: Color(1, 1, 1), alignment: .center, maxWidth: 84)
                    let number = TextLayout(date[1], font: Font(size: 47, weight: 500), color: Color(hex: 0x2E3340), alignment: .center, maxWidth: 84)
                    canvas.draw(day, at: Point(8, 20 - day.height / 2))
                    canvas.draw(number, at: Point(8, 61 - number.height / 2))
                }
            }
            // Ours need nothing added.
            if let image = own([icon]) { return image }
            guard let path = lock.withLock({ theme.find(icon, pixels: pixels) }), let image = Image(path: path, fitting: pixels, pixels) else {
                return drawn { Artwork.letter($0, name) }
            }
            return drawn { framed($0, image) }
        case .folder: return own(["folder"])
        case .disk: return own(["drive-removable-media", "drive-harddisk"])
        case .innerDisk: return own(["drive-harddisk"])
        case .server: return own(["folder-remote", "network-server", "drive-harddisk"])
        case .trash(let isFull): return own([isFull ? "user-trash-full" : "user-trash"])
        case .dressedFolder(let path, let look):
            // What is put on it takes the place of a folder's own sign.
            let hasSign = look.emoji != nil || look.symbol != nil
            guard let plain = own(hasSign ? ["folder"] : FileKinds.icons(forFolder: path)) else { return nil }
            let color = look.color.flatMap(FolderLook.color)
            let folder = color.flatMap { FolderLook.recolor(plain, to: $0) } ?? plain
            guard hasSign else { return folder }
            return drawn { canvas in
                canvas.draw(folder, in: Rect(0, 0, 100, 100))
                if let emoji = look.emoji {
                    let text = TextLayout(emoji, font: Font(size: 32), color: Color(0, 0, 0), alignment: .center, maxWidth: 100)
                    canvas.draw(text, at: Point(0, 58.5 - text.height / 2))
                } else if let name = look.symbol, let symbol = FolderLook.symbols[name] {
                    // Pressed into the front, as the signs of the folders of the system are.
                    let ink = (color ?? Color(hex: 0x2F76C4)).mixed(with: Color(0, 0, 0), color == nil ? 0 : 0.3)
                    let r = Rect(35, 43.5, 30, 30)
                    canvas.draw(symbol, in: r.offsetBy(0, 0.9), size: 30, weight: 2.2, Color(1, 1, 1, 0.45))
                    canvas.draw(symbol, in: r, size: 30, weight: 2.2, ink.opacity(0.7))
                }
            }
        case .file(let path, let isFolder, _):
            if isFolder { return own(FileKinds.icons(forFolder: path)) }
            let name = URL(fileURLWithPath: path).lastPathComponent, ending = URL(fileURLWithPath: path).pathExtension.lowercased()
            if ending == "app", AppBundle.isBundle(path) {
                let app = AppBundle(path)
                return make(.app(id: "", icon: app?.icon ?? "", name: app?.name ?? name), pixels, theme)
            }
            if ending == "desktop", let entry = (try? String(contentsOfFile: path, encoding: .utf8)).flatMap({ DesktopEntry.parse($0, id: "") }) {
                return make(.app(id: "", icon: entry.icon, name: entry.name), pixels, theme)
            }
            if Thumbnail.canDraw(ending), let picture = ThumbnailStore.picture(of: path, pixels: pixels, make: { Thumbnail.make(path, pixels: $0) }) {
                return drawn { canvas in
                    let fit = 84 / Double(max(picture.width, picture.height)), (w, h) = (Double(picture.width) * fit, Double(picture.height) * fit)
                    let r = Rect((100 - w) / 2, (100 - h) / 2, w, h)
                    canvas.shadow(r.offsetBy(0, 1.5), radius: 3, blur: 6, Color(0, 0, 0, 0.35))
                    canvas.draw(picture, in: r, radius: 3)
                    canvas.stroke(r, radius: 3, width: 0.6, Color(1, 1, 1, 0.5))
                }
            }
            guard let page = own(FileKinds.shared.icons(forFileNamed: name)) else { return nil }
            guard pixels >= 40, ending != "pdf", (1...6).contains(ending.count) else { return page }
            return drawn { canvas in
                canvas.draw(page, in: Rect(0, 0, 100, 100))
                let text = TextLayout(ending.uppercased(), font: Font(size: ending.count > 4 ? 8 : 10, weight: 700), color: Color(hex: 0x8A92A3), alignment: .center, maxWidth: 54)
                canvas.draw(text, at: Point(23, 84.5 - text.height / 2))
            }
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
public struct IconShape {
    /// The smallest rectangle around it; nil if there is nothing to see.
    public private(set) var frame: Rect?
    /// It fills a rounded square.
    public private(set) var isTile = false
    /// From 0, black, to 1, white.
    public private(set) var brightness = 0.0

    /// `pixels` are premultiplied BGRA.
    public init(_ pixels: [UInt32], side: Int) {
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

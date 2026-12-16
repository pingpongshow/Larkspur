import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Something drawn onto a picture. It can be moved until the picture is cut or turned.
struct Drawn: Equatable {
    enum Kind: CaseIterable { case pen, line, arrow, box, oval, text }
    var kind: Kind, points: [Point], color: Color, width: Double, text = ""

    /// In pixels of the picture.
    var bounds: Rect {
        if kind == .text { let layout = layout; return Rect(points[0].x, points[0].y, layout.width, layout.height) }
        let x = points.map(\.x), y = points.map(\.y)
        return Rect(x.min()!, y.min()!, x.max()! - x.min()!, y.max()! - y.min()!)
    }
    private var layout: TextLayout { TextLayout(text, font: Font(size: width * 6, weight: 600), color: color, alignment: .left) }
    func moved(_ dx: Double, _ dy: Double) -> Drawn { var new = self; new.points = points.map { Point($0.x + dx, $0.y + dy) }; return new }
    func draw(_ canvas: Canvas) {
        func n(_ v: Double) -> String { String(format: "%.2f", locale: nil, v) }
        func path(_ points: [Point]) -> String { points.enumerated().map { ($0 == 0 ? "M" : "L") + n($1.x) + " " + n($1.y) }.joined(separator: " ") }
        let r = bounds
        switch kind {
        case .pen:
            guard points.count > 2 else { return canvas.stroke(Shape(path(points.count == 1 ? [points[0], Point(points[0].x + 0.01, points[0].y)] : points)), width: width, color) }
            // Through the middles of the lines between the points, which leaves no corners.
            var d = "M\(n(points[0].x)) \(n(points[0].y))"
            for (a, b) in zip(points.dropFirst(), points.dropFirst(2)) { d += " Q\(n(a.x)) \(n(a.y)) \(n((a.x + b.x) / 2)) \(n((a.y + b.y) / 2))" }
            canvas.stroke(Shape(d + " L\(n(points.last!.x)) \(n(points.last!.y))"), width: width, color)
        case .line: canvas.stroke(Shape(path(points)), width: width, color)
        case .arrow:
            let (a, b) = (points[0], points[1]), length = max(0.01, hypot(b.x - a.x, b.y - a.y)), ux = (b.x - a.x) / length, uy = (b.y - a.y) / length
            let head = min(length, width * 4.5), wide = head * 0.45, base = Point(b.x - ux * head, b.y - uy * head)
            canvas.stroke(Shape(path([a, Point(b.x - ux * head * 0.8, b.y - uy * head * 0.8)])), width: width, color)
            canvas.fill(Shape(path([b, Point(base.x - uy * wide, base.y + ux * wide), Point(base.x + uy * wide, base.y - ux * wide)]) + " Z"), color)
        case .box: canvas.stroke(Shape("M\(n(r.x)) \(n(r.y)) H\(n(r.x + r.width)) V\(n(r.y + r.height)) H\(n(r.x)) Z"), width: width, color)
        case .oval:
            let (rx, ry) = (r.width / 2, r.height / 2)
            canvas.stroke(Shape("M\(n(r.x)) \(n(r.y + ry)) A\(n(rx)) \(n(ry)) 0 1 1 \(n(r.x + r.width)) \(n(r.y + ry)) A\(n(rx)) \(n(ry)) 0 1 1 \(n(r.x)) \(n(r.y + ry)) Z"), width: width, color)
        case .text: canvas.draw(layout, at: points[0])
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
        case .text: return r.insetBy(-reach).contains(p)
        case .box: return r.insetBy(-near).contains(p) && !(r.width > near * 2 && r.height > near * 2 && r.insetBy(near).contains(p))
        case .oval:
            let (rx, ry) = (max(0.5, r.width / 2), max(0.5, r.height / 2)), d = hypot((p.x - r.x - rx) / rx, (p.y - r.y - ry) / ry)
            return abs(d - 1) * min(rx, ry) <= near
        }
    }
}

final class PictureDocument: Document {
    /// What it is like after each change. The pixels are shared, not copied.
    private struct State {
        /// All pixels; for a large picture only once they are needed.
        var raster: Raster?
        /// Those that are shown when it does not need more, and the same for drawing.
        var small: Raster, image: Image
        var width: Int, height: Int
        /// Since it was in the file, as long as nothing else was done to it.
        var orientation = Orientation.upright, isPainted = false
        var drawn: [Drawn] = []
    }
    private static let most = 4096
    private var now: State { didSet { if now.raster !== oldValue.raster { levels = [:] } } }
    let frames: [Image], milliseconds: [Int], isDrawing: Bool
    private var levels: [Int: Raster] = [:], isLoading = false
    private let queue = DispatchQueue(label: "picture", qos: .userInitiated)
    private(set) var frame = 0

    static func open(_ path: String, _ done: @escaping (PictureDocument?, PictureFile.Failure) -> Void) {
        Application.shared.loop.inBackground({ () -> Result<(PictureFile.Found, [Image]), PictureFile.Failure> in
            PictureFile.read(path, fitting: most, most).flatMap { found in
                let images = found.frames.compactMap(\.image)
                return images.count == found.frames.count ? .success((found, images)) : .failure(.unknown)
            }
        }) { answer in
            switch answer {
            case .success(let (found, images)): done(PictureDocument(path, found, images), .unknown)
            case .failure(let why): done(nil, why)
            }
        }
    }
    private init(_ path: String, _ found: PictureFile.Found, _ images: [Image]) {
        let first = found.frames[0], isAll = first.width == found.width && first.height == found.height
        now = State(raster: isAll ? first : nil, small: first, image: images[0], width: found.width, height: found.height)
        (frames, milliseconds, isDrawing) = (images, found.milliseconds, found.isDrawing)
        super.init(path)
    }

    // MARK: Showing it

    override var count: Int { 1 }
    var width: Int { now.width }
    var height: Int { now.height }
    var drawn: [Drawn] { now.drawn }
    override func extent(_ i: Int) -> Size { Size(Double(now.width), Double(now.height)) }
    /// One pixel of the picture is one of the screen. A drawing has the size it says.
    override func unit(_ pixelScale: Double) -> Double { isDrawing ? 1 : 1 / pixelScale }
    override func small(_ i: Int) -> Image? { frames.count > 1 ? frames[frame] : now.image }
    override func partScale(_ i: Int, wanted: Double) -> Double? {
        guard !isDrawing, frames.count == 1, now.small.width < now.width, Double(now.small.width) < Double(now.width) * wanted else { return nil }
        guard now.raster != nil else { load(); return nil }
        var scale = 1.0
        while scale / 2 >= wanted, scale > 1 / 64 { scale /= 2 }
        return scale
    }
    override func part(_ i: Int, scale: Double, x: Int, y: Int, width: Int, height: Int, isWanted: @escaping () -> Bool, _ done: @escaping (Image?) -> Void) {
        guard let raster = now.raster else { return done(nil) }
        let level = Int(-log2(scale).rounded()), known = levels
        queue.async { [weak self] in
            var (from, at) = (raster, level)
            while at > 0 { if let found = known[at] { from = found; break }; at -= 1 }
            var made: [Int: Raster] = [:]
            while at < level { from = from.halved; at += 1; made[at] = from }
            let image = from.image(x: x, y: y, width: width, height: height)
            Application.shared.loop.post {
                if let self, self.now.raster === raster { self.levels.merge(made) { $1 } }
                done(image)
            }
        }
    }
    /// Reads all pixels of a large picture.
    private func load() {
        guard !isLoading, now.raster == nil else { return }
        isLoading = true
        Application.shared.loop.inBackground({ [path] in (try? PictureFile.read(path).get())?.frames.first }) { [weak self] found in
            guard let self else { return }
            isLoading = false
            // The file may be another one by now; then this one is replaced soon.
            let turned = found.map { $0.turned(self.now.orientation) }
            if let turned, turned.width == now.width, turned.height == now.height { now.raster = turned }
            for next in waiting { next() }
            waiting = []
            onLook(nil)
        }
    }
    private var waiting: [() -> Void] = []
    /// Runs `action` once all pixels are there.
    private func withPixels(_ action: @escaping (Raster) -> Void) {
        if let raster = now.raster { return action(raster) }
        waiting.append { [weak self] in if let raster = self?.now.raster { action(raster) } else { Sound.alert() } }
        load()
    }
    /// Shows the next frame, and says for how long.
    func step() -> Double? {
        guard frames.count > 1 else { return nil }
        frame = (frame + 1) % frames.count
        onLook(nil)
        return wait
    }
    var wait: Double? {
        guard frames.count > 1, milliseconds.indices.contains(frame) else { return nil }
        let time = milliseconds[frame]
        // Very short times were never meant seriously; every browser does this too.
        return time == 0 && frame == frames.count - 1 ? nil : time < 20 ? 0.1 : Double(time) / 1000
    }

    // MARK: Changing it

    override var canEdit: Bool { frames.count == 1 && !isDrawing }
    private func set(_ new: State) { now = new; onPages(); onLook(nil) }
    private func change(_ title: String, to new: State) {
        let old = now
        set(new)
        did(title, undo: { [weak self] in self?.set(old) }, redo: { [weak self] in self?.set(new) })
        // Those that were taken back are gone.
        memory = Array(memory.prefix(stepCount - 1)) + [old.raster.map { $0 === new.raster ? 0 : $0.bytes } ?? 0]
        // Many steps with a large picture would fill the computer.
        while memory.reduce(0, +) > 1_500_000_000, memory.count > 1 { forget(1); memory.removeFirst() }
    }
    private var memory: [Int] = []
    private func replace(_ title: String, with raster: Raster) {
        guard let small = Self.small(raster), let image = small.image else { return Sound.alert() }
        change(title, to: State(raster: raster, small: small, image: image, width: raster.width, height: raster.height, isPainted: true))
    }
    private static func small(_ raster: Raster) -> Raster? {
        let fit = Double(most) / Double(max(raster.width, raster.height))
        return fit >= 1 ? raster : raster.scaled(to: max(1, Int((Double(raster.width) * fit).rounded())), max(1, Int((Double(raster.height) * fit).rounded())))
    }
    /// With what was drawn on it.
    private static func flat(_ raster: Raster, _ drawn: [Drawn]) -> Raster? {
        guard !drawn.isEmpty else { return raster }
        guard let image = raster.image else { return nil }
        return Raster(width: raster.width, height: raster.height) { canvas in
            canvas.draw(image, in: Rect(0, 0, Double(raster.width), Double(raster.height)))
            for one in drawn { one.draw(canvas) }
        }
    }
    func turn(_ o: Orientation) {
        let title = o.quarters == 1 ? tr("Rotate Right", context: "undo") : o.quarters == 3 ? tr("Rotate Left", context: "undo") : tr("Flip", context: "undo")
        guard now.drawn.isEmpty else { return withPixels { [weak self] raster in if let self, let flat = Self.flat(raster, now.drawn) { replace(title, with: flat.turned(o)) } } }
        var new = now
        new.small = now.small.turned(o)
        guard let image = new.small.image else { return Sound.alert() }
        new.image = image
        // Both may be the same pixels.
        new.raster = now.raster === now.small ? new.small : now.raster?.turned(o)
        if o.quarters % 2 == 1 { (new.width, new.height) = (now.height, now.width) }
        new.orientation = now.orientation.then(o)
        change(title, to: new)
    }
    func crop(_ area: Rect) {
        withPixels { [weak self] raster in
            guard let self, let flat = Self.flat(raster, now.drawn), let cut = flat.cropped(x: Int(area.x), y: Int(area.y), width: Int(area.width), height: Int(area.height)) else { return Sound.alert() }
            replace(tr("Crop", context: "undo"), with: cut)
        }
    }
    func resize(to width: Int, _ height: Int) {
        withPixels { [weak self] raster in
            guard let self, let flat = Self.flat(raster, now.drawn), let new = flat.scaled(to: width, height) else { return Sound.alert() }
            replace(tr("Adjust Size", context: "undo"), with: new)
        }
    }
    func setDrawn(_ title: String, _ drawn: [Drawn]) {
        guard drawn != now.drawn else { return }
        var new = now
        new.drawn = drawn
        change(title, to: new)
    }
    /// What is to be copied or kept in another format.
    func pixels(_ area: Rect? = nil, _ done: @escaping (Raster?) -> Void) {
        let drawn = frames.count > 1 ? [] : now.drawn
        // A drawing or a moving picture is taken as it is shown.
        if isDrawing || frames.count > 1 { return done(now.small) }
        withPixels { raster in
            Application.shared.loop.inBackground({ () -> Raster? in
                let flat = Self.flat(raster, drawn)
                return area.map { a in flat?.cropped(x: Int(a.x), y: Int(a.y), width: Int(a.width), height: Int(a.height)) } ?? flat
            }, then: done)
        }
    }

    // MARK: Saving

    static func format(_ path: String) -> Image.Format? {
        switch (path as NSString).pathExtension.lowercased() { case "png": .png; case "jpg", "jpeg", "jpe": .jpeg; case "webp": .webp; default: nil }
    }
    var canSave: Bool { canEdit && Self.format(path) != nil }
    override func content(_ done: @escaping (Result<Data, SafeFile.Problem>) -> Void) { content(as: Self.format(path) ?? .png, quality: 92, done) }
    func content(as format: Image.Format, quality: Double, _ done: @escaping (Result<Data, SafeFile.Problem>) -> Void) {
        let name = name, path = path, fail = { SafeFile.Problem(title: tr("“\(name)” can’t be saved."), message: $0) }
        let old = FileManager.default.contents(atPath: path)
        // A photo that was only turned keeps every pixel as the camera wrote it.
        if format == .jpeg, Self.format(path) == .jpeg, !now.isPainted, now.drawn.isEmpty, canEdit, let old,
           let turned = PictureNotes.turning(old, to: PictureNotes.orientation(of: old).then(now.orientation)) { return done(.success(turned)) }
        pixels { raster in
            guard let raster else { return done(.failure(fail(tr("Its pixels can’t be read any more.")))) }
            Application.shared.loop.inBackground({ () -> Result<Data, SafeFile.Problem> in
                guard format != .webp || max(raster.width, raster.height) <= 16383 else { return .failure(fail(tr("WebP pictures can be no larger than 16,383 pixels."))) }
                let temporary = NSTemporaryDirectory() + "larkspur-\(getpid())-\(UInt32.random(in: 0 ... .max))"
                defer { unlink(temporary) }
                guard raster.write(to: temporary, as: format, quality: quality), let new = FileManager.default.contents(atPath: temporary) else { return .failure(fail(tr("There is not enough room for it."))) }
                guard let old else { return .success(new) }
                return .success(format == .jpeg ? PictureNotes.copying(from: old, into: new) : format == .png ? PictureNotes.copying(fromPNG: old, into: new) : new)
            }, then: done)
        }
    }
}

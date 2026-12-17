import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

final class PictureDocument: Document, Drawable {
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
    override func unit(_ pixelScale: Double) -> Double { isDrawing ? 1 : PreviewSettings.now.picturesAtPrintSize ? 96 / 72 : 1 / pixelScale }
    override func small(_ i: Int) -> Image? { frames.count > 1 ? frames[frame] : now.image }
    override func partScale(_ i: Int, wanted: Double) -> Double? {
        guard !isDrawing, previewBase == nil, frames.count == 1, now.small.width < now.width, Double(now.small.width) < Double(now.width) * wanted else { return nil }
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

    override var canEdit: Bool { frames.count == 1 && !isDrawing && !isFileLocked }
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

    // MARK: Adjusting colour

    /// What it was before Adjust Color shows how it would look.
    private var previewBase: State?, previewTurn = 0
    var shownRaster: Raster? { now.small }
    func withAllPixels(_ action: @escaping (Raster) -> Void) { withPixels(action) }
    /// Replaces the pixels, and keeps what was drawn on them.
    func replaceKeepingDrawn(_ title: String, with raster: Raster) {
        guard let small = Self.small(raster), let image = small.image else { return Sound.alert() }
        change(title, to: State(raster: raster, small: small, image: image, width: raster.width, height: raster.height, isPainted: true, drawn: now.drawn))
    }
    /// Shows the picture adjusted, in fewer pixels, without a step to undo.
    func preview(_ adjust: ColorAdjustment) {
        let base = previewBase ?? now
        previewBase = base
        previewTurn += 1
        let turn = previewTurn, fit = 2048 / Double(max(base.small.width, base.small.height))
        let sample = fit >= 1 ? base.small : base.small.scaled(to: max(1, Int(Double(base.small.width) * fit)), max(1, Int(Double(base.small.height) * fit))) ?? base.small
        Application.shared.loop.inBackground({ adjust.isNeutral ? sample : adjust.applied(to: sample) }) { [weak self] shown in
            guard let self, turn == previewTurn, let base = previewBase, let image = shown.image else { return }
            var new = base
            (new.small, new.image) = (shown, image)
            if base.raster === base.small { new.raster = nil }
            now = new
            onLook(nil)
        }
    }
    /// The adjustment, on all pixels, as one step.
    func commit(_ adjust: ColorAdjustment) {
        guard let base = previewBase else { return }
        previewBase = nil
        previewTurn += 1
        now = base
        onLook(nil)
        guard !adjust.isNeutral else { return }
        withPixels { [weak self] raster in
            Application.shared.loop.inBackground({ adjust.applied(to: raster) }) { self?.replaceKeepingDrawn(tr("Adjust Color", context: "undo"), with: $0) }
        }
    }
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
            let whole = Rect(0, 0, Double(raster.width), Double(raster.height))
            canvas.draw(image, in: whole)
            for one in drawn { one.draw(canvas, under: { $0.draw(image, in: whole) }) }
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
    func drawn(_ page: Int) -> [Drawn] { now.drawn }
    var canDraw: Bool { canEdit && frames.count == 1 }
    func setDrawn(_ title: String, _ drawn: [Drawn], on page: Int) { setDrawn(title, drawn) }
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

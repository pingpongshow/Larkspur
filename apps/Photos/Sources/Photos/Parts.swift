import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurMedia
import LarkspurSystem

extension Symbol {
    static let heart = Symbol(path: "M10 16.4 C4.6 12.4 3 10.2 3 7.7 C3 5.5 4.6 4 6.5 4 C8 4 9.3 4.9 10 6.3 C10.7 4.9 12 4 13.5 4 C15.4 4 17 5.5 17 7.7 C17 10.2 15.4 12.4 10 16.4 Z")
    static let photos = Symbol(path: "M6.5 3.5 H15 A2 2 0 0 1 17 5.5 V12 M4.7 6 H12.8 A1.7 1.7 0 0 1 14.5 7.7 V14.8 A1.7 1.7 0 0 1 12.8 16.5 H4.7 A1.7 1.7 0 0 1 3 14.8 V7.7 A1.7 1.7 0 0 1 4.7 6 M3.2 14 L6.6 10.6 L9 13 L10.8 11.4 L14.3 14.6")
    static let sliders = Symbol(path: "M3.5 6 H10 M14 6 H16.5 M12 4 A2 2 0 1 1 11.99 4 M3.5 14 H6 M10 14 H16.5 M8 12 A2 2 0 1 1 7.99 12")
    static let wand = Symbol(path: "M4 16 L12.4 7.6 M12.5 3 V5 M12.5 10.2 V12 M8 7.5 H9.8 M15.2 7.5 H17 M15.6 4.4 L14.6 5.4 M15.6 10.6 L14.6 9.6")
    static let flip = Symbol(path: "M10 3 V17 M7.5 6 V14 H3 Z M12.5 6 V14 H17 Z")
    static func of(_ tone: String) -> Symbol { tones[tone] ?? .sun }
    private static let tones: [String: Symbol] = [
        "light": .sun, "contrast": Symbol(path: "M17 10 A7 7 0 1 1 3 10 A7 7 0 1 1 17 10 M10 3 V17 M12.5 4 V16 M15 5.5 V14.5"),
        "highlights": Symbol(path: "M15.5 10 A5.5 5.5 0 1 1 4.5 10 A5.5 5.5 0 1 1 15.5 10 M7 7.5 H13 M6 10 H14"),
        "shadows": Symbol(path: "M15.5 10 A5.5 5.5 0 1 1 4.5 10 A5.5 5.5 0 1 1 15.5 10 M6 11 H14 M7 13 H13"),
        "colour": Symbol(path: "M10 3.2 C13 7 14.8 9.4 14.8 12 A4.8 4.8 0 1 1 5.2 12 C5.2 9.4 7 7 10 3.2 Z"),
        "warmth": Symbol(path: "M8 11.6 V5 A2 2 0 0 1 12 5 V11.6 A3.4 3.4 0 1 1 8 11.6 M10 7.5 V13.5"),
        "definition": Symbol(path: "M3.5 15.5 L10 4.5 L16.5 15.5 Z M7 15.5 L10 10.4 L13 15.5"),
        "sharpen": Symbol(path: "M10 3 L16.5 16.5 H3.5 Z M10 8.5 V12.6 M10 14.4 V14.5"),
        "noise": Symbol(path: "M4.5 4.5 H5 M9 4.5 H9.5 M13.5 4.5 H14 M6.8 8 H7.3 M11.3 8 H11.8 M15.5 8 H16 M4.5 11.5 H5 M9 11.5 H9.5 M13.5 11.5 H14 M6.8 15 H7.3 M11.3 15 H11.8 M15.5 15 H16"),
        "vignette": Symbol(path: "M4.5 4 H15.5 A1.5 1.5 0 0 1 17 5.5 V14.5 A1.5 1.5 0 0 1 15.5 16 H4.5 A1.5 1.5 0 0 1 3 14.5 V5.5 A1.5 1.5 0 0 1 4.5 4 Z M14 10 A4 3.4 0 1 1 6 10 A4 3.4 0 1 1 14 10"),
        "tint": Symbol(path: "M13 7.6 A3.6 3.6 0 1 1 5.8 7.6 A3.6 3.6 0 1 1 13 7.6 M15 12.4 A3.6 3.6 0 1 1 7.8 12.4 A3.6 3.6 0 1 1 15 12.4")]
}

extension Canvas {
    /// The middle of a picture that fills a place.
    func fill(_ area: Rect, with image: Image, radius: Double = 0, opacity: Double = 1) {
        let f = max(area.width / Double(image.width), area.height / Double(image.height)), w = Double(image.width) * f, h = Double(image.height) * f
        clipped(to: area, radius: radius) { self.draw(image, in: Rect(area.x + (area.width - w) / 2, area.y + (area.height - h) / 2, w, h), opacity: opacity) }
    }
    func heart(_ r: Rect, _ color: Color) { mapped(to: r, units: 20) { fill(Shape("M10 16.4 C4.6 12.4 3 10.2 3 7.7 C3 5.5 4.6 4 6.5 4 C8 4 9.3 4.9 10 6.3 C10.7 4.9 12 4 13.5 4 C15.4 4 17 5.5 17 7.7 C17 10.2 15.4 12.4 10 16.4 Z"), color) } }
}

/// A photo in the grid.
final class PhotoTile: GridTile {
    private var photo: Photo
    private let find: (Int) -> Photo?, badge: (Photo) -> String?
    private var length = CachedText(), days = CachedText()
    init(_ photo: Photo, find: @escaping (Int) -> Photo?, badge: @escaping (Photo) -> String? = { _ in nil }) { (self.photo, self.find, self.badge) = (photo, find, badge); super.init() }
    override func refresh() { if let new = find(index) { photo = new }; setNeedsDisplay() }
    override var label: String { let t = Library.shared.notes(photo.path).title; return t.isEmpty ? photo.name : t }
    override var note: String { [photo.isFilm ? tr("Video") : nil, photo.day, Library.shared.isLoved(photo.path) ? tr("favorite") : nil, badge(photo)].compactMap { $0 }.joined(separator: ", ") }
    override func draw(_ canvas: Canvas) {
        let area = bounds, white = Color(1, 1, 1), radius = 4.0
        // As high as the shorter side needs it.
        if let image = Thumbs.shared.image(photo, Int(area.width * pixelScale * 1.34)) {
            if PhotoSettings.now.squares { canvas.fill(area, with: image, radius: radius) } else {
                // The whole photo, as large as the square lets it be.
                let f = min(area.width / Double(image.width), area.height / Double(image.height)), w = Double(image.width) * f, h = Double(image.height) * f
                canvas.clipped(to: Rect((area.width - w) / 2, (area.height - h) / 2, w, h), radius: radius) { canvas.draw(image, in: Rect((area.width - w) / 2, (area.height - h) / 2, w, h)) }
            }
        }
        else {
            canvas.fill(area, radius: radius, theme.sidebar)
            if Thumbs.shared.isBroken(photo) { canvas.draw(photo.isFilm ? .film : .picture, in: area, size: min(48, area.width * 0.4), theme.secondaryText) }
        }
        let isLoved = Library.shared.isLoved(photo.path), left = badge(photo)
        if let left {
            canvas.clipped(to: area, radius: radius) { canvas.fill(Rect(0, area.height - 30, area.width, 30), from: Color(0, 0, 0, 0), to: Color(0, 0, 0, 0.5)) }
            days.draw(left, in: Rect(6, area.height - 21, area.width - 12, 17), font: Font(size: 11.5, weight: 600), color: white, alignment: .center, on: canvas)
        } else if photo.isFilm || isLoved {
            // So that white can be read on a bright photo.
            canvas.clipped(to: area, radius: radius) { canvas.fill(Rect(0, area.height - 30, area.width, 30), from: Color(0, 0, 0, 0), to: Color(0, 0, 0, 0.42)) }
            if photo.isFilm { length.draw(clockTime(photo.duration), in: Rect(6, area.height - 21, area.width - 12, 17), font: Font(size: 11.5, weight: 600), color: white, alignment: .trailing, on: canvas) }
            if isLoved { canvas.heart(Rect(6, area.height - 21, 16, 16), white) }
        }
        if isSelected {
            canvas.stroke(area.insetBy(1.5), radius: radius, width: 3, theme.accent)
            canvas.stroke(area.insetBy(3.5), radius: radius - 1.5, width: 1, Color(1, 1, 1, 0.85))
        }
        if hasRing, !isSelected { canvas.stroke(area.insetBy(-1.5), radius: radius + 1.5, width: 2, theme.accent) }
    }
}

/// Pictures as large as the screen can show them, with the next ones at hand.
final class Pictures {
    static let shared = Pictures()
    final class Loaded {
        let frames: [Image], milliseconds: [Int], width, height: Int
        init(_ f: [Image], _ m: [Int], _ w: Int, _ h: Int) { (frames, milliseconds, width, height) = (f, m, w, h) }
    }
    private struct Key: Hashable { var path: String, modified: Double, most: Int }
    private var known: [(key: Key, value: Loaded?)] = [], loading: [Key: [(Loaded?) -> Void]] = [:]
    /// What is known, and nil if nothing can be shown.
    func loaded(_ p: Photo, _ most: Int) -> Loaded?? { known.first { $0.key == key(p, most) }?.value }
    private func key(_ p: Photo, _ most: Int) -> Key { Key(path: p.path, modified: p.modified, most: most <= 1600 ? 1600 : most <= 2560 ? 2560 : 4096) }
    func load(_ p: Photo, _ most: Int, _ done: @escaping (Loaded?) -> Void = { _ in }) {
        let key = key(p, most)
        if let i = known.firstIndex(where: { $0.key == key }) { let k = known.remove(at: i); known.append(k); return done(k.value) }
        if loading[key] != nil { loading[key]!.append(done); return }
        loading[key] = [done]
        Application.shared.loop.inBackground({ () -> Loaded? in
            if p.isFilm { return Thumbnail.kept(p.path, pixels: 1024).map { Loaded([$0], [0], $0.width, $0.height) } }
            guard let f = try? PictureFile.read(p.path, fitting: key.most, key.most).get() else { return nil }
            let images = f.frames.compactMap(\.image)
            return images.isEmpty ? nil : Loaded(images, f.milliseconds, f.width, f.height)
        }) { [self] value in
            known.append((key, value))
            if known.count > 8 { known.removeFirst(known.count - 8) }
            loading.removeValue(forKey: key)?.forEach { $0(value) }
        }
    }
}

/// What is known about a photo, with its title, caption and keywords to write.
final class InfoView: View {
    private let stack = Stack(.vertical, spacing: 5, insets: Insets(16), alignment: .fill)
    private let photo: Photo, onChange: () -> Void
    private let title = TextField("", placeholder: tr("Add a Title")), caption = TextField("", placeholder: tr("Add a Caption")), keywords = TextField("", placeholder: tr("Add Keywords"))
    private var heart: ToolbarButton!
    private var more: [(String, String)] = []
    init(_ p: Photo, _ onChange: @escaping () -> Void) {
        (photo, self.onChange) = (p, onChange)
        super.init()
        addSubview(stack)
        let notes = Library.shared.notes(p.path), trash = !Library.shared.photos.contains { $0.path == p.path }
        (title.text, caption.text, keywords.text) = (notes.title, notes.caption, notes.keywords.joined(separator: ", "))
        (title.accessibilityLabel, caption.accessibilityLabel, keywords.accessibilityLabel) = (tr("Title"), tr("Caption"), tr("Keywords"))
        for f in [title, caption, keywords] { f.isEnabled = !trash }
        // Kept when the field is left or Return is pressed, as the Mac does.
        title.onSubmit = { [unowned self] _ in save(); return true }
        caption.onSubmit = { [unowned self] _ in save(); return true }
        keywords.onSubmit = { [unowned self] _ in save(); return true }
        for f in [title, caption, keywords] { f.onLeave = { [weak self] in self?.save() } }
        heart = ToolbarButton(.heart, tr("Favorite")) { [unowned self] in Library.shared.love([photo.path], !Library.shared.isLoved(photo.path)); heart.isOn = Library.shared.isLoved(photo.path) }
        heart.isOn = Library.shared.isLoved(p.path)
        heart.isEnabled = !trash
        show()
        Application.shared.loop.inBackground({ () -> [(String, String)] in
            if p.isFilm {
                guard let f = try? MediaFile(p.path) else { return [] }
                return [(tr("Size"), "\(f.width) × \(f.height)"), (tr("Length"), clockTime(f.duration)), (tr("Format"), [f.pictureCodec, f.soundCodec].filter { !$0.isEmpty }.joined(separator: ", "))]
            }
            let notes = (try? Data(contentsOf: URL(fileURLWithPath: p.path), options: .mappedIfSafe)).map(PictureNotes.facts(of:)) ?? []
            // A small one is enough to know how large it is.
            let size = (try? PictureFile.read(p.path, fitting: 64, 64).get()).map { [(tr("Size"), tr("\($0.width) × \($0.height), \((Double($0.width * $0.height) / 1e6).formatted(.number.precision(.fractionLength(0...1)))) MP"))] } ?? []
            return size + notes.filter { $0.name != "Taken" }.map { ($0.name, $0.value) }
        }) { [weak self] more in self?.more = more; self?.show(); onChange() }
    }
    private func save() {
        let words = keywords.text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var seen = Set<String>()
        let unique = words.filter { seen.insert($0.lowercased()).inserted }
        Library.shared.setNotes(photo.path) { n in
            n.title = String(title.text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))
            n.caption = String(caption.text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(4000))
            n.keywords = unique
        }
    }
    private func show() {
        stack.subviews.forEach { $0.removeFromSuperview() }
        let p = Library.shared[photo.path] ?? photo, albums = Library.shared.mine.albums.filter { $0.photos.contains(p.path) }.map(\.name)
        let name = Label(p.name, font: Font(size: 12), isSecondary: true, maxLines: 2)
        stack.addSubview(Stack(.horizontal, spacing: 6, alignment: .center, [title, heart]).stretching(title))
        stack.addSubview(caption)
        stack.addSubview(name)
        var facts = [(p.isSure || p.original != nil ? tr("Taken") : tr("Date"), p.day + ", " + p.time)] + more
        facts.append((tr("File"), ByteCountFormatter.string(fromByteCount: Int64(p.size), countStyle: .file)))
        facts.append((tr("Folder"), ((p.path as NSString).deletingLastPathComponent as NSString).lastPathComponent))
        if !albums.isEmpty { facts.append((albums.count == 1 ? tr("Album") : tr("Albums"), albums.joined(separator: ", "))) }
        if Library.shared.mine.edits[p.path] != nil { facts.append((tr("Changed"), tr("The original is kept"))) }
        for (n, v) in facts { stack.addSubview(Fact(n, v, column: 72)) }
        stack.addSubview(keywords)
        if let north = p.north, let east = p.east { stack.addSubview(PlaceView(north: north, east: east)) }
        setNeedsLayout()
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { stack.naturalSize(forWidth: width ?? 320) }
    override func layout() { stack.frame = bounds }
}

/// Where a photo was taken: a small map with a dot, and how far north and east.
final class PlaceView: View {
    private let north: Double, east: Double
    private var words = CachedText()
    init(north: Double, east: Double) { (self.north, self.east) = (north, east); super.init() }
    var text: String {
        let f = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(4))
        return (north >= 0 ? tr("\(north.formatted(f))° N") : tr("\((-north).formatted(f))° S")) + ", " + (east >= 0 ? tr("\(east.formatted(f))° E") : tr("\((-east).formatted(f))° W"))
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 288, 150) }
    override func draw(_ canvas: Canvas) {
        let dark = Theme.appearance == .dark, r = Rect(0, 6, bounds.width, bounds.height - 30)
        canvas.clipped(to: r, radius: 10) {
            canvas.fill(r, dark ? Color(0.11, 0.15, 0.2) : Color(0.67, 0.81, 0.93))
            // A part of the world around the place.
            let scale = r.width / 40, w = WorldMap.extent.width * scale, h = WorldMap.extent.height * scale
            let at = WorldMap.point(latitude: north, longitude: east, in: Rect(0, 0, w, h))
            let world = Rect(r.x + r.width / 2 - at.x, r.y + r.height / 2 - at.y, w, h)
            WorldMap.draw(canvas, in: world, land: dark ? Color(0.23, 0.24, 0.25) : Color(0.96, 0.95, 0.91))
            let dot = Point(r.x + r.width / 2, r.y + r.height / 2)
            canvas.fill(Rect(dot.x - 8, dot.y - 8, 16, 16), radius: 8, Color(1, 1, 1))
            canvas.fill(Rect(dot.x - 5.5, dot.y - 5.5, 11, 11), radius: 5.5, theme.accent)
        }
        canvas.stroke(r.insetBy(0.5), radius: 10, width: 1, theme.separator)
        words.draw(text, in: Rect(0, bounds.height - 20, bounds.width, 18), font: Font(size: 12), color: theme.secondaryText, on: canvas)
    }
    override var accessibility: Accessibility? { Accessibility(.image, label: tr("Place"), value: text) }
}

import Foundation
import LarkspurBooks
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// What is needed to draw somebody. The picture itself is only taken out of the card when it is.
struct Face: Equatable {
    var id: Int?, initials: String, name: String, isCompany: Bool, data: () -> Data?
    init(_ person: Person) {
        (initials, name, isCompany) = (person.initials, person.name, person.isCompany)
        id = person.card["PHOTO"].map { var h = Hasher(); h.combine($0.value); return h.finalize() }
        data = { person.photo }
    }
    /// While it is edited.
    init(_ draft: Draft) {
        var person = Person()
        draft.apply(to: &person, since: Draft())
        (initials, name, isCompany) = (draft.isEmpty ? "" : person.initials, person.name, draft.isCompany)
        let photo = draft.photo
        id = photo.map { $0.withUnsafeBytes { var h = Hasher(); h.combine(bytes: $0); return h.finalize() } }
        data = { photo }
    }
    static func == (a: Face, b: Face) -> Bool { a.id == b.id && a.initials == b.initials && a.name == b.name && a.isCompany == b.isCompany }
}

/// The pictures of people. They come out of their cards in the background;
/// until then, and for all others, there are their initials.
final class Faces {
    static let shared = Faces()
    var onLoad: () -> Void = {}
    /// Small ones of everybody seen, and a few large ones. Nil for those that cannot be read.
    private var thumbs: [Int: Image?] = [:], large: [(id: Int, image: Image?)] = [], images: [String: Image] = [:], isReading: Set<Int> = []
    private static let side = 512, thumb = 96

    private func picture(_ face: Face, _ width: Double) -> Image? {
        guard let id = face.id else { return nil }
        if width <= 48 { if let known = thumbs[id] { return known } } else if let known = large.first(where: { $0.id == id }) { return known.image }
        if isReading.insert(id).inserted {
            let data = face.data
            Application.shared.loop.inBackground({ () -> (Raster, Raster)? in
                guard let big = data().flatMap(Self.read) else { return nil }
                return (big, big.scaled(to: Self.thumb, Self.thumb) ?? big)
            }) { [unowned self] found in
                isReading.remove(id)
                thumbs[id] = .some(found?.1.image)
                large.append((id, found?.0.image))
                if large.count > 8 { large.removeFirst() }
                images = [:]
                onLoad()
            }
        }
        // The small one will do until then.
        return thumbs[id] ?? nil
    }
    /// The square in its middle.
    static func read(_ data: Data) -> Raster? {
        let path = NSTemporaryDirectory() + "/larkspur-face-" + UUID().uuidString
        guard FileManager.default.createFile(atPath: path, contents: data, attributes: [.posixPermissions: 0o600]) else { return nil }
        defer { try? FileManager.default.removeItem(atPath: path) }
        return read(path)
    }
    static func read(_ path: String) -> Raster? {
        guard case .success(let found) = PictureFile.read(path, fitting: 2048, 2048), let one = found.frames.first else { return nil }
        let side = min(one.width, one.height)
        guard side > 0, let square = one.cropped(x: (one.width - side) / 2, y: (one.height - side) / 2, width: side, height: side) else { return nil }
        return side > Self.side ? square.scaled(to: Self.side, Self.side) : square
    }
    /// As it goes into a card: small enough for every server.
    static func packed(_ raster: Raster) -> Data? {
        let path = NSTemporaryDirectory() + "/larkspur-face-" + UUID().uuidString + ".jpg"
        defer { try? FileManager.default.removeItem(atPath: path) }
        let solid = raster.isOpaque ? raster : Raster(width: raster.width, height: raster.height) { canvas in
            let all = Rect(0, 0, Double(raster.width), Double(raster.height))
            canvas.fill(all, Color(1, 1, 1))
            if let image = raster.image { canvas.draw(image, in: all) }
        }
        return solid?.write(to: path, as: .jpeg, quality: 88) == true ? FileManager.default.contents(atPath: path) : nil
    }

    static let tints = [0x5B8DEF, 0x8B7CF6, 0xE06CA5, 0xE57373, 0xE59A4F, 0x4FB286, 0x3FA7B5, 0x7C8AA5].map { Color(hex: $0) }
    func draw(_ face: Face, in r: Rect, on canvas: Canvas, at width: Double? = nil) {
        let radius = face.isCompany ? r.width * 0.22 : r.width / 2, initials = face.initials
        if let image = picture(face, width ?? r.width) { return canvas.draw(image, in: r, radius: radius) }
        let tint = Self.tints[face.name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFFFF } % Self.tints.count]
        canvas.fill(r, radius: radius, from: tint.mixed(with: Color(1, 1, 1), 0.18), to: tint.mixed(with: Color(0, 0, 0), 0.08))
        guard !initials.isEmpty else { return canvas.draw(.person, in: r, size: r.width * 0.62, weight: 1.5, Color(1, 1, 1)) }
        let text = TextLayout(initials, font: Font(size: r.width * (initials.count > 1 ? 0.4 : 0.46), weight: 600), color: Color(1, 1, 1))
        canvas.draw(text, at: Point(r.x + (r.width - text.width) / 2, r.y + (r.height - text.height) / 2))
    }
    func image(of face: Face, pixels: Int) -> Image? {
        let key = "\(face.id ?? 0)|\(face.initials)|\(face.name)|\(face.isCompany)|\(pixels)"
        if let known = images[key] { return known }
        let new = Image(width: pixels, height: pixels) { canvas in draw(face, in: Rect(0, 0, Double(pixels), Double(pixels)), on: canvas, at: 24) }
        if images.count > 2000 { images = [:] }
        images[key] = new
        return new
    }
}

/// The picture on the card. While it is edited, a click changes it.
final class FaceView: PressControl {
    var face: Face { didSet { setNeedsDisplay() } }
    init(_ face: Face) { self.face = face; super.init() }
    var menuOfPicture: (() -> Menu)? { didSet { setNeedsDisplay() } }
    override var acceptsMouse: Bool { menuOfPicture != nil }
    override var acceptsFocus: Bool { menuOfPicture != nil }
    override var ringRadius: Double { face.isCompany ? bounds.width * 0.22 : bounds.width / 2 }
    override func press() { if let menu = menuOfPicture?() { menu.open(below: self) } }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(84, 84) }
    override func draw(_ canvas: Canvas) {
        Faces.shared.draw(face, in: bounds, on: canvas)
        guard menuOfPicture != nil else { return }
        canvas.clipped(to: bounds, radius: ringRadius) { canvas.fill(Rect(0, bounds.height - 24, bounds.width, 24), Color(0, 0, 0, isPressed ? 0.65 : 0.5)) }
        let text = TextLayout(tr("Edit"), font: Font(size: 12, weight: 600), color: Color(1, 1, 1))
        canvas.draw(text, at: Point((bounds.width - text.width) / 2, bounds.height - 22))
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? {
        guard menuOfPicture != nil else { return nil }
        var out = Accessibility(.button, label: tr("Picture"))
        out.actions = [.press]
        return out
    }
}

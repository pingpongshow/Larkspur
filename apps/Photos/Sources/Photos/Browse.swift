import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

extension Symbol {
    static let clockBack = Symbol(path: "M4.2 7.4 A6.5 6.5 0 1 1 3.6 11 M3.4 4.2 V7.6 H6.8 M10 6.5 V10 L12.6 11.6")
    static let mapFold = Symbol(path: "M3 5.5 L7.5 3.8 L12.5 5.8 L17 4 V14.6 L12.5 16.4 L7.5 14.4 L3 16.2 Z M7.5 3.8 V14.4 M12.5 5.8 V16.4")
    static let eyeSlash = Symbol(path: "M2.8 10 C4.6 6.8 7.1 5.2 10 5.2 C12.9 5.2 15.4 6.8 17.2 10 C15.4 13.2 12.9 14.8 10 14.8 C7.1 14.8 4.6 13.2 2.8 10 Z M12.2 10 A2.2 2.2 0 1 1 7.8 10 A2.2 2.2 0 1 1 12.2 10 M4 16 L16 4")
    static let twoSquares = Symbol(path: "M7 3.5 H15 A1.5 1.5 0 0 1 16.5 5 V13 M5 6.5 H12 A1.5 1.5 0 0 1 13.5 8 V15 A1.5 1.5 0 0 1 12 16.5 H5 A1.5 1.5 0 0 1 3.5 15 V8 A1.5 1.5 0 0 1 5 6.5 Z")
    static let importArrow = Symbol(path: "M3.5 11 L5.6 4.5 H7.5 M12.5 4.5 H14.4 L16.5 11 V15.5 H3.5 V11 H7.2 A2.8 2.8 0 0 0 12.8 11 H16.5 M10 2.8 V9.2 M7.8 7 L10 9.2 L12.2 7")
    static let gifMark = Symbol(path: "M4.5 4 H15.5 A1.5 1.5 0 0 1 17 5.5 V14.5 A1.5 1.5 0 0 1 15.5 16 H4.5 A1.5 1.5 0 0 1 3 14.5 V5.5 A1.5 1.5 0 0 1 4.5 4 Z M8 8 H6 V12 H8 V10.4 M10 8 V12 M12.4 12 V8 H14.2 M12.4 10 H13.8")
    static let aperture = Symbol(path: "M17 10 A7 7 0 1 1 3 10 A7 7 0 1 1 17 10 M10 3 L13.4 9 M17 10 H10.2 M13.5 16.1 L10 10 M6.5 16.1 L9.9 10.1 M3 10 H9.8 M6.5 3.9 L10 10")
    static let smartAlbum = Symbol(path: "M4.5 5 H15.5 A1.5 1.5 0 0 1 17 6.5 V14.5 A1.5 1.5 0 0 1 15.5 16 H4.5 A1.5 1.5 0 0 1 3 14.5 V6.5 A1.5 1.5 0 0 1 4.5 5 Z M6 3 H14 M12.8 10.5 A2.8 2.8 0 1 1 7.2 10.5 A2.8 2.8 0 1 1 12.8 10.5 M10 7.7 V8.6 M10 12.4 V13.3")
    static let funnel = Symbol(path: "M17 10 A7 7 0 1 1 3 10 A7 7 0 1 1 17 10 M6.6 7.8 H13.4 M7.8 10.2 H12.2 M9 12.6 H11")
    static let pin = Symbol(path: "M10 17 C10 17 4.8 11.6 4.8 8 A5.2 5.2 0 0 1 15.2 8 C15.2 11.6 10 17 10 17 Z M12 8 A2 2 0 1 1 8 8 A2 2 0 1 1 12 8")
}

/// A year or a month in the library, as a large picture with its name.
struct Moment: Equatable {
    var title: String, note: String, key: String, range: Range<Int>
    /// Each year or month, with the photo that stands for it: a favourite if there is one, else the one in the middle.
    static func of(_ photos: [Photo], by grouping: Grouping) -> [Moment] {
        grouping.parts(photos).map { part in
            let some = photos[part.range], key = some.first { Library.shared.isLoved($0.path) && !$0.isFilm } ?? some.dropFirst(some.count / 2).first { !$0.isFilm } ?? some[some.startIndex]
            return Moment(title: part.title, note: count(Array(some)), key: key.path, range: part.range)
        }
    }
}

final class MomentTile: GridTile {
    private var moment: Moment
    private let find: (Int) -> Moment?
    private var titleText = CachedText(), noteText = CachedText()
    init(_ moment: Moment, _ find: @escaping (Int) -> Moment?) { (self.moment, self.find) = (moment, find); super.init() }
    override func refresh() { if let new = find(index) { moment = new }; setNeedsDisplay() }
    override var label: String { moment.title }
    override var note: String { moment.note }
    override func draw(_ canvas: Canvas) {
        let area = bounds, radius = 12.0, white = Color(1, 1, 1)
        if let p = Library.shared[moment.key], let image = Thumbs.shared.image(p, Int(area.width * pixelScale)) { canvas.fill(area, with: image, radius: radius) } else {
            canvas.fill(area, radius: radius, theme.sidebar)
            if let p = Library.shared[moment.key], Thumbs.shared.isBroken(p) { canvas.draw(.picture, in: Rect(0, 0, area.width, area.height * 0.6), size: 44, theme.secondaryText) }
        }
        // The words stand on a shadow so that they can be read on any photo.
        canvas.clipped(to: area, radius: radius) { canvas.fill(Rect(0, area.height * 0.45, area.width, area.height * 0.55), from: Color(0, 0, 0, 0), to: Color(0, 0, 0, 0.55)) }
        let big = min(30, max(17, area.width / 11))
        titleText.draw(moment.title, in: Rect(16, area.height - big - 34, area.width - 32, big + 6), font: Font(size: big, weight: 700), color: white, on: canvas)
        noteText.draw(moment.note, in: Rect(16, area.height - 28, area.width - 32, 18), font: Font(size: 12.5, weight: 500), color: white.opacity(0.85), on: canvas)
        if isSelected || hasRing { canvas.stroke(area.insetBy(1.5), radius: radius, width: 3, theme.accent) }
    }
}

/// What it says above everything else, such as for photos in the Trash; nothing takes no room.
final class HeaderBox: View {
    private var inner: View?
    func show(_ new: View?) {
        inner?.removeFromSuperview()
        inner = new
        if let new { addSubview(new) }
        superview?.setNeedsLayout()
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { inner.map { Size(width ?? 400, $0.naturalSize(forWidth: width).height) } ?? Size(width ?? 0, 0) }
    override func layout() { inner?.frame = bounds }
}

/// The day of the photos at the top, in the grid of all photos.
final class DayBadge: View {
    var text = "" { didSet { if text != oldValue { setNeedsDisplay() } } }
    private var words = CachedText()
    override func draw(_ canvas: Canvas) {
        guard !text.isEmpty else { return }
        let font = Font(size: 13, weight: 600), w = TextLayout(text, font: font, color: theme.text).width.rounded(.up) + 24
        let r = Rect(Theme.isRightToLeft ? bounds.width - w : 0, 0, w, bounds.height)
        canvas.fill(r, radius: bounds.height / 2, theme.windowBackground.opacity(0.92))
        canvas.stroke(r.insetBy(0.5), radius: bounds.height / 2, width: 1, theme.separator)
        words.draw(text, in: r, font: font, color: theme.text, alignment: .center, on: canvas)
    }
    override var acceptsMouse: Bool { false }
    override var accessibility: Accessibility? { text.isEmpty ? nil : Accessibility(.heading, label: text) }
}

/// Where the photos were taken, on a map of the world. Photos close together are one pile; a click shows them.
final class PhotoMap: View {
    var onPick: (_ paths: [String], _ title: String) -> Void = { _, _ in }
    private var spots: [(path: String, north: Double, east: Double)] = []
    /// Pixels to a degree, and the place in the middle.
    private var scale = 0.0, middle = (east: 0.0, north: 15.0)
    private var piles: [Pile] = [], dragStart: (Point, (Double, Double))?, laidOut = Size(0, 0), message = CachedText()

    func show(_ photos: [Photo]) {
        spots = photos.compactMap { p in p.north.flatMap { n in p.east.map { (p.path, n, $0) } } }
        makePiles()
        window?.accessibilityNeedsUpdate()
    }
    private var least: Double { max(bounds.width / WorldMap.extent.width, bounds.height / WorldMap.extent.height) }
    private var world: Rect {
        let w = WorldMap.extent.width * scale, h = WorldMap.extent.height * scale
        let p = WorldMap.point(latitude: middle.north, longitude: middle.east, in: Rect(0, 0, w, h))
        return Rect(bounds.width / 2 - p.x, bounds.height / 2 - p.y, w, h)
    }
    /// The world fills the view at least, and the middle stays where there is map.
    private func keepInside() {
        // The outline of the land is drawn for the whole world, and coarse when very near.
        scale = min(max(scale, least), max(least, bounds.width / 12))
        let halfW = bounds.width / 2 / scale, halfH = bounds.height / 2 / scale
        middle.east = min(max(middle.east, -180 + halfW), 180 - halfW)
        middle.north = min(max(middle.north, WorldMap.south + halfH), WorldMap.north - halfH)
    }
    override func layout() {
        if bounds.size != laidOut {
            if scale == 0 || scale < least { scale = least; fitSpots() }
            laidOut = bounds.size
            keepInside()
            makePiles()
        }
    }
    /// So that all photos are seen, as close as that allows.
    private func fitSpots() {
        guard !spots.isEmpty, bounds.width > 0 else { return }
        let norths = spots.map(\.north), easts = spots.map(\.east)
        let (n0, n1, e0, e1) = (norths.min()!, norths.max()!, easts.min()!, easts.max()!)
        scale = min(bounds.width * 0.7 / max(e1 - e0, 2), bounds.height * 0.7 / max(n1 - n0, 1), bounds.width / 40)
        middle = ((e0 + e1) / 2, (n0 + n1) / 2)
        keepInside()
    }
    private func makePiles() {
        subviews.forEach { $0.removeFromSuperview() }
        guard bounds.width > 0 else { return }
        let r = world, cell = 70.0
        var cells: [Int: [(String, Point)]] = [:]
        for s in spots {
            let p = WorldMap.point(latitude: s.north, longitude: s.east, in: r)
            guard p.x > -cell, p.y > -cell, p.x < bounds.width + cell, p.y < bounds.height + cell else { continue }
            cells[Int((p.y / cell).rounded(.down)) * 100_000 + Int((p.x / cell).rounded(.down)), default: []].append((s.path, p))
        }
        piles = cells.values.map { some in
            let x = some.map(\.1.x).reduce(0, +) / Double(some.count), y = some.map(\.1.y).reduce(0, +) / Double(some.count)
            let paths = some.map(\.0), pile = Pile(paths) { [unowned self] in pick(paths) }
            pile.frame = Rect((x - 30).rounded(), (y - 34).rounded(), 60, 64)
            return pile
        }.sorted { $0.frame.y < $1.frame.y }
        piles.forEach { addSubview($0) }
        setNeedsDisplay()
    }
    private func pick(_ paths: [String]) {
        let photos = Library.shared.find(paths)
        onPick(paths, photos.count == 1 ? photos[0].day : count(photos))
    }
    private func zoom(by factor: Double, at point: Point) {
        let r = world, before = (east: (point.x - r.x) / scale - 180, north: WorldMap.north - (point.y - r.y) / scale)
        scale *= factor
        keepInside()
        // The place under the pointer stays under it.
        let after = world, now = (east: (point.x - after.x) / scale - 180, north: WorldMap.north - (point.y - after.y) / scale)
        middle.east += before.east - now.east
        middle.north += before.north - now.north
        keepInside()
        makePiles()
    }
    func zoom(in isIn: Bool) { zoom(by: isIn ? 1.6 : 1 / 1.6, at: Point(bounds.width / 2, bounds.height / 2)) }

    override func draw(_ canvas: Canvas) {
        let dark = Theme.appearance == .dark
        canvas.fill(bounds, dark ? Color(0.11, 0.15, 0.2) : Color(0.67, 0.81, 0.93))
        WorldMap.draw(canvas, in: world, land: dark ? Color(0.23, 0.24, 0.25) : Color(0.96, 0.95, 0.91))
        if spots.isEmpty {
            let r = Rect(20, bounds.height / 2 - 30, bounds.width - 40, 60)
            canvas.fill(Rect(bounds.width / 2 - 190, r.y, 380, r.height), radius: 12, theme.windowBackground.opacity(0.92))
            message.draw(tr("Photos with a location show here."), in: r, font: Font(size: 14, weight: 500), color: theme.secondaryText, alignment: .center, on: canvas)
        }
    }
    override var acceptsMouse: Bool { true }
    override var acceptsFocus: Bool { true }
    override func mouseDown(_ event: MouseEvent) {
        window?.focus(self)
        if event.clickCount == 2 { zoom(by: 2, at: event.location); return }
        dragStart = (event.location, (middle.east, middle.north))
    }
    override func mouseDragged(_ event: MouseEvent) {
        guard let (start, m) = dragStart else { return }
        middle = (m.0 - (event.location.x - start.x) / scale, m.1 + (event.location.y - start.y) / scale)
        keepInside()
        makePiles()
    }
    override func mouseUp(_ event: MouseEvent) { dragStart = nil }
    override func scroll(_ event: ScrollEvent) -> Bool {
        if event.modifiers.contains(.control) || event.modifiers.contains(.command) { zoom(by: exp(-event.delta.y / 300), at: event.location); return true }
        middle = (middle.east + event.delta.x / scale, middle.north - event.delta.y / scale)
        keepInside()
        makePiles()
        return true
    }
    private var pinchStart = 0.0
    override func magnify(_ event: MagnifyEvent) -> Bool {
        if event.phase == .began { pinchStart = scale } else if event.phase == .changed, pinchStart > 0 { zoom(by: pinchStart * event.scale / scale, at: Point(bounds.width / 2, bounds.height / 2)) }
        return true
    }
    override func keyDown(_ event: KeyEvent) -> Bool {
        let step = 80 / scale
        switch event.key {
        case .left: middle.east -= step
        case .right: middle.east += step
        case .up: middle.north += step
        case .down: middle.north -= step
        case .character("+"), .character("="): zoom(in: true); return true
        case .character("-"): zoom(in: false); return true
        default: return false
        }
        keepInside(); makePiles()
        return true
    }
    override var accessibility: Accessibility? {
        var a = Accessibility(.group, label: tr("Map"))
        a.description = tr("Drag to move it; pinch or press + and − to zoom.")
        return a
    }

    /// Photos taken close together, as the first of them with how many there are.
    private final class Pile: PressControl {
        let paths: [String]
        private let action: () -> Void
        private var number = CachedText()
        init(_ paths: [String], _ action: @escaping () -> Void) { (self.paths, self.action) = (paths, action); super.init() }
        override func press() { action() }
        override var ringRect: Rect { Rect(4, 0, 52, 52) }
        override var ringRadius: Double { 10 }
        override func draw(_ canvas: Canvas) {
            let r = Rect(4, 0, 52, 52), white = Color(1, 1, 1)
            canvas.fill(r.offsetBy(0, 2).insetBy(-1), radius: 11, Color(0, 0, 0, 0.22))
            canvas.fill(r, radius: 10, white)
            // The point it stands on.
            canvas.fill(Shape("M24 51 L30 59 L36 51 Z"), white)
            if let p = Library.shared[paths[0]], let image = Thumbs.shared.image(p, Int(48 * pixelScale)) { canvas.fill(r.insetBy(2.5), with: image, radius: 8) } else { canvas.fill(r.insetBy(2.5), radius: 8, theme.sidebar) }
            if paths.count > 1 {
                let text = paths.count.formatted(), w = max(20, TextLayout(text, font: Font(size: 11, weight: 700), color: white).width + 10)
                let badge = Rect(56 - w + 6, -6, w, 20)
                canvas.fill(badge, radius: 10, theme.accent)
                number.draw(text, in: badge, font: Font(size: 11, weight: 700), color: white, alignment: .center, on: canvas)
            }
            if isPressed { canvas.fill(r, radius: 10, Color(0, 0, 0, 0.15)) }
            drawFocusRing(canvas)
        }
        override var accessibility: Accessibility? {
            var a = Accessibility(.button, label: paths.count == 1 ? Library.shared[paths[0]]?.name ?? "" : tr("\(paths.count) photos", one: "\(paths.count) photo", count: paths.count))
            a.actions = [.press]
            return a
        }
    }
}

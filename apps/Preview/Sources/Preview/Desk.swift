import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Where the pages lie, or the picture. Only the parts in view are drawn, in just
/// the scale in which they are seen.
final class Desk: View {
    enum Arrangement: String, Codable { case scrolling, single, pairs }
    enum Fit { case whole, width, none }
    static let zooms = 0.02...32.0, steps = [0.05, 0.1, 0.25, 0.33, 0.5, 0.67, 0.75, 1, 1.25, 1.5, 2, 3, 4, 6, 8, 16, 32]

    var document: Document { didSet { if document !== oldValue { reset() } } }
    var pdf: PDFDocument? { document as? PDFDocument }
    var picture: PictureDocument? { document as? PictureDocument }
    weak var scroller: ScrollView!
    var arrangement = Arrangement.scrolling { didSet { if arrangement != oldValue { keepPage { } } } }
    private(set) var zoom = 1.0, fit = Fit.whole
    /// The page one is at.
    private(set) var current = 0 { didSet { if current != oldValue { onCurrent() } } }
    var onCurrent: () -> Void = {}, onZoom: () -> Void = {}, onSelect: () -> Void = {}
    var openLink: (PDFDocument.Link) -> Void = { _ in }

    init(_ document: Document) { self.document = document; super.init() }
    private func reset() {
        (layers, old, places) = ([:], [:], [])
        (selection, area, chosen, drawing) = (nil, nil, nil, nil)
        current = 0
        fit = document.isPaper ? .width : .whole
        animationChanged()
        scroller.setNeedsLayout()
    }
    func firstShown() {
        fit = document.isPaper ? .width : .whole
        if document.isPaper, PreviewSettings.now.pdfAtActualSize { (fit, zoom) = (.none, 1) }
        animationChanged()
    }

    // MARK: Places

    private var places: [Rect] = [], shownCount = 0
    private static let gap = 14.0
    private var margin: Double { document.isPaper ? Self.gap : 0 }
    /// Points for each unit of the document.
    private var pointsPerUnit: Double { zoom * document.unit(pixelScale) }
    private var rows: [Range<Int>] {
        switch arrangement {
        case .single: [current..<current + 1]
        case _ where !document.isPaper: [current..<current + 1]
        case .scrolling: (0..<document.count).map { $0..<$0 + 1 }
        case .pairs: stride(from: 0, to: document.count, by: 2).map { $0..<min(document.count, $0 + 2) }
        }
    }
    private func fitted() -> Double {
        let room = scroller.bounds, unit = document.unit(pixelScale), rows = rows
        var wide = 1.0, high = 1.0
        for row in rows {
            let sizes = row.map(document.extent)
            wide = max(wide, sizes.reduce(0) { $0 + $1.width } * unit + Double(row.count - 1) * 4)
            high = max(high, sizes.map(\.height).max()! * unit)
        }
        let across = (room.width - 2 * margin) / wide, down = (room.height - 2 * margin) / high
        guard fit == .width else { return max(Self.zooms.lowerBound, min(across, down, document.isPaper ? 8 : 1)) }
        // A page as wide as a large screen would be read from far away.
        return max(Self.zooms.lowerBound, min(across, 1.6))
    }
    private func snap(_ v: Double) -> Double { (v * pixelScale).rounded() / pixelScale }

    override func naturalSize(forWidth width: Double? = nil) -> Size {
        guard document.count > 0 else { return Size(1, 1) }
        if current >= document.count { current = document.count - 1 }
        if fit != .none {
            let new = fitted()
            if new != zoom { zoom = new; Application.shared.loop.post { [weak self] in self?.onZoom() } }
        }
        var wide = 0.0, y = margin
        for row in rows {
            let sizes = row.map(document.extent)
            wide = max(wide, sizes.reduce(0) { $0 + snap($1.width * pointsPerUnit) } + Double(row.count - 1) * 4)
            y += snap(sizes.map(\.height).max()! * pointsPerUnit) + margin
        }
        return Size(wide + 2 * margin, y)
    }
    override func layout() {
        guard document.count > 0 else { return }
        let size = naturalSize()
        var all = [Rect](repeating: Rect(0, 0, 0, 0), count: document.count), y = margin + snap(max(0, (bounds.height - size.height) / 2))
        for row in rows {
            let sizes = row.map { i in let s = document.extent(i); return Size(snap(s.width * pointsPerUnit), snap(s.height * pointsPerUnit)) }, high = sizes.map(\.height).max()!
            var x = snap((bounds.width - sizes.reduce(0) { $0 + $1.width } - Double(row.count - 1) * 4) / 2)
            for (i, s) in zip(row, sizes) { all[i] = Rect(x, y + snap((high - s.height) / 2), s.width, s.height); x += s.width + 4 }
            y += high + margin
        }
        if all != places { places = all; setNeedsDisplay() }
        update()
    }
    private func isShown(_ i: Int) -> Bool { places.indices.contains(i) && places[i].width > 0 }
    private var visible: Rect { scroller.visibleRect.intersection(bounds) }
    private func inView(_ room: Double = 0) -> [Int] {
        let area = visible.insetBy(-room)
        // In a long document the first one is looked up, not looked for.
        guard arrangement != .single, document.isPaper, places.count > 50 else { return places.indices.filter { places[$0].intersects(area) } }
        var (low, high) = (0, places.count)
        while low < high { let m = (low + high) / 2; if places[m].y + places[m].height < area.y { low = m + 1 } else { high = m } }
        low = max(0, low - 2)
        var out: [Int] = []
        while low < places.count, places[low].y < area.y + area.height { if places[low].intersects(area) { out.append(low) }; low += 1 }
        return out
    }

    // MARK: Moving and zooming

    override func visibleAreaChanged() { update(); findCurrent() }
    private func findCurrent() {
        guard arrangement != .single, document.isPaper, !isPlacing else { return }
        let area = visible
        // The one that fills most of the view; the first one of a pair.
        let best = inView().max { a, b in let (x, y) = (places[a].intersection(area), places[b].intersection(area)); return (x.width * x.height, -a) < (y.width * y.height, -b) }
        if let best { current = best }
    }
    private var isPlacing = false
    /// Changes how the pages lie, and goes on showing the same one.
    private func keepPage(_ change: () -> Void) {
        guard scroller != nil, scroller.bounds.width > 0 else { return change() }
        let page = current
        isPlacing = true
        change()
        scroller.layout()
        layout()
        isPlacing = false
        go(to: page, animated: false)
    }
    /// `y` is a height on the page in units of the document.
    func go(to i: Int, y: Double = 0, animated: Bool = true) {
        guard i >= 0, i < document.count else { return }
        current = i
        if arrangement == .single || !document.isPaper {
            scroller.layout()
            layout()
            return scroller.scroll(to: Point(0, y * pointsPerUnit), animated: false)
        }
        guard isShown(i) else { return }
        scroller.scroll(to: Point(scroller.offset.x, max(0, places[i].y - margin + y * pointsPerUnit)), animated: animated && abs(places[i].y - scroller.offset.y) < scroller.bounds.height * 4)
    }
    func step(_ by: Int) {
        let by = arrangement == .pairs && document.isPaper ? by * 2 : by
        go(to: max(0, min(document.count - 1, current + by)))
    }

    func show(_ new: Fit) {
        fit = new
        keepPage {}
        onZoom()
    }
    func setZoom(_ new: Double, around point: Point? = nil) {
        let new = max(Self.zooms.lowerBound, min(Self.zooms.upperBound, new))
        fit = .none
        guard new != zoom else { return }
        let view = scroller.visibleRect, p = point ?? Point(view.x + view.width / 2, view.y + view.height / 2)
        // The place on a page under the point stays there.
        let i = places.indices.filter(isShown).min { a, b in Self.distance(p, places[a]) < Self.distance(p, places[b]) } ?? current
        let r = places.indices.contains(i) ? places[i] : Rect(0, 0, 1, 1), part = Point((p.x - r.x) / max(1, r.width), (p.y - r.y) / max(1, r.height))
        zoom = new
        lastZoom = EventLoop.now
        isPlacing = true
        scroller.layout()
        layout()
        isPlacing = false
        if isShown(i) {
            let to = places[i], q = Point(to.x + part.x * to.width, to.y + part.y * to.height)
            scroller.scroll(to: Point(q.x - (p.x - view.x), q.y - (p.y - view.y)), animated: false)
        }
        setNeedsDisplay()
        onZoom()
    }
    private static func distance(_ p: Point, _ r: Rect) -> Double { hypot(max(r.x - p.x, 0, p.x - r.x - r.width), max(r.y - p.y, 0, p.y - r.y - r.height)) }
    func zoomStep(in isIn: Bool) {
        if let next = isIn ? Self.steps.first(where: { $0 > zoom * 1.01 }) : Self.steps.last(where: { $0 < zoom * 0.99 }) { setZoom(next) }
    }
    /// Shows what is selected as large as fits.
    func zoomToArea() {
        guard let area, let r = places.indices.contains(current) ? places[current] : nil else { return }
        let room = scroller.bounds, unit = document.unit(pixelScale)
        setZoom(min(room.width / (area.width * unit), room.height / (area.height * unit)) * 0.95)
        let new = places.indices.contains(current) ? places[current] : r
        scroller.scroll(to: Point(new.x + (area.x + area.width / 2) * pointsPerUnit - room.width / 2, new.y + (area.y + area.height / 2) * pointsPerUnit - room.height / 2), animated: false)
    }
    private var zoomAtStart = 1.0, lastZoom = 0.0
    override func magnify(_ event: MagnifyEvent) -> Bool {
        if event.phase == .began { zoomAtStart = zoom }
        if event.phase == .changed { setZoom(zoomAtStart * event.scale, around: event.location) }
        return true
    }
    override func scroll(_ event: ScrollEvent) -> Bool {
        guard event.modifiers.contains(.command) || event.modifiers.contains(.control) else { return false }
        if event.delta.y != 0 { setZoom(zoom * pow(event.phase == .wheel ? 1.15 : 1.005, -event.delta.y), around: event.location) }
        return true
    }

    // MARK: Parts

    private struct Key: Hashable { var x, y: Int }
    private final class Layer {
        let scale: Double
        var parts: [Key: Image] = [:], asked: Set<Key> = []
        init(_ scale: Double) { self.scale = scale }
    }
    private static let part = 768
    private var layers: [Int: Layer] = [:], old: [Int: Layer] = [:]
    private var settling: EventLoop.Timer?

    /// Some pages look different now; what there was is shown until the new is there.
    /// What is drawn on top changed.
    func drawnChanged() { setNeedsDisplay(); update() }
    func looksChanged(_ ids: Set<Int>?) {
        for (id, layer) in layers where ids?.contains(id) ?? true {
            if document.isPaper { old[id] = layer.parts.isEmpty ? old[id] : layer }
            layers[id] = nil
        }
        if ids == nil { old = document.isPaper ? old : [:] }
        setNeedsDisplay()
        update()
    }
    private func update() {
        guard scroller != nil, scroller.bounds.width > 0, window != nil, !places.isEmpty else { return }
        // While it grows under the fingers, what there is gets stretched.
        let wait = lastZoom + 0.12 - EventLoop.now
        if wait > 0 {
            settling?.cancel()
            settling = Application.shared.loop.schedule(after: wait + 0.01) { [weak self] in self?.update() }
            return
        }
        let near = inView(scroller.bounds.height / 2), ids = Set(near.map(document.id)), area = visible
        layers = layers.filter { ids.contains($0.key) }
        old = old.filter { ids.contains($0.key) }
        for i in near {
            let id = document.id(i), r = places[i]
            _ = document.small(i)
            pdf?.prepare(i)
            // A loupe shows the page larger, and sharp.
            let loupe = pdf?.drawn(i).contains { $0.kind == .loupe } == true || drawing?.kind == .loupe && i == drawPage ? Drawn.loupeZoom : 1
            guard let scale = document.partScale(i, wanted: r.width * pixelScale * loupe / document.extent(i).width) else { layers[id] = nil; old[id] = nil; continue }
            if layers[id]?.scale != scale {
                if let last = layers[id], !last.parts.isEmpty { old[id] = last }
                layers[id] = Layer(scale)
            }
            let layer = layers[id]!, seen = area.intersection(r)
            guard !seen.isEmpty else { continue }
            let wanted = keys(of: seen.insetBy(-120).intersection(r), in: r, layer, i)
            // What is far away may go; it is quickly made again.
            if layer.parts.count > 60 { layer.parts = layer.parts.filter { wanted.contains($0.key) } }
            let size = document.extent(i), whole = (Int((size.width * scale).rounded()), Int((size.height * scale).rounded()))
            for key in wanted where layer.parts[key] == nil && !layer.asked.contains(key) {
                layer.asked.insert(key)
                let (x, y) = (key.x * Self.part, key.y * Self.part)
                document.part(i, scale: scale, x: x, y: y, width: min(Self.part, whole.0 - x), height: min(Self.part, whole.1 - y), isWanted: { [weak self, weak layer] in
                    guard let self, let layer, layers[id] === layer, let i = document.index(id: id), isShown(i) else { return false }
                    return place(of: key, in: places[i], layer, i).intersects(visible.insetBy(-200))
                }) { [weak self, weak layer] image in
                    guard let self, let layer else { return }
                    layer.asked.remove(key)
                    guard let image else { return }
                    layer.parts[key] = image
                    guard layers[id] === layer, let i = document.index(id: id), isShown(i) else { return }
                    let seen = visible.intersection(places[i])
                    if old[id] != nil, keys(of: seen, in: places[i], layer, i).allSatisfy({ layer.parts[$0] != nil }) { old[id] = nil }
                    setNeedsDisplay(place(of: key, in: places[i], layer, i))
                }
            }
        }
        placeFaces(near)
    }
    private func factor(_ r: Rect, _ layer: Layer, _ i: Int) -> Double { r.width / (document.extent(i).width * layer.scale) }
    private func keys(of seen: Rect, in r: Rect, _ layer: Layer, _ i: Int) -> [Key] {
        guard !seen.isEmpty else { return [] }
        let f = factor(r, layer, i) * Double(Self.part), size = document.extent(i)
        let (right, bottom) = (Int(((size.width * layer.scale).rounded() - 1) / Double(Self.part)), Int(((size.height * layer.scale).rounded() - 1) / Double(Self.part)))
        func span(_ from: Double, _ length: Double, _ last: Int) -> ClosedRange<Int> { let a = max(0, min(last, Int(from / f))); return a...max(a, min(last, Int((from + length) / f))) }
        let xs = span(seen.x - r.x, seen.width, max(0, right)), ys = span(seen.y - r.y, seen.height, max(0, bottom))
        return ys.flatMap { y in xs.map { Key(x: $0, y: y) } }
    }
    private func place(of key: Key, in r: Rect, _ layer: Layer, _ i: Int) -> Rect {
        let f = factor(r, layer, i), step = Double(Self.part) * f
        // On whole pixels, so that no line shows between two.
        let (x, y) = (snap(r.x + Double(key.x) * step), snap(r.y + Double(key.y) * step))
        return Rect(x, y, min(r.x + r.width, snap(r.x + Double(key.x + 1) * step)) - x, min(r.y + r.height, snap(r.y + Double(key.y + 1) * step)) - y)
    }

    // MARK: Pictures that move

    private var ticking: EventLoop.Timer?
    private func animationChanged() {
        ticking?.cancel()
        guard let picture, let wait = picture.wait else { return }
        ticking = Application.shared.loop.schedule(after: wait) { [weak self, weak picture] in
            guard let self, let picture, picture === self.picture else { return }
            if window != nil { _ = picture.step() }
            animationChanged()
        }
    }

    // MARK: Drawing

    override func draw(_ canvas: Canvas) {
        let isDark = PreviewWindow.background(theme).r < 0.5
        for i in inView(10) where isShown(i) {
            let r = places[i], id = document.id(i)
            if document.isPaper {
                canvas.shadow(r.offsetBy(0, 1), radius: 0, blur: 5, Color(0, 0, 0, isDark ? 0.5 : 0.28))
                canvas.fill(r, Color(1, 1, 1))
            }
            if let small = document.small(i) { canvas.draw(small, in: r) }
            for layer in [old[id], layers[id]].compactMap({ $0 }) {
                for (key, image) in layer.parts { let to = place(of: key, in: r, layer, i); if to.intersects(visible) { canvas.draw(image, in: to) } }
            }
            if document.cannotShow(i) {
                let text = TextLayout(tr("This page can’t be shown."), font: Font(size: 13), color: Color(0.4, 0.4, 0.4))
                canvas.draw(text, at: Point(r.x + (r.width - text.width) / 2, r.y + r.height / 2 - 8))
            }
            drawMarks(canvas, i, r)
        }
        drawPicture(canvas)
    }
    private func drawMarks(_ canvas: Canvas, _ i: Int, _ r: Rect) {
        guard let pdf, let text = pdf.text(i) else { return }
        func boxes(_ range: Range<Int>) -> [Rect] { text.rects(range).map { screen($0, i) } }
        let origin = pdf.pages[i].origin
        for (k, range) in found[origin] ?? [] {
            for box in boxes(range) { canvas.fill(box.insetBy(-1), radius: 2, k == currentFound ? Color(hex: 0xFFB300, 0.6) : Color(hex: 0xFFD54A, 0.4)) }
        }
        if let range = selected(i) { for box in boxes(range) { canvas.fill(box, Color(hex: 0x3B82F6, isFocused && window?.isActive == true ? 0.32 : 0.2)) } }
    }
    /// A box of the page in the file, where it is here.
    private func screen(_ box: Rect, _ i: Int) -> Rect {
        guard let pdf, places.indices.contains(i) else { return Rect(0, 0, 0, 0) }
        let b = box.turned(pdf.pages[i].quarters, on: pdf.sizeInFile(i)), r = places[i], f = pointsPerUnit
        return Rect(r.x + b.x * f, r.y + b.y * f, b.width * f, b.height * f)
    }
    /// The page at a point, and where that is on it in the file.
    private func spot(_ p: Point) -> (page: Int, at: Point)? {
        guard let i = inView().min(by: { Self.distance(p, places[$0]) < Self.distance(p, places[$1]) }) else { return nil }
        let r = places[i], here = Point((p.x - r.x) / pointsPerUnit, (p.y - r.y) / pointsPerUnit)
        guard let pdf else { return (i, here) }
        return (i, here.turned(4 - pdf.pages[i].quarters, on: pdf.extent(i)))
    }
    override func windowActivityChanged() { setNeedsDisplay() }
    override func focusChanged() { setNeedsDisplay() }
    override func themeChanged() { setNeedsDisplay() }

    // MARK: What was found

    /// Places by page in the file, numbered over the whole document.
    var found: [Int: [(Int, Range<Int>)]] = [:] { didSet { setNeedsDisplay() } }
    var currentFound: Int? { didSet { setNeedsDisplay() } }
    func reveal(_ range: Range<Int>, page i: Int) {
        guard let pdf else { return }
        if arrangement == .single || !inView().contains(i) { go(to: i, animated: false) }
        pdf.text(origin: pdf.pages[i].origin) { [weak self] text in
            guard let self, let text, let box = text.rects(range).first else { return }
            scroller.scrollToVisible(screen(box, i).insetBy(-40, -60).intersection(bounds), animated: true)
        }
    }

    // MARK: Selecting text

    /// Two places, the first where it began: pages by their number in the file.
    private struct Spot: Equatable { var id: Int, at: Int }
    private var selection: (from: Spot, to: Spot)? { didSet { setNeedsDisplay(); onSelect() } }
    private var grain = 1, began: Range<Int> = 0..<0, pressed: PDFDocument.Link?, pressedAt = Point(0, 0), isDragging = false
    var hasText: Bool { selectedPages.contains { !$0.range.isEmpty } }
    private func selected(_ i: Int) -> Range<Int>? { selectedPages.first { $0.page == i }?.range }
    private var selectedPages: [(page: Int, range: Range<Int>)] {
        guard let pdf, let selection, var a = pdf.index(id: selection.from.id), var b = pdf.index(id: selection.to.id) else { return [] }
        var (x, y) = (selection.from.at, selection.to.at)
        if (a, x) > (b, y) { (a, b, x, y) = (b, a, y, x) }
        return (a...b).compactMap { i in
            let end = pdf.text(i)?.characters.count ?? 0, from = i == a ? min(x, end) : 0, to = i == b ? min(y, end) : end
            return from < to ? (i, from..<to) : nil
        }
    }
    var selectedText: String { selectedPages.compactMap { part in pdf?.text(part.page)?.string(part.range) }.joined(separator: "\n") }
    /// Marks what is selected.
    func mark(_ kind: String, _ color: String) {
        guard let pdf, hasText else { return Sound.alert() }
        pdf.mark(kind, color, selectedPages.compactMap { part in pdf.text(part.page).map { (pdf.pages[part.page].origin, $0.rects(part.range)) } })
    }
    private func selectText(_ p: Point, extending: Bool, clicks: Int) {
        guard let pdf, let (page, at) = spot(p), let text = pdf.text(page), let place = text.place(near: at, within: extending ? .infinity : 40) else { if !extending { selection = nil }; return }
        let id = pdf.id(page)
        if extending, let now = selection { selection = (now.from, Spot(id: id, at: place)); return }
        grain = min(3, clicks)
        let under = text.character(at: at) ?? max(0, place - 1)
        began = grain == 1 ? place..<place : grain == 2 ? text.word(at: under) : text.line(around: under)
        selection = (Spot(id: id, at: began.lowerBound), Spot(id: id, at: began.upperBound))
    }
    private func dragText(_ p: Point) {
        guard let pdf, let start = selection?.from.id ?? nil, let (page, at) = spot(p), let text = pdf.text(page), let place = text.place(near: at), let first = pdf.index(id: start) else { return }
        let id = pdf.id(page), isBefore = (page, place) < (first, began.lowerBound)
        // Whole words or lines, if it began with one.
        let piece = grain == 1 ? place..<place : grain == 2 ? text.word(at: max(0, isBefore ? place : place - 1)) : text.line(around: place)
        selection = (Spot(id: start, at: isBefore ? began.upperBound : began.lowerBound), Spot(id: id, at: isBefore ? piece.lowerBound : max(piece.upperBound, page == first ? began.upperBound : 0)))
    }
    func selectAll() {
        if let pdf {
            // Texts that were not needed yet are read first.
            let last = pdf.count - 1
            var missing = pdf.count
            for page in pdf.pages { pdf.text(origin: page.origin) { [weak self] _ in
                missing -= 1
                guard missing == 0, let self, pdf === self.pdf, let end = pdf.text(last)?.characters.count else { return }
                selection = (Spot(id: pdf.id(0), at: 0), Spot(id: pdf.id(last), at: end))
            } }
        } else if let picture { area = Rect(0, 0, Double(picture.width), Double(picture.height)) }
    }
    func selectNothing() { if selection != nil { selection = nil }; if area != nil { area = nil }; if chosen != nil { chosen = nil } }

    // MARK: Pictures and pages: cutting and drawing

    enum Tool: Equatable { case select, draw(Drawn.Kind), sketch, instantAlpha }
    var tool = Tool.select { didSet { chosen = nil; if tool != .select { area = nil }; if tool != .instantAlpha { (alpha, isAlphaHeld) = (nil, false) }; endText(); cursorChanged() } }
    /// For what is drawn next. The width is in points on the screen; that of text too.
    var ink = Color(hex: 0xFF3B30), width = 4.0, fill: Color?, textSize = 0.0
    /// Part of the picture, in its pixels.
    private(set) var area: Rect? { didSet { setNeedsDisplay(); onSelect() } }
    /// One of those drawn, to move or delete, on `drawPage`.
    private(set) var chosen: Int? { didSet { setNeedsDisplay(); onSelect() } }
    private var drawing: Drawn? { didSet { setNeedsDisplay() } }
    private enum Grip { case new(Point), move(Point, Rect), edge(Rect, dx: Int, dy: Int), drawn(Point, Int, Drawn), resize(Int, Drawn, dx: Int, dy: Int) }
    private var grip: Grip?
    /// What is drawn on: the picture, or the PDF document where it may be changed.
    private var target: Drawable? { if let pdf { return pdf.canDraw ? pdf : nil }; return picture }
    var canDraw: Bool { target?.canDraw == true }
    /// The page that is drawn on, or of which one is chosen.
    private(set) var drawPage = 0
    private var drawnHere: [Drawn] { target?.drawn(drawPage) ?? [] }
    var chosenDrawn: Drawn? { chosen.flatMap { drawnHere[safe: $0] } }
    private var place: Rect? { places.indices.contains(current) && isShown(current) ? places[current] : nil }
    /// A place on the screen, on the page drawn on: in pixels of the picture, or points of the page in the file.
    private func pixel(_ p: Point) -> Point {
        if let pdf, places.indices.contains(drawPage) {
            let r = places[drawPage]
            return Point((p.x - r.x) / pointsPerUnit, (p.y - r.y) / pointsPerUnit).turned(4 - pdf.pages[drawPage].quarters, on: pdf.extent(drawPage))
        }
        guard let place else { return p }
        return Point((p.x - place.x) / pointsPerUnit, (p.y - place.y) / pointsPerUnit)
    }
    private func onScreen(_ r: Rect) -> Rect {
        if pdf != nil { return screen(r, drawPage) }
        let place = place ?? bounds, f = pointsPerUnit
        return Rect(place.x + r.x * f, place.y + r.y * f, r.width * f, r.height * f)
    }
    /// The size of what is drawn on, in its units.
    private var drawExtent: Size { pdf.map { $0.sizeInFile(drawPage) } ?? picture.map { Size(Double($0.width), Double($0.height)) } ?? Size(1, 1) }

    private func handles(_ r: Rect) -> [(dx: Int, dy: Int, at: Point)] {
        var out: [(dx: Int, dy: Int, at: Point)] = []
        for (dy, y) in [(-1, r.y), (0, r.y + r.height / 2), (1, r.y + r.height)] {
            for (dx, x) in [(-1, r.x), (0, r.x + r.width / 2), (1, r.x + r.width)] where dx != 0 || dy != 0 { out.append((dx, dy, Point(x, y))) }
        }
        return out
    }
    /// Those that can be made larger by their corners.
    private static func isSized(_ one: Drawn) -> Bool { one.kind != .text && one.kind != .note && one.kind != .pen && one.kind != .line && one.kind != .arrow }
    private func drawPicture(_ canvas: Canvas) {
        if let pdf { return drawOnPages(canvas, pdf) }
        guard let picture, let place else { return }
        canvas.clipped(to: place) {
            canvas.mapped(to: Rect(place.x, place.y, pointsPerUnit, pointsPerUnit)) {
                let image = picture.small(0), size = Rect(0, 0, Double(picture.width), Double(picture.height)), under = { (canvas: Canvas) in if let image { canvas.draw(image, in: size) } }
                for (i, one) in picture.drawn.enumerated() where !(isMoving && i == chosen) && i != editing?.index { one.draw(canvas, under: under) }
                drawing?.draw(canvas, under: under)
            }
        }
        drawChosen(canvas)
        if let alpha, let tint = alpha.tint { canvas.draw(tint, in: place) }
        guard let area else { return }
        let white = Color(1, 1, 1)
        let r = onScreen(area), dim = Color(0, 0, 0, 0.45)
        for part in [Rect(place.x, place.y, place.width, r.y - place.y), Rect(place.x, r.y + r.height, place.width, place.y + place.height - r.y - r.height),
                     Rect(place.x, r.y, r.x - place.x, r.height), Rect(r.x + r.width, r.y, place.x + place.width - r.x - r.width, r.height)] where !part.isEmpty { canvas.fill(part, dim) }
        canvas.stroke(r.insetBy(-1), width: 1, Color(0, 0, 0, 0.35))
        canvas.stroke(r, width: 1, white)
        if r.width > 24, r.height > 24 { drawHandles(canvas, r) }
        let text = TextLayout("\(Int(area.width)) × \(Int(area.height))", font: Font(size: 11, weight: 600), color: white), box = Rect(r.x + r.width / 2 - text.width / 2 - 7, min(r.y + r.height + 8, visible.y + visible.height - 24), text.width + 14, 18)
        canvas.fill(box, radius: 9, Color(0, 0, 0, 0.65))
        canvas.draw(text, at: Point(box.x + 7, box.y + (18 - text.height) / 2))
    }
    private func drawHandles(_ canvas: Canvas, _ r: Rect) {
        for handle in handles(r) {
            let dot = Rect(handle.at.x - 4, handle.at.y - 4, 8, 8)
            canvas.fill(dot.insetBy(-1), radius: 5, Color(0, 0, 0, 0.3))
            canvas.fill(dot, radius: 4, Color(1, 1, 1))
        }
    }
    /// What was drawn on each page in view, turned with its page.
    private func drawOnPages(_ canvas: Canvas, _ pdf: PDFDocument) {
        for i in inView(10) where isShown(i) {
            let all = pdf.drawn(i), here = i == drawPage
            guard !all.isEmpty || here && drawing != nil else { continue }
            let r = places[i], q = pdf.pages[i].quarters, size = pdf.sizeInFile(i), shown = pdf.extent(i), id = document.id(i)
            // What a loupe shows: the sharpest pictures of the page there are.
            let under = { [unowned self] (canvas: Canvas) in
                let whole = Rect(0, 0, shown.width, shown.height)
                canvas.fill(whole, Color(1, 1, 1))
                if let small = pdf.small(i) { canvas.draw(small, in: whole) }
                let f = pointsPerUnit
                for layer in [old[id], layers[id]].compactMap({ $0 }) {
                    for (key, image) in layer.parts { let to = place(of: key, in: r, layer, i); canvas.draw(image, in: Rect((to.x - r.x) / f, (to.y - r.y) / f, to.width / f, to.height / f)) }
                }
            }
            canvas.clipped(to: r) {
                canvas.mapped(to: Rect(r.x, r.y, pointsPerUnit, pointsPerUnit)) {
                    for (k, one) in all.enumerated() where !(here && (isMoving && k == chosen || k == editing?.index)) { (q == 0 ? one : one.mapped { $0.turned(q, on: size) }).draw(canvas, under: under) }
                    if here, let drawing { (q == 0 ? drawing : drawing.mapped { $0.turned(q, on: size) }).draw(canvas, under: under) }
                }
            }
        }
        drawChosen(canvas)
    }
    private func drawChosen(_ canvas: Canvas) {
        guard let chosen, drawnHere.indices.contains(chosen) else { return }
        let one = (isMoving ? drawing : nil) ?? drawnHere[chosen], r = onScreen(one.bounds).insetBy(-6)
        canvas.stroke(r, radius: 4, width: 1.5, theme.accent)
        if Self.isSized(one), tool == .select { drawHandles(canvas, r) }
    }
    private var isMoving: Bool { switch grip { case .drawn, .resize: drawing != nil; default: false } }

    /// Whether a press on a PDF page is for drawing, or for a drawn one, rather than for its text.
    private func drawsOnPage(_ event: MouseEvent) -> Bool {
        guard let pdf, pdf.canDraw, let (page, at) = spot(event.location), places[page].contains(event.location) || tool != .select else { return false }
        if tool != .select { return true }
        if page == drawPage, let chosen, drawnHere.indices.contains(chosen), handle(at: event.location) != nil { return true }
        let reach = 6 / pointsPerUnit
        return pdf.drawn(page).contains { $0.isHit(at, reach: reach) }
    }
    /// A corner or edge of the chosen one under the pointer.
    private func handle(at p: Point) -> (dx: Int, dy: Int)? {
        guard let one = chosenDrawn, Self.isSized(one), tool == .select else { return nil }
        return handles(onScreen(one.bounds).insetBy(-6)).first { abs($0.at.x - p.x) < 9 && abs($0.at.y - p.y) < 9 }.map { ($0.dx, $0.dy) }
    }

    // MARK: Instant Alpha

    /// Where it was pressed, in pixels of the picture and on the screen, how far it was dragged, and the area that would go.
    private var alpha: (seed: Point, from: Point, sample: Raster, tolerance: Double, tint: Image?)? { didSet { setNeedsDisplay() } }
    /// The area stays chosen once the mouse is let go: Delete takes it away, Escape keeps it.
    private var isAlphaHeld = false
    var hasAlphaArea: Bool { alpha != nil && isAlphaHeld }
    func removeAlphaArea() {
        guard let now = alpha, isAlphaHeld, let picture else { return }
        (alpha, isAlphaHeld) = (nil, false)
        picture.instantAlpha(at: now.seed, tolerance: now.tolerance)
    }
    private func pressAlpha(_ event: MouseEvent) {
        guard let picture, picture.canEdit, let place, place.contains(event.location), let sample = picture.sample(most: 1024) else { return Sound.alert() }
        (alpha, isAlphaHeld) = ((pixel(event.location), event.location, sample, 0.1, nil), false)
        showAlpha()
    }
    private func showAlpha() {
        guard let now = alpha, let picture else { return }
        let f = Double(now.sample.width) / Double(picture.width), seed = (Int(now.seed.x * f), Int(now.seed.y * f))
        let inside = InstantAlpha.region(now.sample, seed: seed, tolerance: now.tolerance)
        alpha?.tint = InstantAlpha.tint(inside, width: now.sample.width, height: now.sample.height)
    }
    private func dragAlpha(_ event: MouseEvent) {
        guard let now = alpha, !isAlphaHeld else { return }
        // Farther takes in more, as on the Mac.
        let tolerance = max(0.01, min(1, 0.1 + (hypot(event.location.x - now.from.x, event.location.y - now.from.y)) / 300))
        guard abs(tolerance - now.tolerance) >= 0.01 else { return }
        alpha?.tolerance = tolerance
        showAlpha()
    }
    private func releaseAlpha() { isAlphaHeld = true }

    private func pressPicture(_ event: MouseEvent) {
        if tool == .instantAlpha, pdf == nil { return pressAlpha(event) }
        guard let target else { if case .select = tool {} else { Sound.alert() }; return }
        if let pdf {
            guard let (page, _) = spot(event.location) else { return }
            if page != drawPage { endText(); chosen = nil; drawPage = page }
            _ = pdf
        } else { guard place != nil, target.canDraw || tool == .select else { if target.canDraw == false, tool != .select { Sound.alert() }; return } }
        let p = pixel(event.location), reach = 6 / pointsPerUnit, all = drawnHere
        if tool != .select {
            guard target.canDraw else { return Sound.alert() }
            if case .draw(let kind) = tool, kind == .text || kind == .note {
                if editing != nil { endText(); return }
                if let hit = all.lastIndex(where: { $0.kind == kind && $0.isHit(p, reach: reach) }) { return beginText(all[hit], hit) }
                var new = Drawn(kind: kind, points: [p], color: kind == .note ? Color(hex: 0xFFD54A) : ink, width: width / pointsPerUnit)
                new.textSize = textSize > 0 ? textSize / pointsPerUnit : 0
                return beginText(new, nil)
            }
            chosen = nil
            let kind: Drawn.Kind = if case .draw(let k) = tool { k } else { .pen }
            var new = Drawn(kind: kind, points: kind == .pen ? [p] : [p, p], color: ink, width: kind == .highlight ? 0 : width / pointsPerUnit)
            if new.isClosed { new.fill = fill }
            drawing = new
            return
        }
        if let chosen, all.indices.contains(chosen), let h = handle(at: event.location) { grip = .resize(chosen, all[chosen], dx: h.dx, dy: h.dy); return }
        if let hit = all.lastIndex(where: { $0.isHit(p, reach: reach) }), area == nil {
            chosen = hit
            if event.clickCount == 2, all[hit].kind == .text || all[hit].kind == .note { return beginText(all[hit], hit) }
            grip = .drawn(p, hit, all[hit])
            return
        }
        chosen = nil
        guard pdf == nil else { return }
        if let area {
            let r = onScreen(area)
            if let handle = handles(r).first(where: { abs($0.at.x - event.location.x) < 9 && abs($0.at.y - event.location.y) < 9 }) { grip = .edge(area, dx: handle.dx, dy: handle.dy); return }
            if area.contains(p) { grip = .move(p, area); return }
        }
        area = nil
        grip = .new(p)
    }
    private func dragPicture(_ event: MouseEvent) {
        if alpha != nil { return dragAlpha(event) }
        guard target != nil else { return }
        let p = pixel(event.location), (w, h) = (drawExtent.width, drawExtent.height), shift = event.modifiers.contains(.shift)
        if var now = drawing, !isMoving {
            if now.kind == .pen {
                if let last = now.points.last, hypot(last.x - p.x, last.y - p.y) * pointsPerUnit >= 2 { now.points.append(p) }
            } else {
                var q = p
                let a = now.points[0]
                if shift || now.kind == .loupe {
                    // Straight lines, squares and circles.
                    let (dx, dy) = (p.x - a.x, p.y - a.y)
                    if now.kind == .line || now.kind == .arrow {
                        let angle = (atan2(dy, dx) / (.pi / 4)).rounded() * .pi / 4, length = hypot(dx, dy)
                        q = Point(a.x + cos(angle) * length, a.y + sin(angle) * length)
                    } else { let side = max(abs(dx), abs(dy)); q = Point(a.x + (dx < 0 ? -side : side), a.y + (dy < 0 ? -side : side)) }
                }
                now.points[1] = q
            }
            drawing = now
            return
        }
        switch grip {
        case .new(let a):
            guard area != nil || hypot(a.x - p.x, a.y - p.y) * pointsPerUnit > 3 else { return }
            var (x, y) = (max(0, min(w, p.x)), max(0, min(h, p.y)))
            let (ax, ay) = (max(0, min(w, a.x)), max(0, min(h, a.y)))
            if shift {
                let side = min(max(abs(x - ax), abs(y - ay)), x < ax ? ax : w - ax, y < ay ? ay : h - ay)
                (x, y) = (ax + (x < ax ? -side : side), ay + (y < ay ? -side : side))
            }
            area = Self.whole(ax, ay, x, y)
        case .move(let a, let from):
            area = Rect(max(0, min(w - from.width, (from.x + p.x - a.x).rounded())), max(0, min(h - from.height, (from.y + p.y - a.y).rounded())), from.width, from.height)
        case .edge(let from, let dx, let dy):
            var (l, t, r, b) = (from.x, from.y, from.x + from.width, from.y + from.height)
            if dx < 0 { l = max(0, min(r - 1, p.x)) } else if dx > 0 { r = min(w, max(l + 1, p.x)) }
            if dy < 0 { t = max(0, min(b - 1, p.y)) } else if dy > 0 { b = min(h, max(t + 1, p.y)) }
            area = Self.whole(l, t, r, b)
        case .drawn(let a, _, let one): drawing = one.moved(p.x - a.x, p.y - a.y)
        case .resize(_, let one, let dx, let dy):
            // By the corner or edge held; Shift keeps its shape.
            let b = one.bounds, least = 4 / pointsPerUnit
            var (l, t, r, bottom) = (b.x, b.y, b.x + b.width, b.y + b.height)
            if dx < 0 { l = min(r - least, p.x) } else if dx > 0 { r = max(l + least, p.x) }
            if dy < 0 { t = min(bottom - least, p.y) } else if dy > 0 { bottom = max(t + least, p.y) }
            if shift || one.kind == .signature || one.kind == .loupe, b.width > 0, b.height > 0 {
                let ratio = b.width / b.height
                if dx == 0 { let w2 = (bottom - t) * ratio; (l, r) = (b.x + b.width / 2 - w2 / 2, b.x + b.width / 2 + w2 / 2) }
                else { let h2 = (r - l) / ratio; if dy < 0 { t = bottom - h2 } else { bottom = t + h2 } }
            }
            drawing = one.fitted(to: Rect(l, t, r - l, bottom - t))
        case nil: break
        }
    }
    private static func whole(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> Rect? {
        let (l, t) = (min(a, c).rounded(), min(b, d).rounded()), r = Rect(l, t, max(a, c).rounded() - l, max(b, d).rounded() - t)
        return r.isEmpty ? nil : r
    }
    private func releasePicture() {
        if alpha != nil { return releaseAlpha() }
        guard let target else { return }
        if case .drawn(_, let i, _) = grip, let moved = drawing, drawnHere.indices.contains(i) {
            var all = drawnHere
            all[i] = moved
            (grip, drawing) = (nil, nil)
            target.setDrawn(tr("Move", context: "undo"), all, on: drawPage)
        } else if case .resize(let i, _, _, _) = grip, let sized = drawing, drawnHere.indices.contains(i) {
            var all = drawnHere
            all[i] = sized
            (grip, drawing) = (nil, nil)
            target.setDrawn(tr("Resize", context: "undo"), all, on: drawPage)
        } else if var new = drawing {
            drawing = nil
            if tool == .sketch { new = new.recognized() }
            let r = new.bounds
            if new.kind == .pen || max(r.width, r.height) * pointsPerUnit > 4 {
                target.setDrawn(tr("Drawing", context: "undo"), drawnHere + [new], on: drawPage)
                // A shape is chosen once drawn, to move or change it at once.
                if new.isClosed || new.kind == .highlight { chosen = drawnHere.count - 1 }
            }
        }
        grip = nil
        setNeedsDisplay()
    }
    /// Another colour, fill, width or size of text, also for the one that is chosen.
    func inkChanged() {
        guard let target, let chosen, drawnHere.indices.contains(chosen) else { return }
        var all = drawnHere
        if all[chosen].kind != .note { all[chosen].color = ink }
        if all[chosen].kind != .highlight, all[chosen].kind != .note { all[chosen].width = width / pointsPerUnit }
        if all[chosen].isClosed { all[chosen].fill = fill }
        if all[chosen].kind == .text { all[chosen].textSize = textSize > 0 ? textSize / pointsPerUnit : 0 }
        target.setDrawn(tr("Change Drawing", context: "undo"), all, on: drawPage)
    }
    /// A signature, as large as one writes, in the middle of what is in view.
    func place(signature strokes: [[Point]], aspect: Double) {
        guard let target, target.canDraw else { return Sound.alert() }
        if let pdf { drawPage = max(0, min(pdf.count - 1, current)) }
        let middle = pixel(Point(visible.x + visible.width / 2, visible.y + visible.height / 2))
        // As wide as a signature on paper, at the size shown.
        let width = min(drawExtent.width * 0.45, 200 / pointsPerUnit), height = width / max(0.2, aspect)
        var new = Drawn(kind: .signature, points: [Point(middle.x - width / 2, middle.y - height / 2), Point(middle.x + width / 2, middle.y + height / 2)], color: Color(0.06, 0.07, 0.12), width: 3 / pointsPerUnit)
        new.strokes = strokes
        tool = .select
        target.setDrawn(tr("Signature", context: "undo"), drawnHere + [new], on: drawPage)
        chosen = drawnHere.count - 1
    }
    func crop() {
        guard let picture, let area else { return }
        self.area = nil
        picture.crop(area)
    }

    // MARK: Text and notes on a picture or page

    private var editing: (field: TextField, text: Drawn, index: Int?)?
    private func beginText(_ text: Drawn, _ index: Int?) {
        let isNote = text.kind == .note
        let size = isNote ? 13 : text.fontSize * pointsPerUnit, field = TextField(text.text, placeholder: isNote ? tr("Note") : "", font: Font(size: max(9, size), weight: isNote ? 400 : 600), isPlain: !isNote)
        let at = onScreen(Rect(text.points[0].x, text.points[0].y, 1, 1)), room = pdf != nil ? places[drawPage] : place ?? bounds
        field.frame = isNote ? Rect(at.x + 24, at.y, 220, 26) : Rect(at.x, at.y, max(160, room.x + room.width - at.x), max(20, size * 1.4))
        field.accessibilityLabel = isNote ? tr("Note") : pdf != nil ? tr("Text on the page") : tr("Text on the picture")
        field.onSubmit = { [weak self] _ in self?.endText(); return true }
        field.onCancel = { [weak self] in self?.endText(); return true }
        field.onLeave = { [weak self] in self?.endText() }
        editing = (field, text, index)
        addSubview(field)
        window?.focus(field)
        field.selectAll()
        setNeedsDisplay()
    }
    func endText() {
        guard let (field, text, index) = editing else { return }
        editing = nil
        let hadKeyboard = field.isFocused
        field.removeFromSuperview()
        if hadKeyboard { window?.focus(self) }
        var all = drawnHere, new = text
        new.text = field.text.trimmingCharacters(in: .whitespaces)
        if let index, all.indices.contains(index) { if new.text.isEmpty { all.remove(at: index) } else { all[index] = new } } else if !new.text.isEmpty { all.append(new) }
        target?.setDrawn(text.kind == .note ? tr("Note") : tr("Text"), all, on: drawPage)
        setNeedsDisplay()
    }
    /// What a note says, for the pointer and screen readers.
    func note(at p: Point) -> String? {
        guard let pdf, let (page, at) = spot(p) else { return nil }
        return pdf.drawn(page).last { $0.kind == .note && $0.isHit(at, reach: 2) }?.text
    }

    // MARK: Mouse and keyboard

    override var acceptsMouse: Bool { true }
    override var acceptsFocus: Bool { true }
    override var takesFocusOnClick: Bool { true }
    private var pointed = CursorShape.arrow
    override var cursor: CursorShape {
        if case .draw(let kind) = tool { return kind == .text ? .text : .crosshair }
        if tool == .sketch || tool == .instantAlpha { return .crosshair }
        return pointed
    }
    private func link(at p: Point) -> PDFDocument.Link? {
        guard let pdf, let (page, at) = spot(p), places[page].contains(p) else { return nil }
        return pdf.links(page).last { $0.box.insetBy(-1).contains(at) }
    }
    override func mouseMoved(_ event: MouseEvent) {
        var new = CursorShape.arrow
        if let pdf {
            if link(at: event.location) != nil { new = .pointingHand }
            else if let (page, at) = spot(event.location), places[page].contains(event.location), pdf.text(page)?.character(at: at) != nil { new = .text }
        } else if let area, tool == .select, let handle = handles(onScreen(area)).first(where: { abs($0.at.x - event.location.x) < 9 && abs($0.at.y - event.location.y) < 9 }) {
            new = handle.dx == 0 ? .resizeVertical : handle.dy == 0 ? .resizeHorizontal : handle.dx == handle.dy ? .resizeDiagonalDown : .resizeDiagonalUp
        }
        if new != pointed { pointed = new; cursorChanged() }
    }
    /// The press went to what is drawn on a page, and so do the moves and the release after it.
    private var isOnDrawn = false
    override func mouseDown(_ event: MouseEvent) {
        guard pdf != nil else { return pressPicture(event) }
        isOnDrawn = drawsOnPage(event)
        if isOnDrawn { selection = nil; return pressPicture(event) }
        if chosen != nil { chosen = nil }
        (pressedAt, isDragging) = (event.location, false)
        pressed = event.clickCount == 1 ? link(at: event.location) : nil
        if pressed == nil { selectText(event.location, extending: event.modifiers.contains(.shift), clicks: event.clickCount) }
    }
    override func mouseDragged(_ event: MouseEvent) {
        guard pdf != nil, !isOnDrawn else { return dragPicture(event) }
        if !isDragging, hypot(event.location.x - pressedAt.x, event.location.y - pressedAt.y) < 4 { return }
        if !isDragging, pressed != nil { pressed = nil; selectText(pressedAt, extending: false, clicks: 1) }
        isDragging = true
        dragText(event.location)
        // At an edge the pages move on.
        let area = visible
        if event.location.y < area.y + 12 { scroller.scroll(to: Point(scroller.offset.x, scroller.offset.y - 24), animated: false) }
        else if event.location.y > area.y + area.height - 12 { scroller.scroll(to: Point(scroller.offset.x, scroller.offset.y + 24), animated: false) }
    }
    override func mouseUp(_ event: MouseEvent) {
        guard pdf != nil, !isOnDrawn else { isOnDrawn = false; return releasePicture() }
        if let pressed, !isDragging { openLink(pressed) }
        pressed = nil
        if let now = selection, now.from == now.to { selection = nil }
    }
    override func menu(for event: MouseEvent) -> Menu? {
        if let pdf {
            guard let (page, at) = spot(event.location) else { return nil }
            if !hasText, let text = pdf.text(page), let i = text.character(at: at) {
                let word = text.word(at: i)
                selection = (Spot(id: pdf.id(page), at: word.lowerBound), Spot(id: pdf.id(page), at: word.upperBound))
            }
            var items = (hasText ? LookUp.item(for: selectedText).map { [$0, .separator] } : nil) ?? []
            items.append(MenuItem(tr("Copy"), isEnabled: hasText) { [unowned self] in perform(.copy) })
            if let link = link(at: event.location), let uri = link.uri { items += [MenuItem(tr("Open Link")) { [unowned self] in openLink(link) }, MenuItem(tr("Copy Link")) { Clipboard.shared.copy(uri) }] }
            items += [.separator, MenuItem(tr("Highlight"), isEnabled: hasText && pdf.canEdit) { [unowned self] in mark("highlight", PreviewSettings.now.highlight) },
                      MenuItem(tr("Underline"), isEnabled: hasText && pdf.canEdit) { [unowned self] in mark("underline", "e5484d") }, MenuItem(tr("Strikethrough"), isEnabled: hasText && pdf.canEdit) { [unowned self] in mark("strike", "e5484d") }]
            if pdf.marks(page).contains(where: { $0.contains(at) }) { items.append(MenuItem(tr("Remove Mark"), isEnabled: pdf.canEdit) { pdf.unmark(page, at: at) }) }
            if let hit = pdf.drawn(page).lastIndex(where: { $0.isHit(at, reach: 6 / pointsPerUnit) }) {
                (drawPage, chosen) = (page, hit)
                items += [.separator, MenuItem(tr("Delete"), isEnabled: pdf.canEdit) { [unowned self] in perform(.delete) }]
            }
            return Menu(items)
        }
        guard let picture else { return nil }
        let p = pixel(event.location)
        if tool == .select, let hit = picture.drawn.lastIndex(where: { $0.isHit(p, reach: 6 / pointsPerUnit) }) { chosen = hit }
        return Menu([
            MenuItem(tr("Copy")) { [unowned self] in perform(.copy) }, MenuItem(tr("Crop"), isEnabled: area != nil && picture.canEdit) { [unowned self] in crop() },
            MenuItem(tr("Delete"), isEnabled: chosen != nil) { [unowned self] in perform(.delete) }, .separator,
            MenuItem(tr("Rotate Left"), isEnabled: picture.canEdit) { picture.turn(.left) }, MenuItem(tr("Rotate Right"), isEnabled: picture.canEdit) { picture.turn(.right) },
        ])
    }

    override func canPerform(_ command: EditCommand) -> Bool {
        switch command {
        case .copy: pdf.map { hasText && $0.info.mayCopy } ?? true
        case .selectAll: true
        case .delete: chosenDrawn != nil || hasAlphaArea
        default: false
        }
    }
    override func perform(_ command: EditCommand) {
        switch command {
        case .copy:
            if pdf != nil { return Clipboard.shared.copy(selectedText) }
            picture?.pixels(area) { raster in
                Application.shared.loop.inBackground({ raster?.png }) { if let png = $0 { Clipboard.shared.copy(png: png) } else { Sound.alert() } }
            }
        case .selectAll: selectAll()
        case .delete:
            if hasAlphaArea { return removeAlphaArea() }
            guard let target, let chosen, drawnHere.indices.contains(chosen) else { return }
            var all = drawnHere
            all.remove(at: chosen)
            self.chosen = nil
            target.setDrawn(tr("Delete"), all, on: drawPage)
        default: break
        }
    }
    override func keyDown(_ event: KeyEvent) -> Bool {
        switch (event.key, event.modifiers) {
        case (.escape, []) where alpha != nil: (alpha, isAlphaHeld) = (nil, false); return true
        case (.deleteBackward, []) where hasAlphaArea, (.deleteForward, []) where hasAlphaArea: removeAlphaArea(); return true
        case (.escape, []):
            guard selection != nil || area != nil || chosen != nil || tool != .select else { return false }
            if tool != .select { tool = .select; onSelect() } else { selectNothing() }
            return true
        case (.deleteBackward, []) where chosen != nil, (.deleteForward, []) where chosen != nil: perform(.delete); return true
        case (.left, []), (.right, []), (.up, []), (.down, []):
            let (dx, dy): (Double, Double) = event.key == .left ? (-1, 0) : event.key == .right ? (1, 0) : event.key == .up ? (0, -1) : (0, 1)
            if let target, let chosen, drawnHere.indices.contains(chosen) {
                var all = drawnHere
                all[chosen] = all[chosen].moved(dx / (pdf != nil ? pointsPerUnit : 1), dy / (pdf != nil ? pointsPerUnit : 1))
                target.setDrawn(tr("Move", context: "undo"), all, on: drawPage)
                return true
            }
            guard dx != 0, zoomedOut || !document.isPaper && fit == .whole else { return false }
            onStep(Int(dx))
            return true
        case (.pageDown, []) where arrangement == .single || !document.isPaper, (.space, []) where arrangement == .single: onStep(1); return true
        case (.pageUp, []) where arrangement == .single || !document.isPaper, (.space, .shift) where arrangement == .single: onStep(-1); return true
        default: return false
        }
    }
    /// To the next page or picture.
    var onStep: (Int) -> Void = { _ in }
    private var zoomedOut: Bool { scroller.visibleRect.width >= bounds.width - 1 }

    // MARK: For people who cannot see it

    private var faces: [Int: Face] = [:]
    private func placeFaces(_ near: [Int]) {
        let ids = Set(near.map(document.id))
        for (id, face) in faces where !ids.contains(id) || face.document !== document { face.removeFromSuperview(); faces[id] = nil }
        for i in near {
            let id = document.id(i), face = faces[id] ?? { let new = Face(document, id); faces[id] = new; addSubview(new); return new }()
            if face.frame != places[i] { face.frame = places[i] }
        }
    }
    /// Stands where a page is and tells what is on it.
    private final class Face: View {
        let document: Document, id: Int
        init(_ document: Document, _ id: Int) { (self.document, self.id) = (document, id); super.init() }
        override var accessibility: Accessibility? {
            guard let i = document.index(id: id) else { return nil }
            guard let pdf = document as? PDFDocument else {
                let size = document.extent(i)
                return Accessibility(.image, label: document.name, value: tr("\(Int(size.width)) by \(Int(size.height)) pixels"))
            }
            var element = Accessibility(.textArea, label: tr("Page \(pdf.label(i))"))
            guard let text = pdf.text(i), !text.lines.isEmpty else { return element }
            let f = frame.width / pdf.extent(i).width, size = pdf.sizeInFile(i), quarters = pdf.pages[i].quarters
            element.text = .init(lines: text.lines.enumerated().map { n, line in
                var inWord = false, top = Double.infinity, bottom = 0.0
                var characters = line.map { k -> Accessibility.Text.Character in
                    let b = text.boxes[k].turned(quarters, on: size), isSpace = text.characters[k].properties.isWhitespace
                    defer { inWord = !isSpace }
                    if b.height > 0 { top = min(top, b.y * f); bottom = max(bottom, (b.y + b.height) * f) }
                    return .init(string: String(text.characters[k]), x: b.x * f, width: b.width * f, startsWord: !isSpace && !inWord)
                }
                if n < text.lines.count - 1, let last = characters.last { characters.append(.init(string: "\n", x: last.x + last.width, width: 0, startsWord: false)) }
                return .init(characters: characters, isRightToLeft: false, y: top.isFinite ? top : 0, height: max(1, bottom - (top.isFinite ? top : 0)))
            }, anchor: 0, caret: 0)
            return element
        }
    }
}

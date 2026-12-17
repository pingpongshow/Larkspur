import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// One page of the window.
protocol ClockPage: View {
    /// Shows the settings as they are now.
    func refresh()
    /// Once a second while it is showing.
    func tick()
    /// What the plus button and Command-N do.
    var addTitle: String? { get }
    func add()
}
extension ClockPage { func tick() {}; var addTitle: String? { nil }; func add() {} }

/// Tiles, or a few words where there are none.
class TilePage: View {
    let grid: TileGrid, scroller: ScrollView
    let none: Label
    init(_ name: String, least: Double, height: Double, none: String) {
        grid = TileGrid(least: least, height: height)
        grid.accessibilityLabel = name
        scroller = ScrollView(grid)
        self.none = Label(none, font: Font(size: 20, weight: 500), isSecondary: true, alignment: .center)
        super.init()
        addSubview(scroller)
        addSubview(self.none)
    }
    func show(_ tiles: [Tile]) { none.isHidden = !tiles.isEmpty; grid.show(tiles); scroller.setNeedsLayout() }
    override func layout() {
        scroller.frame = bounds
        none.frame = Rect(0, (bounds.height / 2 - 20).rounded(), bounds.width, 30)
    }
}

/// A map of the world with the cities, where it is day and night, and their clocks below in a row.
final class WorldPage: View, ClockPage {
    private let map = CityMap(), row = ClockRow(), scroller: ScrollView, none = Label(tr("No World Clocks"), font: Font(size: 15, weight: 500), isSecondary: true, alignment: .center)
    private var tiles: [WorldTile] = [], minute = -1
    static let rowHeight = 182.0

    override init(frame: Rect = Rect(0, 0, 0, 0)) {
        scroller = ScrollView(row)
        scroller.fitsWidth = false
        super.init(frame: frame)
        row.accessibilityLabel = tr("World clocks")
        row.onMove = { from, to in
            ClockSettings.store.change { s in
                guard s.cities.indices.contains(from) else { return }
                let city = s.cities.remove(at: from)
                s.cities.insert(city, at: min(max(0, to), s.cities.count))
            }
        }
        [map, scroller, none].forEach(addSubview)
    }
    var addTitle: String? { tr("Add City…") }

    func refresh() {
        let cities = ClockSettings.now.cities
        map.cities = cities
        guard cities != tiles.map(\.city) || cities.map(\.latitude) != tiles.map(\.city.latitude) else { return tiles.forEach { $0.formatChanged() } }
        var old = tiles
        tiles = cities.map { city in
            if let i = old.firstIndex(where: { $0.city == city }) { return old.remove(at: i) }
            let tile = WorldTile(city)
            tile.removeLabel = tr("Remove \(city.name)")
            tile.onRemove = { ClockSettings.store.change { $0.cities.removeAll { $0 == city } } }
            tile.contextMenu = {
                let all = ClockSettings.now.cities, i = all.firstIndex(of: city) ?? 0
                func move(_ to: Int) { ClockSettings.store.change { $0.cities.remove(at: i); $0.cities.insert(city, at: to) } }
                return Menu([MenuItem(tr("Move to the Start"), isEnabled: i > 0) { move(0) }, MenuItem(tr("Move Back"), isEnabled: i > 0) { move(i - 1) },
                             MenuItem(tr("Move On"), isEnabled: i < all.count - 1) { move(i + 1) }, .separator, MenuItem(tr("Remove")) { ClockSettings.store.change { $0.cities.removeAll { $0 == city } } }])
            }
            return tile
        }
        row.show(tiles)
        none.isHidden = !tiles.isEmpty
        scroller.setNeedsLayout()
        setNeedsLayout()
    }
    func tick() {
        tiles.forEach { $0.tick() }
        // The map and the times on it change once a minute.
        let now = Calendar.current.component(.minute, from: Date())
        if now != minute { minute = now; map.setNeedsDisplay(); map.accessibilityChanged() }
    }
    func add() {
        guard let window else { return }
        let all = Cities.all, now = Date()
        Chooser(tr("Add City"), list: tr("Cities"), choices: all.map { one in
            let offset = SystemClock.title(one.city.zone, at: now).components(separatedBy: ", ").last ?? ""
            return ("\(one.city.name), \(one.country) — \(offset)", SystemClock.city(one.city.zone))
        }, confirm: tr("Add")) { i in
            ClockSettings.store.change { if !$0.cities.contains(all[i].city) { $0.cities.append(all[i].city) } }
        }.show(on: window)
    }
    override func layout() {
        let rowHeight = min(Self.rowHeight, bounds.height * 0.5)
        map.frame = Rect(0, 0, bounds.width, bounds.height - rowHeight)
        scroller.frame = Rect(0, bounds.height - rowHeight, bounds.width, rowHeight)
        none.frame = Rect(0, bounds.height - rowHeight / 2 - 12, bounds.width, 24)
    }
    override func draw(_ canvas: Canvas) {
        canvas.fill(Rect(0, (map.frame.y + map.frame.height), bounds.width, bounds.height - (map.frame.y + map.frame.height)), theme.windowBackground.mixed(with: theme.text, 0.03))
        canvas.fill(Rect(0, (map.frame.y + map.frame.height), bounds.width, 1), theme.separator)
    }
}

/// The land, the night, the lines of the time zones and the cities with their time.
final class CityMap: View {
    var cities: [City] = [] { didSet { if cities.map(\.name) != oldValue.map(\.name) || cities.map(\.latitude) != oldValue.map(\.latitude) { setNeedsDisplay(); accessibilityChanged() } } }
    private var names: [String: CachedText] = [:], times: [String: CachedText] = [:]
    private var dark: Bool { Theme.appearance == .dark }

    /// The map as wide as it can be, in the middle.
    private var mapRect: Rect {
        let ratio = WorldMap.extent.height / WorldMap.extent.width
        var w = bounds.width, h = w * ratio
        if h > bounds.height { h = bounds.height; w = h / ratio }
        return Rect(((bounds.width - w) / 2).rounded(), ((bounds.height - h) / 2).rounded(), w, h)
    }
    override func draw(_ canvas: Canvas) {
        let sea = dark ? Color(hex: 0x1B1C1F) : Color(hex: 0xE9EBEF), land = dark ? Color(hex: 0x45474D) : Color(hex: 0xC5C9D1)
        canvas.fill(bounds, sea)
        let r = mapRect, now = Date()
        // The zones, one an hour.
        for i in 0..<24 {
            let x = (r.x + (Double(i) + 0.5) * r.width / 24).rounded() + 0.5
            canvas.line(from: Point(x, bounds.y), to: Point(x, bounds.height), width: 1, theme.text.opacity(dark ? 0.05 : 0.06))
        }
        WorldMap.draw(canvas, in: r, land: land, night: Color(0, 0, 0, dark ? 0.12 : 0.07), terminator: dark ? Color(1, 1, 1, 0.55) : Color(0, 0, 0, 0.28), at: now)
        drawCities(canvas, r, now)
    }
    private func drawCities(_ canvas: Canvas, _ r: Rect, _ now: Date) {
        var taken: [Rect] = []
        let nameFont = Font(size: 11, weight: 650), timeFont = Font(size: 10, weight: 450)
        for city in cities {
            guard let place = Cities.locate(city) else { continue }
            let p = WorldMap.point(latitude: place.latitude, longitude: place.longitude, in: r), format = RegionSettings.format("jmm")
            format.timeZone = TimeZone(identifier: city.zone)
            let time = format.string(from: now)
            let nameWidth = TextLayout(city.name, font: nameFont, color: theme.text).width, timeWidth = TextLayout(time, font: timeFont, color: theme.text).width
            let w = max(nameWidth, timeWidth), h = 26.0
            // Beside the dot, else on its other side, else above or below.
            let tries = [Rect(p.x + 7, p.y - 7, w, h), Rect(p.x - 7 - w, p.y - 7, w, h), Rect(p.x - w / 2, p.y - 6 - h, w, h), Rect(p.x - w / 2, p.y + 6, w, h)]
            let label = tries.first { t in bounds.insetBy(2).intersection(t) == t && !taken.contains { $0.intersects(t) } } ?? tries[0]
            taken.append(label)
            canvas.fill(Rect(p.x - 4, p.y - 4, 8, 8), radius: 4, Color(1, 1, 1, dark ? 0.9 : 1))
            canvas.fill(Rect(p.x - 3, p.y - 3, 6, 6), radius: 3, Colors.hand)
            let ink = dark ? Color(1, 1, 1) : Color(hex: 0x1D1E22)
            canvas.shadowed(blur: 3, dark ? Color(0, 0, 0, 0.8) : Color(1, 1, 1, 0.9)) {
                names[city.name, default: CachedText()].draw(city.name, in: Rect(label.x, label.y, w + 2, 14), font: nameFont, color: ink, on: canvas)
                times[city.name, default: CachedText()].draw(time, in: Rect(label.x, label.y + 13, w + 2, 13), font: timeFont, color: ink.opacity(0.85), on: canvas)
            }
        }
    }
    override var accessibility: Accessibility? {
        let format = RegionSettings.format("jmm")
        let words = cities.map { city in format.timeZone = TimeZone(identifier: city.zone); return "\(city.name) \(format.string(from: Date()))" }
        return Accessibility(.image, label: tr("World map"), value: words.joined(separator: ", "))
    }
}

/// Clocks next to each other; one can be dragged to another place.
final class ClockRow: View {
    static let width = 168.0, gap = 12.0, side = 16.0
    var onMove: (_ from: Int, _ to: Int) -> Void = { _, _ in }
    private var dragged: (tile: Tile, start: Double, x: Double)?
    /// In the order of the settings; the views change theirs while one is dragged.
    private var tiles: [Tile] = []
    func show(_ new: [Tile]) {
        tiles = new
        for view in subviews where !new.contains(where: { $0 === view }) { view.removeFromSuperview() }
        for view in new where view.superview == nil {
            addSubview(view)
            view.onDrag = { [unowned self] tile, phase, x in drag(tile, phase, x) }
        }
        arrangeSubviews(new)
        setNeedsLayout()
        accessibilityChanged()
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size {
        let count = Double(tiles.count)
        return Size(max(width ?? 0, count * (Self.width + Self.gap) - Self.gap + 2 * Self.side), WorldPage.rowHeight)
    }
    private func x(_ i: Int) -> Double {
        let used = Double(tiles.count) * (Self.width + Self.gap) - Self.gap
        // In the middle while they all fit.
        let start = used + 2 * Self.side < bounds.width ? ((bounds.width - used) / 2).rounded() : Self.side
        let n = Theme.isRightToLeft ? tiles.count - 1 - i : i
        return start + Double(n) * (Self.width + Self.gap)
    }
    override func layout() {
        let h = bounds.height - 2 * 14
        let shown = order()
        for (i, tile) in shown.enumerated() {
            if let dragged, dragged.tile === tile { tile.frame = Rect(dragged.x, 14, Self.width, h); continue }
            tile.frame = Rect(x(i), 14, Self.width, h)
        }
        // The one that is dragged lies above the others.
        if let dragged { dragged.tile.removeFromSuperview(); addSubview(dragged.tile) }
    }
    /// Where each would stand if the dragged one were let go here.
    private func order() -> [Tile] {
        var all = tiles
        guard let dragged, let from = all.firstIndex(where: { $0 === dragged.tile }) else { return all }
        all.remove(at: from)
        all.insert(dragged.tile, at: target())
        return all
    }
    private func target() -> Int {
        guard let dragged else { return 0 }
        let center = dragged.x + Self.width / 2, count = tiles.count
        var best = 0
        for i in 0..<count where abs(x(i) + Self.width / 2 - center) < abs(x(best) + Self.width / 2 - center) { best = i }
        return best
    }
    private func drag(_ tile: Tile, _ phase: Tile.DragPhase, _ x: Double) {
        switch phase {
        case .began: dragged = (tile, x - tile.frame.x, tile.frame.x)
        case .moved: if let d = dragged { dragged = (d.tile, d.start, max(0, min(bounds.width - Self.width, x - d.start))) }
        case .ended:
            guard let from = tiles.firstIndex(where: { $0 === tile }) else { dragged = nil; return }
            let to = target()
            dragged = nil
            // The order of the views is that of the settings until these say otherwise.
            if to != from { onMove(from, to) }
        }
        setNeedsLayout()
    }
    override var accessibility: Accessibility? { Accessibility(.list, label: accessibilityLabel) }
}

final class WorldTile: Tile {
    let city: City
    private let zone: TimeZone
    private var calendar = Calendar(identifier: .gregorian), format = DateFormatter()
    private var title = CachedText(), ahead = CachedText(), sun = CachedText(), figures: [CachedText] = Array(repeating: CachedText(), count: 12)
    private var said = ""
    init(_ city: City) {
        self.city = city
        zone = TimeZone(identifier: city.zone) ?? .current
        super.init()
        calendar.timeZone = zone
        formatChanged()
    }
    func formatChanged() { format = RegionSettings.format("jmm"); format.timeZone = zone; setNeedsDisplay() }
    func tick() {
        setNeedsDisplay()
        // Screen readers hear of it once a minute.
        let new = words(Date())
        if new != said { said = new; accessibilityChanged() }
    }
    private func difference(_ now: Date) -> (day: String, offset: Int) {
        var here = calendar
        here.timeZone = .current
        func day(_ c: Calendar) -> Int { let d = c.dateComponents([.year, .month, .day], from: now); return d.year! * 10000 + d.month! * 100 + d.day! }
        let there = day(calendar), home = day(here)
        return (there == home ? tr("Today") : there > home ? tr("Tomorrow") : tr("Yesterday"), zone.secondsFromGMT(for: now) - TimeZone.current.secondsFromGMT(for: now))
    }
    /// The next sunrise or sunset there, as on the Mac: whichever comes first today, else tomorrow's sunrise.
    private func sunText(_ now: Date) -> String? {
        guard let place = Cities.locate(city) else { return nil }
        let today = WorldMap.sunTimes(latitude: place.latitude, longitude: place.longitude, on: now, in: zone)
        if let rise = today.rise, rise > now { return tr("Sunrise: \(format.string(from: rise))") }
        if let set = today.set, set > now { return tr("Sunset: \(format.string(from: set))") }
        let tomorrow = WorldMap.sunTimes(latitude: place.latitude, longitude: place.longitude, on: now.addingTimeInterval(86400), in: zone)
        if let rise = tomorrow.rise { return tr("Sunrise: \(format.string(from: rise))") }
        // Near the poles the sun may not rise or set for weeks.
        return today.rise == nil && today.set == nil ? nil : tr("Sunset: \(format.string(from: today.set ?? now))")
    }
    private func words(_ now: Date) -> String {
        let d = difference(now)
        return [format.string(from: now), d.day, Span.aheadWords(d.offset), sunText(now)].compactMap { $0 }.joined(separator: ", ")
    }

    override func drawContent(_ canvas: Canvas) {
        let now = Date(), d = difference(now), w = bounds.width
        let parts = calendar.dateComponents([.hour, .minute, .second], from: now)
        drawFace(canvas, Rect(((w - 96) / 2).rounded(), 12, 96, 96), parts.hour!, parts.minute!, parts.second!)
        title.draw("\(city.name), \(format.string(from: now))", in: Rect(8, 114, w - 16, 16), font: Font(size: 12, weight: 600), color: theme.text, alignment: .center, on: canvas)
        ahead.draw("\(d.day), \(Span.ahead(d.offset))", in: Rect(6, 131, w - 12, 15), font: Font(size: 11), color: theme.secondaryText, alignment: .center, on: canvas)
        if let s = sunText(now) { sun.draw(s, in: Rect(6, 146, w - 12, 15), font: Font(size: 11), color: theme.secondaryText, alignment: .center, on: canvas) }
    }
    /// Light by day and dark by night.
    private func drawFace(_ canvas: Canvas, _ r: Rect, _ hour: Int, _ minute: Int, _ second: Int) {
        let isDay = (6..<18).contains(hour), paper = isDay ? Color(hex: 0xFFFFFF) : Color(hex: 0x1C1C1F), ink = isDay ? Color(hex: 0x1D1E22) : Color(hex: 0xF4F4F7)
        let c = Point(r.x + r.width / 2, r.y + r.height / 2), radius = r.width / 2
        func at(_ turn: Double, _ length: Double) -> Point { Point(c.x + sin(turn * 2 * .pi) * length, c.y - cos(turn * 2 * .pi) * length) }
        canvas.shadow(r.offsetBy(0, 1), radius: radius, blur: 4, Color(0, 0, 0, 0.18))
        canvas.fill(r, radius: radius, paper)
        canvas.stroke(r, radius: radius, width: 1, isDay ? Color(0, 0, 0, 0.08) : Color(1, 1, 1, 0.12))
        for i in 0..<12 {
            let p = at(Double(i) / 12, radius - 11)
            figures[i].draw("\(i == 0 ? 12 : i)", in: Rect(p.x - 10, p.y - 8, 20, 16), font: Font(size: 10.5, weight: 600), color: ink, alignment: .center, on: canvas)
        }
        func hand(_ turn: Double, _ length: Double, _ width: Double, _ color: Color, tail: Double = 0) {
            canvas.line(from: at(turn, -tail), to: at(turn, length), width: width, color)
        }
        let minutes = Double(minute) + Double(second) / 60
        hand((Double(hour % 12) + minutes / 60) / 12, 22, 3.6, ink)
        hand(minutes / 60, 34, 2.6, ink)
        hand(Double(second) / 60, 38, 1.1, Colors.hand, tail: 8)
        canvas.fill(Rect(c.x - 3.2, c.y - 3.2, 6.4, 6.4), radius: 3.2, Colors.hand)
        canvas.fill(Rect(c.x - 1.2, c.y - 1.2, 2.4, 2.4), radius: 1.2, paper)
    }
    override var accessibility: Accessibility? { Accessibility(.listItem, label: city.name + ", " + words(Date())) }
}

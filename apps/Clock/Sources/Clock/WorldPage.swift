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

final class WorldPage: TilePage, ClockPage {
    private var tiles: [WorldTile] = [], timer: EventLoop.Timer?
    init() { super.init(tr("World clocks"), least: 168, height: 208, none: tr("No World Clocks")) }
    var addTitle: String? { tr("Add City…") }

    func refresh() {
        let cities = ClockSettings.now.cities
        guard cities != tiles.map(\.city) else { return tiles.forEach { $0.formatChanged() } }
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
        show(tiles)
    }
    func tick() { tiles.forEach { $0.tick() } }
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
}

final class WorldTile: Tile {
    let city: City
    private let zone: TimeZone
    private var calendar = Calendar(identifier: .gregorian), format = DateFormatter()
    private var name = CachedText(), time = CachedText(), ahead = CachedText(), figures: [CachedText] = Array(repeating: CachedText(), count: 12)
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
    private func difference(_ now: Date) -> (day: String, ahead: String) {
        var here = calendar
        here.timeZone = .current
        func day(_ c: Calendar) -> Int { let d = c.dateComponents([.year, .month, .day], from: now); return d.year! * 10000 + d.month! * 100 + d.day! }
        let there = day(calendar), home = day(here)
        return (there == home ? tr("Today") : there > home ? tr("Tomorrow") : tr("Yesterday"), Span.ahead(zone.secondsFromGMT(for: now) - TimeZone.current.secondsFromGMT(for: now)))
    }
    private func words(_ now: Date) -> String { let d = difference(now); return "\(format.string(from: now)), \(d.day), \(d.ahead)" }

    override func drawContent(_ canvas: Canvas) {
        let now = Date(), d = difference(now), w = bounds.width
        let parts = calendar.dateComponents([.hour, .minute, .second], from: now)
        drawFace(canvas, Rect(((w - 112) / 2).rounded(), 14, 112, 112), parts.hour!, parts.minute!, parts.second!)
        name.draw(city.name, in: Rect(10, 134, w - 20, 20), font: Font(size: 14, weight: 600), color: theme.text, alignment: .center, on: canvas)
        time.draw(format.string(from: now), in: Rect(10, 154, w - 20, 20), font: Font(size: 14), color: theme.text, alignment: .center, on: canvas)
        ahead.draw(d.day == "Today" ? d.ahead : "\(d.day), \(d.ahead.lowercased())", in: Rect(6, 175, w - 12, 18), font: Font(size: 11.5), color: theme.secondaryText, alignment: .center, on: canvas)
    }
    /// Light by day and dark by night.
    private func drawFace(_ canvas: Canvas, _ r: Rect, _ hour: Int, _ minute: Int, _ second: Int) {
        let isDay = (6..<18).contains(hour), paper = isDay ? Color(hex: 0xFFFFFF) : Color(hex: 0x26272E), ink = isDay ? Color(hex: 0x1D1E22) : Color(hex: 0xF4F4F7)
        let c = Point(r.x + r.width / 2, r.y + r.height / 2), radius = r.width / 2
        func at(_ turn: Double, _ length: Double) -> Point { Point(c.x + sin(turn * 2 * .pi) * length, c.y - cos(turn * 2 * .pi) * length) }
        canvas.shadow(r.offsetBy(0, 1), radius: radius, blur: 4, Color(0, 0, 0, 0.18))
        canvas.fill(r, radius: radius, paper)
        canvas.stroke(r, radius: radius, width: 1, isDay ? Color(0, 0, 0, 0.08) : Color(1, 1, 1, 0.12))
        for i in 0..<12 {
            let p = at(Double(i) / 12, radius - 12)
            figures[i].draw("\(i == 0 ? 12 : i)", in: Rect(p.x - 10, p.y - 8, 20, 16), font: Font(size: 11, weight: 500), color: ink, alignment: .center, on: canvas)
        }
        func hand(_ turn: Double, _ length: Double, _ width: Double, _ color: Color, tail: Double = 0) {
            canvas.line(from: at(turn, -tail), to: at(turn, length), width: width, color)
        }
        let minutes = Double(minute) + Double(second) / 60
        hand((Double(hour % 12) + minutes / 60) / 12, 25, 4, ink)
        hand(minutes / 60, 38, 3, ink)
        hand(Double(second) / 60, 42, 1.2, Colors.hand, tail: 9)
        canvas.fill(Rect(c.x - 3.5, c.y - 3.5, 7, 7), radius: 3.5, Colors.hand)
        canvas.fill(Rect(c.x - 1.3, c.y - 1.3, 2.6, 2.6), radius: 1.3, paper)
    }
    override var accessibility: Accessibility? { Accessibility(.listItem, label: city.name + ", " + words(Date())) }
}

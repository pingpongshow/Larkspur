import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

typealias Place = WeatherSettings.Place

final class WeatherWindow {
    private(set) static var current: WeatherWindow?
    static func show(token: String? = nil) {
        if current == nil { current = WeatherWindow() }
        current!.window.activate(token: token)
    }

    let window: Window
    private let field = SearchField(tr("Add a city")), list = Stack(.vertical, spacing: 8, insets: Insets(top: 4, left: 10, bottom: 12, right: 10), alignment: .fill)
    private let sky = SkyView(), holder: Holder, weather = Weather.shared
    private(set) var chosen: Place?
    private var found: [Place]?, hasNoAnswer = false, search: EventLoop.Timer?, asked = 0
    private var watching: Observation?, timer: EventLoop.Timer?
    private var tiles: [PlaceTile] = []
    private var shown: Shown?
    private struct Shown: Equatable {
        var place: Place?, forecast: Forecast?, hasFailed: Bool, fahrenheit: Bool, minute: Int, region: RegionSettings
        var units: [String?]
    }

    private init() {
        window = Window(title: tr("Weather"), size: Size(1000, 720), minimumSize: Size(620, 420), isFullHeight: true)
        window.hasClearTitleBar = true
        holder = Holder(sky)
        let side = SidebarBackground(Side(field, ScrollView(list)))
        window.content.addSubview(Filling(SplitView(side: side, main: holder, length: 250, limits: 220...340, canCollapse: false)))
        list.accessibilityLabel = tr("Places")
        chosen = weather.places.first
        field.onChange = { [unowned self] text in
            search?.cancel()
            if text.trimmingCharacters(in: .whitespaces).count < 2 { asked += 1; (found, hasNoAnswer) = (nil, false); return showList() }
            // Not for each letter, but once the hand rests.
            search = Application.shared.loop.schedule(after: 0.45) { [weak self] in self?.look(for: text) }
        }
        field.onClear = { [unowned self] in stopSearching() }
        field.onLeave = { [unowned self] in stopSearching(); window.focus(nil) }
        field.onEnter = { [unowned self] in if let first = found?.first { add(first) } else { look(for: field.text) } }
        weather.wantsAir = true
        watching = weather.observe { [unowned self] in refresh() }
        timer = Application.shared.loop.schedule(after: 60, every: 60) { [unowned self] in weather.refresh(all: true); refresh() }
        window.onClose = { [unowned self] in
            timer?.cancel(); search?.cancel()
            watching = nil
            Self.current = nil
        }
        weather.refresh(all: true)
        refresh()
        if weather.places.isEmpty { field.edit() }
    }

    func refresh() {
        let places = weather.places
        if chosen == nil || !places.contains(chosen!) { chosen = places.first }
        let forecast = chosen.flatMap(weather.forecast)
        let new = Shown(place: chosen, forecast: forecast, hasFailed: weather.hasFailed, fahrenheit: WeatherSettings.store.settings.usesFahrenheit, minute: Int(Date().timeIntervalSince1970 / 60), region: RegionSettings.store.settings, units: Self.units)
        if new != shown {
            let isSame = shown?.place == new.place
            shown = new
            sky.forecast = forecast
            sky.setNeedsDisplay()
            if let chosen, let forecast { holder.show(Board(chosen, forecast), keepsPlace: isSame) } else { holder.show(Message(hasPlace: chosen != nil, hasFailed: weather.hasFailed), keepsPlace: false) }
        }
        if found == nil, !hasNoAnswer { showList() }
        window.title = chosen.map { tr("Weather — \($0.name)") } ?? tr("Weather")
        MainMenu.refresh()
    }
    private static var units: [String?] { let s = WeatherSettings.store.settings; return [s.speed?.rawValue, s.depth?.rawValue, s.pressure?.rawValue, s.distance?.rawValue] }
    func choose(_ place: Place) { chosen = place; refresh() }
    func step(_ by: Int) {
        let places = weather.places
        guard let i = chosen.flatMap(places.firstIndex), places.indices.contains(i + by) else { return }
        choose(places[i + by])
    }
    func startSearching() { field.edit() }
    private func stopSearching() { search?.cancel(); asked += 1; (found, hasNoAnswer) = (nil, false); field.text = ""; showList() }

    private func showList() {
        if let found {
            tiles = []
            list.subviews.forEach { $0.removeFromSuperview() }
            for place in found { list.addSubview(FoundRow(place) { [unowned self] in add(place) }) }
            if found.isEmpty { list.addSubview(Label(tr("No place with this name was found."), font: Font(size: 13), isSecondary: true, maxLines: 2)) }
        } else if hasNoAnswer {
            tiles = []
            list.subviews.forEach { $0.removeFromSuperview() }
            list.addSubview(Label(tr("Nobody answered. Check the connection to the internet."), font: Font(size: 13), isSecondary: true, maxLines: 3))
        } else {
            let places = weather.places
            if places != tiles.map(\.place) || list.subviews.count != tiles.count {
                list.subviews.forEach { $0.removeFromSuperview() }
                tiles = places.map { place in
                    let tile = tiles.first { $0.place == place } ?? PlaceTile(place)
                    tile.onPress = { [unowned self] in choose(place) }
                    tile.menuOf = { Self.menu(of: place) }
                    list.addSubview(tile)
                    return tile
                }
            }
            for tile in tiles { tile.show(weather.forecast(tile.place), isChosen: tile.place == chosen, isFirst: tile.place == places.first) }
        }
        list.setNeedsLayout()
        (list.superview?.superview as? ScrollView)?.setNeedsLayout()
        window.accessibilityNeedsUpdate()
    }
    static func menu(of place: Place) -> Menu {
        let places = WeatherSettings.store.settings.places, i = places.firstIndex(of: place) ?? 0
        func move(_ to: Int) { WeatherSettings.store.change { $0.places.remove(at: i); $0.places.insert(place, at: to) } }
        return Menu([MenuItem(tr("Show in Menu Bar"), state: i == 0 ? .on : .off) { move(0) }, .separator, MenuItem(tr("Move Up"), isEnabled: i > 0) { move(i - 1) }, MenuItem(tr("Move Down"), isEnabled: i < places.count - 1) { move(i + 1) },
                     .separator, MenuItem(tr("Remove “\(place.name)”")) { WeatherSettings.store.change { $0.places.removeAll { $0 == place } } }])
    }
    private func look(for text: String) {
        search?.cancel()
        asked += 1
        let turn = asked
        weather.find(text) { [weak self] places in
            guard let self, turn == asked else { return }
            (found, hasNoAnswer) = (places, places == nil)
            showList()
        }
    }
    private func add(_ place: Place) {
        stopSearching()
        chosen = place
        WeatherSettings.store.change { $0.add(place) }
        weather.refresh(all: true)
        refresh()
        window.focus(tiles.first { $0.place == place })
    }
}

/// The field above the list.
private final class Side: View {
    private let field: View, scroller: ScrollView
    init(_ field: View, _ scroller: ScrollView) { (self.field, self.scroller) = (field, scroller); super.init(); addSubview(field); addSubview(scroller) }
    override func layout() {
        field.frame = Rect(10, 4, bounds.width - 20, 28)
        scroller.frame = Rect(0, 40, bounds.width, max(0, bounds.height - 40))
    }
}

/// The sky with what is shown on it.
private final class Holder: View {
    private let sky: SkyView
    private let sun = SunView()
    private var scroller: ScrollView?
    init(_ sky: SkyView) { self.sky = sky; super.init(); addSubview(sky); addSubview(sun) }
    private func placeSun() { sun.frame = Rect(bounds.width - 270, -140 - (scroller?.offset.y ?? 0), SunView.side, SunView.side) }
    func show(_ view: View, keepsPlace: Bool) {
        let old = scroller?.offset
        scroller?.removeFromSuperview()
        let new = ScrollView(view)
        new.isDark = true
        scroller = new
        new.onScroll = { [unowned self] in placeSun() }
        sun.isHidden = !(sky.forecast.map { $0.isDay && [.clear, .mostlyClear, .partlyCloudy].contains($0.sky) } ?? false)
        addSubview(new)
        new.frame = bounds
        new.setNeedsLayout()
        placeSun()
        if keepsPlace, let old, old.y > 0 { Application.shared.loop.schedule(after: 0) { [weak new] in new?.scroll(to: old, animated: false) } }
        window?.accessibilityNeedsUpdate()
    }
    override func layout() { sky.frame = bounds; scroller?.frame = bounds; placeSun() }
}

/// While there is no weather to show.
private final class Message: View {
    private let title: Label, text: Label
    init(hasPlace: Bool, hasFailed: Bool) {
        title = Label(!hasPlace ? tr("Weather") : hasFailed ? tr("No Weather Right Now") : tr("Asking for the Weather…"), font: Font(size: 24, weight: 600), alignment: .center)
        text = Label(!hasPlace ? tr("Type the name of a city at the left to see its weather. What you type and roughly where the place is goes to \(Weather.source), which tells the weather. Before that, nothing is sent.")
                     : hasFailed ? tr("Nobody answered. Check the connection to the internet. Larkspur asks again by itself.") : "", font: Font(size: 14), alignment: .center, maxLines: 6)
        super.init()
        for label in [title, text] { label.color = Ink.text; addSubview(label) }
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 500, 420) }
    override func layout() {
        let w = min(bounds.width - 60, 420), x = ((bounds.width - w) / 2).rounded()
        title.frame = Rect(x, 190, w, 32)
        text.frame = Rect(x, 232, w, 130)
    }
}

/// A place in the list, under its own sky.
final class PlaceTile: PressControl {
    let place: Place
    private var forecast: Forecast?, isChosen = false, isFirst = false
    private var texts = Array(repeating: CachedText(), count: 4)
    var onPress: () -> Void = {}, menuOf: () -> Menu? = { nil }
    init(_ place: Place) { self.place = place; super.init() }
    func show(_ new: Forecast?, isChosen: Bool, isFirst: Bool) {
        (forecast, self.isChosen, self.isFirst) = (new, isChosen, isFirst)
        setNeedsDisplay()
        accessibilityChanged()
    }
    override func press() { onPress() }
    override func menu(for event: MouseEvent) -> Menu? { menuOf() }
    override func keyDown(_ event: KeyEvent) -> Bool {
        switch event.key {
        case .deleteBackward, .deleteForward: WeatherSettings.store.change { $0.places.removeAll { $0 == place } }
        case .up: WeatherWindow.current?.step(-1)
        case .down: WeatherWindow.current?.step(1)
        default: return super.keyDown(event)
        }
        return true
    }
    override var ringRadius: Double { 12 }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 220, 78) }
    private var time: String { forecast.map { Ink.format("jmm", $0.zone).string(from: Date()) } ?? place.detail }
    private var range: String { forecast?.days.first.map { "H:\(Weather.shared.text($0.high))  L:\(Weather.shared.text($0.low))" } ?? "" }
    override func draw(_ canvas: Canvas) {
        let colors = SkyColors(forecast), w = bounds.width, rtl = Theme.isRightToLeft
        canvas.fill(bounds, radius: 12, from: pressed(colors.top), to: pressed(colors.bottom))
        func at(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> Rect { Rect(rtl ? w - x - width : x, y, width, height) }
        texts[0].draw(place.name, in: at(12, 9, w - 84, 20), font: Font(size: 15, weight: 700), color: Ink.text, on: canvas)
        texts[1].draw(time, in: at(12, 28, w - 84, 16), font: Font(size: 11.5, weight: 500), color: Ink.second, on: canvas)
        if let forecast {
            texts[2].draw(Weather.shared.text(forecast.degrees), in: at(w - 80, 6, 70, 40), font: Font(size: 31, weight: 300), color: Ink.text, alignment: .trailing, on: canvas)
            drawSky(forecast.sky, isDay: forecast.isDay, in: at(10, 49, 22, 20), size: 18, on: canvas)
            texts[3].draw(range, in: at(w - 130, 53, 118, 16), font: Font(size: 11.5, weight: 500), color: Ink.text, alignment: .trailing, on: canvas)
        }
        if isChosen { canvas.stroke(bounds, radius: 12, width: 2.5, theme.accent); canvas.stroke(bounds.insetBy(2.5), radius: 9.5, width: 1, Ink.text.opacity(0.7)) }
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? {
        var out = Accessibility(.button, label: ([place.name, time] + (forecast.map { [$0.sky.title(isDay: $0.isDay), Weather.shared.text($0.degrees)] } ?? [])).joined(separator: ", "))
        (out.actions, out.isSelected) = ([.press], isChosen)
        if isFirst { out.description = tr("Shown in the menu bar") }
        return out
    }
}

/// A place that was found.
private final class FoundRow: PressControl {
    private let place: Place, action: () -> Void
    private var texts = [CachedText(), CachedText()]
    private var isHovered = false { didSet { setNeedsDisplay() } }
    init(_ place: Place, _ action: @escaping () -> Void) { (self.place, self.action) = (place, action); super.init() }
    override func press() { action() }
    override func mouseEntered() { isHovered = true }
    override func mouseExited() { isHovered = false }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 200, 42) }
    override func draw(_ canvas: Canvas) {
        let rtl = Theme.isRightToLeft, x = rtl ? 8.0 : 32, w = bounds.width - 40
        if isHovered || isPressed { canvas.fill(bounds, radius: 8, theme.text.opacity(isPressed ? 0.14 : 0.07)) }
        canvas.draw(.location, in: Rect(rtl ? bounds.width - 28 : 8, 0, 18, bounds.height), size: 17, theme.secondaryText)
        texts[0].draw(place.name, in: Rect(x, 4, w, 18), font: Font(size: 13, weight: 500), color: theme.text, on: canvas)
        texts[1].draw(place.detail, in: Rect(x, 21, w, 16), font: Font(size: 11.5), color: theme.secondaryText, on: canvas)
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? { var out = Accessibility(.button, label: tr("Add \(place.name), \(place.detail)")); out.actions = [.press]; return out }
}

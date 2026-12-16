import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// The weather at the places that the user chose, or a field to choose the first one.
final class WeatherPage: ControlPage {
    private typealias Place = WeatherSettings.Place
    private let weather = Weather.shared, store = WeatherSettings.store
    /// The one that is shown in full.
    private var chosen: String?, isAdding = false
    override var firstField: View? { field }
    private var field: TextField?, found: Stack?, search: EventLoop.Timer?, asked = 0
    private var shown: State?
    private struct State: Equatable { var places: [WeatherSettings.Place], forecasts: [Forecast?], chosen: String?, isAdding: Bool, hasFailed: Bool, fahrenheit: Bool }

    override func build() {
        watch(weather.observe { [unowned self] in refresh() })
        weather.refresh(all: true)
    }
    deinit { search?.cancel() }

    override func refresh() {
        let places = weather.places
        let new = State(places: places, forecasts: places.map(weather.forecast), chosen: chosen, isAdding: isAdding || places.isEmpty, hasFailed: weather.hasFailed, fahrenheit: store.settings.usesFahrenheit)
        guard new != shown else { return }
        // Nothing moves while someone types, unless it is about that.
        if let shown, shown.isAdding, new.isAdding, shown.places == new.places { return }
        shown = new
        stack.subviews.forEach { $0.removeFromSuperview() }
        (field, found) = (nil, nil)
        if new.isAdding { return askForPlace(isFirst: places.isEmpty) }
        let place = places.first { $0.name + $0.detail == chosen } ?? places[0]
        show(place)
        let others = Array(places.filter { $0 != place }.prefix(7))
        if !others.isEmpty {
            stack.addSubview(Line())
            stack.addSubview(Stack(.vertical, spacing: 2, others.map(row)))
        }
        stack.addSubview(Line())
        let add = TextButton(tr("Add Place…")), unit = TextButton(new.fahrenheit ? tr("Use °C") : tr("Use °F"))
        add.isEnabled = places.count < WeatherSettings.most
        add.action = { [unowned self] in isAdding = true; refresh(); if let field { center.focus(field) } }
        unit.action = { [unowned self] in store.change { $0.unit = new.fahrenheit ? .celsius : .fahrenheit } }
        let open = TextButton(tr("Open Weather"))
        open.action = { [unowned self] in center.leave { Notifications.shared.openApp("org.larkspur.Weather") } }
        open.isHidden = DesktopEntry.find("org.larkspur.Weather") == nil
        stack.addSubview(Stack(.horizontal, spacing: 14, [open, add, unit, Spacer()]))
        stack.addSubview(credit())
        stack.setNeedsLayout()
    }
    /// The service asks to be named.
    private func credit() -> View {
        let link = TextButton(tr("Weather data by \(Weather.source)"))
        link.action = { [unowned self] in center.leave { Launcher.run(["xdg-open", Weather.address]) } }
        return Stack(.horizontal, [link, Spacer()])
    }

    private func row(_ place: Place) -> View {
        let forecast = weather.forecast(place)
        let row = ChoiceRow(place.name, detail: forecast.map { weather.text($0.degrees) } ?? "–", drawing: { canvas, r, _ in
            if let forecast { SkyGlyph.draw(forecast.sky, isDay: forecast.isDay, in: r, size: 18, on: canvas) }
        }) { [unowned self] in chosen = place.name + place.detail; refresh() }
        row.menuOf = { [unowned self] in menu(of: place) }
        return row
    }
    private func menu(of place: Place) -> Menu {
        let isFirst = store.settings.places.first == place
        return Menu([MenuItem(tr("Show in Menu Bar"), state: isFirst ? .on : .off) { [unowned self] in store.change { s in s.places.removeAll { $0 == place }; s.places.insert(place, at: 0) } },
                     .separator, MenuItem(tr("Remove “\(place.name)”")) { [unowned self] in store.change { s in s.places.removeAll { $0 == place } } }])
    }

    private func show(_ place: Place) {
        let forecast = weather.forecast(place)
        let head = WeatherHead(place, forecast)
        head.menuOf = { [unowned self] in menu(of: place) }
        stack.addSubview(head)
        guard let forecast else {
            stack.addSubview(Label(weather.hasFailed ? tr("The weather is not available right now. Check the connection to the internet.") : tr("Asking for the weather…"), font: Font(size: 13), isSecondary: true, maxLines: 3))
            return
        }
        for warning in forecast.warnings.prefix(3) { stack.addSubview(WarningRow(warning)) }
        stack.addSubview(Line())
        stack.addSubview(HoursView(forecast))
        stack.addSubview(Line())
        stack.addSubview(DaysView(forecast))
    }

    // MARK: Choosing a place

    private func askForPlace(isFirst: Bool) {
        if isFirst { addTitle(tr("Weather")) } else {
            let title = Label(tr("Add Place"), font: Font(size: 15, weight: 700)), back = RoundButton(.back, tr("Back"), isPlain: true)
            title.isHeading = true
            back.action = { [unowned self] in stopAdding() }
            stack.addSubview(Stack(.horizontal, spacing: 8, [back, title, Spacer()]))
        }
        let field = TextField(placeholder: tr("City")), found = Stack(.vertical, spacing: 2)
        field.accessibilityLabel = tr("City")
        field.onChange = { [unowned self] text in
            search?.cancel()
            // Not for each letter, but once the hand rests.
            search = Application.shared.loop.schedule(after: 0.45) { [weak self] in self?.look(for: text) }
        }
        field.onSubmit = { [unowned self] text in look(for: text); return true }
        field.onCancel = { [unowned self] in if isFirst { return false }; stopAdding(); return true }
        (self.field, self.found) = (field, found)
        stack.addSubview(field)
        stack.addSubview(found)
        if isFirst {
            stack.addSubview(Label(tr("Choose a place to see its weather here. What you type and where the place is goes to \(Weather.source), which tells the weather. Before that, nothing is sent."), font: Font(size: 12), isSecondary: true, maxLines: 6))
        }
        stack.addSubview(credit())
        stack.setNeedsLayout()
    }
    private func stopAdding() { search?.cancel(); isAdding = false; refresh() }
    private func look(for text: String) {
        search?.cancel()
        asked += 1
        let turn = asked
        weather.find(text) { [weak self] places in
            guard let self, turn == asked, let found else { return }
            found.subviews.forEach { $0.removeFromSuperview() }
            if let places {
                for place in places {
                    found.addSubview(ChoiceRow(place.name, detail: place.detail, symbol: .location) { [unowned self] in
                        (self.isAdding, self.chosen) = (false, place.name + place.detail)
                        self.store.change { $0.add(place) }
                        self.weather.refresh(all: true)
                    })
                }
                if places.isEmpty, text.trimmingCharacters(in: .whitespaces).count > 1 { found.addSubview(Label(tr("No place with this name was found."), font: Font(size: 13), isSecondary: true)) }
            } else { found.addSubview(Label(tr("Nobody answered. Check the connection to the internet."), font: Font(size: 13), isSecondary: true, maxLines: 2)) }
            stack.setNeedsLayout()
        }
    }
}

extension Symbol {
    static let location = Symbol(path: "M10 17.2 C6.6 13.4 4.9 10.8 4.9 8.3 A5.1 5.1 0 0 1 15.1 8.3 C15.1 10.8 13.4 13.4 10 17.2 Z M11.9 8.3 A1.9 1.9 0 1 1 8.1 8.3 A1.9 1.9 0 1 1 11.9 8.3")
}

/// The place, its sky and its temperature, in large.
private final class WeatherHead: View {
    private let place: WeatherSettings.Place, forecast: Forecast?
    var menuOf: () -> Menu? = { nil }
    private var texts = [CachedText(), CachedText(), CachedText(), CachedText()]
    init(_ place: WeatherSettings.Place, _ forecast: Forecast?) { (self.place, self.forecast) = (place, forecast); super.init() }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 280, 52) }
    override func menu(for event: MouseEvent) -> Menu? { menuOf() }
    private var range: String { forecast?.days.first.map { "H:\(Weather.shared.text($0.high))  L:\(Weather.shared.text($0.low))" } ?? "" }
    override func draw(_ canvas: Canvas) {
        let rtl = Theme.isRightToLeft, w = bounds.width
        func place(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> Rect { Rect(rtl ? w - x - width : x, y, width, height) }
        let right = forecast == nil ? 0.0 : 118.0
        texts[0].draw(self.place.name, in: place(0, 2, w - right, 24), font: Font(size: 17, weight: 700), color: theme.text, on: canvas)
        texts[1].draw(forecast.map { $0.sky.title(isDay: $0.isDay) } ?? self.place.detail, in: place(0, 27, w - right, 18), font: Font(size: 13), color: theme.secondaryText, on: canvas)
        guard let forecast else { return }
        SkyGlyph.draw(forecast.sky, isDay: forecast.isDay, in: place(w - 112, 0, 34, 32), size: 30, on: canvas)
        texts[2].draw(Weather.shared.text(forecast.degrees), in: place(w - 76, 0, 76, 32), font: Font(size: 28, weight: 400), color: theme.text, alignment: .trailing, on: canvas)
        texts[3].draw(range, in: place(w - 118, 32, 118, 16), font: Font(size: 12), color: theme.secondaryText, alignment: .trailing, on: canvas)
    }
    override var accessibility: Accessibility? {
        var out = Accessibility(.label, value: ([place.name] + (forecast.map { [$0.sky.title(isDay: $0.isDay), Weather.shared.text($0.degrees), range] } ?? [])).joined(separator: ", "))
        out.label = place.name
        return out
    }
}

private final class WarningRow: View {
    private let text: Stack
    init(_ warning: Forecast.Warning) {
        text = Stack(.vertical, spacing: 2, [Label(warning.title, font: Font(size: 12.5, weight: 600), maxLines: 2)]
            + (warning.text.isEmpty ? [] : [Label(warning.text, font: Font(size: 11.5), isSecondary: true, maxLines: 3)]))
        super.init()
        addSubview(text)
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 280, text.naturalSize(forWidth: (width ?? 280) - 44).height + 14) }
    override func layout() { text.frame = Rect(Theme.isRightToLeft ? 10 : 34, 7, bounds.width - 44, bounds.height - 14) }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, radius: 10, Color(hex: 0xF5A623, 0.22))
        canvas.draw(.warning, in: Rect(Theme.isRightToLeft ? bounds.width - 30 : 8, 0, 20, bounds.height), size: 17, weight: 1.5, Color(hex: 0xF5A623))
    }
}

/// The next hours, from now.
private final class HoursView: View {
    private let forecast: Forecast, hours: [Forecast.Hour]
    private var texts: [(CachedText, CachedText, CachedText)] = []
    private static let count = 6
    init(_ forecast: Forecast) {
        self.forecast = forecast
        let now = Date()
        hours = Array(forecast.hours.filter { $0.time > now }.prefix(Self.count - 1))
        super.init()
        texts = (0...hours.count).map { _ in (CachedText(), CachedText(), CachedText()) }
    }
    private func name(_ hour: Forecast.Hour) -> String {
        let format = RegionSettings.format("j")
        format.timeZone = forecast.zone
        return format.string(from: hour.time)
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 280, 70) }
    override func draw(_ canvas: Canvas) {
        let step = bounds.width / Double(Self.count), weather = Weather.shared
        func column(_ i: Int, _ title: String, _ sky: Sky, _ isDay: Bool, _ degrees: Double, _ chance: Int) {
            let x = Double(i) * step, r = Rect(Theme.isRightToLeft ? bounds.width - x - step : x, 0, step, 0)
            texts[i].0.draw(title, in: Rect(r.x, 2, step, 15), font: Font(size: 11, weight: 600), color: theme.secondaryText, alignment: .center, on: canvas)
            let isWet = chance >= 30
            SkyGlyph.draw(sky, isDay: isDay, in: Rect(r.x, isWet ? 16 : 20, step, 26), size: 22, on: canvas)
            if isWet { texts[i].2.draw(tr("\(chance)%"), in: Rect(r.x, 39, step, 12), font: Font(size: 9.5, weight: 600), color: Color(hex: 0x4FB4F7), alignment: .center, on: canvas) }
            texts[i].1.draw(weather.text(degrees), in: Rect(r.x, 52, step, 17), font: Font(size: 13, weight: 500), color: theme.text, alignment: .center, on: canvas)
        }
        column(0, tr("Now"), forecast.sky, forecast.isDay, forecast.degrees, 0)
        for (i, hour) in hours.enumerated() { column(i + 1, name(hour), hour.sky, hour.isDay, hour.degrees, hour.chance) }
    }
    override var accessibility: Accessibility? {
        Accessibility(.label, value: hours.map { "\(name($0)): \($0.sky.title(isDay: $0.isDay)), \(Weather.shared.text($0.degrees))" }.joined(separator: "; "))
    }
}

/// The days from tomorrow on, with bars that show how warm they get.
private final class DaysView: View {
    private let forecast: Forecast, days: [Forecast.Day]
    private var texts: [(CachedText, CachedText, CachedText)] = []
    private static let row = 25.0
    init(_ forecast: Forecast) {
        self.forecast = forecast
        days = Array(forecast.days.dropFirst().prefix(5))
        super.init()
        texts = days.map { _ in (CachedText(), CachedText(), CachedText()) }
    }
    private func name(_ day: Forecast.Day) -> String {
        let format = RegionSettings.format("EEE")
        format.timeZone = forecast.zone
        return format.string(from: day.time)
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 280, Double(days.count) * Self.row) }
    override func draw(_ canvas: Canvas) {
        let low = days.map(\.low).min() ?? 0, span = max(1, (days.map(\.high).max() ?? 1) - low), rtl = Theme.isRightToLeft, w = bounds.width
        for (i, day) in days.enumerated() {
            let y = Double(i) * Self.row
            func place(_ x: Double, _ width: Double) -> Rect { Rect(rtl ? w - x - width : x, y, width, Self.row) }
            texts[i].0.draw(name(day), in: place(2, 46), font: Font(size: 13, weight: 500), color: theme.text, on: canvas)
            SkyGlyph.draw(day.sky, isDay: true, in: place(50, 24), size: 20, on: canvas)
            texts[i].1.draw(Weather.shared.text(day.low), in: place(84, 34), font: Font(size: 13), color: theme.secondaryText, alignment: .trailing, on: canvas)
            texts[i].2.draw(Weather.shared.text(day.high), in: place(w - 36, 34), font: Font(size: 13), color: theme.text, alignment: .trailing, on: canvas)
            let track = place(126, w - 126 - 42), bar = Rect(track.x, y + Self.row / 2 - 2, track.width, 4)
            canvas.fill(bar, radius: 2, theme.text.opacity(0.12))
            let from = (day.low - low) / span * bar.width, length = max(4, (day.high - day.low) / span * bar.width)
            let warm = max(0, min(1, (day.high - 5) / 25))
            canvas.fill(Rect(rtl ? bar.x + bar.width - from - length : bar.x + from, bar.y, length, 4), radius: 2, Color(hex: 0x4FB4F7).mixed(with: Color(hex: 0xFFA726), warm))
        }
    }
    override var accessibility: Accessibility? {
        Accessibility(.label, value: days.map { tr("\(name($0)): \($0.sky.title(isDay: true)), \(Weather.shared.text($0.low)) to \(Weather.shared.text($0.high))") }.joined(separator: "; "))
    }
}

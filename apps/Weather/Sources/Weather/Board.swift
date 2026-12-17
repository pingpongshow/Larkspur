import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// All there is to say about one place.
final class Board: View {
    private let head: HeadView, hours: HoursCard?, days: DaysCard?, facts: [FactCard], warnings: [WarningCard], credit: LinkButton
    private static let gap = 12.0

    init(_ place: WeatherSettings.Place, _ forecast: Forecast, at now: Date = Date()) {
        head = HeadView(place, forecast)
        hours = forecast.hours.isEmpty ? nil : HoursCard(forecast, at: now)
        days = forecast.days.isEmpty ? nil : DaysCard(forecast, at: now)
        facts = Self.facts(place, forecast, at: now)
        warnings = forecast.warnings.map(WarningCard.init)
        credit = LinkButton(tr("Weather data by \(Weather.source)")) { Launcher.run(["xdg-open", Weather.address]) }
        super.init()
        ([head] + warnings + [hours, days].compactMap { $0 } + facts + [credit]).forEach(addSubview)
    }
    private static func facts(_ place: WeatherSettings.Place, _ f: Forecast, at now: Date) -> [FactCard] {
        let d = f.details, m = Measures.now, time = Ink.format("jmm", f.zone), today = f.days.first
        func degrees(_ c: Double) -> String { Weather.shared.text(c) }
        var out: [FactCard] = []
        if let feels = d.feelsLike { out.append(FactCard(tr("Feels Like"), .thermometer, degrees(feels), note: Measures.feeling(feels, f))) }
        if let uv = d.uv {
            let most = today?.uv.map { max($0, uv) } ?? uv
            out.append(FactCard(tr("UV Index"), .sun, "\(Int(uv.rounded()))", Measures.uv(uv), note: tr("Up to \(Int(most.rounded())) today."), FactCard.scale(uv / 11, [0x5AC85A, 0xF5D13D, 0xF58A2E, 0xE8453C, 0xA05AD6])))
        }
        if let wind = d.wind {
            let from = d.windFrom.map(Measures.direction)
            out.append(FactCard(tr("Wind"), .wind, m.speedNumber(wind), [m.speedUnit, from.map { Measures.winds[$0] } ?? ""].joined(separator: " ").trimmingCharacters(in: .whitespaces), note: d.gusts.map { tr("Gusts up to \(m.speed($0)).") } ?? "", atSide: from != nil, said: from.map { Measures.wind(m.speed(wind), from: $0) } ?? m.speed(wind), d.windFrom.map(FactCard.compass)))
        }
        if let rise = today?.sunrise, let set = today?.sunset, set > rise {
            let isBefore = now < rise, isAfter = now > set, next = isAfter ? f.days.dropFirst().first?.sunrise : nil
            out.append(FactCard(isBefore || isAfter ? tr("Sunrise") : tr("Sunset"), .sun, time.string(from: isBefore ? rise : isAfter ? next ?? rise : set),
                                note: isBefore || isAfter ? tr("Sunset: \(time.string(from: set))") : tr("Sunrise: \(time.string(from: rise))"), FactCard.sun(rise, set, now)))
        }
        out.append(moon(place, f, at: now))
        if let rain = today?.rain { out.append(FactCard(tr("Rain and Snow"), .rain, m.rain(rain), tr("today"), note: f.days.dropFirst().first?.rain.map { $0 < 0.05 ? tr("None expected tomorrow.") : tr("\(m.rain($0)) expected tomorrow.") } ?? "")) }
        if let humidity = d.humidity { out.append(FactCard(tr("Humidity"), .drop, tr("\(Int(humidity.rounded()))%"), note: d.dewPoint.map { tr("The dew point is \(degrees($0)) now.") } ?? "")) }
        if let far = d.visibility { out.append(FactCard(tr("Visibility"), .eye, m.distance(far), note: Measures.visibility(far))) }
        if let pressure = d.pressure {
            let trend = Measures.trend(f, at: now)
            out.append(FactCard(tr("Pressure"), .gauge, m.pressure(pressure), note: trend.map { $0 > 0.8 ? tr("Rising.") : $0 < -0.8 ? tr("Falling.") : tr("Steady.") } ?? ""))
        }
        if let air = f.air.flatMap(m.air) { out.append(FactCard(tr("Air Quality"), .air, "\(air.index)", air.word, note: "\(air.scale).", FactCard.scale(air.share, [0x5AC85A, 0xF5D13D, 0xF58A2E, 0xE8453C, 0x9B3A8C]))) }
        return out
    }

    /// The moon tonight: how much is lit, when it rises or sets, and when it is next full.
    private static func moon(_ place: WeatherSettings.Place, _ f: Forecast, at now: Date) -> FactCard {
        let time = Ink.format("jmm", f.zone), elongation = Moon.elongation(at: now), phase = Moon.phase(at: now), lit = Int((Moon.lit(at: now) * 100).rounded())
        let times = Moon.risesAndSets(on: now, latitude: place.latitude, longitude: place.longitude, zone: f.zone)
        // The next of the two still to come today; else the first of tomorrow.
        var when: String?
        if let rise = times.rise, rise > now, times.set.map({ $0 < now || rise < $0 }) ?? true { when = tr("Moonrise: \(time.string(from: rise))") }
        else if let set = times.set, set > now { when = tr("Moonset: \(time.string(from: set))") }
        else if let rise = Moon.risesAndSets(on: now.addingTimeInterval(86400), latitude: place.latitude, longitude: place.longitude, zone: f.zone).rise { when = tr("Moonrise: \(time.string(from: rise))") }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = f.zone
        let full = Moon.next(.full, after: now), days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: full)).day ?? 0
        let next = phase == .full ? tr("Full Moon tonight.") : days <= 0 ? tr("Full Moon tonight.") : days == 1 ? tr("Full Moon tomorrow.") : tr("Full Moon in \(days) days.", one: "Full Moon in \(days) day.", count: days)
        return FactCard(phase.title, .moon, tr("\(lit)%"), tr("lit", context: "moon"), note: [when, next].compactMap { $0 }.joined(separator: "\n"), atSide: true, isNoteWide: true,
                        said: tr("\(phase.title), \(lit)% lit"), FactCard.moon(elongation, south: place.latitude < 0))
    }

    /// Places everything and tells how high it is.
    @discardableResult private func arrange(_ whole: Double, _ places: Bool) -> Double {
        let gap = Self.gap, w = min(whole - 32, 920), x0 = ((whole - w) / 2).rounded(), rtl = Theme.isRightToLeft
        var y = 0.0
        func put(_ view: View, _ x: Double, _ width: Double, _ height: Double) { if places { view.frame = Rect(x0 + (rtl ? w - x - width : x), y, width, height) } }
        put(head, 0, w, HeadView.height)
        y += HeadView.height + gap
        for warning in warnings { let h = warning.naturalSize(forWidth: w).height; put(warning, 0, w, h); y += h + gap }
        if let hours { put(hours, 0, w, HoursCard.height); y += HoursCard.height + gap }
        var rest = facts[...]
        func grid(_ from: Double, _ width: Double, _ columns: Int, _ rows: Int) {
            let each = ((width - Double(columns - 1) * gap) / Double(columns)).rounded(.down)
            for _ in 0..<rows where !rest.isEmpty {
                for column in 0..<columns { if let fact = rest.popFirst() { put(fact, from + Double(column) * (each + gap), column == columns - 1 ? width - Double(column) * (each + gap) : each, FactCard.height) } }
                y += FactCard.height + gap
            }
        }
        if w >= 660, let days {
            let side = (w * 0.44).rounded(), start = y, high = max(days.height, 3 * FactCard.height + 2 * gap)
            put(days, 0, side, high)
            grid(side + gap, w - side - gap, 2, 3)
            y = max(y, start + high + gap)
            grid(0, w, 3, 9)
        } else {
            if let days { put(days, 0, w, days.height); y += days.height + gap }
            grid(0, w, w >= 560 ? 3 : 2, 9)
        }
        let size = credit.naturalSize()
        put(credit, (w - size.width) / 2, size.width, 24)
        return y + 24 + 16
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 700, arrange(width ?? 700, false)) }
    override func layout() { arrange(bounds.width, true) }
}

/// The place and the temperature, very large.
final class HeadView: View {
    static let height = 196.0
    private let place: WeatherSettings.Place, forecast: Forecast
    private var texts = Array(repeating: CachedText(), count: 4)
    init(_ place: WeatherSettings.Place, _ forecast: Forecast) { (self.place, self.forecast) = (place, forecast); super.init() }
    private var range: String { forecast.days.first.map { tr("High \(Weather.shared.text($0.high)) · Low \(Weather.shared.text($0.low))") } ?? "" }
    override func draw(_ canvas: Canvas) {
        let w = bounds.width
        func line(_ i: Int, _ text: String, _ y: Double, _ height: Double, _ font: Font, _ color: Color = Ink.text) { texts[i].draw(text, in: Rect(0, y, w, height), font: font, color: color, alignment: .center, on: canvas) }
        line(0, place.name, 40, 32, Font(size: 25, weight: 500))
        // The sign of the degrees does not push the number to the side.
        let number = TextLayout(String(Weather.shared.text(forecast.degrees).dropLast()), font: Font(size: 84, weight: 200), color: Ink.text), y = 68 + (88 - number.height) / 2
        canvas.draw(number, at: Point((w - number.width) / 2, y))
        canvas.draw(TextLayout("°", font: Font(size: 84, weight: 200), color: Ink.text), at: Point((w + number.width) / 2, y))
        line(2, forecast.sky.title(isDay: forecast.isDay), 154, 20, Font(size: 16, weight: 600), Ink.second)
        line(3, range, 175, 20, Font(size: 15, weight: 500))
    }
    override var accessibility: Accessibility? { Accessibility(.heading, label: [place.name, Weather.shared.text(forecast.degrees), forecast.sky.title(isDay: forecast.isDay), range].joined(separator: ", ")) }
}

final class WarningCard: View {
    private let title: Label, text: Label
    init(_ warning: Forecast.Warning) {
        title = Label(warning.title, font: Font(size: 14, weight: 700), maxLines: 2)
        text = Label(warning.text, font: Font(size: 12.5), maxLines: 4)
        super.init()
        for label in [title, text] { label.color = Ink.text; addSubview(label) }
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size {
        let w = (width ?? 400) - 58
        return Size(width ?? 400, title.naturalSize(forWidth: w).height + (text.text.isEmpty ? 0 : text.naturalSize(forWidth: w).height + 2) + 22)
    }
    override func layout() {
        let w = bounds.width - 58, x = Theme.isRightToLeft ? 14.0 : 44, high = title.naturalSize(forWidth: w).height
        title.frame = Rect(x, 11, w, high)
        text.frame = Rect(x, 13 + high, w, bounds.height - 24 - high)
    }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, radius: 14, Color(hex: 0x8A4B00, 0.72))
        canvas.draw(.warning, in: Rect(Theme.isRightToLeft ? bounds.width - 36 : 14, 0, 22, bounds.height), size: 20, weight: 1.5, Color(hex: 0xFFD15C))
    }
}

/// White words that can be clicked.
final class LinkButton: PressControl {
    private let title: String, action: () -> Void
    private var text = CachedText()
    private var isHovered = false { didSet { setNeedsDisplay() } }
    init(_ title: String, _ action: @escaping () -> Void) { (self.title, self.action) = (title, action); super.init() }
    override func press() { action() }
    override var cursor: CursorShape { .pointingHand }
    override func mouseEntered() { isHovered = true }
    override func mouseExited() { isHovered = false }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(TextLayout(title, font: Font(size: 12), color: Ink.text).width + 16, 24) }
    override func draw(_ canvas: Canvas) {
        text.draw(title, in: bounds, font: Font(size: 12), color: isHovered ? Ink.text : Ink.second, alignment: .center, on: canvas)
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? { var out = Accessibility(.button, label: title); out.actions = [.press]; return out }
}

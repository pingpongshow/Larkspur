import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Something about the weather under a small title.
class Card: View {
    private let title: String, symbol: Symbol
    private var heading = CachedText()
    static let top = 34.0
    init(_ title: String, _ symbol: Symbol) { (self.title, self.symbol) = (title, symbol); super.init() }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, radius: 14, Ink.card)
        let rtl = Theme.isRightToLeft
        canvas.draw(symbol, in: Rect(rtl ? bounds.width - 27 : 12, 10, 15, 15), size: 14, weight: 1.5, Ink.second)
        heading.draw(title, in: Rect(rtl ? 12 : 32, 9, bounds.width - 44, 17), font: Font(size: 12, weight: 600), color: Ink.second, on: canvas)
    }
    /// What it says in words.
    var words: String { "" }
    override var accessibility: Accessibility? { words.isEmpty ? Accessibility(.group, label: title) : Accessibility(.label, value: "\(title): \(words)") }
}

/// The next day, hour by hour, with the rise and the set of the sun in between.
final class HoursCard: Card {
    static let height = 138.0
    private let scroller: ScrollView
    init(_ forecast: Forecast, at now: Date) {
        scroller = ScrollView(HoursStrip(forecast, at: now))
        super.init(tr("The Next Hours"), .history)
        scroller.fitsWidth = false
        scroller.isDark = true
        addSubview(scroller)
    }
    override func layout() { scroller.frame = Rect(6, Card.top, bounds.width - 12, bounds.height - Card.top - 4) }
}
final class HoursStrip: View {
    struct Item: Equatable { enum Kind: Equatable { case sky(Sky, isDay: Bool, degrees: Double, chance: Int), sun(rises: Bool) }; var time: Date, title: String, kind: Kind }
    let items: [Item]
    private var texts: [(CachedText, CachedText, CachedText)]
    private static let step = 58.0
    init(_ f: Forecast, at now: Date) {
        items = Self.items(f, at: now)
        texts = items.map { _ in (CachedText(), CachedText(), CachedText()) }
        super.init()
    }
    static func items(_ f: Forecast, at now: Date) -> [Item] {
        let hour = Ink.format("j", f.zone), minute = Ink.format("jmm", f.zone), end = now.addingTimeInterval(25 * 3600)
        var out = [Item(time: now, title: tr("Now"), kind: .sky(f.sky, isDay: f.isDay, degrees: f.degrees, chance: 0))]
        out += f.hours.filter { $0.time > now && $0.time < end }.map { Item(time: $0.time, title: hour.string(from: $0.time), kind: .sky($0.sky, isDay: $0.isDay, degrees: $0.degrees, chance: $0.chance)) }
        for day in f.days.prefix(3) {
            for (time, rises) in [(day.sunrise, true), (day.sunset, false)] { if let time, time > now, time < end { out.append(Item(time: time, title: minute.string(from: time), kind: .sun(rises: rises))) } }
        }
        return out.sorted { $0.time < $1.time }
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(Double(items.count) * Self.step, 98) }
    override func draw(_ canvas: Canvas) {
        for (i, item) in items.enumerated() {
            let r = Rect(Theme.isRightToLeft ? bounds.width - Double(i + 1) * Self.step : Double(i) * Self.step, 0, Self.step, bounds.height)
            texts[i].0.draw(item.title, in: Rect(r.x, 2, r.width, 17), font: Font(size: 12, weight: i == 0 ? 700 : 500), color: i == 0 ? Ink.text : Ink.second, alignment: .center, on: canvas)
            switch item.kind {
            case .sky(let sky, let isDay, let degrees, let chance):
                let isWet = chance >= 20
                drawSky(sky, isDay: isDay, in: Rect(r.x, isWet ? 20 : 25, r.width, 30), size: 27, on: canvas)
                if isWet { texts[i].2.draw(tr("\(chance)%"), in: Rect(r.x, 50, r.width, 14), font: Font(size: 11, weight: 600), color: Ink.blue, alignment: .center, on: canvas) }
                texts[i].1.draw(Weather.shared.text(degrees), in: Rect(r.x, 68, r.width, 20), font: Font(size: 16, weight: 500), color: Ink.text, alignment: .center, on: canvas)
            case .sun(let rises):
                SunGlyph.draw(rises: rises, in: Rect(r.x, 25, r.width, 30), on: canvas)
                texts[i].1.draw(rises ? tr("Sunrise") : tr("Sunset"), in: Rect(r.x, 68, r.width, 20), font: Font(size: 12, weight: 500), color: Ink.text, alignment: .center, on: canvas)
            }
        }
    }
    override var accessibility: Accessibility? {
        Accessibility(.label, value: items.map { item -> String in
            switch item.kind {
            case .sky(let sky, let isDay, let degrees, let chance):
                let base = "\(item.title): \(sky.title(isDay: isDay)), \(Weather.shared.text(degrees))"
                return chance >= 20 ? tr("\(base), \(chance)% rain") : base
            case .sun(let rises): return "\(item.title): " + (rises ? tr("Sunrise") : tr("Sunset"))
            }
        }.joined(separator: "; "))
    }
}
/// The glyphs of the menu bar, in the colours for a dark background.
func drawSky(_ sky: Sky, isDay: Bool, in r: Rect, size: Double, on canvas: Canvas) { SkyGlyph.draw(sky, isDay: isDay, in: r, size: size, isOnDark: true, on: canvas) }
enum SunGlyph {
    private static let half = Symbol(path: "M3 14.5 H17 M6 14.5 A4 4 0 0 1 14 14.5 M4.2 9.4 L5.4 10.4 M15.8 9.4 L14.6 10.4"), up = Symbol(path: "M10 8 V3.6 M7.8 5.6 L10 3.4 L12.2 5.6"), down = Symbol(path: "M10 3.2 V7.6 M7.8 5.6 L10 7.8 L12.2 5.6")
    static func draw(rises: Bool, in r: Rect, on canvas: Canvas) { for part in [half, rises ? up : down] { canvas.draw(part, in: r, size: 27, weight: 1.9, Color(hex: 0xFFD15C)) } }
}

/// Ten days, with bars that show how warm they get.
final class DaysCard: Card {
    private let forecast: Forecast, days: [Forecast.Day], now: Date
    private var texts: [[CachedText]]
    static let row = 37.0
    var height: Double { Card.top + Double(days.count) * Self.row + 4 }
    init(_ forecast: Forecast, at now: Date) {
        (self.forecast, self.now, days) = (forecast, now, Array(forecast.days.prefix(10)))
        texts = days.map { _ in Array(repeating: CachedText(), count: 4) }
        super.init(tr("The Next \(days.count) Days", one: "The Next \(days.count) Days", count: days.count), .calendar)
    }
    private func name(_ i: Int) -> String { i == 0 ? tr("Today") : Ink.format("EEE", forecast.zone).string(from: days[i].time) }
    override func draw(_ canvas: Canvas) {
        super.draw(canvas)
        let low = days.map(\.low).min() ?? 0, span = max(1, (days.map(\.high).max() ?? 1) - low), rtl = Theme.isRightToLeft, w = bounds.width
        for (i, day) in days.enumerated() {
            let y = Card.top + Double(i) * Self.row
            func place(_ x: Double, _ width: Double, _ dy: Double = 0, _ height: Double = DaysCard.row) -> Rect { Rect(rtl ? w - x - width : x, y + dy, width, height) }
            canvas.fill(Rect(14, y, w - 28, 1), Ink.faint)
            texts[i][0].draw(name(i), in: place(14, 54), font: Font(size: 14, weight: 600), color: Ink.text, on: canvas)
            let isWet = day.chance >= 20
            drawSky(day.sky, isDay: true, in: place(70, 34, isWet ? -5 : 0), size: 24, on: canvas)
            if isWet { texts[i][3].draw(tr("\(day.chance)%"), in: place(68, 38, 22, 13), font: Font(size: 10, weight: 600), color: Ink.blue, alignment: .center, on: canvas) }
            texts[i][1].draw(Weather.shared.text(day.low), in: place(108, 38), font: Font(size: 14, weight: 500), color: Ink.second, alignment: .trailing, on: canvas)
            texts[i][2].draw(Weather.shared.text(day.high), in: place(w - 52, 38), font: Font(size: 14, weight: 500), color: Ink.text, alignment: .trailing, on: canvas)
            let track = place(158, w - 158 - 58), middle = y + Self.row / 2
            guard track.width > 10 else { continue }
            canvas.fill(Rect(track.x, middle - 2.5, track.width, 5), radius: 2.5, Color(0, 0, 0, 0.22))
            let from = (day.low - low) / span * track.width, length = max(5, (day.high - day.low) / span * track.width)
            func x(_ d: Double, _ size: Double) -> Double { rtl ? track.x + track.width - d - size : track.x + d }
            let warm = max(0, min(1, (day.high - 4) / 26))
            canvas.fill(Rect(x(from, length), middle - 2.5, length, 5), radius: 2.5, Color(hex: 0x6CC8FF).mixed(with: Color(hex: 0xFFB340), warm))
            // Where it is now.
            if i == 0 {
                let at = min(max((forecast.degrees - low) / span * track.width, from), from + length)
                canvas.fill(Rect(x(at - 4.5, 9), middle - 4.5, 9, 9), radius: 4.5, Color(0, 0, 0, 0.35))
                canvas.fill(Rect(x(at - 3, 6), middle - 3, 6, 6), radius: 3, Ink.text)
            }
        }
    }
    override var accessibility: Accessibility? {
        Accessibility(.label, value: days.indices.map { i -> String in
            let low = Weather.shared.text(days[i].low), high = Weather.shared.text(days[i].high), base = tr("\(name(i)): \(days[i].sky.title(isDay: true)), \(low) to \(high)")
            return days[i].chance >= 20 ? tr("\(base), \(days[i].chance)% rain") : base
        }.joined(separator: "; "))
    }
}

/// One number, a few words, and often a drawing.
final class FactCard: Card {
    static let height = 136.0
    typealias Drawing = (Canvas, Rect) -> Void
    private let value: String, unit: String, note: String, drawing: Drawing?, atSide: Bool, said: String?
    /// The words go under a smaller drawing, across the whole card.
    private let isNoteWide: Bool
    private var texts = [CachedText(), CachedText()], long: TextLayout?, width = 0.0
    /// The drawing goes to the side, or between the number and the words.
    init(_ title: String, _ symbol: Symbol, _ value: String, _ unit: String = "", note: String, atSide: Bool = false, isNoteWide: Bool = false, said: String? = nil, _ drawing: Drawing? = nil) {
        self.said = said
        self.isNoteWide = isNoteWide
        (self.value, self.unit, self.note, self.drawing, self.atSide) = (value, unit, note, drawing, atSide)
        super.init(title, symbol)
    }
    override var words: String { (said.map { [$0, note] } ?? [value, unit, note]).filter { !$0.isEmpty }.joined(separator: ", ") }
    override func draw(_ canvas: Canvas) {
        super.draw(canvas)
        let rtl = Theme.isRightToLeft, side = atSide ? (isNoteWide ? 80.0 : 92) : 0, w = bounds.width - 28 - side, x = rtl ? 14 + side : 14
        texts[0].draw(value, in: Rect(x, 31, w, 32), font: Font(size: 25, weight: 500), color: Ink.text, on: canvas)
        texts[1].draw(unit, in: Rect(x, 62, w, 19), font: Font(size: 14, weight: 600), color: Ink.text, on: canvas)
        let noteWidth = isNoteWide ? bounds.width - 28 : w
        if long == nil || width != noteWidth { long = TextLayout(control: note, font: Font(size: 12.5), color: Ink.second, maxLines: 2, maxWidth: noteWidth); width = noteWidth }
        canvas.draw(long!, at: Point(isNoteWide ? 14 : x, bounds.height - 12 - long!.height))
        let place = isNoteWide ? Rect(rtl ? 10 : bounds.width - 80, 26, 70, 66) : Rect(rtl ? 12 : bounds.width - 94, 36, 82, 82)
        drawing?(canvas, atSide ? place : Rect(14, 78, bounds.width - 28, 12))
    }

    /// A line with a mark on it, from `colors.first` to `colors.last`.
    static func scale(_ share: Double, _ colors: [UInt32]) -> Drawing {
        { canvas, r in
            let y = r.y + r.height / 2 + 4, step = r.width / 24
            func color(_ t: Double) -> Color { let at = t * Double(colors.count - 1), i = min(Int(at), colors.count - 2); return Color(hex: colors[i]).mixed(with: Color(hex: colors[i + 1]), at - Double(i)) }
            func x(_ t: Double) -> Double { Theme.isRightToLeft ? r.x + r.width * (1 - t) : r.x + r.width * t }
            canvas.clipped(to: Rect(r.x, y - 2.5, r.width, 5), radius: 2.5) { for i in 0..<24 { let t = Double(i) / 24; canvas.fill(Rect(min(x(t), x(t + 1.0 / 24)), y - 2.5, step + 0.6, 5), color(t)) } }
            let at = min(max(x(min(max(share, 0), 1)), r.x + 4), r.x + r.width - 4)
            canvas.fill(Rect(at - 5.5, y - 5.5, 11, 11), radius: 5.5, Color(0, 0, 0, 0.35))
            canvas.fill(Rect(at - 4, y - 4, 8, 8), radius: 4, Ink.text)
        }
    }
    /// Where the wind comes from and goes to.
    static func compass(_ degrees: Double) -> Drawing {
        var letters = Array(repeating: CachedText(), count: 4)
        return { canvas, r in
            let c = Point(r.x + r.width / 2, r.y + r.height / 2), radius = r.width / 2
            func at(_ d: Double, _ length: Double) -> Point { Point(c.x + sin(d * .pi / 180) * length, c.y - cos(d * .pi / 180) * length) }
            for i in 0..<36 { canvas.line(from: at(Double(i) * 10, radius - 5), to: at(Double(i) * 10, radius), width: 1, Ink.text.opacity(i % 9 == 0 ? 0.9 : 0.35)) }
            for (i, letter) in [tr("N", context: "wind"), tr("E", context: "wind"), tr("S", context: "wind"), tr("W", context: "wind")].enumerated() { let p = at(Double(i) * 90, radius - 13); letters[i].draw(letter, in: Rect(p.x - 8, p.y - 7, 16, 14), font: Font(size: 10, weight: 700), color: Ink.second, alignment: .center, on: canvas) }
            let to = degrees + 180, tip = at(to, 20), tail = at(degrees, 20)
            canvas.line(from: tail, to: tip, width: 2.4, Ink.text)
            for turn in [150.0, -150] { let a = (to + turn) * .pi / 180; canvas.line(from: tip, to: Point(tip.x + sin(a) * 8, tip.y - cos(a) * 8), width: 2.4, Ink.text) }
            canvas.fill(Rect(tail.x - 2.8, tail.y - 2.8, 5.6, 5.6), radius: 2.8, Ink.text)
        }
    }
    /// The way of the sun over the day, and where it is on it.
    static func sun(_ rise: Date, _ set: Date, _ now: Date) -> Drawing {
        { canvas, r in
            let length = set.timeIntervalSince(rise), start = rise.addingTimeInterval(-length * 0.28 - 3600), whole = set.addingTimeInterval(length * 0.28 + 3600).timeIntervalSince(start)
            let top = r.y - 12, height = 34.0, noon = rise.addingTimeInterval(length / 2)
            func point(_ t: Double) -> Point {
                let date = start.addingTimeInterval(t * whole), angle = date.timeIntervalSince(noon) / length * .pi
                return Point(Theme.isRightToLeft ? r.x + r.width * (1 - t) : r.x + r.width * t, top + height * 0.62 - cos(max(-.pi, min(.pi, angle))) * height * 0.62)
            }
            var last = point(0)
            for i in 1...40 { let p = point(Double(i) / 40), isUp = p.y < top + height * 0.62 || last.y < top + height * 0.62; canvas.line(from: last, to: p, width: 2, isUp ? Color(hex: 0xFFD15C) : Ink.text.opacity(0.35)); last = p }
            canvas.fill(Rect(r.x, top + height * 0.62, r.width, 1), Ink.text.opacity(0.35))
            let t = now.timeIntervalSince(start) / whole
            if (0...1).contains(t) { let p = point(t); canvas.fill(Rect(p.x - 5, p.y - 5, 10, 10), radius: 5, Ink.text) }
        }
    }
}

extension Symbol {
    static let history = Symbol(path: "M17 10 A7 7 0 1 1 3 10 A7 7 0 1 1 17 10 M10 5.8 V10 L12.8 11.8")
    static let thermometer = Symbol(path: "M8 11.6 V5 A2 2 0 0 1 12 5 V11.6 A3.4 3.4 0 1 1 8 11.6 M10 8 V14")
    static let drop = Symbol(path: "M10 3 C13 7 15 9.6 15 12.2 A5 5 0 0 1 5 12.2 C5 9.6 7 7 10 3 Z")
    static let wind = Symbol(path: "M3 8 H11.5 A2.2 2.2 0 1 0 9.4 5 M3 11.2 H15 A2.1 2.1 0 1 1 13 14 M3 14.4 H8.4 A1.6 1.6 0 1 1 7 16.8")
    static let eye = Symbol(path: "M2.6 10 C5.6 5.4 14.4 5.4 17.4 10 C14.4 14.6 5.6 14.6 2.6 10 Z M12.2 10 A2.2 2.2 0 1 1 7.8 10 A2.2 2.2 0 1 1 12.2 10")
    static let gauge = Symbol(path: "M4.6 15 A7 7 0 1 1 15.4 15 M10 11.4 L13 7.6")
    static let air = Symbol(path: "M5 7 H5.1 M10 5 V5.1 M15 7.4 V7.5 M7 11 H7.1 M12.6 11.4 V11.5 M4.6 15 H4.7 M10 15.6 V15.7 M15.4 15.4 V15.5")
    static let rain = Symbol(path: "M6.4 12 A2.9 2.9 0 0 1 6 6.3 A4.1 4.1 0 0 1 13.9 5.8 A3.1 3.1 0 0 1 13.8 12 Z M7.4 14.4 L6.6 16.8 M10.4 14.4 L9.6 16.8 M13.4 14.4 L12.6 16.8")
    static let location = Symbol(path: "M10 17.2 C6.6 13.4 4.9 10.8 4.9 8.3 A5.1 5.1 0 0 1 15.1 8.3 C15.1 10.8 13.4 13.4 10 17.2 Z M11.9 8.3 A1.9 1.9 0 1 1 8.1 8.3 A1.9 1.9 0 1 1 11.9 8.3")
}

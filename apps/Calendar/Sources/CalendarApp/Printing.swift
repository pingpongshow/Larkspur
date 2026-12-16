import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// The calendar on paper: a month as a grid on a page across, the other views
/// as a list of their days.
enum CalendarPrint {
    static func pages(mode: CalendarSettings.Mode, day: Int) -> PrintPages {
        let hidden = CalendarSettings.now.hidden
        func events(_ days: ClosedRange<Int>) -> [Shown] { Agenda.shared.events(days).filter { !hidden.contains($0.book) } }
        switch mode {
        case .month:
            let first = Days.monthStart(day), next = Days.add(1, .month, to: first)
            let title = DateWords.text(Days.date(first), "yMMMM")
            let pages = PrintPages(title: title, setup: PageSetup(isLandscape: true))
            pages.numbersPages = false
            pages.heading(title, size: 18)
            pages.view { [unowned pages] width in
                MonthSheet(first: first, end: next, events: events(Days.weekStart(first)...Days.weekStart(next - 1) + 6),
                           height: pages.setup.content.height - 34)
            }
            return pages
        case .day, .week, .year:
            let range: ClosedRange<Int>, title: String
            switch mode {
            case .day: (range, title) = (day...day, DateWords.day(Days.date(day)))
            case .week:
                let start = Days.weekStart(day)
                range = start...(start + 6)
                title = DateWords.text(Days.date(start), "yMMMd") + " – " + DateWords.text(Days.date(start + 6), "yMMMd")
            default:
                let start = Days.calendar.dateInterval(of: .year, for: Days.date(day)).map { Days.index($0.start) } ?? day
                range = start...(Days.add(1, .year, to: start) - 1)
                title = DateWords.text(Days.date(day), "y")
            }
            return list(title, range, events(range))
        }
    }

    /// Each day that has something, and what it has.
    private static func list(_ title: String, _ range: ClosedRange<Int>, _ all: [Shown]) -> PrintPages {
        let pages = PrintPages(title: title)
        pages.heading(title)
        var any = false
        for day in range {
            let today = all.filter { $0.days.contains(day) }
            guard !today.isEmpty else { continue }
            if any { pages.space(10) }
            any = true
            pages.text(DateWords.day(Days.date(day)), font: Font(size: 12.5, weight: 650))
            pages.space(3)
            for one in today {
                let o = one.occurrence
                let time = o.isDay ? "all-day" : DateWords.time(o.start) + " – " + DateWords.time(o.end)
                var words = one.title.isEmpty ? tr("New Event") : one.title
                if !one.place.isEmpty { words += "\n" + one.place }
                pages.field(time, words, nameWidth: 110)
            }
        }
        if !any { pages.text(tr("Nothing is planned for these days."), color: Color(hex: 0x555A62)) }
        return pages
    }
}

/// A month in weeks of seven days, each with its events as far as they fit.
private final class MonthSheet: View {
    private let first: Int, end: Int, events: [Shown], height: Double
    init(first: Int, end: Int, events: [Shown], height: Double) {
        (self.first, self.end, self.events, self.height) = (first, end, events, max(200, height))
        super.init()
    }
    private var start: Int { Days.weekStart(first) }
    private var weeks: Int { (Days.weekStart(end - 1) - start) / 7 + 1 }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? frame.width, height) }
    override var printBreaks: [Double] { [] }

    override func draw(_ canvas: Canvas) {
        let ink = Color(0, 0, 0, 1), grey = Color(hex: 0x555A62), rule = Color(0, 0, 0, 0.22)
        let w = bounds.width / 7, headHeight = 18.0, rowHeight = (bounds.height - headHeight) / Double(weeks)
        // The names of the days, in the order of the region.
        let symbols = Days.calendar.shortWeekdaySymbols, firstDay = Days.calendar.firstWeekday
        for c in 0..<7 {
            let name = TextLayout(symbols[(firstDay - 1 + c) % 7], font: Font(size: 9, weight: 600), color: grey, alignment: .center, maxWidth: w)
            canvas.draw(name, at: Point(Double(c) * w + (w - name.width) / 2, 2))
        }
        canvas.fill(Rect(0, headHeight - 0.5, bounds.width, 0.5), rule)
        for r in 0..<weeks {
            let top = headHeight + Double(r) * rowHeight
            canvas.fill(Rect(0, top + rowHeight - 0.5, bounds.width, 0.5), rule)
            for c in 0..<7 {
                let day = start + r * 7 + c, x = Double(c) * w, isIn = day >= first && day < end
                if c > 0 { canvas.fill(Rect(x - 0.25, top, 0.5, rowHeight), rule) }
                if !isIn { canvas.fill(Rect(x, top, w, rowHeight), Color(0, 0, 0, 0.035)) }
                let number = TextLayout("\(Days.calendar.component(.day, from: Days.date(day)))", font: Font(size: 10, weight: 600), color: isIn ? ink : grey, maxWidth: 40)
                canvas.draw(number, at: Point(x + w - number.width - 4, top + 3))
                drawEvents(day, in: Rect(x + 3, top + 17, w - 6, rowHeight - 19), canvas)
            }
        }
        canvas.fill(Rect(0, headHeight - 0.5, 0.5, bounds.height - headHeight), rule)
        canvas.fill(Rect(bounds.width - 0.5, headHeight - 0.5, 0.5, bounds.height - headHeight), rule)
    }

    private func drawEvents(_ day: Int, in area: Rect, _ canvas: Canvas) {
        let today = events.filter { $0.days.contains(day) }, line = 11.0
        let room = max(0, Int(area.height / line))
        let shown = today.count > room ? max(0, room - 1) : today.count
        for (i, one) in today.prefix(shown).enumerated() {
            let y = area.y + Double(i) * line, tint = Agenda.shared.tint(one.book)
            let time = one.occurrence.isDay ? "" : DateWords.time(one.occurrence.start) + " "
            canvas.fill(Rect(area.x, y + 1.5, 2, line - 3), radius: 1, tint)
            let words = TextLayout(time + (one.title.isEmpty ? tr("New Event") : one.title), font: Font(size: 8), color: Color(0, 0, 0, 1), maxLines: 1, maxWidth: area.width - 5)
            canvas.draw(words, at: Point(area.x + 5, y))
        }
        if shown < today.count {
            let more = TextLayout(tr("\(today.count - shown) more", one: "\(today.count - shown) more", count: today.count - shown, context: "events"), font: Font(size: 8, weight: 600), color: Color(hex: 0x555A62), maxWidth: area.width)
            canvas.draw(more, at: Point(area.x + 5, area.y + Double(shown) * line))
        }
    }
}

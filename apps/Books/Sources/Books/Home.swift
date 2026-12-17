import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Home: what one reads now, the goals, what one wants to read and what came lately.
final class HomePage: View {
    private let title = Label(tr("Home"), font: Font(size: 26, weight: 700))
    private let continuing = CoverRow(), wanted = CoverRow(), recent = CoverRow(), goals = GoalsCard()
    private let headings = [tr("Continue"), tr("Reading Goals"), tr("Want to Read"), tr("Recently Added")].map { Label($0, font: Font(size: 17, weight: 650)) }
    private let wantedNote = Label(tr("Books that you want to read are here. Choose Add to Want to Read from a book’s menu."), isSecondary: true, maxLines: 0)
    private let empty = Label(tr("Books you begin to read are here, so you can go on where you left off."), isSecondary: true, maxLines: 0)
    var onOpen: (Book) -> Void = { _ in }, menuOf: ([Book]) -> Menu? = { _ in nil }

    init() {
        super.init()
        title.isHeading = true
        for h in headings { h.isHeading = true }
        for v in [title, continuing, goals, wanted, recent, wantedNote, empty] + headings as [View] { addSubview(v) }
        for row in [continuing, wanted, recent] {
            row.onOpen = { [unowned self] in onOpen($0) }
            row.menuOf = { [unowned self] in menuOf($0) }
        }
        continuing.accessibilityLabel = tr("Continue")
        wanted.accessibilityLabel = tr("Want to Read")
        recent.accessibilityLabel = tr("Recently Added")
        refresh()
    }
    func refresh() {
        let shelf = Shelf.shared, all = shelf.books
        continuing.books = all.filter { let r = shelf.reading($0.path); return r.opened > 0 && !r.isFinished }.sorted { shelf.reading($0.path).opened > shelf.reading($1.path).opened }
        wanted.books = all.filter { shelf.reading($0.path).wantsToRead }
        recent.books = Array(all.sorted { $0.added > $1.added }.prefix(12))
        goals.refresh()
        let on = BookSettings.now.goals.isOn
        (goals.isHidden, headings[1].isHidden) = (!on, !on)
        empty.isHidden = !continuing.books.isEmpty
        wantedNote.isHidden = !wanted.books.isEmpty
        setNeedsLayout()
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 800, place(width ?? 800)) }
    override func layout() { _ = place(bounds.width) }
    /// Lays everything out, and says how tall it all is.
    private func place(_ width: Double) -> Double {
        let m = 28.0, w = max(100, width - 2 * m)
        var y = 22.0
        title.frame = Rect(m, y, w, 34); y += 50
        func section(_ i: Int, _ body: [View], height: Double) {
            guard !headings[i].isHidden else { return }
            headings[i].frame = Rect(m, y, w, 24); y += 32
            for v in body where !v.isHidden { v.frame = Rect(m, y, w, height); y += height + 6 }
            y += 22
        }
        section(0, [continuing.books.isEmpty ? empty : continuing], height: continuing.books.isEmpty ? 40 : CoverRow.height)
        section(1, [goals], height: GoalsCard.height)
        section(2, [wanted.books.isEmpty ? wantedNote : wanted], height: wanted.books.isEmpty ? 40 : CoverRow.height)
        section(3, [recent], height: CoverRow.height)
        for v in [continuing, wanted] where v.books.isEmpty { v.frame = .init(0, 0, 0, 0) }
        return y
    }
}

/// Covers side by side, as many as there is room for.
final class CoverRow: View {
    static let width = 128.0, height = 128 * 1.5 + 44
    var books: [Book] = [] {
        didSet {
            guard books.map(\.path) == oldValue.map(\.path) else { return rebuild() }
            // The same books, perhaps with a title or cover found since.
            for (button, book) in zip(subviews.compactMap { $0 as? CoverButton }, books) { button.book = book }
        }
    }
    var onOpen: (Book) -> Void = { _ in }, menuOf: ([Book]) -> Menu? = { _ in nil }
    private func rebuild() {
        subviews.forEach { $0.removeFromSuperview() }
        for book in books { addSubview(CoverButton(book) { [unowned self] in onOpen($0) } menu: { [unowned self] in menuOf([$0]) }) }
        setNeedsLayout()
    }
    override func layout() {
        let gap = 24.0, fits = max(1, Int((bounds.width + gap) / (Self.width + gap)))
        for (i, view) in subviews.enumerated() {
            view.isHidden = i >= fits
            view.frame = Rect(Double(i) * (Self.width + gap), 0, Self.width, bounds.height)
        }
    }
    override var accessibility: Accessibility? { Accessibility(.list, label: accessibilityLabel) }
}

/// One book on the Home page; a click opens it.
final class CoverButton: Control {
    var book: Book { didSet { setNeedsDisplay(); window?.accessibilityNeedsUpdate() } }
    private let open: (Book) -> Void, menu: (Book) -> Menu?
    private let art = CoverArt()
    private var name = CachedText(), note = CachedText()
    private var isPressed = false { didSet { setNeedsDisplay() } }
    init(_ book: Book, open: @escaping (Book) -> Void, menu: @escaping (Book) -> Menu?) { (self.book, self.open, self.menu) = (book, open, menu); super.init() }
    override var acceptsMouse: Bool { true }
    override var acceptsFocus: Bool { true }
    override func mouseDown(_ event: MouseEvent) { isPressed = true }
    override func mouseUp(_ event: MouseEvent) { if isPressed, bounds.contains(event.location) { open(book) }; isPressed = false }
    override func menu(for event: MouseEvent) -> Menu? { menu(book) }
    override func keyDown(_ event: KeyEvent) -> Bool { if event.key == .returnKey || event.key == .space { open(book); return true }; return false }
    private var progress: String {
        let r = Shelf.shared.reading(book.path)
        return r.isFinished ? tr("Finished") : r.progress > 0 ? tr("\(Int(r.progress * 100)) % read") : book.author
    }
    override func draw(_ canvas: Canvas) {
        let r = art.draw(book, in: Rect(0, 0, bounds.width, bounds.height - 44), canvas)
        if isPressed { canvas.fill(r, radius: 3, Color(0, 0, 0, 0.2)) }
        name.draw(book.title, in: Rect(0, bounds.height - 38, bounds.width, 17), font: Font(size: 12.5, weight: 550), color: theme.text, alignment: .leading, on: canvas)
        note.draw(progress, in: Rect(0, bounds.height - 20, bounds.width, 15), font: Font(size: 11.5), color: theme.secondaryText, alignment: .leading, on: canvas)
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? {
        var element = Accessibility(.button, label: book.title)
        element.description = [book.author, progress].filter { !$0.isEmpty }.joined(separator: ", ")
        element.actions = [.press]
        return element
    }
    override func accessibilityPress() { open(book) }
}

/// Today's reading against the daily goal, the streak, and the books of the year.
final class GoalsCard: View {
    static let height = 168.0
    private var today = CachedText(), todayNote = CachedText(), streak = CachedText(), year = CachedText(), yearNote = CachedText(), ring = CachedText(), unit = CachedText()
    private let adjust = Button(tr("Adjust Goals…")) {}
    private var minutes = 0.0, finished: [Book] = [], days = (now: 0, best: 0)
    private let arts = (0..<6).map { _ in CoverArt() }

    init() {
        super.init()
        addSubview(adjust)
        adjust.action = { [unowned self] in GoalsCard.ask(on: window) }
    }
    func refresh() {
        let shelf = Shelf.shared, goals = BookSettings.now.goals
        minutes = shelf.secondsToday / 60
        finished = shelf.finishedThisYear
        days = shelf.streak(goal: goals.minutes)
        setNeedsDisplay()
        window?.accessibilityNeedsUpdate()
    }
    override func layout() {
        let size = adjust.naturalSize()
        adjust.frame = Rect(bounds.width - size.width - 16, bounds.height - size.height - 14, size.width, size.height)
    }
    private var goals: BookSettings.Goals { BookSettings.now.goals }
    private var todayText: String { tr("\(Int(minutes.rounded(.down))) of \(goals.minutes) minutes", one: "\(Int(minutes.rounded(.down))) of \(goals.minutes) minute", count: goals.minutes) }
    private var streakText: String {
        let now = days.now == 0 ? tr("No streak yet") : tr("\(days.now) days in a row", one: "\(days.now) day in a row", count: days.now)
        return days.best > days.now ? now + " · " + tr("Record: \(days.best) days", one: "Record: \(days.best) day", count: days.best) : now
    }
    private var yearText: String { tr("\(finished.count) of \(goals.books) books", one: "\(finished.count) of \(goals.books) book", count: goals.books) }

    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, radius: 12, theme.text.opacity(0.045))
        let half = (bounds.width / 2).rounded(), part = min(1, minutes / Double(max(1, goals.minutes)))
        // Today, as a ring that fills.
        let c = Point(20 + 52, 24 + 52), r = 44.0
        canvas.stroke(Self.arc(c, r, 0, 0.9999), width: 9, theme.text.opacity(0.1))
        if part > 0.003 { canvas.stroke(Self.arc(c, r, 0, min(0.9999, part)), width: 9, part >= 1 ? Color(hex: 0x34C759) : theme.accent) }
        ring.draw("\(Int(minutes.rounded(.down)))", in: Rect(c.x - 40, c.y - 16, 80, 24), font: Font(size: 22, weight: 700), color: theme.text, alignment: .center, on: canvas)
        unit.draw(tr("min"), in: Rect(c.x - 40, c.y + 8, 80, 14), font: Font(size: 11), color: theme.secondaryText, alignment: .center, on: canvas)
        today.draw(tr("Today’s Reading"), in: Rect(140, 28, half - 150, 20), font: Font(size: 14, weight: 600), color: theme.text, on: canvas)
        todayNote.draw(todayText, in: Rect(140, 50, half - 150, 18), font: Font(size: 13), color: theme.secondaryText, on: canvas)
        streak.draw(streakText, in: Rect(140, 72, half - 150, 18), font: Font(size: 13), color: days.now > 0 ? Color(hex: 0xFF9500) : theme.secondaryText, on: canvas)
        // The year, as covers with empty places for those still to come.
        canvas.fill(Rect(half, 22, 0.5, bounds.height - 44), theme.separator)
        year.draw(tr("Books Read This Year"), in: Rect(half + 20, 24, half - 40, 20), font: Font(size: 14, weight: 600), color: theme.text, on: canvas)
        yearNote.draw(yearText, in: Rect(half + 20, 46, half - 40, 18), font: Font(size: 13), color: theme.secondaryText, on: canvas)
        let slots = min(6, max(goals.books, finished.count)), w = 34.0, h = 51.0
        for i in 0..<slots {
            let room = Rect(half + 20 + Double(i) * (w + 8), 76, w, h)
            if i < finished.count { arts[i].draw(finished[i], in: room, canvas, showsProgress: false) }
            else { canvas.stroke(room.insetBy(0.5), radius: 3, width: 1, theme.text.opacity(0.18)) }
        }
    }
    private static func arc(_ c: Point, _ r: Double, _ from: Double, _ to: Double) -> Shape {
        func at(_ part: Double) -> Point { let a = (part - 0.25) * 2 * .pi; return Point(c.x + r * cos(a), c.y + r * sin(a)) }
        let a = at(from), b = at(to)
        return Shape("M\(a.x) \(a.y) A\(r) \(r) 0 \(to - from > 0.5 ? 1 : 0) 1 \(b.x) \(b.y)")
    }
    override var accessibility: Accessibility? {
        var element = Accessibility(.group, label: tr("Reading Goals"))
        element.description = [tr("Today’s Reading"), todayText, streakText, tr("Books Read This Year"), yearText].joined(separator: ", ")
        return element
    }

    static let minuteChoices = [1, 2, 5, 10, 15, 20, 30, 45, 60, 90, 120]
    static let bookChoices = Array(1...12) + [15, 20, 25, 30, 40, 50, 75, 100]
    /// How much to read: minutes a day, books a year.
    static func ask(on window: Window?) {
        let now = BookSettings.now.goals
        var minutes = now.minutes, books = now.books
        let m = PopUpButton(minuteChoices.map { tr("\($0) minutes", one: "\($0) minute", count: $0) }, selected: minuteChoices.firstIndex(of: now.minutes) ?? 2) { minutes = minuteChoices[$0] }
        let b = PopUpButton(bookChoices.map { tr("\($0) books", one: "\($0) book", count: $0) }, selected: bookChoices.firstIndex(of: now.books) ?? 2) { books = bookChoices[$0] }
        m.accessibilityLabel = tr("Each Day")
        b.accessibilityLabel = tr("Each Year")
        let alert = Alert(tr("Reading Goals"), message: tr("Time counts while a book is in front and you turn its pages."))
        alert.extra = Card([Row(tr("Each Day"), m), Row(tr("Each Year"), b)])
        alert.button(tr("Done")) { BookSettings.change { $0.goals.minutes = minutes; $0.goals.books = books }; LibraryWindow.current?.refresh() }
            .button(tr("Cancel"), role: .cancel)
            .show(on: window)
    }
}

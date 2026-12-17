import Foundation
import LarkspurBooks
@_spi(Shell) import LarkspurKit
import LarkspurSystem

final class CalendarWindow {
    private(set) static var current: CalendarWindow?
    static func show(token: String? = nil) {
        if current == nil { current = CalendarWindow() }
        current!.window.activate(token: token)
    }

    let window: Window
    /// The day that is chosen, and the event.
    private(set) var day = Days.today
    private(set) var selection: String?
    private(set) var page: CalendarPage!
    private let board = Board(), head = PageHead(), modes: SegmentedControl, search = SearchField(tr("Search Events")), split: SplitView, side: CalendarSide
    private var results: ResultList?, editor: EventEditor?, observation: Observation?, minute: EventLoop.Timer?, typing: EventLoop.Timer?
    var card: Popover?
    private var mode: CalendarSettings.Mode { CalendarSettings.now.mode }
    /// What is shown, on paper.
    func printPages() -> PrintPages { CalendarPrint.pages(mode: mode, day: day) }

    private init() {
        var choose: (Int) -> Void = { _ in }
        let all = CalendarSettings.Mode.allCases
        modes = SegmentedControl(all.map(\.title), selected: all.firstIndex(of: CalendarSettings.now.mode)!) { choose($0) }
        modes.accessibilityLabel = tr("View")
        side = CalendarSide(Days.today)
        split = SplitView(side: SidebarBackground(side), main: BelowToolbar(board), length: 208, limits: 202...320)
        let toggle = ToolbarButton(.sidebar, tr("Calendars")) {}, add = ToolbarButton(.plus, tr("New Event")) {}
        window = Window(title: tr("Calendar"), size: Size(1080, 720), minimumSize: Size(620, 420), toolbar: Toolbar(leading: [toggle, add], center: modes, search: search), isFullHeight: true)
        window.content.addSubview(Filling(split))
        split.minimumMain = 420
        split.setCollapsed(!CalendarSettings.now.showsSidebar, animated: false)
        board.controller = self
        board.head = head
        board.addSubview(head)
        side.controller = self
        choose = { [unowned self] in show(all[$0]) }
        toggle.action = { [unowned self] in toggleSidebar() }
        add.action = { [unowned self] in createNext() }
        head.onStep = { [unowned self] in if $0 == 0 { goToday() } else { page.step($0) } }
        search.onChange = { [unowned self] _ in
            typing?.cancel()
            typing = Application.shared.loop.schedule(after: 0.2) { [unowned self] in find() }
        }
        search.onClear = { [unowned self] in find() }
        search.onEnter = { [unowned self] in find(); results?.focus() }
        search.onLeave = { [unowned self] in takeFocus() }
        observation = Books.shared.observe { [unowned self] in reload() }
        Agenda.shared.onDraft = { [unowned self] in page.refresh() }
        Agenda.shared.reload()
        window.onClose = { [unowned self] in
            minute?.cancel()
            typing?.cancel()
            Agenda.shared.draft = nil
            Agenda.shared.onDraft = {}
            Self.current = nil
        }
        makePage()
        takeFocus()
        everyMinute()
    }

    // MARK: What is seen

    private func makePage() {
        if let page { page.removeFromSuperview() }
        page = switch mode { case .day: TimeView(self, days: 1); case .week: TimeView(self, days: 7); case .month: MonthView(self); case .year: YearView(self) }
        board.page = page
        board.addSubview(page)
        page.isHidden = results != nil
        titleChanged()
        window.content.setNeedsLayout()
    }
    func show(_ new: CalendarSettings.Mode) {
        guard new != mode else { return leaveSearch() }
        CalendarSettings.store.change { $0.mode = new }
        modes.select(CalendarSettings.Mode.allCases.firstIndex(of: new)!)
        leaveSearch()
        makePage()
        takeFocus()
        MainMenu.refresh()
    }
    func showDay(_ day: Int) {
        dayMoved(to: day)
        if mode == .day { page.show(day, animated: true) } else { show(.day) }
    }
    func titleChanged() { if let page { let (a, b) = page.title; head.show(a, b); window.title = a.isEmpty ? b : "\(a) \(b)" } }
    /// Another day is the chosen one; what is seen follows if it has to.
    func dayMoved(to new: Int, follows: Bool = false) {
        let old = day
        day = new
        side.grid.selected = Days.date(new)
        if Days.monthStart(old) != Days.monthStart(new) || !Days.calendar.isDate(side.grid.month, equalTo: Days.date(new), toGranularity: .month) { side.grid.show(Days.date(new)) }
        if follows || mode == .year { page.show(new, animated: true) }
        if old != new { page.refresh() }
    }
    func go(to new: Int) { leaveSearch(); dayMoved(to: new); page.show(new, animated: true) }
    func goToday() { select(nil); go(to: Days.today) }
    func refresh() {
        page.refresh()
        side.refresh()
    }
    /// Files or settings are others.
    func reload() {
        Agenda.shared.reload()
        refresh()
        if results != nil { find() }
        MainMenu.refresh()
    }
    /// Writing of dates or the week's first day is another one.
    func regionChanged() { Agenda.shared.forget(); makePage(); side.grid.show(Days.date(day)); side.refresh() }
    private func everyMinute() {
        let next = 60 - Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 60) + 0.02
        minute = Application.shared.loop.schedule(after: next) { [unowned self] in
            if Days.zoneChanged() { regionChanged() } else { page.refresh() }
            side.grid.setNeedsDisplay()
            everyMinute()
        }
    }
    func toggleSidebar() {
        split.setCollapsed(!split.isCollapsed)
        CalendarSettings.store.change { $0.showsSidebar = !split.isCollapsed }
    }
    func takeFocus() { window.focus(board) }
    /// An event is not shown any more. The keyboard stays here.
    func retire(_ chip: EventChip) {
        let hadFocus = chip.isFocused
        chip.removeFromSuperview()
        if hadFocus { takeFocus() }
    }
    func zoom(_ by: Double) { (page as? TimeView)?.zoom(to: CalendarSettings.now.hour * by) }
    var canZoom: Bool { page is TimeView }

    // MARK: Selecting

    func select(_ new: String?) {
        guard new != selection else { return }
        let old = selection
        selection = new
        for key in [old, new] { if let key { page.chip(key)?.selectionChanged() } }
        if mode == .month || mode == .week { page.refresh() }
        MainMenu.refresh()
    }
    var selected: Shown? { selection.flatMap { Agenda.shared.find($0, near: (day - 60)...(day + 60)) } }
    /// Shows one found elsewhere, such as in a notification.
    func reveal(_ shown: Shown, opens: Bool = false) {
        leaveSearch()
        if mode == .year { show(.month) }
        dayMoved(to: shown.days.lowerBound)
        page.show(shown.days.lowerBound, animated: false)
        select(shown.key)
        guard opens else { return }
        Application.shared.loop.schedule(after: 0.15) { [weak self] in self?.open(shown) }
    }
    func reveal(book: String, item: String, id: String) {
        guard let entry = Books.shared[book]?.items[item]?.entry, let moment = Moment(id) else { return }
        let around = moment.date().addingTimeInterval(-3 * 86400)
        // One that was moved may be far from where it was.
        let found = entry.occurrences(from: around, to: around.addingTimeInterval(8 * 86400)).first { $0.id.value == id } ?? entry.occurrences(from: .distantPast, to: .distantFuture, most: 500).first { $0.id.value == id }
        if let found { reveal(Shown(book, item, found, repeats: entry.repeats || !entry.changed.isEmpty), opens: true) }
    }

    // MARK: Making events

    private func draft(_ start: Date, _ end: Date, isDay: Bool) -> Shown? {
        guard let book = CalendarSettings.bookForNew else { return nil }
        var content = Component("VEVENT")
        if let alert = CalendarSettings.now.alert, !isDay { content.alerts = [.before(Span(seconds: -alert))] }
        return Shown(book.id, "new", Entry.Occurrence(start: start, end: end, isDay: isDay, id: Moment(Date(timeIntervalSince1970: 0)), content: content))
    }
    private func begin(_ draft: Shown?) {
        guard let draft else {
            Alert(tr("There is no calendar for new events."), message: tr("Make one with New Calendar in the File menu.")).show(on: window)
            return
        }
        Agenda.shared.draft = draft
        openSketch()
    }
    func create(_ days: ClosedRange<Int>) { begin(draft(Days.date(days.lowerBound), Days.date(days.upperBound + 1), isDay: mode != .month || days.count > 1)) }
    func create(_ day: Int, from: Int, to: Int) { begin(draft(Days.date(day, minute: from), Days.date(day, minute: to), isDay: false)) }
    /// At the next full hour, or at nine on another day.
    func createNext() {
        leaveSearch()
        if mode == .year { show(.month) }
        let hour = day == Days.today ? min(23, Days.minute(Date()) / 60 + 1) : 9
        page.show(day, animated: false)
        board.layout()
        create(day, from: hour * 60, to: hour * 60 + 60)
    }
    /// While the mouse draws a new one.
    func sketch(_ days: ClosedRange<Int>) { Agenda.shared.draft = draft(Days.date(days.lowerBound), Days.date(days.upperBound + 1), isDay: true) }
    func sketch(_ day: Int, from: Int, to: Int) { Agenda.shared.draft = draft(Days.date(day, minute: from), Days.date(day, minute: to), isDay: false) }
    func openSketch() {
        guard let draft = Agenda.shared.draft else { return }
        select(draft.key)
        page.refresh()
        page.layout()
        guard let chip = page.chip(draft.key) else { return edit(draft, beside: board, isNew: true) }
        (page as? TimeView)?.reveal(chip)
        edit(draft, beside: chip, isNew: true)
    }
    private func edit(_ shown: Shown, beside view: View, isNew: Bool) { editor = EventEditor(shown, isNew: isNew, beside: view, self) }
    func editorClosed() { (editor, card) = (nil, nil) }
    func open(_ shown: Shown) {
        guard editor == nil, card == nil else { return }
        select(shown.key)
        var view: View = board
        if let chip = page.chip(shown.key) { (page as? TimeView)?.reveal(chip); view = chip }
        if shown.isReminder { ReminderEdits.show(shown, beside: view, self) } else if Agenda.shared.isFixed(shown.book) { EventCard.show(shown, beside: view, self) } else { edit(shown, beside: view, isNew: false) }
    }

    // MARK: Changing events

    func drag(_ shown: Shown, days: Int, minutes: Int, grip: EventChip.Grip = .all) {
        func moved(_ date: Date) -> Date {
            if shown.isDay { return Days.date(Days.index(date) + days) }
            // In the steps of the quarters of an hour, counted from the full one.
            let minute = Days.minute(date) + minutes
            return Days.date(Days.index(date) + days, minute: minutes == 0 ? minute : Int((Double(minute) / 15).rounded()) * 15)
        }
        var new = shown.occurrence
        let grip = shown.isReminder ? .all : grip
        switch grip {
        case .all: new.start = moved(new.start); new.end = shown.isDay ? moved(shown.occurrence.end) : new.start.addingTimeInterval(shown.occurrence.end.timeIntervalSince(shown.occurrence.start))
        case .top: new.start = min(moved(new.start), new.end.addingTimeInterval(-900))
        case .bottom: new.end = max(moved(new.end), new.start.addingTimeInterval(900))
        }
        let draft = Shown(shown.book, shown.item, new, repeats: shown.repeats)
        if draft != Agenda.shared.draft { Agenda.shared.draft = draft }
    }
    func drop(_ shown: Shown) {
        guard let draft = Agenda.shared.draft else { return }
        if shown.isReminder {
            ReminderEdits.move(shown, to: draft.occurrence.start)
            Agenda.shared.draft = nil
            dayMoved(to: draft.days.lowerBound)
            return refresh()
        }
        let old = Details(shown, Books.shared[shown.book]?.items[shown.item]?.entry)
        var new = old
        (new.start, new.end) = (draft.occurrence.start, draft.occurrence.end)
        Edits.change(shown, from: old, to: new, tr("Move Event", context: "undo"), on: window) { [unowned self] _ in
            Agenda.shared.draft = nil
            dayMoved(to: draft.days.lowerBound)
            refresh()
        }
    }
    func delete(_ shown: Shown) { if shown.isReminder { ReminderEdits.delete(shown) } else { Edits.delete(shown, on: window) }; if !Agenda.shared.isFixed(shown.book) { takeFocus() } }
    func duplicate(_ shown: Shown) {
        guard !shown.isReminder else { return }
        if let new = Edits.add({ var d = Edits.copy(shown); if Agenda.shared.isFixed(d.book), let book = CalendarSettings.bookForNew { d.book = book.id }; return d }()) { select(new.key) } }
    private(set) var copied: Shown?, copiedText = ""
    func copy(_ shown: Shown) {
        copiedText = [shown.name, shown.when, shown.place].filter { !$0.isEmpty }.joined(separator: "\n")
        copied = shown.isReminder ? nil : shown
        Clipboard.shared.copy(copiedText)
    }
    func paste(on day: Int) {
        guard let copied, let book = CalendarSettings.bookForNew else { return }
        var details = Edits.copy(copied, to: day)
        if Agenda.shared.isFixed(details.book) || Books.shared[details.book] == nil { details.book = book.id }
        if let new = Edits.add(details) { select(new.key); dayMoved(to: day) }
    }
    func move(_ shown: Shown, to book: String) {
        let old = Details(shown, Books.shared[shown.book]?.items[shown.item]?.entry)
        var new = old
        new.book = book
        Edits.change(shown, from: old, to: new, on: window) { [unowned self] _ in refresh() }
    }

    // MARK: Menus

    func menu(of shown: Shown) -> Menu {
        let fixed = Agenda.shared.isFixed(shown.book)
        if shown.isReminder {
            return Menu([MenuItem(shown.isDone ? tr("Mark as Not Completed") : tr("Mark as Completed"), isEnabled: !fixed) { ReminderEdits.toggle(shown) },
                         MenuItem(tr("Show Details")) { [unowned self] in open(shown) }, MenuItem(tr("Show in Reminders")) { ReminderEdits.reveal(shown) }, .separator,
                         MenuItem(tr("Copy")) { [unowned self] in copy(shown) }, .separator, MenuItem(tr("Delete"), isEnabled: !fixed) { ReminderEdits.delete(shown) }])
        }
        var items = [MenuItem(fixed ? tr("Show Details") : tr("Edit Event")) { [unowned self] in open(shown) }]
        if let page = shown.occurrence.content["URL"]?.value, page.hasPrefix("http") { items.append(MenuItem(tr("Open Page")) { _ = Launcher.run(["xdg-open", page]) }) }
        if !fixed {
            items.append(MenuItem(tr("Calendar"), submenu: Menu(Books.shared.books(.events).filter { !Agenda.shared.isFixed($0.id) }.map { book in
                MenuItem(book.info.name, state: book.id == shown.book ? .on : .off) { [unowned self] in if book.id != shown.book { move(shown, to: book.id) } }
            })))
        }
        items += [.separator, MenuItem(tr("Copy")) { [unowned self] in copy(shown) }, MenuItem(tr("Duplicate"), isEnabled: CalendarSettings.bookForNew != nil) { [unowned self] in duplicate(shown) }]
        if !fixed { items += [.separator, MenuItem(tr("Delete")) { [unowned self] in delete(shown) }] }
        return Menu(items)
    }
    func menu(ofDay day: Int, minute: Int? = nil) -> Menu {
        Menu([MenuItem(tr("New Event")) { [unowned self] in if let minute { create(day, from: minute, to: minute + 60) } else { create(day...day) } },
              MenuItem(tr("New Reminder")) { [unowned self] in ReminderEdits.create(on: day, minute: minute, self) },
              MenuItem(tr("Paste"), isEnabled: copied != nil) { [unowned self] in paste(on: day) }, .separator,
              MenuItem(tr("Show Day")) { [unowned self] in showDay(day) }, MenuItem(tr("Go to Today")) { [unowned self] in goToday() }])
    }

    // MARK: Searching

    func find() {
        let words = search.text.trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty else { return leaveSearch() }
        let list = results ?? {
            let new = ResultList(self)
            results = new
            board.results = new
            board.addSubview(new)
            (page.isHidden, head.isHidden) = (true, true)
            return new
        }()
        list.show(Agenda.shared.search(words), words)
    }
    func leaveSearch() {
        guard results != nil else { return }
        results?.removeFromSuperview()
        (results, board.results) = (nil, nil)
        (page.isHidden, head.isHidden) = (false, false)
        search.text = ""
        takeFocus()
        window.content.setNeedsLayout()
    }
    func editSearch() { search.edit() }
}

/// Holds the page below its title, and has the keys that are for no event.
final class Board: View {
    weak var controller: CalendarWindow?
    weak var page: View?
    weak var head: View?
    weak var results: View?
    override func layout() {
        head?.frame = Rect(0, 0, bounds.width, 46)
        page?.frame = Rect(0, 46, bounds.width, max(0, bounds.height - 46))
        results?.frame = bounds
    }
    override func draw(_ canvas: Canvas) { canvas.fill(bounds, theme.fieldBackground) }
    override var acceptsFocus: Bool { true }
    override func keyDown(_ event: KeyEvent) -> Bool {
        guard let controller, event.modifiers.isEmpty, results == nil else { return false }
        let forward = Theme.isRightToLeft ? -1 : 1
        func go(_ by: Int) { controller.select(nil); controller.takeFocus(); controller.dayMoved(to: controller.day + by, follows: true) }
        switch event.key {
        case .left: go(-forward)
        case .right: go(forward)
        case .up: go(-controller.page.down)
        case .down: go(controller.page.down)
        case .pageUp: controller.page.step(-1)
        case .pageDown: controller.page.step(1)
        case .home: controller.goToday()
        case .returnKey:
            guard !event.isRepeat else { return true }
            if let selected = controller.selected { controller.open(selected) } else if CalendarSettings.now.mode == .year { controller.showDay(controller.day) } else { controller.createNext() }
        case .deleteBackward, .deleteForward: guard let selected = controller.selected else { return false }; if !event.isRepeat { controller.delete(selected) }
        case .escape: guard controller.selection != nil else { return false }; controller.select(nil); controller.takeFocus()
        default: return false
        }
        return true
    }
    override func canPerform(_ command: EditCommand) -> Bool {
        guard let controller else { return false }
        switch command {
        case .undo: return Books.shared.undoTitle != nil
        case .redo: return Books.shared.redoTitle != nil
        case .copy: return controller.selected != nil
        case .cut, .delete: return controller.selected.map { !Agenda.shared.isFixed($0.book) } ?? false
        case .paste: return controller.copied != nil
        default: return false
        }
    }
    override func perform(_ command: EditCommand) {
        guard let controller else { return }
        switch command {
        case .undo: Books.shared.undo()
        case .redo: Books.shared.redo()
        case .copy: if let one = controller.selected { controller.copy(one) }
        case .cut: if let one = controller.selected { controller.copy(one); Edits.delete(one, on: controller.window, tr("Cut Event", context: "undo")); controller.takeFocus() }
        case .paste: controller.paste(on: controller.day)
        case .delete: if let one = controller.selected { controller.delete(one) }
        default: break
        }
    }
    override func title(of command: EditCommand) -> String? {
        switch command { case .undo: Books.shared.undoTitle.map { tr("Undo \($0)") }; case .redo: Books.shared.redoTitle.map { tr("Redo \($0)") }; default: nil }
    }
}

/// "December 2026" with the ways to go on at its end.
final class PageHead: View {
    var onStep: (Int) -> Void = { _ in }
    private let name = Label("", font: Font(size: 24, weight: 700)), year = Label("", font: Font(size: 24, weight: 300))
    private let back: ToolbarButton, today: Button, forward: ToolbarButton
    init() {
        var step: (Int) -> Void = { _ in }
        back = ToolbarButton(.back, tr("Back")) { step(-1) }
        today = Button(tr("Today")) { step(0) }
        forward = ToolbarButton(.forward, tr("Forward")) { step(1) }
        super.init()
        step = { [unowned self] in onStep($0) }
        for view in [name, year, back, today, forward] as [View] { addSubview(view) }
    }
    func show(_ a: String, _ b: String) {
        guard name.text != a || year.text != b else { return }
        (name.text, year.text) = (a, b)
        name.isHidden = a.isEmpty
        setNeedsLayout()
    }
    override func layout() {
        let rtl = Theme.isRightToLeft, w = bounds.width
        func place(_ view: View, _ x: Double, _ y: Double, _ width: Double, _ height: Double) { view.frame = Rect(rtl ? w - x - width : x, y, width, height) }
        let button = today.naturalSize()
        place(forward, w - 40, 9, 28, 28)
        place(today, w - 44 - button.width, ((46 - button.height) / 2).rounded(), button.width, button.height)
        place(back, w - 76 - button.width, 9, 28, 28)
        let a = name.text.isEmpty ? 0 : name.naturalSize().width.rounded(.up), b = year.naturalSize().width.rounded(.up)
        place(name, 14, 6, a, 34)
        place(year, 14 + (a > 0 ? a + 7 : 0), 6, b, 34)
    }
}

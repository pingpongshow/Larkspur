import Foundation
import LarkspurBooks
@_spi(Shell) import LarkspurKit
import LarkspurSystem

final class RemindersWindow {
    private(set) static var current: RemindersWindow?
    static func show(token: String? = nil) {
        if current == nil { current = RemindersWindow() }
        current!.window.activate(token: token)
    }
    let window: Window, todo = Todo.shared, side = ListSide()
    private(set) var table: TaskTable!
    private(set) var place = RemindersSettings.now.place
    private let pane = Pane(), head = PlaceHead(), search = SearchField(tr("Search Reminders")), split: SplitView, add: ToolbarButton
    private var observation: Observation?, minute: EventLoop.Timer?, typing: EventLoop.Timer?, editor: TaskEditor?, most = 200
    var isSearching: Bool { !search.text.allSatisfy(\.isWhitespace) }

    private init() {
        split = SplitView(side: SidebarBackground(side), main: BelowToolbar(pane), length: 236, limits: 210...340)
        let toggle = ToolbarButton(.sidebar, tr("Lists")) {}
        add = ToolbarButton(.plus, tr("New Reminder")) {}
        window = Window(title: tr("Reminders"), size: Size(860, 600), minimumSize: Size(520, 360), toolbar: Toolbar(leading: [toggle, add], search: search), isFullHeight: true)
        window.content.addSubview(Filling(split))
        split.minimumMain = 320
        split.setCollapsed(!RemindersSettings.now.showsSidebar, animated: false)
        table = TaskTable(self)
        pane.fill(head, table)
        toggle.action = { [unowned self] in toggleSidebar() }
        add.action = { [unowned self] in create() }
        head.onToggle = { [unowned self] in toggleDone() }
        search.onChange = { [unowned self] _ in
            typing?.cancel()
            typing = Application.shared.loop.schedule(after: 0.15) { [unowned self] in refresh(animated: false) }
        }
        search.onClear = { [unowned self] in refresh(animated: false) }
        search.onEnter = { [unowned self] in refresh(animated: false); window.focus(table); table.focusedByKeyboard() }
        search.onLeave = { [unowned self] in window.focus(table) }
        observation = Books.shared.observe { [unowned self] in reload() }
        todo.onStay = { [unowned self] in refresh() }
        window.onClose = { [unowned self] in
            table.leave()
            minute?.cancel()
            typing?.cancel()
            todo.onStay = {}
            Self.current = nil
        }
        side.controller = self
        todo.reload()
        refresh(animated: false)
        window.focus(table)
        everyMinute()
    }

    // MARK: What is seen

    func reload() { todo.reload(); refresh() }

    /// The list as it is shown, on paper: a circle to tick by hand before each.
    func printPages() -> PrintPages {
        let title = window.title, pages = PrintPages(title: title)
        pages.heading(title)
        let groups = table.groups.filter { !$0.tasks.isEmpty }
        if groups.isEmpty { pages.text(tr("No reminders"), color: Color(hex: 0x555A62)) }
        for (i, group) in groups.enumerated() {
            if let name = group.title, !name.isEmpty {
                if i > 0 { pages.space(10) }
                pages.text(name, font: Font(size: 12.5, weight: 650))
                pages.space(4)
            }
            let keys = Set(group.tasks.map(\.uid))
            for task in group.tasks {
                let indent = task.parent.map { keys.contains($0) } == true ? 22.0 : 0
                let mark = task.isDone ? "●" : "○", flag = task.isFlagged ? "  ⚑" : "", bang = String(repeating: "!", count: max(0, min(3, task.importance)))
                pages.text("\(mark)  \(bang.isEmpty ? "" : bang + " ")\(task.title)\(flag)", font: Font(size: 11), indent: indent)
                var words: [String] = []
                if !task.notes.isEmpty { words.append(task.notes) }
                if let due = task.due { words.append(DateWords.day(due) + (task.isDay ? "" : ", " + DateWords.text(due, "jmm"))) }
                if !words.isEmpty { pages.text(words.joined(separator: "\n"), font: Font(size: 9.5), color: Color(hex: 0x555A62), indent: indent + 17) }
                pages.space(3)
            }
        }
        return pages
    }
    func refresh() { refresh(animated: true) }
    func refresh(animated: Bool) {
        if Books.shared.hasLoaded, case .list(let id) = place, Books.shared[id].map({ $0.info.isDeleted }) ?? true { place = .today }
        let words = search.text.trimmingCharacters(in: .whitespaces), names = todo.lists.map(\.info).sorted { ($0.order, $0.name) < ($1.order, $1.name) }.map { (id: $0.id, name: $0.name) }
        let groups: [Group]
        if isSearching {
            let found = todo.search(words).sorted { ($0.isDone ? 1 : 0, $0.order) < ($1.isDone ? 1 : 0, $1.order) }
            groups = [Group(id: "found", title: nil, tasks: Array(found.prefix(500)))]
            table.emptyWords = Books.shared.hasLoaded ? tr("No reminder has “\(words)” in it.") : ""
            head.show(tr("Search"), theme: nil, words: tr("\(found.count) reminders", one: "\(found.count) reminder", count: found.count), toggle: nil)
        } else {
            groups = Arranging.groups(place, todo.all, names: names, showsDone: showsDone, staying: todo.staying, most: most).filter { place != .all || !$0.tasks.isEmpty }
            let open = todo.count(place), done: Int = { if case .list(let id) = place { todo.all.lazy.filter { $0.book == id && $0.isDone }.count } else { place == .all ? todo.count(.done) : 0 } }()
            table.emptyWords = !Books.shared.hasLoaded ? "" : place == .today ? tr("Nothing is left for today.") : place == .done ? tr("Nothing is completed yet.") : place == .scheduled ? tr("No reminder has a day.") : place == .flagged ? tr("No reminder is flagged.") : done > 0 ? tr("All is done.") : tr("No reminders")
            head.show(place.title, theme: place.tint, words: place == .done ? open.formatted() : tr("\(open) reminders", one: "\(open) reminder", count: open) + (done > 0 ? "  ·  " + tr("\(done) completed", one: "\(done) completed", count: done) : ""), toggle: done > 0 ? showsDone ? tr("Hide Completed") : tr("Show Completed") : nil)
        }
        table.hasOlder = !isSearching && place == .done && todo.count(.done) > most
        window.title = isSearching ? tr("Reminders") : place.title.isEmpty ? tr("Reminders") : place.title
        add.isEnabled = canAdd
        table.show(groups, animated: animated)
        side.refresh()
        MainMenu.refresh()
    }
    func show(_ new: Place) {
        table.leave()
        table.select([])
        (place, most) = (new, 200)
        if isSearching { search.text = "" }
        RemindersSettings.store.change { $0.place = new }
        refresh(animated: false)
        pane.toTop()
    }
    var showsDone: Bool { RemindersSettings.now.showsDone.contains(place.id) }
    var canToggleDone: Bool { if isSearching { false } else if case .list = place { true } else { place == .all } }
    func toggleDone() {
        guard canToggleDone else { return }
        RemindersSettings.store.change { s in if s.showsDone.contains(place.id) { s.showsDone.remove(place.id) } else { s.showsDone.insert(place.id) } }
        refresh()
    }
    func showOlder() { most += 500; refresh(animated: false) }
    func toggleSidebar() {
        split.setCollapsed(!split.isCollapsed)
        RemindersSettings.store.change { $0.showsSidebar = !split.isCollapsed }
    }
    private func everyMinute() {
        let next = 60 - Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 60) + 0.02
        minute = Application.shared.loop.schedule(after: next) { [unowned self] in
            // Some are late now, or it is another day.
            if !table.isWriting { refresh() }
            everyMinute()
        }
    }
    func editSearch() { search.edit() }
    func selectionChanged() { MainMenu.refresh() }

    // MARK: Making and changing

    var canAdd: Bool {
        if isSearching || place == .done { return false }
        if case .list(let id) = place { return !todo.isFixed(id) }
        return todo.listForNew != nil
    }
    func create() {
        if isSearching || place == .done { show(todo.listForNew.map { .list($0) } ?? .today) }
        guard canAdd else { return tellNoList() }
        table.begin(after: table.selectedTasks.last?.key)
    }
    func tellNoList() { Alert(tr("Reminders can’t be added here."), message: tr("Make a list of your own with New List in the File menu.")).show(on: window) }
    func newList() { BookSheet.show(.tasks, on: window) { [weak self] in self?.show(.list($0.id)) } }
    func openDetails(_ task: Task, beside row: TaskRow) {
        guard editor == nil, !todo.isFixed(task.book) else { return }
        editor = TaskEditor(task, beside: row, at: row.words, self)
    }
    func editorClosed() { editor = nil }
    /// Shows one found elsewhere, such as in a notification.
    func reveal(book: String, item: String) {
        guard let task = todo[book + "/" + item] else { return }
        show(.list(book))
        if task.isDone, !showsDone { toggleDone() }
        table.select([task.key])
        window.focus(table)
        Application.shared.loop.schedule(after: 0.15) { [weak self] in self?.table.row(task.key)?.scrollToVisible() }
    }

    // MARK: Menus

    func menu(of tasks: [Task]) -> Menu? {
        guard let first = tasks.first else { return nil }
        let calendar = Task.calendar, today = calendar.startOfDay(for: Date()), can = tasks.contains { !todo.isFixed($0.book) }
        func day(_ n: Int) -> Date { calendar.date(byAdding: .day, value: n, to: today)! }
        let weekend = (calendar.nextDate(after: today, matching: DateComponents(weekday: 7), matchingPolicy: .nextTime) ?? day(6)), isDone = tasks.allSatisfy(\.isDone), isFlagged = tasks.allSatisfy(\.isFlagged)
        var items = [
            MenuItem(isDone ? tr("Mark as Not Completed") : tr("Mark as Completed"), isEnabled: can) { [unowned self] in todo.toggle(tasks) },
            MenuItem(tr("Show Details"), isEnabled: can && tasks.count == 1) { [unowned self] in table.openDetails(first.key) }, .separator,
            MenuItem(tr("Due"), submenu: Menu([
                MenuItem(tr("Today"), isEnabled: can) { [unowned self] in todo.set(day: today, of: tasks) }, MenuItem(tr("Tomorrow"), isEnabled: can) { [unowned self] in todo.set(day: day(1), of: tasks) },
                MenuItem(tr("Saturday"), isEnabled: can) { [unowned self] in todo.set(day: weekend, of: tasks) }, MenuItem(tr("In a Week"), isEnabled: can) { [unowned self] in todo.set(day: day(7), of: tasks) }, .separator,
                MenuItem(tr("No Day"), isEnabled: can && tasks.contains { $0.due != nil }) { [unowned self] in todo.set(day: nil, of: tasks) },
            ])),
            MenuItem(tr("Priority"), submenu: Menu([tr("None", context: "priority"), tr("Low", context: "priority"), tr("Medium", context: "priority"), tr("High", context: "priority")].enumerated().map { i, name in
                MenuItem(name, isEnabled: can, state: tasks.allSatisfy { $0.importance == i } ? .on : .off) { [unowned self] in todo.change(tasks, tr("Change Priority", context: "undo")) { $1.importance = i } }
            })),
            MenuItem(isFlagged ? tr("Remove Flag") : tr("Flag"), isEnabled: can) { [unowned self] in flag(tasks) },
            MenuItem(tr("Move to List"), submenu: Menu(todo.lists.filter { !todo.isFixed($0.id) }.map { book in
                MenuItem(book.info.name, isEnabled: can, state: tasks.allSatisfy { $0.book == book.id } ? .on : .off) { [unowned self] in todo.move(tasks, to: book.id) }
            })), .separator,
        ]
        let page = first.entry.main["URL"]?.value ?? ""
        if tasks.count == 1, page.hasPrefix("http") { items.append(MenuItem(tr("Open Page")) { _ = Launcher.run(["xdg-open", page]) }) }
        items += [MenuItem(tr("Copy")) { [unowned self] in table.perform(.copy) }, MenuItem(tr("Delete"), isEnabled: can) { [unowned self] in table.deleteSelected() }]
        return Menu(items)
    }
    func flag(_ tasks: [Task]) { let isFlagged = tasks.allSatisfy(\.isFlagged); todo.change(tasks, isFlagged ? tr("Remove Flag", context: "undo") : tr("Flag", context: "undo")) { $1.isFlagged = !isFlagged } }
    func menuOfPlace() -> Menu? {
        var items = [MenuItem(tr("New Reminder"), isEnabled: canAdd) { [unowned self] in create() }, MenuItem(tr("Paste"), isEnabled: canAdd && Clipboard.shared.hasText) { [unowned self] in table.perform(.paste) }]
        if canToggleDone { items += [.separator, MenuItem(showsDone ? tr("Hide Completed") : tr("Show Completed")) { [unowned self] in toggleDone() }] }
        if case .list(let id) = place, !isSearching { items.append(MenuItem(tr("Delete Completed…"), isEnabled: !todo.isFixed(id) && todo.all.contains { $0.book == id && $0.isDone }) { [unowned self] in todo.clearDone(in: id, on: window) }) }
        return Menu(items)
    }
}

/// The place's name above its reminders, which scroll.
private final class Pane: View {
    private var head: PlaceHead!, table: TaskTable!, scroller: ScrollView!
    func fill(_ head: PlaceHead, _ table: TaskTable) {
        (self.head, self.table, scroller) = (head, table, ScrollView(table))
        scroller.background = { $0.fieldBackground }
        addSubview(head)
        addSubview(scroller)
    }
    func toTop() { table.scrollToVisible(Rect(0, 0, 10, 10)) }
    override func layout() {
        head.frame = Rect(0, 0, bounds.width, 62)
        table.least = max(120, bounds.height - 62)
        scroller.frame = Rect(0, 62, bounds.width, max(0, bounds.height - 62))
    }
    override func draw(_ canvas: Canvas) { canvas.fill(bounds, theme.fieldBackground) }
}
private final class PlaceHead: View {
    var onToggle: () -> Void = {}
    private let name = Label("", font: Font(size: 26, weight: 700)), words = Label("", font: Font(size: 12), isSecondary: true), toggle: LinkButton
    override init(frame: Rect = Rect(0, 0, 0, 0)) {
        toggle = LinkButton()
        super.init(frame: frame)
        name.isHeading = true
        toggle.action = { [unowned self] in onToggle() }
        for view in [name, words, toggle] as [View] { addSubview(view) }
    }
    func show(_ title: String, theme tint: Color?, words: String, toggle: String?) {
        (name.text, name.color, self.words.text) = (title, tint, words)
        self.toggle.isHidden = toggle == nil
        if let toggle { self.toggle.title = toggle }
        setNeedsLayout()
    }
    override func layout() {
        let w = bounds.width, rtl = Theme.isRightToLeft, size = toggle.naturalSize()
        func place(_ view: View, _ x: Double, _ y: Double, _ width: Double, _ height: Double) { view.frame = Rect(rtl ? w - x - width : x, y, width, height) }
        place(name, 20, 4, w - 40, 34)
        place(words, 20, 38, min(words.naturalSize().width, max(0, w - 50 - size.width)), 16)
        place(toggle, w - 20 - size.width, 36, size.width, 20)
    }
}
private final class LinkButton: PressControl {
    var action: () -> Void = {}
    var title = "" { didSet { if title != oldValue { setNeedsDisplay(); accessibilityChanged() } } }
    private var text = CachedText()
    override func press() { action() }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(TextLayout(title, font: Font(size: 12, weight: 500), color: theme.accent).width.rounded(.up) + 12, 20) }
    override func draw(_ canvas: Canvas) {
        text.draw(title, in: bounds, font: Font(size: 12, weight: 500), color: pressed(theme.accent), alignment: .center, on: canvas)
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? { var out = Accessibility(.button, label: title); out.actions = [.press]; return out }
}

/// What is chosen once.
enum SettingsWindow {
    private static var window: Window?
    static func show() {
        if let window { return window.activate() }
        let books = Todo.shared.lists.filter { !Todo.shared.isFixed($0.id) }
        let list = PopUpButton(books.map(\.info.name), selected: books.firstIndex { $0.id == Todo.shared.listForNew } ?? 0) { i in RemindersSettings.store.change { $0.list = books[i].id } }
        let accounts = LinkRow(tr("Accounts"), value: "\(AccountSettings.store.settings.accounts.count)") { SettingsApp.open(.accounts) }
        let stack = Stack(.vertical, spacing: 14, insets: Insets(20), alignment: .fill, [Card([Row(tr("List for new reminders"), note: tr("For those made in Today, Scheduled or Flagged."), list)]), Card([accounts])])
        let size = Size(460, stack.naturalSize(forWidth: 460).height.rounded(.up)), new = Window(title: tr("Reminders Settings"), size: size, minimumSize: Size(460, 160), kind: .settings)
        new.content.addSubview(Filling(ScrollView(stack)))
        new.onClose = { window = nil }
        window = new
    }
}

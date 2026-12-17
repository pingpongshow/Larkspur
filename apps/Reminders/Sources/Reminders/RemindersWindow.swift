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
    /// The one with the keyboard: the list, or a column of it.
    var table: TaskTable { isColumns ? columns.active ?? listTable : listTable }
    private(set) var listTable: TaskTable!, columns: ColumnsView!
    /// What is shown, in its groups.
    private(set) var shown: [Group] = []
    private(set) var place = RemindersSettings.now.place
    private let pane = Pane(), head = PlaceHead(), search = SearchField(tr("Search Reminders")), split: SplitView, add: ToolbarButton
    private var observation: Observation?, minute: EventLoop.Timer?, typing: EventLoop.Timer?, editor: TaskEditor?, most = 200
    var isSearching: Bool { !search.text.allSatisfy(\.isWhitespace) }

    private init() {
        split = SplitView(side: SidebarBackground(side), main: BelowToolbar(pane), length: 236, limits: 210...340)
        let toggle = ToolbarButton(.sidebar, tr("Lists")) {}
        add = ToolbarButton(.plus, tr("New Reminder")) {}
        // As on the Mac: the place's name is written large above its reminders, not in the toolbar.
        let more = ToolbarButton(.more, tr("View Options")) {}
        more.menuOnPress = { Menu(RemindersWindow.current?.viewOptions() ?? []) }
        let bar = Toolbar(leading: [toggle], trailing: [ToolbarCapsule([more, add])], search: search)
        bar.showsTitle = false
        window = Window(title: tr("Reminders"), size: Size(900, 620), minimumSize: Size(560, 360), toolbar: bar, isFullHeight: true)
        window.content.addSubview(Filling(split))
        split.minimumMain = 320
        split.setCollapsed(!RemindersSettings.now.showsSidebar, animated: false)
        listTable = TaskTable(self)
        columns = ColumnsView(self)
        pane.fill(head, listTable, columns)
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
        // Not at once: a section may be made while what was written is being kept.
        ListsData.store.onChange = { Application.shared.loop.schedule(after: 0) { RemindersWindow.current?.refresh() } }
        todo.onStay = { [unowned self] in refresh() }
        window.onClose = { [unowned self] in
            listTable.leave()
            columns.leave()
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
        let groups = shown.filter { !$0.tasks.isEmpty }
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
            listTable.emptyWords = Books.shared.hasLoaded ? tr("No reminder has “\(words)” in it.") : ""
            head.show(tr("Search"), theme: nil, words: tr("\(found.count) reminders", one: "\(found.count) reminder", count: found.count), toggle: nil)
        } else {
            let data = ListsData.now
            groups = Arranging.groups(place, todo.all, names: names, showsDone: showsDone, staying: todo.staying, most: most, looks: data.looks, smart: data.smart).filter { place != .all || !$0.tasks.isEmpty }
            let open = todo.count(place), done: Int = { if case .list(let id) = place { todo.all.lazy.filter { $0.book == id && $0.isDone }.count } else { place == .all ? todo.count(.done) : 0 } }()
            listTable.emptyWords = !Books.shared.hasLoaded ? "" : place == .today ? tr("Nothing is left for today.") : place == .done ? tr("Nothing is completed yet.") : place == .scheduled ? tr("No reminder has a day.") : place == .flagged ? tr("No reminder is flagged.") : place == .tags ? tr("No reminder has a tag.") : done > 0 ? tr("All is done.") : tr("No reminders")
            head.show(place.title, theme: place.tint, words: place == .done ? open.formatted() : tr("\(open) reminders", one: "\(open) reminder", count: open) + (done > 0 ? "  ·  " + tr("\(done) completed", one: "\(done) completed", count: done) : ""), toggle: done > 0 ? showsDone ? tr("Hide Completed") : tr("Show Completed") : nil)
        }
        listTable.hasOlder = !isSearching && place == .done && todo.count(.done) > most
        window.title = isSearching ? tr("Reminders") : place.title.isEmpty ? tr("Reminders") : place.title
        add.isEnabled = canAdd
        let columns = isColumns
        pane.showsColumns = columns
        shown = groups
        if columns { self.columns.show(groups, animated: animated) } else { listTable.show(groups, animated: animated) }
        side.refresh()
        MainMenu.refresh()
    }
    func show(_ new: Place) {
        listTable.leave()
        columns.leave()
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
            if !listTable.isWriting && !columns.isWriting { refresh() }
            everyMinute()
        }
    }
    func editSearch() { search.edit() }
    func selectionChanged() { MainMenu.refresh() }

    // MARK: Making and changing

    var canAdd: Bool {
        if isSearching || place == .done { return false }
        if case .list(let id) = place { return !todo.isFixed(id) }
        // In one of one's own lists only if what is added would show there: with its tags.
        if case .smart(let id) = place { return todo.listForNew != nil && ListsData.now.smart.first { $0.id == id }.map { !$0.tags.isEmpty && $0.matchesAll ? $0.when == nil && $0.daytime == nil && !$0.isFlagged && $0.priority == 0 && $0.lists.isEmpty : !$0.tags.isEmpty } == true }
        return todo.listForNew != nil
    }
    func create() {
        if isSearching || place == .done || !canAdd { show(todo.listForNew.map { .list($0) } ?? .today) }
        guard canAdd else { return tellNoList() }
        table.begin(after: table.selectedTasks.last?.key)
    }
    /// What a new one gets in this place, besides what its group gives it.
    var tagsForNew: [String] {
        switch place {
        case .tag(let t): [t]
        case .smart(let id): ListsData.now.smart.first { $0.id == id }?.tags ?? []
        default: []
        }
    }
    /// What the toolbar's “…” offers for the place shown.
    func viewOptions() -> [MenuItem] {
        var parts: [[MenuItem]] = []
        if canToggleDone { parts.append([MenuItem(showsDone ? tr("Hide Completed") : tr("Show Completed")) { [unowned self] in toggleDone() }]) }
        if let info = listInfo {
            parts.append([MenuItem(tr("View as List"), state: isColumns ? .off : .on) { [unowned self] in setColumns(false) }, MenuItem(tr("View as Columns"), state: isColumns ? .on : .off) { [unowned self] in setColumns(true) },
                          MenuItem(tr("Sort By"), submenu: Menu(sortItems()))])
            parts.append([MenuItem(tr("New Section"), isEnabled: canAddSection) { [unowned self] in newSection() },
                          MenuItem(tr("Show List Info…")) { [unowned self] in editList(info) },
                          MenuItem(tr("Save as Template…")) { [unowned self] in saveTemplate(of: info.id) },
                          MenuItem(tr("Print…")) { [unowned self] in PrintDialog.show(printPages(), on: window) }])
        } else if case .smart(let id) = place, !isSearching {
            parts.append([MenuItem(tr("Edit Smart List…")) { [unowned self] in editSmartList(id) }])
        }
        guard !parts.isEmpty else { return [MenuItem(tr("No Options"), isEnabled: false) {}] }
        return parts.enumerated().flatMap { i, part in (i > 0 ? [MenuItem.separator] : []) + part }
    }
    /// The list shown, if one is.
    var listInfo: BookInfo? { if !isSearching, case .list(let id) = place { Books.shared[id]?.info } else { nil } }
    var listLook: ListLook? { listInfo.map { ListsData.look($0.id) } }
    var canAddSection: Bool { listInfo.map { !todo.isFixed($0.id) } ?? false }
    /// The sections of the list side by side.
    var isColumns: Bool { if !isSearching, case .list(let id) = place { ListsData.look(id).isColumns } else { false } }
    func setColumns(_ on: Bool) {
        guard case .list(let id) = place else { return }
        table.leave()
        ListsData.change(id) { $0.isColumns = on }
    }
    func tellNoList() { Alert(tr("Reminders can’t be added here."), message: tr("Make a list of your own with New List in the File menu.")).show(on: window) }
    func newList() { ListSheet.show(nil, on: window) { [weak self] in self?.show(.list($0.id)) } }
    func editList(_ info: BookInfo) { ListSheet.show(info, on: window) }
    func newGroup(with lists: [String] = [], editing id: String? = nil) { GroupSheet.show(id, with: lists, on: window) }
    func newSmartList() {
        SmartListSheet.show(nil, on: window) { [weak self] new in
            ListsData.store.change { $0.smart.append(new) }
            self?.show(.smart(new.id))
        }
    }
    func editSmartList(_ id: String) {
        guard let old = ListsData.now.smart.first(where: { $0.id == id }) else { return }
        SmartListSheet.show(old, on: window) { new in ListsData.store.change { d in if let i = d.smart.firstIndex(where: { $0.id == id }) { d.smart[i] = new } } }
    }
    func saveTemplate(of id: String) {
        guard let info = Books.shared[id]?.info else { return }
        Ask.name(tr("Save as Template"), info.name, button: tr("Save"), message: tr("A template keeps the reminders, sections and look of the list, to start new lists from."), on: window) { [unowned self] name in
            ListsData.store.change { $0.templates.append(todo.template(of: id, name: name)) }
        }
    }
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
            })),
        ]
        let sections = ListsData.look(first.book).sections
        if !sections.isEmpty, tasks.allSatisfy({ $0.book == first.book }) {
            items.append(MenuItem(tr("Move to Section"), submenu: Menu([MenuItem(tr("None", context: "section"), isEnabled: can, state: tasks.allSatisfy { $0.section == nil } ? .on : .off) { [unowned self] in todo.set(section: nil, of: tasks) }, .separator]
                + sections.map { s in MenuItem(s.name, isEnabled: can, state: tasks.allSatisfy { $0.section == s.id } ? .on : .off) { [unowned self] in todo.set(section: s.id, of: tasks) } })))
        }
        let known = todo.tags
        items.append(MenuItem(tr("Tags"), submenu: Menu(known.map { t in
            let on = tasks.allSatisfy { $0.tags.contains { $0.caseInsensitiveCompare(t) == .orderedSame } }
            return MenuItem("#" + t, isEnabled: can, state: on ? .on : .off) { [unowned self] in
                if on { todo.change(tasks, tr("Remove Tag", context: "undo")) { one, c in c.setTags(one.tags.filter { $0.caseInsensitiveCompare(t) != .orderedSame }) } } else { todo.addTag(t, to: tasks) }
            }
        } + (known.isEmpty ? [] : [.separator]) + [MenuItem(tr("New Tag…"), isEnabled: can) { [unowned self] in
            Ask.name(tr("New Tag"), "", button: tr("Add"), on: window) { [unowned self] name in todo.addTag(Hashtags.clean(name), to: tasks) }
        }])))
        items.append(.separator)
        let page = first.entry.main["URL"]?.value ?? ""
        if tasks.count == 1, page.hasPrefix("http") { items.append(MenuItem(tr("Open Page")) { _ = Launcher.run(["xdg-open", page]) }) }
        items += [MenuItem(tr("Copy")) { [unowned self] in table.perform(.copy) }, MenuItem(tr("Delete"), isEnabled: can) { [unowned self] in table.deleteSelected() }]
        return Menu(items)
    }
    // MARK: Sections

    func newSection() {
        guard case .list(let id) = place, !todo.isFixed(id) else { return }
        Ask.name(tr("New Section"), "", button: tr("Add"), on: window) { name in
            let s = Section(name: name)
            ListsData.change(id) { $0.sections.append(s) }
        }
    }
    func menu(ofSection section: String) -> Menu? {
        guard case .list(let id) = place, let s = ListsData.look(id).sections.first(where: { $0.id == section }) else { return nil }
        let fixed = todo.isFixed(id), all = ListsData.look(id).sections, i = all.firstIndex(of: s) ?? 0
        func move(_ by: Int) { ListsData.change(id) { l in if let j = l.sections.firstIndex(of: s), l.sections.indices.contains(j + by) { l.sections.swapAt(j, j + by) } } }
        return Menu([
            MenuItem(tr("New Reminder"), isEnabled: !fixed) { [unowned self] in (isColumns ? columns.table(ofSection: section) ?? listTable : listTable).begin(in: "section:" + section) },
            MenuItem(tr("Rename Section…"), isEnabled: !fixed) { [unowned self] in
                Ask.name(tr("Rename Section"), s.name, button: tr("Rename"), on: window) { name in ListsData.change(id) { l in if let j = l.sections.firstIndex(of: s) { l.sections[j].name = name } } }
            },
            MenuItem(isColumns ? tr("Move Left") : tr("Move Up"), isEnabled: !fixed && i > 0) { move(-1) },
            MenuItem(isColumns ? tr("Move Right") : tr("Move Down"), isEnabled: !fixed && i + 1 < all.count) { move(1) }, .separator,
            MenuItem(tr("Delete Section…"), isEnabled: !fixed) { [unowned self] in deleteSection(s, of: id) },
        ])
    }
    private func deleteSection(_ s: Section, of id: String) {
        let inside = todo.all.filter { $0.book == id && $0.section == s.id }
        func gone() { ListsData.change(id) { $0.sections.removeAll { $0.id == s.id } } }
        guard !inside.isEmpty else { return gone() }
        Alert(tr("Delete the section “\(s.name)”?"), message: tr("Its \(inside.count) reminders can stay in the list or be deleted with it.", one: "Its reminder can stay in the list or be deleted with it.", count: inside.count), style: .warning)
            .button(tr("Delete Section and Reminders"), role: .destructive) { [unowned self] in todo.delete(inside); gone() }
            .button(tr("Keep Reminders")) { [unowned self] in todo.set(section: nil, of: inside); gone() }
            .button(tr("Cancel"), role: .cancel).show(on: window)
    }
    /// How the list is sorted, for the View menu and the list's menu.
    func sortItems() -> [MenuItem] {
        guard case .list(let id) = place, !isSearching else { return [] }
        let look = ListsData.look(id)
        let names: [(ListLook.Sort, String)] = [(.manual, tr("Manual")), (.due, tr("Due Date")), (.created, tr("Creation Date")), (.priority, tr("Priority")), (.title, tr("Title"))]
        var items = names.map { sort, name in MenuItem(name, state: look.sort == sort ? .on : .off) { ListsData.change(id) { $0.sort = sort } } }
        if look.sort != .manual {
            let (up, down) = look.sort == .due || look.sort == .created ? (tr("Oldest First"), tr("Newest First")) : look.sort == .priority ? (tr("Highest First"), tr("Lowest First")) : (tr("Ascending"), tr("Descending"))
            let reversed = look.sort == .priority ? !look.isReversed : look.isReversed
            items += [.separator, MenuItem(up, state: reversed ? .off : .on) { ListsData.change(id) { $0.isReversed = look.sort == .priority } }, MenuItem(down, state: reversed ? .on : .off) { ListsData.change(id) { $0.isReversed = look.sort != .priority } }]
        }
        return items
    }

    func flag(_ tasks: [Task]) { let isFlagged = tasks.allSatisfy(\.isFlagged); todo.change(tasks, isFlagged ? tr("Remove Flag", context: "undo") : tr("Flag", context: "undo")) { $1.isFlagged = !isFlagged } }
    func menuOfPlace() -> Menu? {
        var items = [MenuItem(tr("New Reminder"), isEnabled: canAdd) { [unowned self] in create() }, MenuItem(tr("Paste"), isEnabled: canAdd && Clipboard.shared.hasText) { [unowned self] in table.perform(.paste) }]
        if canToggleDone { items += [.separator, MenuItem(showsDone ? tr("Hide Completed") : tr("Show Completed")) { [unowned self] in toggleDone() }] }
        if case .list(let id) = place, !isSearching {
            items.append(MenuItem(tr("Delete Completed…"), isEnabled: !todo.isFixed(id) && todo.all.contains { $0.book == id && $0.isDone }) { [unowned self] in todo.clearDone(in: id, on: window) })
            items += [.separator, MenuItem(tr("New Section"), isEnabled: !todo.isFixed(id)) { [unowned self] in newSection() }, MenuItem(tr("Sort By"), submenu: Menu(sortItems())),
                      MenuItem(isColumns ? tr("View as List") : tr("View as Columns")) { [unowned self] in setColumns(!isColumns) }]
        }
        return Menu(items)
    }
}

/// The place's name above its reminders, which scroll; or the columns of a list.
private final class Pane: View {
    private var head: PlaceHead!, table: TaskTable!, scroller: ScrollView!, columns: ColumnsView!
    var showsColumns = false { didSet { if showsColumns != oldValue { scroller.isHidden = showsColumns; columns.isHidden = !showsColumns; setNeedsLayout() } } }
    func fill(_ head: PlaceHead, _ table: TaskTable, _ columns: ColumnsView) {
        (self.head, self.table, self.columns, scroller) = (head, table, columns, ScrollView(table))
        scroller.background = { $0.fieldBackground }
        addSubview(head)
        addSubview(scroller)
        addSubview(columns)
        columns.isHidden = true
    }
    func toTop() { table.scrollToVisible(Rect(0, 0, 10, 10)) }
    override func layout() {
        head.frame = Rect(0, 0, bounds.width, 62)
        table.least = max(120, bounds.height - 62)
        scroller.frame = Rect(0, 62, bounds.width, max(0, bounds.height - 62))
        columns.frame = scroller.frame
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
        // Templates, which can be taken away here.
        let templates: [View] = ListsData.now.templates.isEmpty ? [Row(tr("No templates"), note: tr("Save a list as a template from its menu, to start new lists from it."))]
            : ListsData.now.templates.map { t in
                Row(t.name, note: tr("\(t.items.count) reminders", one: "\(t.items.count) reminder", count: t.items.count), Button(tr("Delete")) {
                    ListsData.store.change { $0.templates.removeAll { $0.id == t.id } }
                    window?.close()
                    show()
                })
            }
        let stack = Stack(.vertical, spacing: 14, insets: Insets(20), alignment: .fill, [Card([Row(tr("List for new reminders"), note: tr("For those made in Today, Scheduled or Flagged."), list)]), Heading(tr("Templates")), Card(templates), Card([accounts])])
        let size = Size(460, stack.naturalSize(forWidth: 460).height.rounded(.up)), new = Window(title: tr("Reminders Settings"), size: size, minimumSize: Size(460, 160), kind: .settings)
        new.content.addSubview(Filling(ScrollView(stack)))
        new.onClose = { window = nil }
        window = new
    }
}

/// Asks for a name.
enum Ask {
    static func name(_ title: String, _ initial: String, button: String, message: String? = nil, on window: Window, _ done: @escaping (String) -> Void) {
        let field = TextField(initial, placeholder: tr("Name"))
        field.accessibilityLabel = tr("Name")
        let alert = Alert(title, message: message ?? "")
        alert.extra = field
        let finish = { let text = field.text.trimmingCharacters(in: .whitespacesAndNewlines); if !text.isEmpty { done(String(text.prefix(200))) } }
        alert.button(button) { finish() }.button(tr("Cancel"), role: .cancel)
        field.onChange = { [weak alert] text in alert?.setReady(!text.allSatisfy(\.isWhitespace)) }
        alert.show(on: window)
        alert.setReady(!initial.isEmpty)
        field.selectAll()
    }
}

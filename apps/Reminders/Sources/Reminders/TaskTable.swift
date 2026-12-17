import Foundation
import LarkspurBooks
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// The reminders of a place below each other, in which one writes directly.
final class TaskTable: View {
    unowned let controller: RemindersWindow
    private(set) var groups: [Group] = []
    private var rows: [String: TaskRow] = [:], heads: [String: GroupHead] = [:], places: [String: Spring] = [:]
    private(set) var selection: Set<String> = []
    private var anchor: String?
    private let empty = Label("", font: Font(size: 17), isSecondary: true, maxLines: 2), older: Button, editor = TextView("")
    private var wantsMove = false
    /// The room there is to be seen, all of which can be clicked.
    var least = 120.0 { didSet { if least != oldValue { setNeedsLayout() } } }
    var emptyWords = "" { didSet { empty.text = emptyWords } }
    /// It got the keyboard, or was clicked: one column of several.
    var onFocus: () -> Void = {}
    /// More are done than are shown.
    var hasOlder = false { didSet { older.isHidden = !hasOlder } }

    init(_ controller: RemindersWindow) {
        self.controller = controller
        older = Button(tr("Show Older")) { controller.showOlder() }
        super.init()
        empty.alignment = .center
        for view in [empty, older] as [View] { addSubview(view); view.isHidden = true }
        (editor.font, editor.textInset) = (TaskRow.titleFont, Size(2, 0))
        editor.accessibilityLabel = tr("Reminder")
        editor.onKey = { [unowned self] in editorKey($0) }
        editor.onChange = { [unowned self] _ in setNeedsLayout() }
        editor.onFocus = { [unowned self] isOn in if !isOn, !isSwitching, editing != nil { Application.shared.loop.schedule(after: 0) { [weak self] in self?.leave() } } }
    }

    // MARK: What is shown

    private var order: [String] { groups.flatMap { $0.tasks.map(\.key) } }
    private func task(_ key: String) -> Task? { key == draft?.task.key ? draft?.task : rows[key]?.task }
    var selectedTasks: [Task] { order.filter(selection.contains).compactMap { Todo.shared[$0] } }

    func show(_ new: [Group], animated: Bool) {
        var new = new
        if let draft, let i = new.firstIndex(where: { $0.id == draft.group }) {
            let after = draft.after.flatMap { a in new[i].tasks.firstIndex { $0.key == a } }
            new[i].tasks.insert(draft.task, at: after.map { $0 + 1 } ?? (draft.isFirst ? 0 : new[i].tasks.count))
            new[i].depth[draft.task.key] = draft.depth
        } else if let draft { new.append(Group(id: draft.group, title: nil, tasks: [draft.task], depth: [draft.task.key: 0])) }
        // One that is written into stays, even if it does not belong here any more.
        groups = new
        let place = controller.place, byList: Bool = { switch place { case .list, .all, .tag, .tags, .smart: true; default: false } }()
        let showsList = !byList || controller.isSearching
        var old = rows, oldHeads = heads
        (rows, heads) = ([:], [:])
        for group in groups {
            if let title = group.title {
                let head = oldHeads.removeValue(forKey: group.id) ?? { let h = GroupHead(); addSubview(h); return h }()
                head.show(title, group.id == "late" ? Color(hex: 0xD92D20) : place.isGathering && group.book == group.id ? Todo.shared.tint(group.id) : nil)
                let id = group.id, canAdd = (group.isSection || group.day != nil) && group.book.map { !Todo.shared.isFixed($0) } ?? controller.canAdd
                head.onPress = canAdd ? { [unowned self] in begin(in: id) } : nil
                head.menu = group.isSection ? { [unowned self] in controller.menu(ofSection: group.section!) } : nil
                heads[group.id] = head
            }
            for task in group.tasks {
                let row = old.removeValue(forKey: task.key) ?? { let r = TaskRow(task, self); addSubview(r); return r }()
                (row.showsList, row.depth) = (showsList, group.depth[task.key] ?? 0)
                row.show(task)
                rows[task.key] = row
            }
        }
        let hadEditor = editing != nil && editor.isFocused
        for row in old.values { row.removeFromSuperview() }
        for head in oldHeads.values { head.removeFromSuperview() }
        for key in places.keys where rows[key] == nil && heads[key] == nil { places[key] = nil }
        if let editing, rows[editing] == nil { self.editing = nil; if hadEditor { controller.window.focus(self) } }
        selection.formIntersection(rows.keys)
        rows.forEach { $1.isSelected = selection.contains($0) }
        wantsMove = animated && !Theme.reducesMotion
        arrangeSubviews(groups.flatMap { g in [heads[g.id]].compactMap { $0 } + g.tasks.compactMap { rows[$0.key] } } + [empty, older])
        empty.isHidden = !rows.isEmpty
        window?.content.setNeedsLayout()
        setNeedsLayout()
        setNeedsDisplay()
        accessibilityChanged()
        controller.selectionChanged()
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size {
        let w = width ?? 500
        return Size(w, max(least, measure(w) { _, _, _ in } + (hasOlder ? 44 : 0) + 60))
    }
    @discardableResult
    private func measure(_ width: Double, _ place: (String, Double, Double) -> Void) -> Double {
        var y = 2.0
        for group in groups {
            if group.title != nil { place("#" + group.id, y, 38); y += 38 }
            for task in group.tasks { let h = rows[task.key]?.height(for: width) ?? 0; place(task.key, y, h); y += h }
            if group.title != nil { y += 6 }
        }
        return y
    }
    override func layout() {
        let w = bounds.width, moves = wantsMove
        wantsMove = false
        let end = measure(w) { key, y, h in
            var spring = places[key] ?? Spring(y, response: 0.3, damping: 1)
            if moves || !spring.isSettled { spring.target = y } else { spring = Spring(y, response: 0.3, damping: 1) }
            places[key] = spring
            let view: View? = key.hasPrefix("#") ? heads[String(key.dropFirst())] : rows[key]
            view?.frame = Rect(0, spring.value, w, h)
        }
        empty.frame = Rect(30, max(30, min(160, bounds.height / 3)), w - 60, 50)
        let size = older.naturalSize()
        older.frame = Rect(((w - size.width) / 2).rounded(), end + 10, size.width, size.height)
        setNeedsDisplay()
    }
    override func animate(by dt: Double) -> Bool {
        var more = false
        for (key, var spring) in places where !spring.isSettled {
            spring.advance(by: dt)
            places[key] = spring
            let view: View? = key.hasPrefix("#") ? heads[String(key.dropFirst())] : rows[key]
            view?.frame.y = spring.isSettled ? spring.target : (spring.value * pixelScale).rounded() / pixelScale
            more = more || !spring.isSettled
        }
        return more
    }

    // MARK: Writing

    private struct Draft { var task: Task, group: String, after: String?, isFirst = false, depth: Int }
    private var draft: Draft?, isSwitching = false
    private(set) var editing: String? {
        didSet {
            guard editing != oldValue else { return }
            if let oldValue { rows[oldValue]?.editor = nil }
            if editing == nil { editor.removeFromSuperview() }
            setNeedsLayout()
        }
    }
    var isWriting: Bool { editing != nil }

    func edit(_ key: String, by event: MouseEvent? = nil, caret: Int? = nil) {
        guard let row = rows[key], !Todo.shared.isFixed(row.task.book), editing != key else { return }
        isSwitching = true
        defer { isSwitching = false }
        keep()
        guard let row = rows[key] else { return }
        onFocus()
        select([key])
        editor.removeFromSuperview()
        editor.text = row.task.title
        editing = key
        row.editor = editor
        window?.content.setNeedsLayout()
        row.layout()
        controller.window.focus(editor)
        if let event {
            let there = event.moved(to: Point(event.location.x - editor.frame.x, event.location.y - editor.frame.y))
            editor.mouseDown(there)
            editor.mouseUp(there)
        } else { let end = caret ?? editor.text.utf16.count; editor.select(end..<end) }
        row.scrollToVisible()
        controller.selectionChanged()
    }
    /// Puts what was written into its file. Returns the key that it has then.
    @discardableResult
    private func keep() -> String? {
        guard let key = editing else { return nil }
        // What is written as #home becomes a tag, as on the Mac.
        let (text, tags) = Hashtags.take(editor.text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces))
        editing = nil
        guard let draft, draft.task.key == key else {
            if let task = Todo.shared[key], text != task.title || !tags.isEmpty {
                if text.isEmpty && tags.isEmpty { Todo.shared.delete([task]); return nil }
                Todo.shared.change([task], tr("Change Reminder", context: "undo")) { one, c in
                    if !text.isEmpty { c.setText("SUMMARY", text) }
                    if !tags.isEmpty { c.setTags(one.tags + tags) }
                }
            }
            return key
        }
        self.draft = nil
        guard !text.isEmpty else { controller.refresh(); return nil }
        var entry = draft.task.entry
        entry.changeAll { c in c.setText("SUMMARY", text); if !tags.isEmpty { c.setTags(c.tags + tags) } }
        // It goes where it stands. In places that have an order of their own, it goes last.
        let book = draft.task.book, list = Arranging.nested(Todo.shared.all.filter { $0.book == book && !$0.isDone }).tasks
        let parent = draft.task.parent, level = list.filter { $0.parent == parent }
        let after = draft.after.flatMap { a in list.first { $0.key == a } }, i = draft.isFirst ? 0 : after.flatMap { a in level.firstIndex { $0.key == a.key } ?? (a.uid == parent ? nil : level.firstIndex { $0.uid == a.parent }) }.map { $0 + 1 } ?? (after != nil && after!.uid == parent ? 0 : level.count)
        let order = Arranging.between(i > 0 ? level[i - 1].order : nil, i < level.count ? level[i].order : nil, 1)
        if let order { entry.changeAll { $0["X-APPLE-SORT-ORDER"] = Property("X-APPLE-SORT-ORDER", String(Int(order[0]))) } }
        let new = Todo.shared.add(entry, to: book)
        if order == nil, let task = Todo.shared[new] { Todo.shared.place([task], after: after, in: list, parent: parent) }
        if let spring = places[key] { places[new] = spring }
        select([new])
        return new
    }
    func leave() {
        guard editing != nil else { return }
        isSwitching = true
        keep()
        isSwitching = false
        if controller.window.focusedView == nil { controller.window.focus(self) }
    }
    /// Begins a new one: behind `key`, or at the end of a group, or of all.
    func begin(after key: String? = nil, depth: Int? = nil, in groupID: String? = nil) {
        isSwitching = true
        defer { isSwitching = false }
        var key = editing == key && key != nil ? keep() : { keep(); return key }()
        if let groupID, let g = groups.first(where: { $0.id == groupID }) { key = g.tasks.last?.key }
        // At the end it goes into the first group that takes new ones, as in Today, which has the whole day first.
        let fallback = controller.place == .today ? groups.first : groups.last(where: { $0.book != nil || $0.day != nil }) ?? groups.last
        guard let group = groupID.flatMap({ id in groups.first { $0.id == id } }) ?? key.flatMap({ k in groups.first { $0.tasks.contains { $0.key == k } } }) ?? fallback ?? Optional(Group(id: "new", title: nil, tasks: [])) else { return }
        let before = key.flatMap { Todo.shared[$0] }
        guard let book = group.book ?? before?.book ?? Todo.shared.listForNew, !Todo.shared.isFixed(book) else { return controller.tellNoList() }
        var entry = Entry(new: .task)
        entry.changeAll { c in
            c["STATUS"] = Property("STATUS", "NEEDS-ACTION")
            if let day = group.day {
                if let hour = group.hour, let at = Task.calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day) { c.setDue(Moment(at, zone: .current)) } else { c.setDue(Moment(day: day)) }
            } else if controller.place == .today || controller.place == .scheduled { c.setDue(Moment(day: Date())) }
            if controller.place == .flagged { c.isFlagged = true }
            if let section = group.section { c.setSection(section) }
            let tags = controller.tagsForNew
            if !tags.isEmpty { c.setTags(tags) }
            if let parent = before?.parent, before?.book == book, (group.depth[key!] ?? 0) > 0 { c.belongs(to: parent) }
        }
        let task = Task(book, "new", entry)
        draft = Draft(task: task, group: group.id, after: key ?? group.tasks.last?.key, depth: key.flatMap { group.depth[$0] } ?? 0)
        controller.refresh()
        edit(task.key)
    }
    private func editorKey(_ event: KeyEvent) -> Bool {
        guard let key = editing else { return false }
        let m = event.modifiers
        switch event.key {
        case .returnKey where m.isEmpty:
            if editor.text.allSatisfy(\.isWhitespace) { finish() } else if draft != nil || editor.selectedRange.upperBound == editor.text.utf16.count { begin(after: key) } else { finish(selecting: key) }
        case .escape: finish(selecting: draft == nil ? key : nil)
        case .up where m.isEmpty && editor.selectedRange.lowerBound == 0, .down where m.isEmpty && editor.selectedRange.upperBound == editor.text.utf16.count:
            let all = order
            guard let i = all.firstIndex(of: key) else { return true }
            let next = i + (event.key == .up ? -1 : 1)
            guard all.indices.contains(next) else { return true }
            edit(all[next], caret: event.key == .up ? nil : 0)
        case .up, .down: return false
        case .tab where m.subtracting(.shift).isEmpty: indent(!m.contains(.shift))
        case .deleteBackward where m.isEmpty && editor.text.isEmpty:
            let all = order, i = all.firstIndex(of: key) ?? 0
            let before = i > 0 ? all[i - 1] : nil
            finish()
            if let before, rows[before] != nil { edit(before) }
        default: return false
        }
        return true
    }
    private func finish(selecting key: String? = nil) {
        isSwitching = true
        let now = keep()
        isSwitching = false
        controller.window.focus(self)
        if let now, key != nil { select([now]) }
    }
    /// Makes it a part of the one above it, or gives it back its own place.
    func indent(_ deeper: Bool) {
        if var draft, editing == draft.task.key {
            let above = draft.after.flatMap { Todo.shared[$0] }
            guard deeper ? above != nil && draft.depth == 0 && above!.book == draft.task.book : draft.depth > 0 else { return }
            let parent = deeper ? above!.parent ?? above!.uid : nil
            var entry = draft.task.entry
            entry.changeAll { $0.belongs(to: parent) }
            draft.task = Task(draft.task.book, "new", entry)
            draft.depth = deeper ? 1 : 0
            self.draft = draft
            let text = editor.text
            controller.refresh()
            editor.text = text
            return
        }
        guard case .list(let book) = controller.place else { return }
        let tasks = selectedTasks, list = groups.flatMap(\.tasks)
        guard let first = tasks.first, let i = list.firstIndex(where: { $0.key == first.key }) else { return }
        if deeper {
            let depth = groups.reduce(into: [String: Int]()) { $0.merge($1.depth) { a, _ in a } }
            guard let above = list[..<i].last(where: { $0.book == book && $0.parent == nil || depth[$0.key] == nil }), !tasks.contains(where: { $0.uid == above.uid }) else { return }
            Todo.shared.set(parent: above.uid, of: tasks)
        } else { Todo.shared.set(parent: nil, of: tasks) }
    }

    // MARK: Choosing

    override var acceptsFocus: Bool { true }
    override func focusChanged() { if isFocused { onFocus() }; rows.values.forEach { $0.setNeedsDisplay() }; if isFocused, selection.isEmpty, let first = order.first, window?.isActive == true, wasTabbed { select([first]) }; wasTabbed = false }
    private var wasTabbed = false
    override func focusedByKeyboard() { if selection.isEmpty, let first = order.first { select([first]) } }
    override func windowActivityChanged() { rows.values.forEach { $0.setNeedsDisplay() } }
    var hasKeyboard: Bool { isFocused && base?.isKey == true }

    func select(_ new: Set<String>) {
        selection = new
        if new.count == 1 { anchor = new.first }
        rows.forEach { $1.isSelected = new.contains($0) }
        controller.selectionChanged()
        accessibilityChanged()
    }
    func click(_ row: TaskRow, _ modifiers: Modifiers) {
        let key = row.task.key
        if editing != nil, editing != key { leave() }
        guard editing == nil, rows[key] != nil else { return }
        controller.window.focus(self)
        if modifiers.contains(.command) { var new = selection; if new.contains(key) { new.remove(key) } else { new.insert(key); anchor = key }; let a = anchor; select(new); anchor = a }
        else if modifiers.contains(.shift), let anchor, let a = order.firstIndex(of: anchor), let b = order.firstIndex(of: key) { select(Set(order[min(a, b)...max(a, b)])); self.anchor = anchor }
        else { select([key]) }
    }
    func openDetails(_ key: String) {
        leave()
        guard let row = rows[key] ?? selection.first.flatMap({ rows[$0] }) else { return }
        select([row.task.key])
        controller.openDetails(row.task, beside: row)
    }
    func row(_ key: String) -> TaskRow? { rows[key] }

    override func keyDown(_ event: KeyEvent) -> Bool {
        let all = order, extending = event.modifiers.contains(.shift)
        guard event.modifiers.subtracting(.shift).isEmpty else { return false }
        func go(_ to: Int) {
            guard !all.isEmpty else { return }
            let key = all[min(max(0, to), all.count - 1)]
            if extending, let anchor, let a = all.firstIndex(of: anchor), let b = all.firstIndex(of: key) { select(Set(all[min(a, b)...max(a, b)])); self.anchor = anchor } else { select([key]) }
            head = key
            rows[key]?.scrollToVisible()
        }
        let last = head.flatMap { selection.contains($0) ? all.firstIndex(of: $0) : nil } ?? all.firstIndex { selection.contains($0) }
        switch event.key {
        case .up: go((last ?? all.count) - 1)
        case .down: go((last ?? -1) + 1)
        case .home: go(0)
        case .end: go(all.count - 1)
        case .space where !extending: if !event.isRepeat { Todo.shared.toggle(selectedTasks) }
        case .returnKey where !extending: if !event.isRepeat { if let one = selectedTasks.first { edit(one.key) } else { begin() } }
        case .deleteBackward, .deleteForward: if !event.isRepeat { deleteSelected() }
        case .tab: return false
        case .escape: if selection.isEmpty { return false }; select([])
        default: return false
        }
        return true
    }
    private var head: String?
    func deleteSelected() {
        let all = order, i = all.firstIndex { selection.contains($0) } ?? 0, gone = Set(Todo.shared.whole(selectedTasks).map(\.key))
        let next = all[i...].first { !gone.contains($0) } ?? all[..<i].last { !gone.contains($0) }
        Todo.shared.delete(selectedTasks)
        if let next, rows[next] != nil { select([next]) }
    }
    override func canPerform(_ command: EditCommand) -> Bool {
        switch command {
        case .undo: Books.shared.undoTitle != nil
        case .redo: Books.shared.redoTitle != nil
        case .copy: !selection.isEmpty
        case .cut, .delete: selectedTasks.contains { !Todo.shared.isFixed($0.book) }
        case .paste: Clipboard.shared.hasText
        case .selectAll: !rows.isEmpty
        default: false
        }
    }
    override func perform(_ command: EditCommand) {
        func copy() { Clipboard.shared.copy(selectedTasks.map(\.title).joined(separator: "\n")) }
        switch command {
        case .undo: Books.shared.undo()
        case .redo: Books.shared.redo()
        case .copy: copy()
        case .cut: copy(); deleteSelected()
        case .delete: deleteSelected()
        case .selectAll: select(Set(order))
        case .paste: Clipboard.shared.readText { [weak self] text in if let text { self?.paste(text) } }
        default: break
        }
    }
    override func title(of command: EditCommand) -> String? {
        switch command { case .undo: Books.shared.undoTitle.map { tr("Undo \($0)") }; case .redo: Books.shared.redoTitle.map { tr("Redo \($0)") }; default: nil }
    }
    /// Every line becomes one.
    private func paste(_ text: String) {
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.prefix(500)
        let after = selectedTasks.last
        var place: String?
        if case .list(let id) = controller.place { place = id }
        guard !lines.isEmpty, let book = place ?? after?.book ?? Todo.shared.listForNew, !Todo.shared.isFixed(book) else { return }
        let list = Arranging.nested(Todo.shared.all.filter { $0.book == book }).tasks, last = list.map(\.order).max() ?? 0
        var new: [String] = []
        Books.shared.step(lines.count == 1 ? tr("Paste Reminder", context: "undo") : tr("Paste \(lines.count) Reminders", one: "Paste \(lines.count) Reminder", count: lines.count, context: "undo")) {
            Books.shared.together {
                for (i, line) in lines.enumerated() {
                    var entry = Entry(new: .task)
                    entry.changeAll { c in
                        c.setText("SUMMARY", String(line.prefix(2000)))
                        c["X-APPLE-SORT-ORDER"] = Property("X-APPLE-SORT-ORDER", String(Int(last) + (i + 1) * 1000))
                        if controller.place == .today { c.setDue(Moment(day: Date())) }
                        if controller.place == .flagged { c.isFlagged = true }
                    }
                    new.append(book + "/" + Books.shared.save(entry, in: book))
                }
            }
        }
        select(Set(new))
    }

    // MARK: Moving

    private var target: (after: String?, depth: Int, group: String)?, line: Double?, lastPoint: Point?
    func drag(to p: Point) {
        (target, line, lastPoint) = (nil, nil, p)
        controller.side.mark(at: p)
        controller.columns.mark(at: controller.isColumns ? p : nil, from: self)
        setNeedsDisplay()
        guard case .list = controller.place, !controller.isSearching, !controller.side.isMarked else { return }
        let q = convertFromWindow(p), moving = Set(Todo.shared.whole(selectedTasks).map(\.key))
        guard q.x > 0, bounds.contains(q) else { return }
        // The group under the pointer: the last that begins above it.
        func top(_ g: Group) -> Double { heads[g.id]?.frame.y ?? g.tasks.first.flatMap { rows[$0.key]?.frame.y } ?? .infinity }
        guard let group = groups.enumerated().last(where: { $0.offset == 0 || top($0.element) <= q.y })?.element else { return }
        let others = group.tasks.map(\.key).filter { !moving.contains($0) }
        let i = others.firstIndex { key in rows[key].map { $0.frame.y + $0.frame.height / 2 > q.y } ?? false } ?? others.count
        let above = i > 0 ? others[i - 1] : nil, depth = group.depth, below = i < others.count ? depth[others[i]] ?? 0 : 0
        // Further in it becomes a part of the one above.
        let wanted = above == nil ? 0 : max(below, (Theme.isRightToLeft ? bounds.width - q.x : q.x) > 76 && (depth[above!] ?? 0) > 0 ? 1 : below)
        target = (above, wanted, group.id)
        line = above.flatMap { rows[$0] }.map { $0.frame.y + $0.frame.height } ?? heads[group.id].map { $0.frame.y + $0.frame.height } ?? (others.first.flatMap { rows[$0]?.frame.y } ?? 2)
        scrollToVisible(Rect(0, q.y - 30, 10, 60))
    }
    func drop() {
        let point = lastPoint
        defer { (target, line, lastPoint) = (nil, nil, nil); controller.side.mark(at: nil); controller.columns.mark(at: nil, from: self); setNeedsDisplay() }
        let tasks = selectedTasks
        if let book = controller.side.markedList { return Todo.shared.move(tasks, to: book) }
        // Into another column: at its end.
        if let point, let other = controller.columns.table(at: point), other !== self, let group = other.groups.first {
            return Books.shared.step(tr("Move to Section", context: "undo")) {
                Todo.shared.set(section: group.section, of: tasks)
                if let last = group.tasks.last { Todo.shared.place(tasks.filter { $0.parent == nil }, after: last, in: group.tasks, parent: nil) }
            }
        }
        guard let target, let group = groups.first(where: { $0.id == target.group }) else { return }
        let moving = Set(Todo.shared.whole(tasks).map(\.key)), list = group.tasks.filter { !moving.contains($0.key) }
        let after = target.after.flatMap { Todo.shared[$0] }, uids = Set(tasks.map(\.uid))
        let parent = target.depth > 0 ? after?.parent ?? after?.uid : nil
        let tops = tasks.filter { $0.parent == nil || !uids.contains($0.parent!) }
        // Parts go along with their whole.
        Books.shared.step(tr("Move Reminder", context: "undo")) {
            Todo.shared.place(tops, after: after, in: list, parent: parent)
            if case .list(let id) = controller.place, !ListsData.look(id).sections.isEmpty, tops.contains(where: { $0.section != group.section }) {
                Todo.shared.set(section: group.section, of: tops.compactMap { Todo.shared[$0.key] })
            }
        }
    }
    override func draw(_ canvas: Canvas) {
        guard let line else { return }
        let x = 20 + Double(target?.depth ?? 0) * 26
        canvas.fill(Rect(Theme.isRightToLeft ? 20 : x + 6, line - 1.5, bounds.width - x - 26, 2), theme.accent)
        canvas.stroke(Rect(Theme.isRightToLeft ? bounds.width - x - 6 : x, line - 3.5, 6, 6), radius: 3, width: 1.5, theme.accent)
    }

    // MARK: The room below

    override var acceptsMouse: Bool { true }
    override func mouseDown(_ event: MouseEvent) {
        let wasWriting = isWriting
        leave()
        controller.window.focus(self)
        select([])
        // A click below them begins a new one, as on paper.
        if !wasWriting, controller.canAdd { begin() }
    }
    override func menu(for event: MouseEvent) -> Menu? { controller.menuOfPlace() }
    override var accessibility: Accessibility? { Accessibility(.list, label: tr("Reminders")) }
}

private final class GroupHead: View {
    private var title = "", color: Color?, text = CachedText()
    /// A click begins a new one here, where that is possible.
    var onPress: (() -> Void)?
    var menu: (() -> Menu?)?
    func show(_ title: String, _ color: Color?) { if self.title != title || self.color != color { (self.title, self.color) = (title, color); setNeedsDisplay(); accessibilityChanged() } }
    override func draw(_ canvas: Canvas) {
        let tint = color.map { Theme.appearance == .dark ? $0.mixed(with: Color(1, 1, 1), 0.25) : $0.mixed(with: Color(0, 0, 0), 0.12) }
        text.draw(title, in: Rect(20, 12, bounds.width - 40, 22), font: Font(size: 15, weight: 700), color: tint ?? theme.text, on: canvas)
    }
    override var acceptsMouse: Bool { onPress != nil || menu != nil }
    override func mouseDown(_ event: MouseEvent) {}
    override func mouseUp(_ event: MouseEvent) { if bounds.contains(event.location) { onPress?() } }
    override func menu(for event: MouseEvent) -> Menu? { menu?() }
    override var accessibility: Accessibility? { var out = Accessibility(.heading, label: title); if onPress != nil { out.actions = [.press] }; return out }
    override func accessibilityPress() { onPress?() }
}

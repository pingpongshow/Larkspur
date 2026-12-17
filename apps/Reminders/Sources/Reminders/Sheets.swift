import Foundation
import LarkspurBooks
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// A new list, or what a list is: its name, colour and icon, what kind of list it is, and its group.
enum ListSheet {
    static func show(_ old: BookInfo?, on window: Window, _ done: @escaping (BookInfo) -> Void = { _ in }) {
        let look = old.map { ListsData.look($0.id) } ?? ListLook(), data = ListsData.now
        let name = TextField(old?.name ?? "", placeholder: tr("List Name"))
        name.accessibilityLabel = tr("Name")
        let icons = IconGrid(look.symbol ?? "list")
        let colors = ColorPicker(old?.color ?? BookInfo.colors[Books.shared.books(.tasks).count % BookInfo.colors.count].color) { icons.tint = Color($0) ?? icons.tint }
        icons.tint = Color(colors.color) ?? Color(hex: 0x3B82F6)
        let kind = PopUpButton([tr("Standard"), tr("Groceries")], selected: look.isGroceries ? 1 : 0)
        kind.accessibilityLabel = tr("List Type")
        let groups = PopUpButton([tr("None", context: "group")] + data.groups.map(\.name), selected: look.group.flatMap { g in data.groups.firstIndex { $0.id == g } }.map { $0 + 1 } ?? 0)
        groups.accessibilityLabel = tr("Group")
        let accounts = AccountSettings.store.settings.accounts.filter { $0.calendars != nil }
        let place = PopUpButton([tr("This Computer")] + accounts.map(\.name))
        let templates = PopUpButton([tr("Blank List")] + data.templates.map(\.name))
        templates.accessibilityLabel = tr("Start From")
        templates.onChange = { i in
            guard i > 0 else { return }
            let t = data.templates[i - 1]
            if name.text.allSatisfy(\.isWhitespace) { name.text = t.name }
            colors.color = t.color; icons.tint = Color(t.color) ?? icons.tint
            icons.chosen = t.symbol ?? "list"
            kind.selected = t.isGroceries ? 1 : 0
        }
        let note = Label(tr("Groceries lists put what is added into sections, such as Produce or Dairy."), font: Font(size: 11), isSecondary: true, maxLines: 2)

        let size = Size(500, old == nil ? 560 : 500)
        let sheet = Window(title: old == nil ? tr("New List") : tr("List Info"), size: size, minimumSize: size, kind: .sheet(on: window))
        let save = { [unowned sheet] in
            let text = name.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return }
            var info = old ?? BookInfo(text, [.tasks])
            (info.name, info.color) = (String(text.prefix(200)), colors.color)
            if old == nil {
                info.order = (Books.shared.books(.tasks).map(\.info.order).max() ?? 0) + 1
                if place.selected > 0 { info.account = accounts[place.selected - 1].id }
            }
            Books.shared.save(info)
            let groceries = kind.selected == 1, wasGroceries = look.isGroceries
            ListsData.change(info.id) { l in
                (l.symbol, l.isGroceries) = (icons.chosen == "list" ? nil : icons.chosen, groceries)
                l.group = groups.selected > 0 ? data.groups[groups.selected - 1].id : nil
            }
            if old == nil, templates.selected > 0 { Todo.shared.fill(info.id, from: data.templates[templates.selected - 1]) }
            // What is there already goes into its sections.
            else if groceries, !wasGroceries { Todo.shared.sortGroceries(info.id) }
            sheet.close()
            done(info)
        }
        let ok = Button(old == nil ? tr("OK") : tr("Save"), style: .prominent) { save() }, cancel = Button(tr("Cancel")) { [unowned sheet] in sheet.close() }
        (ok.isDefault, cancel.isCancel) = (true, true)
        name.onChange = { text in ok.isEnabled = !text.allSatisfy(\.isWhitespace) }
        ok.isEnabled = old != nil
        var rows: [View] = []
        if old == nil, !data.templates.isEmpty { rows.append(FormRow(tr("Start From"), templates)) }
        rows += [FormRow(tr("Name"), Sized(name, Size(300, 24))), FormRow(tr("Color"), colors), FormRow(tr("Icon"), icons), FormRow(tr("List Type"), kind), FormRow("", Sized(note, Size(300, 30)))]
        if !data.groups.isEmpty { rows.append(FormRow(tr("Group"), groups)) }
        if old == nil, !accounts.isEmpty { rows.append(FormRow(tr("Keep it on"), place)) }
        let stack = Stack(.vertical, spacing: 12, insets: Insets(20), alignment: .fill, rows + [Spacer(), Stack(.horizontal, spacing: 8, [Spacer(), cancel, ok])])
        stack.frame = Rect(size: size)
        sheet.content.addSubview(stack)
        Application.shared.loop.schedule(after: 0) { sheet.focus(name); name.selectAll() }
    }
}

/// A list of one's own that gathers from all others: its name, and what it gathers.
enum SmartListSheet {
    static func show(_ old: SmartList?, on window: Window, _ done: @escaping (SmartList) -> Void) {
        let s = old ?? SmartList(name: "")
        let name = TextField(s.name, placeholder: tr("List Name"))
        name.accessibilityLabel = tr("Name")
        let icons = IconGrid(s.symbol ?? "list", columns: 12)
        let colors = ColorPicker(s.color) { icons.tint = Color($0) ?? icons.tint }
        icons.tint = Color(s.color) ?? Color(hex: 0x3B82F6)
        let match = PopUpButton([tr("all of the selected filters"), tr("any of the selected filters")], selected: s.matchesAll ? 0 : 1)
        match.accessibilityLabel = tr("Include reminders matching")

        let tagsBox = Checkbox(tr("Tags"), state: s.tags.isEmpty ? .off : .on), tags = TextField(s.tags.map { "#" + $0 }.joined(separator: " "), placeholder: tr("#tag #another"))
        let tagMatch = PopUpButton([tr("Any"), tr("All")], selected: s.allTags ? 1 : 0)
        (tags.accessibilityLabel, tagMatch.accessibilityLabel) = (tr("Tags"), tr("Which tags"))
        let whens: [SmartList.When] = [.today, .overdue, .week, .hasDay, .noDay]
        let dateBox = Checkbox(tr("Date"), state: s.when == nil ? .off : .on)
        let date = PopUpButton([tr("Today"), tr("Overdue"), tr("In the Next 7 Days"), tr("With a Date"), tr("Without a Date")], selected: s.when.flatMap { whens.firstIndex(of: $0) } ?? 0)
        let times: [SmartList.Daytime] = [.morning, .afternoon, .tonight]
        let timeBox = Checkbox(tr("Time", context: "of day"), state: s.daytime == nil ? .off : .on)
        let time = PopUpButton([tr("Morning"), tr("Afternoon"), tr("Tonight")], selected: s.daytime.flatMap { times.firstIndex(of: $0) } ?? 0)
        let flagBox = Checkbox(tr("Flagged"), state: s.isFlagged ? .on : .off)
        let priorityBox = Checkbox(tr("Priority"), state: s.priority > 0 ? .on : .off)
        let priority = PopUpButton([tr("Low or Higher"), tr("Medium or Higher"), tr("High")], selected: max(0, s.priority - 1))
        let books = Todo.shared.lists.map(\.info).sorted { ($0.order, $0.name) < ($1.order, $1.name) }
        let listBox = Checkbox(tr("List"), state: s.lists.isEmpty ? .off : .on)
        let list = PopUpButton(books.map(\.name), selected: s.lists.first.flatMap { l in books.firstIndex { $0.id == l } } ?? 0)
        (date.accessibilityLabel, time.accessibilityLabel, priority.accessibilityLabel, list.accessibilityLabel) = (tr("Date"), tr("Time", context: "of day"), tr("Priority"), tr("List"))
        let problem = Label("", font: Font(size: 12), isSecondary: true)

        let size = Size(560, 560), sheet = Window(title: old == nil ? tr("New Smart List") : tr("Edit Smart List"), size: size, minimumSize: size, kind: .sheet(on: window))
        let save = { [unowned sheet] in
            var new = s
            new.name = String(name.text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
            (new.color, new.symbol, new.matchesAll) = (colors.color, icons.chosen == "list" ? nil : icons.chosen, match.selected == 0)
            new.tags = tagsBox.state == .on ? tags.text.split(whereSeparator: { $0 == " " || $0 == "," }).map { Hashtags.clean(String($0)) }.filter { !$0.isEmpty }.uniqued : []
            new.allTags = tagMatch.selected == 1
            new.when = dateBox.state == .on ? whens[date.selected] : nil
            new.daytime = timeBox.state == .on ? times[time.selected] : nil
            new.isFlagged = flagBox.state == .on
            new.priority = priorityBox.state == .on ? priority.selected + 1 : 0
            new.lists = listBox.state == .on && books.indices.contains(list.selected) ? [books[list.selected].id] : []
            guard !new.name.isEmpty else { problem.text = tr("The list needs a name."); return }
            guard new.hasRules else { problem.text = tr("Choose at least one filter."); return }
            sheet.close()
            done(new)
        }
        let ok = Button(old == nil ? tr("OK") : tr("Save"), style: .prominent) { save() }, cancel = Button(tr("Cancel")) { [unowned sheet] in sheet.close() }
        (ok.isDefault, cancel.isCancel) = (true, true)
        func row(_ views: View...) -> View { Stack(.horizontal, spacing: 10, alignment: .center, views) }
        let stack = Stack(.vertical, spacing: 10, insets: Insets(20), alignment: .fill, [
            FormRow(tr("Name"), Sized(name, Size(320, 24))), FormRow(tr("Color"), colors), FormRow(tr("Icon"), icons),
            Stack(.horizontal, spacing: 8, alignment: .center, [Label(tr("Include reminders matching"), font: Font(size: 13)), match]), Heading(tr("Filters")),
            row(tagsBox, tagMatch, Sized(tags, Size(260, 24))), row(dateBox, date), row(timeBox, time), row(flagBox), row(priorityBox, priority), row(listBox, list),
            problem, Spacer(), Stack(.horizontal, spacing: 8, [Spacer(), cancel, ok]),
        ])
        stack.frame = Rect(size: size)
        sheet.content.addSubview(stack)
        Application.shared.loop.schedule(after: 0) { sheet.focus(name); name.selectAll() }
    }
}

/// A group of lists: its name, and which lists are in it.
enum GroupSheet {
    static func show(_ id: String?, with chosen: [String], on window: Window) {
        let data = ListsData.now, old = id.flatMap { g in data.groups.first { $0.id == g } }
        let name = TextField(old?.name ?? tr("New Group"), placeholder: tr("Group Name"))
        name.accessibilityLabel = tr("Name")
        let books = Todo.shared.lists.map(\.info).sorted { ($0.order, $0.name) < ($1.order, $1.name) }
        let boxes = books.map { b in Checkbox(b.name, state: chosen.contains(b.id) || id != nil && data.looks[b.id]?.group == id ? .on : .off) }
        let size = Size(420, min(600, 200 + Double(books.count) * 28))
        let sheet = Window(title: old == nil ? tr("New Group") : tr("Edit Group"), size: size, minimumSize: size, kind: .sheet(on: window))
        let save = { [unowned sheet] in
            let text = name.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return }
            let gid = old?.id ?? UUID().uuidString
            ListsData.store.change { d in
                if let i = d.groups.firstIndex(where: { $0.id == gid }) { d.groups[i].name = String(text.prefix(200)) } else { var g = ListGroup(name: String(text.prefix(200))); g.id = gid; d.groups.append(g) }
                for (b, box) in zip(books, boxes) {
                    var l = d.looks[b.id] ?? ListLook()
                    if box.state == .on { l.group = gid } else if l.group == gid { l.group = nil }
                    d.looks[b.id] = l
                }
            }
            sheet.close()
        }
        let ok = Button(old == nil ? tr("Create") : tr("Save"), style: .prominent) { save() }, cancel = Button(tr("Cancel")) { [unowned sheet] in sheet.close() }
        (ok.isDefault, cancel.isCancel) = (true, true)
        let lists = Stack(.vertical, spacing: 6, alignment: .leading, boxes)
        let stack = Stack(.vertical, spacing: 12, insets: Insets(20), alignment: .fill, [FormRow(tr("Name"), Sized(name, Size(220, 24))), Heading(tr("Lists in This Group")), ScrollView(lists), Stack(.horizontal, spacing: 8, [Spacer(), cancel, ok])])
        stack.frame = Rect(size: size)
        sheet.content.addSubview(stack)
        Application.shared.loop.schedule(after: 0) { sheet.focus(name); name.selectAll() }
    }
}

/// The icons of lists to choose from, in their colour.
final class IconGrid: View {
    var chosen: String { didSet { if chosen != oldValue { cells.forEach { $0.setNeedsDisplay(); $0.accessibilityChanged() } } } }
    var tint = Color(hex: 0x3B82F6) { didSet { cells.forEach { $0.setNeedsDisplay() } } }
    private let columns: Int
    private var cells: [IconCell] = []
    init(_ chosen: String, columns: Int = 9) {
        (self.chosen, self.columns) = (chosen, columns)
        super.init()
        cells = ListSymbols.all.map { name, symbol in IconCell(name, symbol, self) }
        cells.forEach(addSubview)
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size {
        let lines = (cells.count + columns - 1) / columns
        return Size(Double(columns) * 32, Double(lines) * 32)
    }
    override func layout() {
        for (i, cell) in cells.enumerated() {
            let c = i % columns, x = Double(Theme.isRightToLeft ? columns - 1 - c : c) * 32
            cell.frame = Rect(x, Double(i / columns) * 32, 30, 30)
        }
    }
    override var accessibility: Accessibility? { Accessibility(.group, label: tr("Icon")) }
}
private final class IconCell: PressControl {
    let name: String, symbol: Symbol
    private unowned let grid: IconGrid
    init(_ name: String, _ symbol: Symbol, _ grid: IconGrid) { (self.name, self.symbol, self.grid) = (name, symbol, grid); super.init() }
    override func press() { grid.chosen = name }
    override var ringRadius: Double { 15 }
    override func draw(_ canvas: Canvas) {
        let on = grid.chosen == name
        canvas.fill(bounds.insetBy(2), radius: 13, on ? grid.tint : theme.text.opacity(pressed(0.06)))
        canvas.draw(symbol, in: bounds.insetBy(5), size: 15, weight: 1.8, on ? Color(1, 1, 1) : theme.text.opacity(0.75))
        drawFocusRing(canvas)
    }
    private func pressed(_ v: Double) -> Double { isPressed ? v * 2 : v }
    override var accessibility: Accessibility? { var out = Accessibility(.radioButton, label: name); (out.toggle, out.actions) = (grid.chosen == name ? .on : .off, [.press]); return out }
}

/// A row of a form as on the Mac: the name on the left, ending where the control begins.
final class FormRow: View {
    static let labelWidth = 130.0
    private let label: Label, control: View
    init(_ title: String, _ control: View) {
        label = Label(title.isEmpty ? "" : title + ":", font: Font(size: 13), alignment: .trailing)
        self.control = control
        super.init()
        addSubview(label)
        addSubview(control)
        if !title.isEmpty, control.accessibilityLabel == nil { control.accessibilityLabel = title }
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 360, max(24, control.naturalSize().height)) }
    override func layout() {
        let size = control.naturalSize(), w = Self.labelWidth, x = Theme.isRightToLeft ? 0 : w + 10
        label.frame = Rect(Theme.isRightToLeft ? bounds.width - w : 0, min((bounds.height - 18) / 2, 4), w, 18)
        let cw = min(size.width, bounds.width - w - 10)
        control.frame = Rect(Theme.isRightToLeft ? bounds.width - w - 10 - cw : x, (bounds.height - size.height) / 2, cw, size.height)
    }
}
/// Another view at a size of its own.
final class Sized: View {
    private let inner: View, size: Size
    init(_ inner: View, _ size: Size) { (self.inner, self.size) = (inner, size); super.init(); addSubview(inner) }
    override func naturalSize(forWidth width: Double? = nil) -> Size { size }
    override func layout() { inner.frame = bounds }
}

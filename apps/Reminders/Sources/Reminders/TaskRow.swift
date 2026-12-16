import Foundation
import LarkspurBooks
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// One reminder in the list: its circle, its words, and what else is to say.
final class TaskRow: View {
    private(set) var task: Task
    private unowned let table: TaskTable
    private let check: CheckCircle, info: InfoButton
    var depth = 0 { didSet { if depth != oldValue { (titleLayout, detailLayouts) = (nil, []) } } }
    var isSelected = false { didSet { if isSelected != oldValue { setNeedsDisplay(); info.isShown = isSelected || isPointedAt; accessibilityChanged() } } }
    /// The words are written into this one now.
    weak var editor: TextView? { didSet { if editor !== oldValue { editor.map(addSubview); setNeedsLayout(); setNeedsDisplay() } } }
    var showsList = false
    private var isPointedAt = false { didSet { if isPointedAt != oldValue { info.isShown = isSelected || isPointedAt; setNeedsDisplay() } } }
    private var titleLayout: TextLayout?, detailLayouts: [TextLayout] = [], layoutKey = ""
    static let titleFont = Font(size: 14)

    init(_ task: Task, _ table: TaskTable) {
        (self.task, self.table) = (task, table)
        check = CheckCircle()
        info = InfoButton()
        super.init()
        check.action = { [unowned self] in self.table.controller.todo.toggle([self.task]) }
        info.action = { [unowned self] in self.table.openDetails(self.task.key) }
        addSubview(check)
        addSubview(info)
        show(task)
    }
    func show(_ new: Task) {
        task = new
        (check.isOn, check.tint, check.isEnabled) = (new.isDone, Todo.shared.tint(new.book), !Todo.shared.isFixed(new.book) && new.item != "new")
        check.name = new.title.isEmpty ? tr("New Reminder") : new.title
        info.name = check.name
        info.isHidden = new.item == "new" || Todo.shared.isFixed(new.book)
        setNeedsDisplay()
        accessibilityChanged()
    }

    // MARK: Sizes

    private var left: Double { 20 + Double(depth) * 26 }
    private var textLeft: Double { left + 30 }
    private func textWidth(_ width: Double) -> Double { max(40, width - textLeft - 62) }
    /// What is below the words: notes, when it is due, its list.
    private func details() -> [(String, Color)] {
        var out: [(String, Color)] = []
        let notes = task.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !notes.isEmpty { out.append((notes, theme.secondaryText)) }
        var words: [String] = []
        if let due = task.due {
            words.append(DateWords.day(due) + (task.isDay ? "" : ", " + DateWords.text(due, "jmm")))
            if let rule = task.entry.rule, let start = task.entry.main.due { words.append(rule.words(from: start)) }
        }
        if showsList, let name = Books.shared[task.book]?.info.name { words.append(name) }
        if !words.isEmpty { out.append((words.joined(separator: "  ·  "), task.isLate() ? Theme.appearance == .dark ? Color(hex: 0xFF7B72) : Color(hex: 0xD92D20) : theme.secondaryText)) }
        return out
    }
    private func measure(_ width: Double) {
        let w = textWidth(width), details = details()
        let key = "\(w)|\(Theme.appearance)|\(task.title)|\(task.isDone)|\(task.importance)|\(details.map { $0.0 + "\($0.1)" })"
        guard key != layoutKey || titleLayout == nil else { return }
        layoutKey = key
        let marks = String(repeating: "!", count: task.importance)
        titleLayout = TextLayout(marks.isEmpty ? task.title : marks + " " + task.title, font: Self.titleFont, color: task.isDone ? theme.secondaryText : theme.text, maxLines: 0, maxWidth: w)
        detailLayouts = details.enumerated().map { i, one in TextLayout(one.0, font: Font(size: 12), color: one.1, maxLines: i == 0 && details.count + (task.notes.isEmpty ? 1 : 0) > 1 ? 4 : 2, maxWidth: w) }
    }
    func height(for width: Double) -> Double {
        measure(width)
        let words = editor.map { max(18, $0.naturalSize(forWidth: textWidth(width) + 4).height) } ?? max(18, titleLayout!.height)
        return 7 + words + detailLayouts.reduce(0) { $0 + $1.height + 2 } + 8
    }
    override func layout() {
        let w = bounds.width, rtl = Theme.isRightToLeft
        func place(_ view: View, _ x: Double, _ y: Double, _ width: Double, _ height: Double) { view.frame = Rect(rtl ? w - x - width : x, y, width, height) }
        place(check, left, 6, 20, 20)
        place(info, w - 42, 4, 24, 24)
        if let editor { place(editor, textLeft - 2, 7, textWidth(w) + 4, max(18, editor.naturalSize(forWidth: textWidth(w) + 4).height)) }
    }

    // MARK: Drawing

    override func draw(_ canvas: Canvas) {
        measure(bounds.width)
        let w = bounds.width, rtl = Theme.isRightToLeft, hasKeys = table.hasKeyboard
        if isSelected, editor == nil {
            canvas.fill(Rect(8, 1, w - 16, bounds.height - 2), radius: 7, hasKeys ? theme.accent.opacity(Theme.appearance == .dark ? 0.32 : 0.16) : theme.text.opacity(0.07))
        }
        let textW = textWidth(w), x = rtl ? w - textLeft - textW : textLeft
        var y = 7.0
        if let editor { y += max(18, editor.frame.height) } else {
            if task.title.isEmpty { TextRowDrawing.placeholder(tr("New Reminder"), at: Point(x, y), textW, canvas) } else { canvas.draw(titleLayout!, at: Point(x, y)) }
            y += max(18, titleLayout!.height)
        }
        for line in detailLayouts { y += 2; canvas.draw(line, at: Point(x, y)); y += line.height }
        if task.isFlagged { canvas.draw(.flag, in: Rect(rtl ? 46 : w - 64, 6, 20, 20), size: 15, weight: 1.8, Place.flagged.tint) }
        canvas.fill(Rect(rtl ? 20 : textLeft, bounds.height - 1, w - textLeft - 20, 1), theme.separator.opacity(0.7))
    }
    override func themeChanged() { titleLayout = nil }

    // MARK: Mouse

    override var acceptsMouse: Bool { true }
    override func mouseInside(_ isInside: Bool) { isPointedAt = isInside }
    private var start: Point?, wasSelected = false, isDragged = false
    override func mouseDown(_ event: MouseEvent) {
        (start, isDragged) = (event.location, false)
        let plain = event.modifiers.intersection([.command, .shift]).isEmpty
        wasSelected = isSelected && table.selection.count == 1
        if plain, isSelected, table.selection.count > 1 { return }
        table.click(self, event.modifiers)
        // The words are changed by a click on them, as they are what one sees.
        if plain, event.clickCount == 1, isOnWords(event.location) { table.edit(task.key, by: event); start = nil }
    }
    private func isOnWords(_ p: Point) -> Bool {
        guard let titleLayout, !Todo.shared.isFixed(task.book) else { return false }
        let x = Theme.isRightToLeft ? bounds.width - p.x : p.x
        return x >= textLeft - 4 && x <= textLeft + max(60, titleLayout.width) + 6 && p.y < 7 + max(18, titleLayout.height)
    }
    override func mouseDragged(_ event: MouseEvent) {
        guard let start, !Todo.shared.isFixed(task.book) else { return }
        if !isDragged, abs(event.location.x - start.x) + abs(event.location.y - start.y) < 5 { return }
        isDragged = true
        table.drag(to: convertToWindow(event.location))
    }
    override func mouseUp(_ event: MouseEvent) {
        if isDragged { table.drop() } else if start != nil, isSelected, table.selection.count > 1, event.modifiers.isEmpty { table.click(self, []) }
        (start, isDragged) = (nil, false)
    }
    override func menu(for event: MouseEvent) -> Menu? {
        if !isSelected { table.click(self, []) }
        return table.controller.menu(of: table.selectedTasks)
    }
    override var accessibility: Accessibility? {
        let more = [task.importance > 0 ? ["low", "medium", "high"][task.importance - 1] + " priority" : "", task.isFlagged ? "flagged" : ""].filter { !$0.isEmpty }
        var out = Accessibility(.listItem, label: ([task.title.isEmpty ? tr("New Reminder") : task.title] + details().map(\.0) + more).joined(separator: ", "))
        (out.isSelected, out.actions) = (isSelected, [.press])
        return out
    }
    override func accessibilityPress() { table.click(self, []); table.edit(task.key) }
    var words: Rect { Rect(textLeft, 0, min(textWidth(bounds.width), 200), min(bounds.height, 30)) }
}
enum TextRowDrawing {
    static func placeholder(_ text: String, at p: Point, _ width: Double, _ canvas: Canvas) { canvas.draw(TextLayout(text, font: TaskRow.titleFont, color: Theme.current.placeholder, maxWidth: width), at: p) }
}

/// Ticks it off.
final class CheckCircle: PressControl {
    var action: () -> Void = {}
    var isOn = false { didSet { if isOn != oldValue { fill.target = isOn ? 1 : 0; if Theme.reducesMotion { fill = Spring(isOn ? 1 : 0, response: 0.25, damping: 0.75) }; setNeedsDisplay(); accessibilityChanged() } } }
    var tint = Color(0, 0, 0) { didSet { if tint != oldValue { setNeedsDisplay() } } }
    var name = ""
    private var fill = Spring(0, response: 0.25, damping: 0.75)
    override func press() { action() }
    override var ringRadius: Double { 10 }
    // The row has the keyboard; Space ticks it off there.
    override var acceptsFocus: Bool { false }
    override func animate(by dt: Double) -> Bool {
        let more = super.animate(by: dt)
        guard !fill.isSettled else { return more }
        fill.advance(by: dt)
        setNeedsDisplay()
        return more || !fill.isSettled
    }
    override func draw(_ canvas: Canvas) {
        let r = Rect(1, 1, 18, 18), f = min(1.1, max(0, fill.value))
        canvas.stroke(r.insetBy(0.75), radius: 8.25, width: 1.5, isOn || isPressed ? pressed(tint) : theme.text.opacity(0.35))
        guard f > 0.01 else { return }
        let inner = 9 - 6.2 * f
        canvas.fill(r.insetBy(inner), radius: 9 - inner, tint.opacity(min(1, f)))
    }
    override var accessibility: Accessibility? { var out = Accessibility(.checkBox, label: name); (out.toggle, out.actions) = (isOn ? .on : .off, [.press]); return out }
}
final class InfoButton: PressControl {
    var action: () -> Void = {}, name = ""
    var isShown = false { didSet { if isShown != oldValue { setNeedsDisplay() } } }
    override func press() { action() }
    override var acceptsFocus: Bool { false }
    override func draw(_ canvas: Canvas) { if isShown || isPressed { canvas.draw(.info, in: bounds, size: 18, weight: 1.5, pressed(theme.accent)) } }
    override var accessibility: Accessibility? { var out = Accessibility(.button, label: tr("Details of \(name)")); out.actions = [.press]; return out }
}

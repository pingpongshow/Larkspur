import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// One page of settings: cards with rows, below each other.
class Page: View {
    unowned var owner: SettingsWindow!
    private let whole = Stack(.vertical, spacing: 10, alignment: .fill)
    /// Where new cards go.
    private lazy var stack = whole
    private var observations: [Observation] = []
    private var timers: [EventLoop.Timer] = []
    static let widest = 640.0, side = 24.0

    override required init(frame: Rect = Rect(0, 0, 0, 0)) { super.init(frame: frame); addSubview(whole) }
    deinit { timers.forEach { $0.cancel() } }

    /// Puts in what is always there.
    func build() {}
    /// Something has changed, here or elsewhere.
    func refresh() {}
    func watch(_ observation: Observation) { observations.append(observation) }
    func every(_ seconds: Double, _ action: @escaping () -> Void) { timers.append(Application.shared.loop.schedule(after: seconds, every: seconds, action)) }

    func add(_ views: View...) { for view in views { stack.addSubview(view) } }
    @discardableResult
    func add(_ title: String? = nil, _ rows: [View], note: String? = nil) -> Card {
        if let title { add(Heading(title)) }
        let card = Card(rows)
        add(card)
        if let note { add(Note(note)) }
        stack.spacing(note == nil ? 22 : 6, after: card)
        if let last = stack.subviews.last, last !== card { stack.spacing(20, after: last) }
        return card
    }
    /// Parts of a page that has too much for one look. `build` adds what is in each.
    func sections(_ parts: [(title: String, build: () -> Void)]) {
        let stacks = parts.map { _ in Stack(.vertical, spacing: 10, alignment: .fill) }
        let tabs = SegmentedControl(parts.map(\.title)) { [unowned self] i in
            for (j, stack) in stacks.enumerated() { stack.isHidden = j != i }
            section = i
            setNeedsLayout()
            owner.scrollToTop()
        }
        tabs.accessibilityLabel = "Section"
        add(Stack(.horizontal, [Spacer(), tabs, Spacer()]))
        whole.spacing(18, after: whole.subviews.last!)
        for (i, part) in parts.enumerated() {
            stack = stacks[i]
            part.build()
            stack = whole
            stacks[i].isHidden = i != 0
            whole.addSubview(stacks[i])
        }
    }
    private(set) var section = 0
    private func content(_ width: Double) -> Double { min(Self.widest, width - 2 * Self.side) }
    override func naturalSize(forWidth width: Double? = nil) -> Size {
        Size(width ?? 600, whole.naturalSize(forWidth: content(width ?? 600)).height + 18 + 28)
    }
    override func layout() {
        let w = content(bounds.width)
        whole.frame = Rect(((bounds.width - w) / 2).rounded(), 18, w, bounds.height - 18 - 28)
    }
}

/// The title of a card.
final class Heading: View {
    private let label: Label
    var text: String { get { label.text } set { label.text = newValue } }
    init(_ text: String) {
        label = Label(text, font: Font(size: 13, weight: 600))
        label.isHeading = true
        super.init()
        addSubview(label)
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { label.naturalSize(forWidth: width.map { $0 - 24 }) }
    override func layout() { label.frame = bounds.insetBy(12, 0) }
}

/// An explanation below a card.
final class Note: View {
    private let label: Label
    var text: String { get { label.text } set { label.text = newValue } }
    init(_ text: String) {
        label = Label(text, font: Font(size: 11.5), isSecondary: true, maxLines: 0)
        super.init()
        addSubview(label)
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { label.naturalSize(forWidth: width.map { $0 - 24 }) }
    override func layout() { label.frame = bounds.insetBy(12, 0) }
}

/// Rows on a common background, with lines in between.
final class Card: View {
    private(set) var rows: [View]
    init(_ rows: [View]) {
        self.rows = rows
        super.init()
        rows.forEach(addSubview)
    }
    /// Keeps the rows that stay, and with them the keyboard.
    func show(_ new: [View]) {
        guard !new.elementsEqual(rows, by: ===) else { return }
        for row in rows where !new.contains(where: { $0 === row }) { row.removeFromSuperview() }
        for row in new where row.superview == nil { addSubview(row) }
        rows = new
        arrangeSubviews(new)
        setNeedsLayout()
        setNeedsDisplay()
    }
    private var shown: [View] { rows.filter { !$0.isHidden } }
    override func naturalSize(forWidth width: Double? = nil) -> Size {
        Size(width ?? 400, shown.reduce(0) { $0 + $1.naturalSize(forWidth: width).height.rounded(.up) })
    }
    override func layout() {
        var y = 0.0
        for row in shown {
            let height = row.naturalSize(forWidth: bounds.width).height.rounded(.up)
            row.frame = Rect(0, y, bounds.width, height)
            y += height
        }
    }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, radius: 10, theme.text.opacity(0.04))
        canvas.stroke(bounds, radius: 10, width: 1, theme.text.opacity(0.07))
        for row in shown.dropFirst() { canvas.fill(Rect(12, row.frame.y, bounds.width - 24, 1), theme.text.opacity(0.08)) }
    }
}

/// What can be chosen at the start, and how at the end.
final class Row: View {
    let label: Label, note: Label, controls: [View], icon: View?
    /// The last control takes up this share of the row, as sliders do.
    private let share: Double?
    private static let side = 12.0, gap = 14.0

    convenience init(_ title: String, note: String = "", icon: View? = nil, share: Double? = nil, _ controls: View...) { self.init(title, note: note, icon: icon, share: share, controls) }
    init(_ title: String, note: String = "", icon: View? = nil, share: Double? = nil, _ controls: [View]) {
        label = Label(title, font: Font(size: 13), maxLines: 2)
        self.note = Label(note, font: Font(size: 11.5), isSecondary: true, maxLines: 0)
        (self.icon, self.share, self.controls) = (icon, share, controls)
        super.init()
        if let icon { icon.isAccessibilityHidden = true; addSubview(icon) }
        addSubview(label)
        addSubview(self.note)
        self.note.isHidden = note.isEmpty
        for control in controls {
            if let inner = (control as? EndedSlider)?.slider { inner.accessibilityLabel = title } else if control.accessibilityLabel == nil, !(control is Label), !(control is Button) { control.accessibilityLabel = title }
            addSubview(control)
        }
    }
    var title: String { get { label.text } set { label.text = newValue } }
    func setNote(_ text: String) {
        guard note.text != text else { return }
        (note.text, note.isHidden) = (text, text.isEmpty)
        setNeedsLayout()
    }
    private var start: Double { Self.side + (icon == nil ? 0 : 36) }
    private func sizes(_ width: Double) -> (controls: [Size], text: Double) {
        let shown = controls.filter { !$0.isHidden }
        let sizes = shown.map { view -> Size in
            if let share, view === shown.last { return view.naturalSize(forWidth: (width * share).rounded()) }
            let most = width * 0.62, natural = view.naturalSize()
            return natural.width > most ? view.naturalSize(forWidth: most) : natural
        }
        let used = sizes.reduce(0) { $0 + $1.width + 8 } - (sizes.isEmpty ? 0 : 8)
        return (sizes, width - start - Self.side - used - (sizes.isEmpty ? 0 : Self.gap))
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size {
        let width = width ?? 500, (controls, text) = sizes(width)
        let words = label.naturalSize(forWidth: text).height + (note.isHidden ? 0 : note.naturalSize(forWidth: text).height + 2)
        return Size(width, max(words + 20, (controls.map(\.height).max() ?? 0) + 12, 42))
    }
    override func layout() {
        let rtl = Theme.isRightToLeft, (sizes, width) = sizes(bounds.width)
        func place(_ view: View, _ x: Double, _ y: Double, _ w: Double, _ h: Double) { view.frame = Rect(rtl ? bounds.width - x - w : x, y.rounded(), w, h) }
        let high = label.naturalSize(forWidth: width).height, low = note.isHidden ? 0 : note.naturalSize(forWidth: width).height + 2
        let y = (bounds.height - high - low) / 2
        place(label, start, y, width, high)
        if let icon { place(icon, Self.side, (bounds.height - 26) / 2, 26, 26) }
        if !note.isHidden { place(note, start, y + high + 2, width, low - 2) }
        var x = bounds.width - Self.side
        for (control, size) in zip(controls.filter { !$0.isHidden }, sizes).reversed() {
            place(control, x - size.width, (bounds.height - size.height) / 2, size.width, size.height)
            x -= size.width + 8
        }
    }
}

/// What a row is about.
final class Mark: View {
    private let drawing: (Canvas, Rect, Theme) -> Void
    init(_ drawing: @escaping (Canvas, Rect, Theme) -> Void) { self.drawing = drawing; super.init() }
    convenience init(_ symbol: Symbol, isOn: Bool = false) {
        self.init { canvas, r, theme in
            canvas.fill(r, radius: r.width / 2, isOn ? theme.accent : theme.text.opacity(0.09))
            canvas.draw(symbol, in: r, size: 17, weight: 1.4, isOn ? theme.onAccent : theme.text)
        }
    }
    override func draw(_ canvas: Canvas) { drawing(canvas, bounds, theme) }
}
/// The icon of an app.
final class AppMark: View {
    private let subject: Icons.Subject
    private var image: Image?
    init(_ id: String, name: String) { subject = .app(id: id, icon: DesktopEntry.find(id)?.icon ?? "", name: name); super.init() }
    override func draw(_ canvas: Canvas) {
        let pixels = Int(26 * (window?.scale ?? 1))
        image = Icons.shared.image(subject, pixels: pixels) { [weak self] in self?.image = $0; self?.setNeedsDisplay() } ?? image
        if let image { canvas.draw(image, in: bounds) }
    }
}

/// A round button with three dots, for what else can be done.
final class MoreButton: PressControl {
    private let menuOf: () -> Menu
    init(_ label: String, _ menu: @escaping () -> Menu) { menuOf = menu; super.init(); accessibilityLabel = label }
    override func press() { menuOf().open(below: self) }
    override var ringRadius: Double { 12 }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(24, 24) }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, radius: 12, theme.text.opacity(isPressed ? 0.16 : 0.07))
        canvas.draw(.more, in: bounds, size: 15, weight: 1.6, theme.secondaryText)
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? {
        var out = Accessibility(.button, label: accessibilityLabel)
        (out.actions, out.opensMenu) = ([.press], true)
        return out
    }
}

/// A row whose whole width can be pressed, with an arrow at its end.
final class LinkRow: PressControl {
    private let row: Row, action: () -> Void
    var value: String { get { text.text } set { if text.text != newValue { text.text = newValue; row.setNeedsLayout() } } }
    private let text: Label
    init(_ title: String, value: String = "", _ action: @escaping () -> Void) {
        text = Label(value, font: Font(size: 13), isSecondary: true)
        row = Row(title, text, Arrow())
        self.action = action
        super.init()
        addSubview(row)
        row.isAccessibilityHidden = true
    }
    private final class Arrow: View {
        override func naturalSize(forWidth width: Double? = nil) -> Size { Size(12, 16) }
        override func draw(_ canvas: Canvas) { canvas.draw(.forward, in: bounds, size: 13, weight: 1.6, theme.secondaryText) }
    }
    override func press() { action() }
    override func naturalSize(forWidth width: Double? = nil) -> Size { row.naturalSize(forWidth: width) }
    override func layout() { row.frame = bounds }
    override var ringRect: Rect { bounds.insetBy(2) }
    override func draw(_ canvas: Canvas) {
        if isPressed { canvas.fill(bounds.insetBy(3), radius: 7, theme.text.opacity(0.07)) }
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? {
        var out = Accessibility(.button, label: row.title)
        out.description = value.isEmpty ? nil : value
        out.actions = [.press]
        return out
    }
}

/// Anything else on a card, with some room around it.
final class Inset: View {
    private let inner: View, insets: Insets
    init(_ inner: View, _ insets: Insets = Insets(12)) { (self.inner, self.insets) = (inner, insets); super.init(); addSubview(inner) }
    override func naturalSize(forWidth width: Double? = nil) -> Size {
        let size = inner.naturalSize(forWidth: width.map { $0 - insets.left - insets.right })
        return Size(width ?? size.width + insets.left + insets.right, size.height + insets.top + insets.bottom)
    }
    override func layout() { inner.frame = Rect(insets.left, insets.top, bounds.width - insets.left - insets.right, bounds.height - insets.top - insets.bottom) }
}

/// A slider between two words.
func ends(_ slider: Slider, _ low: String, _ high: String) -> EndedSlider { EndedSlider(slider, low, high) }
final class EndedSlider: View {
    let slider: Slider
    private let low: Label, high: Label
    init(_ slider: Slider, _ low: String, _ high: String) {
        (self.slider, self.low, self.high) = (slider, Label(low, font: Font(size: 11), isSecondary: true), Label(high, font: Font(size: 11), isSecondary: true))
        super.init()
        for view in [self.low, slider, self.high] as [View] { addSubview(view) }
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 260, 22) }
    override func layout() {
        let rtl = Theme.isRightToLeft, a = low.naturalSize(), b = high.naturalSize()
        low.frame = Rect(rtl ? bounds.width - a.width : 0, (22 - a.height) / 2, a.width, a.height)
        high.frame = Rect(rtl ? 0 : bounds.width - b.width, (22 - b.height) / 2, b.width, b.height)
        slider.frame = Rect((rtl ? b.width : a.width) + 8, 0, bounds.width - a.width - b.width - 16, 22)
    }
}

/// Finds one of many by typing, in a sheet.
final class Chooser {
    typealias Choice = (title: String, words: String)
    private let title: String, list: String, confirm: String, all: [Choice], chosen: Int?
    private var found: [Int], onChoose: (Int) -> Void
    /// `words` are found too, besides the title. `onChoose` gets the place among the choices.
    init(_ title: String, list: String, choices: [Choice], chosen: Int? = nil, confirm: String, _ onChoose: @escaping (Int) -> Void) {
        (self.title, self.list, self.confirm, self.chosen, self.onChoose, all, found) = (title, list, confirm, chosen, onChoose, choices, Array(choices.indices))
    }
    func show(on window: Window) {
        let size = Size(400, 420), sheet = Window(title: title, size: size, minimumSize: size, kind: .sheet(on: window))
        // This object lives as long as what the views do with it.
        let table = TableView(list: found.count, style: .plain) { self.all[self.found[$0]].title }, field = SearchField("Search")
        table.accessibilityLabel = list
        table.emptyMessage = "No Results"
        let choose = { [unowned sheet, unowned table] in
            guard let i = table.selectedRows.first, self.found.indices.contains(i) else { return }
            self.onChoose(self.found[i])
            sheet.close()
        }
        let add = Button(confirm, style: .prominent) { choose() }, cancel = Button("Cancel") { [unowned sheet] in sheet.close() }
        (add.isDefault, cancel.isCancel, add.isEnabled) = (true, true, chosen != nil)
        table.onSelect = { [unowned add] in add.isEnabled = !$0.isEmpty }
        table.onOpen = { _ in choose() }
        func simple(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        let texts = all.map { simple($0.title + " " + $0.words) }
        field.onChange = { [unowned table] text in
            let words = simple(text).split(separator: " ")
            self.found = texts.indices.filter { i in words.allSatisfy { texts[i].contains($0) } }
            table.selectedRows = []
            table.rowCount = self.found.count
            table.reload()
            if !words.isEmpty, !self.found.isEmpty { table.selectedRows = [0] }
        }
        field.onClear = { [unowned field] in field.text = ""; field.onChange("") }
        field.onEnter = { choose() }
        let stack = Stack(.vertical, spacing: 12, insets: Insets(16), alignment: .fill, [field, table, Stack(.horizontal, [Spacer(), cancel, add])]).stretching(table)
        stack.frame = Rect(size: size)
        sheet.content.addSubview(stack)
        if let chosen {
            table.selectedRows = [chosen]
            Application.shared.loop.schedule(after: 0.05) { [weak table] in table?.scrollToRow(chosen) }
        }
        field.edit()
    }
}

extension Page {
    /// Says what went wrong. Nothing did if the user changed their mind.
    func report(_ title: String, _ problem: String?) {
        guard let problem, !problem.isEmpty, owner != nil else { return }
        Alert(title, message: problem, style: .warning).show(on: owner.window)
    }
}

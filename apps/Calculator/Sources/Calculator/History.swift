import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// What was worked out, the latest first, beside the keys.
final class HistoryPanel: View {
    static let width = 220.0
    private let rows = Stack(.vertical, spacing: 0, alignment: .fill), scroller: ScrollView
    private let clear = Button(tr("Clear")) {}, none = Label(tr("No History"), font: Font(size: 13), isSecondary: true, alignment: .center)
    private var shown: [Entry]?
    private let choose: (Entry) -> Void

    init(_ choose: @escaping (Entry) -> Void) {
        self.choose = choose
        scroller = ScrollView(rows)
        super.init()
        scroller.background = { $0.sidebar }
        clear.action = { CalculatorSettings.store.change { $0.history = [] } }
        [scroller, none, clear].forEach(addSubview)
    }
    func show(_ entries: [Entry]) {
        none.isHidden = !entries.isEmpty
        clear.isEnabled = !entries.isEmpty
        guard entries != shown else { return }
        shown = entries
        rows.subviews.forEach { $0.removeFromSuperview() }
        let calendar = RegionSettings.store.settings.calendar, format = RegionSettings.format("EEEEdMMMM")
        var day: Date?
        for entry in entries {
            let start = calendar.startOfDay(for: entry.date)
            if start != day {
                day = start
                let name = calendar.isDateInToday(start) ? tr("Today") : calendar.isDateInYesterday(start) ? tr("Yesterday") : format.string(from: start)
                let title = Label(name, font: Font(size: 11, weight: 600), isSecondary: true)
                title.isHeading = true
                rows.addSubview(Inset(title, Insets(top: 12, left: 14, bottom: 4, right: 14)))
            }
            rows.addSubview(HistoryRow(entry) { [unowned self] in choose(entry) })
        }
        setNeedsLayout()
        scroller.setNeedsLayout()
        scroller.scroll(to: Point(0, 0), animated: false)
        window?.accessibilityNeedsUpdate()
    }
    override func layout() {
        scroller.frame = Rect(1, 0, bounds.width - 1, bounds.height - 44)
        none.frame = Rect(0, (bounds.height - 60) / 2, bounds.width, 20)
        clear.frame = Rect(bounds.width - 84, bounds.height - 36, 72, 28)
    }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, theme.sidebar)
        canvas.fill(Rect(0, 0, 1, bounds.height), theme.separator)
        canvas.fill(Rect(0, bounds.height - 44, bounds.width, 1), theme.separator)
    }
    override var accessibility: Accessibility? { Accessibility(.list, label: tr("History")) }
}

private final class HistoryRow: PressControl {
    private let entry: Entry, action: () -> Void
    private var formula = CachedText(), result = CachedText()
    private var isHovered = false { didSet { setNeedsDisplay() } }
    init(_ entry: Entry, _ action: @escaping () -> Void) { (self.entry, self.action) = (entry, action); super.init() }
    override var ringRect: Rect { bounds.insetBy(6, 1) }
    override func press() { action() }
    override func mouseEntered() { isHovered = true }
    override func mouseExited() { isHovered = false }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 200, 48) }
    override func menu(for event: MouseEvent) -> Menu? {
        Menu([MenuItem(tr("Use Result")) { [action] in action() }, .separator,
              MenuItem(tr("Copy Result")) { [entry] in Clipboard.shared.copy(entry.result.replacingOccurrences(of: "−", with: "-")) },
              MenuItem(tr("Copy Calculation")) { [entry] in Clipboard.shared.copy("\(entry.formula) = \(entry.result)") }, .separator,
              MenuItem(tr("Delete")) { [entry] in CalculatorSettings.store.change { $0.history.removeAll { $0 == entry } } }])
    }
    override func draw(_ canvas: Canvas) {
        if isPressed || isHovered { canvas.fill(bounds.insetBy(6, 1), radius: 6, theme.text.opacity(isPressed ? 0.12 : 0.06)) }
        let inner = bounds.insetBy(14, 0)
        formula.draw(entry.formula, in: Rect(inner.x, 5, inner.width, 17), font: Font(size: 12), color: theme.secondaryText, alignment: .trailing, on: canvas)
        result.draw(entry.result, in: Rect(inner.x, 22, inner.width, 21), font: Font(size: 16), color: theme.text, alignment: .trailing, on: canvas)
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? {
        var out = Accessibility(.button, label: "\(entry.formula) = \(entry.result)")
        out.actions = [.press]
        return out
    }
}

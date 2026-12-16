import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// How terminals look and behave. Everything shows at once in those that are open.
final class SettingsWindow {
    private static var open: SettingsWindow?
    static func show() {
        if open == nil { open = SettingsWindow() }
        open!.window.activate()
    }
    static func refresh() { open?.refresh() }

    private let window: Window
    private let themes = ThemePicker()
    private let font: PopUpButton, size: Slider, sizeLabel = Label("", font: Font(size: 13), isSecondary: true)
    private let cursor: PopUpButton, blinks = Switch(), columns = NumberField(20...400, tr("Columns")), lines = NumberField(4...200, tr("Rows"))
    private let history: PopUpButton, atEnd: PopUpButton, keepsFolder = Switch(), rings = Switch()
    private let families: [String], histories: [Int]

    private init() {
        let now = TerminalSettings.now
        var families = GridFont.families()
        if !families.contains(now.font) { families.insert(now.font, at: 0) }
        self.families = families
        histories = Set(TerminalSettings.histories + [now.history]).sorted()
        font = PopUpButton(families)
        size = Slider(now.size, in: TerminalSettings.sizes.lowerBound...24, step: 1)
        cursor = PopUpButton(TerminalSettings.Cursor.allCases.map(\.title))
        let number = NumberFormatter()
        number.numberStyle = .decimal
        history = PopUpButton(histories.map { n in let shown = number.string(from: n as NSNumber) ?? "\(n)"; return tr("\(shown) lines", one: "\(shown) line", count: n) })
        atEnd = PopUpButton(TerminalSettings.AtEnd.allCases.map(\.title))

        font.onChange = { i in TerminalSettings.change { $0.font = families[i] } }
        size.onChange = { new in TerminalSettings.change { $0.size = new } }
        cursor.onChange = { i in TerminalSettings.change { $0.cursor = TerminalSettings.Cursor.allCases[i] } }
        blinks.onChange = { new in TerminalSettings.change { $0.blinks = new } }
        columns.onChange = { new in TerminalSettings.change { $0.columns = new } }
        lines.onChange = { new in TerminalSettings.change { $0.lines = new } }
        let histories = histories
        history.onChange = { i in TerminalSettings.change { $0.history = histories[i] } }
        atEnd.onChange = { i in TerminalSettings.change { $0.atEnd = TerminalSettings.AtEnd.allCases[i] } }
        keepsFolder.onChange = { new in TerminalSettings.change { $0.keepsFolder = new } }
        rings.onChange = { new in TerminalSettings.change { $0.rings = new } }
        themes.onChange = { new in TerminalSettings.change { $0.theme = new } }

        let stack = Stack(.vertical, spacing: 10, insets: Insets(top: 18, left: 20, bottom: 22, right: 20))
        let look = Card([Row(tr("Font"), font), Row(tr("Size"), share: 0.42, sizeLabel, size), Row(tr("Cursor"), cursor), Row(tr("Cursor blinks"), blinks)])
        let work = Card([
            Row(tr("New windows"), note: tr("Columns and rows"), columns, Label(tr("×"), font: Font(size: 13), isSecondary: true), lines),
            Row(tr("New windows and tabs start in the same folder"), keepsFolder), Row(tr("Keep above the window"), history),
            Row(tr("When the shell ends"), atEnd), Row(tr("Play a sound when a program rings the bell"), rings),
        ])
        for view in [Heading(tr("Colors")), themes, Heading(tr("Text")), look, Heading(tr("Windows")), work] as [View] { stack.addSubview(view) }
        stack.spacing(20, after: themes)
        stack.spacing(20, after: look)
        let height = stack.naturalSize(forWidth: 520).height.rounded(.up)
        window = Window(title: tr("Terminal Settings"), size: Size(520, height), minimumSize: Size(520, 240), kind: .settings)
        window.content.addSubview(Filling(ScrollView(stack)))
        window.onClose = { Self.open = nil }
        refresh()
    }
    private func refresh() {
        let now = TerminalSettings.now
        themes.selected = now.theme
        font.selected = families.firstIndex(of: now.font) ?? 0
        size.set(now.size)
        sizeLabel.text = tr("\(Int(now.size)) pt")
        sizeLabel.superview?.setNeedsLayout()
        cursor.selected = TerminalSettings.Cursor.allCases.firstIndex(of: now.cursor)!
        (blinks.isOn, keepsFolder.isOn, rings.isOn) = (now.blinks, now.keepsFolder, now.rings)
        (columns.value, lines.value) = (now.columns, now.lines)
        history.selected = histories.firstIndex(of: now.history) ?? 0
        atEnd.selected = TerminalSettings.AtEnd.allCases.firstIndex(of: now.atEnd)!
    }
}

/// A short field for a whole number.
private final class NumberField: View {
    var onChange: (Int) -> Void = { _ in }
    var value = 0 { didSet { if field.window?.focusedView !== field { field.text = "\(value)" } } }
    private let field = TextField(), range: ClosedRange<Int>
    init(_ range: ClosedRange<Int>, _ label: String) {
        self.range = range
        super.init()
        field.accessibilityLabel = label
        addSubview(field)
        field.onSubmit = { [unowned self] _ in take(); return true }
        field.onLeave = { [unowned self] in take() }
    }
    private func take() {
        let new = Int(field.text.trimmingCharacters(in: .whitespaces)).map { max(range.lowerBound, min(range.upperBound, $0)) } ?? value
        field.text = "\(new)"
        if new != value { value = new; onChange(new) }
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(58, 28) }
    override func layout() { field.frame = bounds }
}

/// Small pictures of terminals in all colours there are.
private final class ThemePicker: View {
    var onChange: (String) -> Void = { _ in }
    var selected = "" { didSet { for item in items { item.isOn = item.name == selected } } }
    private var items: [Item] = []
    private static let size = Size(108, 92), gap = 12.0, perRow = 4
    override init(frame: Rect = Rect(0, 0, 0, 0)) {
        super.init(frame: frame)
        for theme in ColorTheme.all {
            let item = Item(theme.title) { [unowned self] in onChange(theme.name) }
            items.append(item)
            addSubview(item)
        }
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size {
        let rows = Double((items.count + Self.perRow - 1) / Self.perRow)
        return Size(width ?? 480, rows * (Self.size.height + Self.gap) - Self.gap)
    }
    override func layout() {
        let step = (bounds.width - Self.size.width) / Double(Self.perRow - 1)
        for (i, item) in items.enumerated() {
            let x = (step * Double(i % Self.perRow)).rounded(), y = Double(i / Self.perRow) * (Self.size.height + Self.gap)
            item.frame = Rect(Theme.isRightToLeft ? bounds.width - x - Self.size.width : x, y, Self.size.width, Self.size.height)
        }
    }
    override var accessibility: Accessibility? { Accessibility(.radioGroup, label: tr("Colors")) }

    private final class Item: PressControl {
        let name: String
        var isOn = false { didSet { if isOn != oldValue { setNeedsDisplay() } } }
        private let action: () -> Void
        private var title = CachedText()
        init(_ name: String, _ action: @escaping () -> Void) { self.name = name; self.action = action; super.init() }
        override func press() { action() }
        override var ringRect: Rect { picture.insetBy(-3) }
        override var ringRadius: Double { 10 }
        private var picture: Rect { Rect(3, 3, bounds.width - 6, 64) }
        override func draw(_ canvas: Canvas) {
            func paint(_ theme: ColorTheme, _ r: Rect) {
                func color(_ c: UInt32) -> Color { Color(hex: c) }
                canvas.clipped(to: r) {
                    canvas.fill(picture, radius: 7, color(theme.background))
                    // A prompt, what was typed, and what came out.
                    let x = picture.x + 9, y = picture.y + 11
                    let lines: [[(Double, UInt32)]] = [[(14, theme.colors[2]), (34, theme.text)], [(26, theme.colors[4]), (20, theme.colors[1]), (14, theme.colors[3])], [(40, theme.text)], [(14, theme.colors[2])]]
                    for (i, line) in lines.enumerated() {
                        var at = x
                        for (width, c) in line { canvas.fill(Rect(at, y + Double(i) * 11, width, 4), radius: 2, color(c).opacity(0.9)); at += width + 5 }
                        if i == 3 { canvas.fill(Rect(at, y + 31, 5, 8), color(theme.cursor)) }
                    }
                }
            }
            let theme = ColorTheme.all.first { $0.name == name }!
            if name == ColorTheme.light.name {
                // It is light or dark, as everything else.
                paint(.light, Rect(picture.x, picture.y, picture.width / 2, picture.height))
                paint(.dark, Rect(picture.x + picture.width / 2, picture.y, picture.width / 2, picture.height))
            } else { paint(theme, picture) }
            canvas.stroke(picture.insetBy(0.5), radius: 6.5, width: 1, self.theme.text.opacity(0.15))
            if isOn { canvas.stroke(picture.insetBy(-1.5), radius: 8.5, width: 2.5, self.theme.accent) }
            title.draw(name, in: Rect(0, 72, bounds.width, 18), font: Font(size: 12, weight: isOn ? 600 : 400), color: self.theme.text, alignment: .center, on: canvas)
            drawFocusRing(canvas)
        }
        override var accessibility: Accessibility? {
            var out = Accessibility(.radioButton, label: name)
            (out.actions, out.toggle) = ([.press], isOn ? .on : .off)
            return out
        }
    }
}

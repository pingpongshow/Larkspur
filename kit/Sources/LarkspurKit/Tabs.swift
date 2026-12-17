import Foundation

/// A row of choices of which one is taken, as above a tab view.
public final class SegmentedControl: Control {
    public let titles: [String]
    public private(set) var selected: Int
    public var onChange: (Int) -> Void
    /// For screen readers: these are tabs with a page each.
    public var areTabs = false
    private var segments: [Segment] = []
    private var position: Spring
    private var pressed: Int?

    public init(_ titles: [String], selected: Int = 0, onChange: @escaping (Int) -> Void = { _ in }) {
        precondition(!titles.isEmpty)
        self.titles = titles; self.selected = selected; self.onChange = onChange
        position = Spring(Double(selected), response: 0.28, damping: 0.9)
        super.init()
        for (i, title) in titles.enumerated() {
            let segment = Segment(title, i, self)
            segments.append(segment)
            addSubview(segment)
        }
    }

    public func select(_ i: Int) {
        guard i != selected, titles.indices.contains(i) else { return }
        selected = i
        position.target = Double(i)
        setNeedsDisplay()
    }
    fileprivate func choose(_ i: Int) {
        guard isEnabled, i != selected else { return }
        select(i)
        onChange(i)
    }

    public override func naturalSize(forWidth width: Double? = nil) -> Size {
        let widest = titles.map { TextLayout($0, font: Segment.font, color: theme.text).width }.max()!.rounded(.up)
        return Size(Double(titles.count) * (widest + 28) + 4, 28)
    }
    private func frame(_ i: Double) -> Rect {
        let first = min(max(0, Int(i.rounded(.down))), titles.count - 1), next = min(first + 1, titles.count - 1), part = i - Double(first), all = widths
        func start(_ k: Int) -> Double { all[..<k].reduce(0, +) }
        let width = all[first] + (all[next] - all[first]) * part, x = start(first) + (next == first ? all[first] : start(next) - start(first)) * part
        return Rect(Theme.isRightToLeft ? bounds.width - 2 - x - width : 2 + x, 2, width, bounds.height - 4)
    }
    /// All as wide as each other, unless a title needs more than its share.
    private var widths: [Double] {
        let room = bounds.width - 4, share = room / Double(titles.count), wanted = segments.map { $0.width + 12 }, rest = room - wanted.reduce(0, +)
        return rest < 0 || wanted.allSatisfy { $0 <= share } ? titles.map { _ in share } : wanted.map { $0 + rest / Double(titles.count) }
    }
    public override func layout() { for (i, segment) in segments.enumerated() { segment.frame = snapped(frame(Double(i))) } }

    private func index(at p: Point) -> Int? { segments.firstIndex { $0.frame.contains(p) } }
    public override func mouseDown(_ event: MouseEvent) { pressed = index(at: event.location); if let pressed { choose(pressed) } }
    /// Sliding along takes the choice with it.
    public override func mouseDragged(_ event: MouseEvent) {
        if pressed != nil, let i = index(at: Point(event.location.x, bounds.height / 2)) { choose(i) }
    }
    public override func mouseUp(_ event: MouseEvent) { pressed = nil }
    public override func keyDown(_ event: KeyEvent) -> Bool {
        guard event.modifiers.isEmpty, event.key == .left || event.key == .right else { return false }
        let step = (event.key == .right) != Theme.isRightToLeft ? 1 : -1
        choose(max(0, min(titles.count - 1, selected + step)))
        return true
    }
    public override func animate(by dt: Double) -> Bool {
        let ring = super.animate(by: dt)
        guard !position.isSettled else { return ring }
        position.advance(by: dt)
        setNeedsDisplay()
        return ring || !position.isSettled
    }
    public override var accessibility: Accessibility? { Accessibility(areTabs ? .tabList : .radioGroup) }
    public override var ringRadius: Double { bounds.height / 2 }
    public override var accessibilityFocus: UInt64 { segments[selected].accessibilityID }

    public override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, radius: bounds.height / 2, theme.track.opacity(0.75))
        // Lines between the choices, except next to the chosen one.
        for i in 1..<max(1, titles.count) where abs(position.value - Double(i)) > 0.9 && abs(position.value - Double(i - 1)) > 0.9 {
            let f = frame(Double(i)), x = Theme.isRightToLeft ? f.x + f.width : f.x
            canvas.fill(Rect(x - 0.5, 8, 1, bounds.height - 16), theme.text.opacity(0.14))
        }
        let chosen = frame(position.value)
        canvas.shadow(chosen.offsetBy(0, 1), radius: chosen.height / 2, blur: 3, Color(0, 0, 0, 0.18))
        canvas.fill(chosen, radius: chosen.height / 2, theme.controlBackground.mixed(with: Color(1, 1, 1), Theme.appearance == .dark ? 0.16 : 0))
        drawFocusRing(canvas)
    }

    private final class Segment: View {
        static let font = Font(size: 13, weight: 500)
        private let title: String, index: Int
        private unowned let control: SegmentedControl
        private var cache = CachedText()
        fileprivate private(set) lazy var width = TextLayout(title, font: Self.font, color: theme.text).width.rounded(.up)
        init(_ title: String, _ index: Int, _ control: SegmentedControl) { self.title = title; self.index = index; self.control = control }
        override var accessibility: Accessibility? {
            var element = Accessibility(control.areTabs ? .tab : .radioButton, label: title)
            element.isEnabled = control.isEnabled
            element.actions = [.press]
            if control.areTabs { element.isSelected = control.selected == index } else { element.toggle = control.selected == index ? .on : .off }
            element.position = .init(index, control.titles.count)
            return element
        }
        override func accessibilityPress() { control.choose(index) }
        override func draw(_ canvas: Canvas) {
            cache.draw(title, in: bounds.insetBy(4, 0), font: Self.font, color: control.isEnabled ? theme.text : theme.disabledText,
                       alignment: .center, on: canvas)
        }
    }
}

/// Pages of which one shows, with a row of tabs above them.
public final class TabView: View {
    public let tabs: SegmentedControl
    public let pages: [View]
    public var selected: Int { tabs.selected }
    public var onChange: (Int) -> Void = { _ in }

    public init(_ pages: [(title: String, view: View)], selected: Int = 0) {
        self.pages = pages.map(\.view)
        tabs = SegmentedControl(pages.map(\.title), selected: selected)
        super.init()
        tabs.areTabs = true
        addSubview(tabs)
        for (i, page) in self.pages.enumerated() {
            page.isHidden = i != selected
            addSubview(page)
        }
        tabs.onChange = { [unowned self] in show($0); onChange($0) }
    }
    public func select(_ i: Int) { tabs.select(i); show(i) }
    private func show(_ i: Int) { for (j, page) in pages.enumerated() { page.isHidden = i != j } }

    public override func naturalSize(forWidth width: Double? = nil) -> Size {
        let sizes = pages.map { $0.naturalSize(forWidth: width) }, bar = tabs.naturalSize()
        return Size(width ?? max(bar.width, sizes.map(\.width).max() ?? 0), bar.height + 12 + (sizes.map(\.height).max() ?? 0))
    }
    public override func layout() {
        let bar = tabs.naturalSize(), width = min(bar.width, bounds.width)
        tabs.frame = Rect(((bounds.width - width) / 2).rounded(), 0, width, bar.height)
        for page in pages { page.frame = Rect(0, bar.height + 12, bounds.width, max(0, bounds.height - bar.height - 12)) }
    }
}

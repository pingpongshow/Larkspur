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

extension Page {
    /// Says what went wrong. Nothing did if the user changed their mind.
    func report(_ title: String, _ problem: String?) {
        guard let problem, !problem.isEmpty, owner != nil else { return }
        Alert(title, message: problem, style: .warning).show(on: owner.window)
    }
}

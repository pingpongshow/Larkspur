import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

extension Symbol {
    static let wholeScreen = Symbol(path: "M3.5 4 H16.5 A1 1 0 0 1 17.5 5 V13 A1 1 0 0 1 16.5 14 H3.5 A1 1 0 0 1 2.5 13 V5 A1 1 0 0 1 3.5 4 Z M7 17 H13 M10 14 V17")
    static let oneWindow = Symbol(path: "M4 3.5 H16 A1.5 1.5 0 0 1 17.5 5 V15 A1.5 1.5 0 0 1 16 16.5 H4 A1.5 1.5 0 0 1 2.5 15 V5 A1.5 1.5 0 0 1 4 3.5 Z M2.5 7 H17.5 M5 5.25 H5.2 M7.2 5.25 H7.4")
    static let someArea = Symbol(path: "M2.5 6.5 V3.5 H5.5 M8.5 3.5 H11.5 M14.5 3.5 H17.5 V6.5 M17.5 8.8 V11.2 M17.5 13.5 V16.5 H14.5 M11.5 16.5 H8.5 M5.5 16.5 H2.5 V13.5 M2.5 11.2 V8.8")
}

/// All there is to choose from, on clear glass at the bottom of the screen.
final class CaptureBar: MaterialView {
    private unowned let session: Session
    private var subjects: [(Subject, ToolbarButton)] = []
    private let closeButton: ToolbarButton, options: Button, goButton: Button
    var onDrag: (Point) -> Void = { _ in }
    private var from: Point?
    private static let height = 52.0

    init(_ session: Session) {
        self.session = session
        closeButton = ToolbarButton(.cross, tr("Close")) { [unowned session] in session.cancel() }
        options = Button(tr("Options"), symbol: .chevronDown) {}
        goButton = Button(tr("Capture"), style: .prominent) { [unowned session] in session.go() }
        super.init(.menu)
        cornerRadius = 16
        options.action = { [unowned self] in session.optionsMenu().open(below: options) }
        for subject in Subject.allCases {
            let symbol: Symbol = switch subject { case .screen, .filmScreen: .wholeScreen; case .window: .oneWindow; case .area, .filmArea: .someArea }
            let button = ToolbarButton(symbol, subject.title) { [unowned session] in session.subject = subject }
            if subject.isFilm {
                button.picture = { canvas, r, color in
                    canvas.draw(symbol, in: r, size: 20, weight: 1.4, color)
                    // The dot of a recorder, with a gap around it.
                    let c = Point(r.x + r.width / 2 + 7, r.y + r.height / 2 + 6)
                    canvas.fill(Rect(c.x - 4, c.y - 4, 8, 8), radius: 4, Color(hex: 0xFF453A))
                }
            }
            subjects.append((subject, button))
        }
        for view in [closeButton] + subjects.map(\.1) + [options, goButton] as [View] { addSubview(view) }
        refresh()
    }
    func refresh() {
        for (subject, button) in subjects { button.isOn = subject == session.subject }
        goButton.title = session.subject.isFilm ? tr("Record") : tr("Capture")
        // A window is taken with a click on it.
        goButton.isEnabled = session.subject != .window
    }
    private var gaps: [Double] { [6, 14, 4, 4, 18, 4, 14, 8] }
    private var parts: [View] { [closeButton] + subjects.map(\.1) + [options, goButton] }
    override func naturalSize(forWidth width: Double? = nil) -> Size {
        Size(parts.reduce(0) { $0 + size(of: $1).width } + gaps.reduce(0, +) + 12, Self.height)
    }
    private func size(of view: View) -> Size {
        let size = view.naturalSize()
        return view is ToolbarButton ? Size(view === closeButton ? 30 : 40, 34) : size
    }
    override func layout() {
        var x = 0.0
        for (gap, view) in zip(gaps, parts) {
            let size = size(of: view)
            x += gap
            view.frame = Rect(Theme.isRightToLeft ? bounds.width - x - size.width : x, ((bounds.height - size.height) / 2).rounded(), size.width, size.height)
            x += size.width
        }
    }
    override func draw(_ canvas: Canvas) {
        canvas.shadow(bounds.offsetBy(0, 5), radius: 16, blur: 20, Color(0, 0, 0, 0.3))
        super.draw(canvas)
        let edge = subjects[2].1.frame, film = subjects[3].1.frame
        let x = ((edge.x + edge.width / 2 + film.x + film.width / 2) / 2).rounded()
        canvas.fill(Rect(x, 14, 1, bounds.height - 28), theme.separator)
    }
    override var drawingOutset: Double { 30 }
    override var acceptsMouse: Bool { true }
    override var accessibility: Accessibility? { Accessibility(.toolbar, label: tr("Screenshot")) }
    override func mouseDown(_ event: MouseEvent) { from = event.location }
    override func mouseDragged(_ event: MouseEvent) { if let from { onDrag(Point(event.location.x - from.x, event.location.y - from.y)) } }
    override func mouseUp(_ event: MouseEvent) { from = nil }
}

/// The seconds that are left before the picture is taken.
final class Countdown {
    private let panel: ScreenPanel?, view = Face()
    private var timer: EventLoop.Timer?

    init(_ seconds: Int, on screen: Screen, cancelled: @escaping () -> Void, done: @escaping () -> Void) {
        panel = ScreenPanel(tr("Screenshot Timer"), on: screen, size: Size(150, 150), content: view)
        view.left = seconds
        view.onPress = { [unowned self] in stop(); cancelled() }
        panel?.touchable = [Rect(25, 25, 100, 100)]
        panel?.show()
        timer = Application.shared.loop.schedule(after: 1, every: 1) { [unowned self] in
            view.left -= 1
            if view.left <= 0 { stop(); done() }
        }
    }
    func stop() {
        timer?.cancel()
        timer = nil
        panel?.close()
    }
    private final class Face: View {
        var left = 0 { didSet { setNeedsDisplay(); accessibilityChanged() } }
        var onPress: () -> Void = {}
        private let glass = MaterialView(.menu)
        private var text = CachedText()
        private let number = Number()
        init() {
            super.init()
            glass.cornerRadius = 50
            number.face = self
            addSubview(glass)
            glass.addSubview(number)
        }
        override func layout() { glass.frame = Rect(25, 25, 100, 100); number.frame = glass.bounds }
        override func draw(_ canvas: Canvas) { canvas.shadow(Rect(25, 30, 100, 100), radius: 50, blur: 18, Color(0, 0, 0, 0.3)) }
        private final class Number: View {
            weak var face: Face?
            override var acceptsMouse: Bool { true }
            override func mouseUp(_ event: MouseEvent) { face?.onPress() }
            override func accessibilityPress() { face?.onPress() }
            override func draw(_ canvas: Canvas) {
                let line = TextLayout(String(face?.left ?? 0), font: Font(size: 44, weight: 600), color: theme.text)
                canvas.draw(line, at: Point((bounds.width - line.width) / 2, (bounds.height - line.height) / 2))
            }
            override var accessibility: Accessibility? { var out = Accessibility(.button, label: tr("Cancel Screenshot, \(face?.left ?? 0) seconds left", one: "Cancel Screenshot, \(face?.left ?? 0) second left", count: face?.left ?? 0)); out.actions = [.press]; return out }
        }
    }
}

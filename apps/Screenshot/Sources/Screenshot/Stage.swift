import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Covers one screen while the user chooses what to take a picture of.
final class Stage: View {
    unowned let session: Session
    let screen: Screen
    /// The screen as it was when the key was pressed, menus and all.
    var still: Image? { didSet { setNeedsDisplay() } }
    var windows: [Connection.Window] = [] { didSet { setNeedsDisplay() } }
    private(set) var pointed: Connection.Window?
    private(set) var selection: Selection? { didSet { if selection != oldValue { setNeedsDisplay(); accessibilityChanged() } } }
    private var mouse: Point?, start: Point?, last: Point?, grip: Selection.Part?, before: Selection?
    private var isMoving = false, label = CachedText()
    let bar: CaptureBar?
    private var barMiddle: Point?

    init(_ session: Session, _ screen: Screen, bar: CaptureBar?) {
        (self.session, self.screen, self.bar) = (session, screen, bar)
        super.init()
        if let bar {
            addSubview(bar)
            bar.onDrag = { [unowned self] d in
                let now = barMiddle ?? Point(bar.frame.x + bar.frame.width / 2, bar.frame.y + bar.frame.height / 2)
                barMiddle = Point(now.x + d.x, now.y + d.y)
                setNeedsLayout()
            }
        }
    }
    private var subject: Subject { session.subject }
    /// Pixels in a point.
    var scale: Double { session.scale(of: screen) ?? pixelScale }

    func select(_ rect: Rect?) { selection = rect.map { Selection(rect: $0) } }
    /// An area to begin with, if none is left from last time.
    func selectMiddle() {
        guard selection == nil, bounds.width > 100 else { return }
        let w = (bounds.width * 0.5).rounded(), h = (bounds.height * 0.5).rounded()
        selection = Selection(rect: Rect(((bounds.width - w) / 2).rounded(), ((bounds.height - h) / 2).rounded(), w, h))
    }
    func subjectChanged() {
        if subject != .window { pointed = nil } else if let mouse { point(at: mouse) }
        (start, grip) = (nil, nil)
        setNeedsDisplay()
        cursorChanged()
        bar?.refresh()
        accessibilityChanged()
    }

    override func layout() {
        guard let bar else { return }
        let size = bar.naturalSize(), middle = barMiddle ?? Point(bounds.width / 2, bounds.height - 110 - size.height / 2)
        bar.frame = Rect(min(max(8, middle.x - size.width / 2), max(8, bounds.width - size.width - 8)).rounded(),
                         min(max(8, middle.y - size.height / 2), max(8, bounds.height - size.height - 8)).rounded(), size.width, size.height)
        if subject.hasArea { selectMiddle() }
    }

    // MARK: Drawing

    override func draw(_ canvas: Canvas) {
        if let still { canvas.draw(still, in: bounds) }
        switch subject {
        case .window:
            if !session.isQuick { canvas.fill(bounds, Color(0, 0, 0, 0.001)) }
            guard let pointed else { break }
            let r = pointed.frame.intersection(bounds)
            canvas.fill(r, radius: 12, theme.accent.opacity(0.34))
            canvas.stroke(r.insetBy(1.5), radius: 10.5, width: 3, theme.accent)
        case .screen, .filmScreen:
            let isHere = mouse != nil || session.stages.count == 1
            canvas.fill(bounds, Color(0, 0, 0, isHere ? 0.12 : 0.35))
            if isHere { canvas.stroke(bounds.insetBy(2), width: 4, theme.accent) }
        case .area, .filmArea:
            drawArea(canvas)
        }
    }
    private func drawArea(_ canvas: Canvas) {
        guard let r = selection?.rect else {
            if session.isQuick, let mouse, start == nil { drawLabel("\(Int((mouse.x * scale).rounded()))\n\(Int((mouse.y * scale).rounded()))", beside: mouse, canvas) }
            if !session.isQuick { canvas.fill(bounds, Color(0, 0, 0, 0.3)) }
            return
        }
        let dark = Color(0, 0, 0, session.isQuick ? 0.22 : 0.4)
        canvas.fill(Rect(0, 0, bounds.width, r.y), dark)
        canvas.fill(Rect(0, r.y + r.height, bounds.width, bounds.height - r.y - r.height), dark)
        canvas.fill(Rect(0, r.y, r.x, r.height), dark)
        canvas.fill(Rect(r.x + r.width, r.y, bounds.width - r.x - r.width, r.height), dark)
        // Light on dark and dark on light, so that it shows on anything.
        canvas.stroke(r.insetBy(-1), width: 1, Color(0, 0, 0, 0.5))
        canvas.stroke(r.insetBy(-0.5), width: 1, Color(1, 1, 1, 0.95))
        if !session.isQuick {
            let holder = Selection(rect: r)
            for part in Selection.Part.allCases where part != .inside {
                let p = holder.handle(part)
                canvas.fill(Rect(p.x - 5.5, p.y - 5.5, 11, 11), radius: 5.5, Color(0, 0, 0, 0.35))
                canvas.fill(Rect(p.x - 4.5, p.y - 4.5, 9, 9), radius: 4.5, Color(1, 1, 1))
            }
        }
        let size = Selection.pixels(r, scale: scale), text = "\(size.width) × \(size.height)"
        if session.isQuick, let mouse, start != nil { drawLabel(text, beside: mouse, canvas) }
        else if grip != nil || start != nil { drawLabel(text, beside: Point(r.x + r.width / 2 - 50, min(r.y + r.height, bounds.height - 34) - 8), canvas) }
    }
    private func drawLabel(_ text: String, beside p: Point, _ canvas: Canvas) {
        let lines = text.split(separator: "\n").map { TextLayout(String($0), font: Font(size: 12, weight: 600), color: Color(1, 1, 1)) }
        let w = (lines.map(\.width).max() ?? 0) + 14, h = lines.reduce(0) { $0 + $1.height } + 6
        let x = p.x + 14 + w > bounds.width ? p.x - 14 - w : p.x + 14, y = p.y + 14 + h > bounds.height ? p.y - 14 - h : p.y + 14
        canvas.fill(Rect(x, y, w, h), radius: 6, Color(0, 0, 0, 0.72))
        var at = y + 3
        for line in lines { canvas.draw(line, at: Point(x + 7, at)); at += line.height }
    }

    // MARK: Mouse

    override var acceptsMouse: Bool { true }
    override var cursor: CursorShape {
        switch subject {
        case .window, .screen, .filmScreen: return .arrow
        case .area, .filmArea:
            guard !session.isQuick, let mouse, let part = grip ?? selection?.part(at: mouse) else { return .crosshair }
            return switch part {
            case .inside: grip == nil ? .openHand : .closedHand
            case .left, .right: .resizeHorizontal
            case .top, .bottom: .resizeVertical
            case .topLeft, .bottomRight: .resizeDiagonalDown
            case .topRight, .bottomLeft: .resizeDiagonalUp
            }
        }
    }
    private func point(at p: Point) {
        let new = windows.first { $0.frame.contains(p) }
        if new != pointed { pointed = new; setNeedsDisplay() }
    }
    private func moved(to p: Point) {
        mouse = p
        if subject == .window { point(at: p) } else if subject.hasArea { setNeedsDisplay() }
        cursorChanged()
    }
    override func mouseInside(_ isInside: Bool) { if !isInside { mouse = nil; pointed = nil }; setNeedsDisplay() }
    override func mouseMoved(_ event: MouseEvent) { if mouse == nil { setNeedsDisplay() }; moved(to: event.location) }
    override func mouseDown(_ event: MouseEvent) {
        moved(to: event.location)
        guard subject.hasArea else { return }
        session.selectionStarts(on: self)
        if !session.isQuick, let selection, let part = selection.part(at: event.location) {
            (grip, before, start) = (part, selection, event.location)
            return cursorChanged()
        }
        (start, last) = (event.location, event.location)
        before = selection
    }
    override func mouseDragged(_ event: MouseEvent) {
        let p = event.location
        mouse = p
        guard let from = start else { return }
        if let grip, let before { selection = before.dragged(grip, by: Point(p.x - from.x, p.y - from.y), within: bounds.size); return }
        if isMoving, let last {
            // With the space bar down, all of it moves along.
            start = Point(from.x + p.x - last.x, from.y + p.y - last.y)
        }
        last = p
        let r = Selection.between(start!, p, fromMiddle: event.modifiers.contains(.option), isSquare: event.modifiers.contains(.shift), within: bounds.size)
        if r.width >= 2 || r.height >= 2 { selection = Selection(rect: r) }
        setNeedsDisplay()
    }
    override func mouseUp(_ event: MouseEvent) {
        defer { (start, last, grip, isMoving) = (nil, nil, nil, false); cursorChanged(); setNeedsDisplay() }
        switch subject {
        case .window: if let pointed { session.take(window: pointed, withShadow: !event.modifiers.contains(.option)) }
        case .screen, .filmScreen: session.go(on: self)
        case .area, .filmArea:
            guard grip == nil, let r = selection?.rect else { return }
            let isUseful = r.width >= 3 && r.height >= 3
            if session.isQuick { if isUseful { session.go(on: self) } else { selection = nil } }
            else if r.width < Selection.least || r.height < Selection.least { selection = before }
        }
    }
    override func menu(for event: MouseEvent) -> Menu? { session.isQuick ? nil : session.optionsMenu() }

    /// Returns whether it was for the selection.
    func key(_ event: KeyEvent, isDown: Bool = true) -> Bool {
        if event.key == .space, start != nil, grip == nil { isMoving = isDown; return true }
        guard isDown, subject.hasArea, !session.isQuick, let now = selection else { return false }
        let step = event.modifiers.contains(.shift) ? 10.0 : 1
        let d: Point? = switch event.key { case .left: Point(-step, 0); case .right: Point(step, 0); case .up: Point(0, -step); case .down: Point(0, step); default: nil }
        guard let d else { return false }
        // With Option, its size.
        selection = now.dragged(event.modifiers.contains(.option) ? .bottomRight : .inside, by: d, within: bounds.size)
        return true
    }

    override var accessibility: Accessibility? {
        var out = Accessibility(.group, label: session.subject.title)
        if subject.hasArea, let r = selection?.rect {
            let p = Selection.pixels(r, scale: scale)
            out.description = tr("\(p.width) by \(p.height) pixels, \(p.x) from the left, \(p.y) from the top")
        }
        return out
    }
}

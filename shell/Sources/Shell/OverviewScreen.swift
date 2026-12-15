import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// All windows side by side, and the row of desktops above them. The window
/// server draws the windows and the desktops, live; what is written on them and
/// what the mouse and the keyboard do is here.
final class OverviewScreen {
    private let server: WindowServer
    var measure: (Screen) -> (width: Double, scale: Double) = { _ in (1280, 2) }
    var announce: (String) -> Void = { _ in }
    private var covers: [(cover: ScreenCover, view: OverviewView)] = []
    private var told = ""

    init(_ server: WindowServer) { self.server = server }

    func refresh() {
        let (kind, isLeaving) = server.overview
        sayWhereWeAre(kind != .none)
        guard kind == .windows || kind == .app else { return close() }
        let screens = Application.shared.screens
        for (cover, _) in covers where !screens.contains(where: { $0 === cover.screen }) { cover.close() }
        covers.removeAll { cover, _ in !screens.contains { $0 === cover.screen } }
        if !isLeaving {
            for screen in screens where !covers.contains(where: { $0.cover.screen === screen }) { open(on: screen) }
        }
        for (cover, view) in covers {
            view.refresh(kind, isLeaving: isLeaving)
            // One of them has the keyboard, that of the screen in use.
            let isInUse = cover.screen.name == server.screen || covers.count == 1
            if view.hasKeyboard != (isInUse && !isLeaving) {
                view.hasKeyboard.toggle()
                cover.setTakesKeyboard(view.hasKeyboard)
            }
        }
    }

    private func open(on screen: Screen) {
        let view = OverviewView(server, screen: screen.name, scale: measure(screen).scale)
        guard let cover = ScreenCover(tr("Overview"), on: screen, content: view) else { return }
        covers.append((cover, view))
        view.cover = cover
        // The mouse belongs to one screen until it lets go, so the others do not see it come.
        view.onDrag = { [unowned self, unowned view] drags in for (_, other) in covers where other !== view { other.isWaiting = drags } }
        server.spaces(on: screen.name).forEach { $0.forgetPlace() }
        cover.onKeyDown = { [unowned view] in view.take($0) }
        cover.willCommit = { [unowned view] in view.placeSpaces() }
        server.setOverviewPart(cover, top: server.overview.kind == .windows ? OverviewView.low : 0)
        cover.show()
    }

    private func close() {
        guard !covers.isEmpty else { return }
        covers.forEach { $0.cover.close() }
        covers = []
    }

    /// For those who cannot see the desktop slide by.
    private func sayWhereWeAre(_ isOverview: Bool) {
        let spaces = server.spaces(on: server.screen)
        guard let current = spaces.first(where: \.isCurrent) else { return }
        let name = Self.name(of: current, among: spaces)
        let now = isOverview ? "Overview, \(name)" : name
        guard now != told else { return }
        // Not at the start, nor when windows are back as they were.
        if !told.isEmpty, isOverview || !told.hasSuffix(name) { announce(now) }
        told = now
    }

    static func name(of space: Space, among spaces: [Space]) -> String {
        if space.isFull { return space.app?.name ?? (space.title.isEmpty ? tr("Full Screen") : space.title) }
        return tr("Desktop \((spaces.filter { !$0.isFull }.firstIndex { $0 === space } ?? 0) + 1)")
    }
}

/// How large the pictures of the desktops are and where they go.
struct SpacesLayout: Equatable {
    static let gap = 26.0, side = 84.0
    let count: Int, thumb: Size, width: Double
    init(count: Int, screen: Size) {
        self.count = count
        width = screen.width
        let aspect = screen.width / max(1, screen.height), room = screen.width - 2 * Self.side
        let high = min(150, max(72, screen.height * 0.125))
        let wide = min(high * aspect, (room + Self.gap) / Double(max(1, count)) - Self.gap)
        thumb = Size(max(24, wide).rounded(), (max(24, wide) / aspect).rounded())
    }
    func x(_ index: Int) -> Double {
        let all = Double(count) * (thumb.width + Self.gap) - Self.gap
        return ((width - all) / 2 + Double(index) * (thumb.width + Self.gap)).rounded()
    }
    /// The place in the row that something dragged there is closest to.
    func index(near x: Double) -> Int {
        max(0, min(count - 1, Int(((x - self.x(0)) / (thumb.width + Self.gap)).rounded())))
    }
    /// The height of the row with and without the pictures.
    var high: Double { thumb.height + 56 }
}

final class OverviewView: View {
    static let low = 34.0
    private static let label = 26.0
    private let server: WindowServer, screen: String, scale: Double
    weak var cover: ScreenCover?
    var hasKeyboard = false

    private let bar = MaterialView(.menu), row = View(), add = AddButton()
    private var spaces: [SpaceView] = [], windows: [WindowView] = []
    private var plan = SpacesLayout(count: 0, screen: Size(1, 1))
    /// From only names to pictures above them.
    private var height = Spring(low, response: 0.32, damping: 1)
    private var isOpen = false, kind = WindowServer.Overview.none, isLeaving = false
    /// What the keyboard or the mouse is at.
    private var chosen: View?
    private var told: (top: Double, new: Rect)?
    var onDrag: (Bool) -> Void = { _ in }
    /// A window that is dragged on another screen may come here.
    var isWaiting = false { didSet { if isWaiting != oldValue { setOpen(isWaiting) } } }

    init(_ server: WindowServer, screen: String, scale: Double) {
        (self.server, self.screen, self.scale) = (server, screen, scale)
        super.init()
        addSubview(bar)
        addSubview(row)
        row.addSubview(add)
        add.action = { [unowned self] in server.addSpace(on: self.screen) }
    }

    // MARK: Keeping it current

    func refresh(_ kind: WindowServer.Overview, isLeaving: Bool) {
        (self.kind, self.isLeaving) = (kind, isLeaving)
        bar.isHidden = kind != .windows
        row.isHidden = kind != .windows
        updateSpaces()
        updateWindows()
        tellRoom()
    }

    private func updateSpaces() {
        let now = server.spaces(on: screen)
        for view in spaces where !now.contains(where: { $0 === view.space }) {
            if chosen === view { choose(nil) }
            view.removeFromSuperview()
        }
        spaces.removeAll { $0.superview == nil }
        let isFirst = spaces.isEmpty
        for space in now where !spaces.contains(where: { $0.space === space }) {
            let view = SpaceView(space)
            view.owner = self
            spaces.append(view)
            row.addSubview(view)
            if !isFirst { view.x = Spring(frame.width - SpacesLayout.side, response: 0.36, damping: 1) } else { view.isNew = true }
        }
        // While one is dragged, the order is what the mouse made of it.
        if !spaces.contains(where: \.isDragged) { spaces.sort { $0.space.index < $1.space.index } }
        let plain = now.filter { !$0.isFull }.count
        for view in spaces {
            view.name = OverviewScreen.name(of: view.space, among: now)
            view.canClose = view.space.isFull || plain > 1
            view.refresh()
        }
        row.arrangeSubviews(spaces + [add])
        setNeedsLayout()
    }

    private func updateWindows() {
        let now = server.windows.filter { $0.thumbnail?.screen == screen }
        for view in windows where !view.isDragged && !now.contains(where: { $0 === view.shown }) {
            if chosen === view { choose(nil) }
            view.removeFromSuperview()
        }
        windows.removeAll { $0.superview == nil }
        for window in now where !windows.contains(where: { $0.shown === window }) {
            let view = WindowView(window, scale: scale)
            view.owner = self
            windows.append(view)
            addSubview(view)
        }
        for view in windows { view.refresh() }
    }

    /// Tells the window server what is free for windows, and where to drop them.
    private func tellRoom() {
        guard let cover, !isLeaving, frame.width > 1 else { return }
        let top = kind == .windows ? (isOpen ? plan.high : Self.low) : 0
        let new = kind == .windows && isOpen ? plus(below: plan.high - Self.label - 6 - plan.thumb.height).insetBy(-8) : Rect(0, 0, 0, 0)
        guard told == nil || told! != (top, new) else { return }
        if told?.top != top { server.setOverviewPart(cover, top: top) }
        if told?.new != new { server.placeNewSpace(new, on: cover) }
        told = (top, new)
        cover.setNeedsCommit()
    }

    override func layout() {
        let new = SpacesLayout(count: spaces.count, screen: frame.size), isFirst = plan.width != new.width
        plan = new
        for (i, view) in spaces.enumerated() where !view.isDragged {
            view.x.target = plan.x(i)
            if isFirst || view.isNew || Theme.reducesMotion { view.x = Spring(plan.x(i), response: 0.36, damping: 1) }
            view.isNew = false
        }
        if isOpen { height.target = plan.high }
        placeRow()
        tellRoom()
    }

    private func placeRow() {
        bar.frame = Rect(0, 0, frame.width, height.value)
        row.frame = bar.frame
        // The pictures come down from above, with their names below them.
        let way = max(0, min(1, (height.value - Self.low) / max(1, plan.high - Self.low)))
        let top = height.value - Self.label - 6 - plan.thumb.height - 8 * (1 - way), m = SpaceView.margin
        for view in spaces {
            view.thumb = plan.thumb
            view.drop = 8 * (1 - way)
            view.frame = Rect(view.x.value - m, top - m, plan.thumb.width + 2 * m, plan.thumb.height + m + 6 + Self.label + 8 * (1 - way))
        }
        add.frame = plus(below: top)
    }
    private func plus(below top: Double) -> Rect { Rect(frame.width - SpacesLayout.side + 18, top + (plan.thumb.height - 48) / 2, 48, 48) }

    /// With every frame, as the pictures have to move together with the rest.
    func placeSpaces() {
        guard let cover, kind == .windows else { return }
        for view in spaces { view.space.place(view.picture, radius: SpaceView.radius, on: cover) }
    }

    override func animate(by dt: Double) -> Bool {
        var moves = false
        if !height.isSettled { height.advance(by: dt); moves = true }
        for view in spaces where !view.x.isSettled { view.x.advance(by: dt); moves = true }
        if moves {
            placeRow()
            setNeedsDisplay()
        }
        return moves
    }

    private func setOpen(_ open: Bool) {
        guard open != isOpen, kind == .windows else { return }
        isOpen = open
        height.target = open ? plan.high : Self.low
        if Theme.reducesMotion { height = Spring(height.target, response: 0.32, damping: 1) }
        placeRow()
        tellRoom()
        setNeedsDisplay()
    }

    // MARK: Mouse

    override var acceptsMouse: Bool { true }
    override func mouseMoved(_ event: MouseEvent) { follow(event.location) }
    /// The row opens as the mouse gets to it, and closes once it is well away.
    fileprivate func follow(_ p: Point) {
        if p.y < Self.low { setOpen(true) } else if p.y > height.target + 24, !(chosen is SpaceView) { setOpen(false) }
    }
    /// A click beside everything goes back to the desktop.
    override func mouseUp(_ event: MouseEvent) {
        if !isLeaving, event.location.y > height.value { server.showOverview(.none) }
    }

    fileprivate func pointed(at view: View?) {
        if let view { choose(view) } else if !(chosen is WindowView && hasKeyboardChoice) { choose(nil) }
    }
    private var hasKeyboardChoice = false
    private func choose(_ view: View?, byKeyboard: Bool = false) {
        hasKeyboardChoice = byKeyboard
        guard view !== chosen else { return }
        (chosen as? Choosable)?.isChosen = false
        chosen = view
        (view as? Choosable)?.isChosen = true
        // Screen readers follow the keyboard.
        cover?.focus(view)
    }

    // MARK: Dragging

    fileprivate func dragMoved(_ p: Point) { if kind == .windows { setOpen(p.y < plan.high + (isOpen ? 90 : 50)) } }
    fileprivate func dragBegan() { onDrag(true) }
    fileprivate func dragEnded() {
        onDrag(false)
        if chosen is WindowView { choose(nil) }
        updateWindows()
    }
    fileprivate func moved(_ view: SpaceView) {
        let to = plan.index(near: view.x.value)
        guard let from = spaces.firstIndex(where: { $0 === view }), from != to else { return }
        spaces.insert(spaces.remove(at: from), at: to)
        setNeedsLayout()
    }
    fileprivate func dropped(_ view: SpaceView) {
        if let index = spaces.firstIndex(where: { $0 === view }), index != view.space.index { view.space.move(to: index) }
        setNeedsLayout()
    }

    // MARK: Keyboard

    func take(_ event: KeyEvent) {
        guard !isLeaving, event.modifiers.subtracting(.shift).isEmpty else { return }
        switch event.key {
        case .left: step(Point(-1, 0))
        case .right: step(Point(1, 0))
        case .up: step(Point(0, -1))
        case .down: step(Point(0, 1))
        case .tab:
            let all = (windows as [View]) + (kind == .windows ? spaces : []), back = event.modifiers.contains(.shift)
            guard !all.isEmpty else { return }
            let at = all.firstIndex { $0 === chosen }
            reach(all[((at ?? (back ? 0 : -1)) + (back ? -1 : 1) + all.count) % all.count])
        case .returnKey, .space: if !event.isRepeat { (chosen as? Choosable)?.use() }
        case .deleteBackward, .deleteForward: if let view = chosen as? SpaceView, view.canClose { view.space.remove() }
        default: break
        }
    }
    private func reach(_ view: View) {
        choose(view, byKeyboard: true)
        setOpen(view is SpaceView)
    }

    /// To whatever is next in a direction, also from the windows to the row.
    private func step(_ way: Point) {
        guard let chosen else {
            let first = way.y < 0 && kind == .windows ? spaces.first { $0.space.isCurrent } : nil
            if let view = first ?? windows.min(by: { ($0.frame.y, $0.frame.x) < ($1.frame.y, $1.frame.x) }) { reach(view) }
            return
        }
        func middle(_ view: View) -> Point { Point(view.frame.x + view.frame.width / 2, view.frame.y + view.frame.height / 2) }
        let from = middle(chosen)
        let all: [View] = chosen is SpaceView && way.y == 0 ? spaces : chosen is SpaceView ? windows : windows
        var best: (View, Double)?
        for view in all where view !== chosen {
            let to = middle(view), along = (to.x - from.x) * way.x + (to.y - from.y) * way.y
            let aside = abs((to.x - from.x) * way.y) + abs((to.y - from.y) * way.x)
            // Within a quarter turn, and what is straight ahead before what is close.
            guard along > 1, aside <= along * (chosen is SpaceView ? 100 : 2) else { continue }
            let cost = along + 2 * aside
            if best == nil || cost < best!.1 { best = (view, cost) }
        }
        if let best { reach(best.0) } else if way.y < 0, chosen is WindowView, kind == .windows, let view = spaces.first(where: { $0.space.isCurrent }) { reach(view) }
    }
    override var accessibility: Accessibility? { Accessibility(.group, label: tr("Overview")) }
}

/// What the keyboard and the mouse can be at.
private protocol Choosable: View {
    var isChosen: Bool { get set }
    func use()
}

/// Lies over a window that the window server draws.
private final class WindowView: View, Choosable {
    let shown: ShellWindow
    weak var owner: OverviewView?
    private let scale: Double
    private var glow = Spring(0, response: 0.2, damping: 1)
    private var title = CachedText(), icon: Image?, subject: Icons.Subject?
    private var start: Point?
    private(set) var isDragged = false
    private static let font = Font(size: 13, weight: 500), pill = 28.0

    init(_ window: ShellWindow, scale: Double) {
        (shown, self.scale) = (window, scale)
        super.init()
    }

    func refresh() {
        if let place = shown.thumbnail?.frame, !isDragged { frame = place }
        let new = shown.app?.subject
        if new != subject {
            (subject, icon) = (new, nil)
            if let new {
                icon = Icons.shared.image(new, pixels: Int(18 * scale)) { [weak self] image in
                    guard let self, subject == new else { return }
                    icon = image
                    setNeedsDisplay()
                }
            }
        }
        setNeedsDisplay()
    }
    private var name: String { shown.title.isEmpty ? shown.app?.name ?? tr("Window") : shown.title }

    var isChosen = false {
        didSet {
            glow.target = isChosen ? 1 : 0
            if Theme.reducesMotion { glow = Spring(glow.target, response: 0.2, damping: 1) }
            setNeedsDisplay()
        }
    }
    func use() { shown.activate() }

    override func animate(by dt: Double) -> Bool {
        guard !glow.isSettled else { return false }
        glow.advance(by: dt)
        setNeedsDisplay()
        return true
    }
    /// Its name can be wider than the window.
    override var drawingOutset: Double { 170 }
    override func draw(_ canvas: Canvas) {
        guard glow.value > 0.004, !isDragged else { return }
        let reach = 5.0
        canvas.stroke(bounds.insetBy(-reach), radius: 12 + reach, width: 4, theme.accent.opacity(glow.value))
        let text = TextLayout(name, font: Self.font, color: Color(1, 1, 1, 1), maxWidth: 260), room = icon == nil ? 0 : 24.0
        let wide = min(text.width, 260) + room + 26
        let r = Rect(((bounds.width - wide) / 2).rounded(), (bounds.height - Self.pill / 2).rounded(), wide, Self.pill)
        canvas.shadow(r.offsetBy(0, 2), radius: r.height / 2, blur: 10, Color(0, 0, 0, 0.3 * glow.value))
        canvas.fill(r, radius: r.height / 2, Color(0.11, 0.11, 0.13, 0.94 * glow.value))
        if let icon, glow.value > 0.5 { canvas.draw(icon, in: Rect(r.x + 12, r.y + 5, 18, 18)) }
        title.draw(name, in: Rect(r.x + 13 + room, r.y, r.width - 26 - room + 1, r.height), font: Self.font, color: Color(1, 1, 1, glow.value), on: canvas)
    }

    override var acceptsMouse: Bool { true }
    override func mouseEntered() { owner?.pointed(at: self) }
    override func mouseExited() { if !isDragged { owner?.pointed(at: nil) } }
    override func mouseDown(_ event: MouseEvent) { start = event.location }
    override func mouseDragged(_ event: MouseEvent) {
        guard let start else { return }
        if !isDragged, hypot(event.location.x - start.x, event.location.y - start.y) > 5 {
            isDragged = true
            shown.drag()
            owner?.dragBegan()
            setNeedsDisplay()
        }
        if isDragged { owner?.dragMoved(Point(event.location.x + frame.x, event.location.y + frame.y)) }
    }
    override func mouseUp(_ event: MouseEvent) {
        start = nil
        guard isDragged else { if bounds.contains(event.location) { use() }; return }
        isDragged = false
        shown.drop()
        owner?.dragEnded()
    }
    override var acceptsFocus: Bool { true }
    override var accessibility: Accessibility? {
        var element = Accessibility(.button, label: name)
        if let app = shown.app?.name, app != name { element.description = app }
        element.actions = [.press]
        return element
    }
    override func accessibilityPress() { use() }
}

/// A desktop in the row: its name, and around the picture of it.
private final class SpaceView: View, Choosable {
    static let margin = 8.0, radius = 8.0
    let space: Space
    weak var owner: OverviewView?
    var name = "", canClose = false, isNew = false
    var x = Spring(0, response: 0.36, damping: 1), thumb = Size(0, 0), drop = 0.0
    private(set) var isDragged = false
    private var start: (mouse: Double, x: Double)?, isPointedAt = false
    private var title = CachedText()
    private let close = CloseButton()

    init(_ space: Space) {
        self.space = space
        super.init()
        addSubview(close)
        close.action = { [unowned self] in self.space.remove() }
    }
    func refresh() {
        close.name = space.isFull ? tr("Leave Full Screen, \(name)") : tr("Close \(name)")
        close.isHidden = !canClose
        close.isSeen = isPointedAt || isChosen
        setNeedsDisplay()
    }
    /// Seen from the screen.
    var picture: Rect { Rect(frame.x + Self.margin, frame.y + Self.margin, thumb.width, thumb.height) }

    override func layout() { close.frame = Rect(0, 0, 22, 22) }
    override func draw(_ canvas: Canvas) {
        let r = Rect(Self.margin, Self.margin, thumb.width, thumb.height)
        canvas.stroke(r, radius: Self.radius, width: 0.5, Color(0, 0, 0, 0.25))
        let isMarked = space.isTarget || isChosen
        if isMarked || space.isCurrent {
            canvas.stroke(r.insetBy(-4), radius: Self.radius + 4, width: 3, isMarked ? theme.accent : theme.text.opacity(0.55))
        }
        let label = Rect(0, r.y + r.height + 6 + drop, bounds.width, 20)
        title.draw(name, in: label, font: Font(size: 12, weight: space.isCurrent ? 600 : 450), color: space.isCurrent || isMarked ? theme.text : theme.secondaryText, alignment: .center, on: canvas)
    }

    var isChosen = false { didSet { refresh() } }
    func use() { space.activate() }

    override var acceptsMouse: Bool { true }
    override func mouseEntered() { isPointedAt = true; refresh() }
    override func mouseExited() { isPointedAt = false; refresh() }
    /// Passing from the picture to its button does not leave it.
    override func mouseMoved(_ event: MouseEvent) { if !isPointedAt { mouseEntered() } }
    override func mouseDown(_ event: MouseEvent) { start = (event.location.x + frame.x, x.value) }
    override func mouseDragged(_ event: MouseEvent) {
        guard let start else { return }
        let way = event.location.x + frame.x - start.mouse
        if abs(way) > 5 { isDragged = true }
        guard isDragged else { return }
        x = Spring(start.x + way, response: 0.36, damping: 1)
        owner?.moved(self)
        setNeedsLayout()
    }
    override func mouseUp(_ event: MouseEvent) {
        start = nil
        guard isDragged else { if bounds.contains(event.location) { use() }; return }
        isDragged = false
        owner?.dropped(self)
    }
    override var acceptsFocus: Bool { true }
    override var accessibility: Accessibility? {
        var element = Accessibility(.button, label: name)
        element.isSelected = space.isCurrent
        element.actions = [.press]
        return element
    }
    override func accessibilityPress() { use() }
}

/// Closes a desktop. It can only be seen while the mouse or the keyboard is there.
private final class CloseButton: View {
    var action: () -> Void = {}, name = ""
    var isSeen = false { didSet { if isSeen != oldValue { setNeedsDisplay() } } }
    private var isPressed = false { didSet { setNeedsDisplay() } }
    override func draw(_ canvas: Canvas) {
        guard isSeen else { return }
        let r = bounds.insetBy(1)
        canvas.shadow(r.offsetBy(0, 1), radius: r.height / 2, blur: 5, Color(0, 0, 0, 0.35))
        canvas.fill(r, radius: r.height / 2, isPressed ? Color(0.75, 0.75, 0.77, 1) : Color(0.96, 0.96, 0.97, 1))
        canvas.draw(.cross, in: r, size: 13, weight: 1.6, Color(0.2, 0.2, 0.22, 1))
    }
    override var acceptsMouse: Bool { true }
    override func mouseDown(_ event: MouseEvent) { isPressed = true }
    override func mouseUp(_ event: MouseEvent) {
        isPressed = false
        if bounds.contains(event.location) { action() }
    }
    override var accessibility: Accessibility? {
        var element = Accessibility(.button, label: name)
        element.actions = [.press]
        return element
    }
    override func accessibilityPress() { action() }
}

/// One more desktop. Windows can be dropped on it.
private final class AddButton: View {
    var action: () -> Void = {}
    private var isPointedAt = false { didSet { setNeedsDisplay() } }
    private var isPressed = false { didSet { setNeedsDisplay() } }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, radius: 12, theme.text.opacity(isPressed ? 0.26 : isPointedAt ? 0.18 : 0.1))
        canvas.draw(.plus, in: bounds, size: 26, weight: 1.8, theme.text.opacity(0.85))
    }
    override var acceptsMouse: Bool { true }
    override func mouseEntered() { isPointedAt = true }
    override func mouseExited() { isPointedAt = false }
    override func mouseDown(_ event: MouseEvent) { isPressed = true }
    override func mouseUp(_ event: MouseEvent) {
        isPressed = false
        if bounds.contains(event.location) { action() }
    }
    override var accessibility: Accessibility? {
        var element = Accessibility(.button, label: tr("Add Desktop"))
        element.actions = [.press]
        return element
    }
    override func accessibilityPress() { action() }
}

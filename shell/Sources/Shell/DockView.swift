import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

extension DockSettings.Edge {
    var screen: ScreenEdge { switch self { case .left: .left; case .bottom: .bottom; case .right: .right } }
}

/// What the Dock does when something on it is used.
protocol DockActions: AnyObject {
    var settings: DockSettings { get }
    func press(_ item: DockItem, _ modifiers: Modifiers)
    func menu(for item: DockItem) -> Menu
    /// The items were put into another order, or one was taken out.
    func orderChanged(_ keys: [DockItem.Key], keeping: DockItem.Key?)
    func remove(_ key: DockItem.Key)
    func resize(to size: Double)
    /// Whether an item takes files, and how.
    func drop(on item: DockItem) -> Drop.Operation
    func dropped(_ files: [String], on item: DockItem)
    func dropped(_ files: [String], before: Int, among: DockItem.Key)
    /// The keyboard goes back to where it was.
    func leave()
    /// Its place or thickness changed.
    func geometryChanged()
}

/// Everything on the Dock: the bar, the items, and the name of one of them.
final class DockView: View {
    weak var actions: DockActions?
    weak var strip: ScreenStrip?
    private(set) var items: [DockItem] = []
    private let bar = MaterialView(.glass), label = DockLabel()

    private var settings = DockSettings()
    private var size = Spring(50, response: 0.28, damping: 1), zoomed = 84.0
    private(set) var wanted = 50.0
    /// From 0 to 1 as the zoom comes.
    private var zoom = Spring(0, response: 0.17, damping: 1)
    private var layoutNow: DockLayout?
    var metrics: DockLayout.Metrics { .init(size: wanted) }

    /// Where the mouse is, along the edge. It stays while a menu is open.
    private var pointer: Double?
    private var isInside = false, isOpen = false
    /// What the keyboard has chosen.
    private var chosen: DockItem?
    private var typed = (text: "", at: 0.0)

    private enum Press {
        case item(DockItem, Point), divider(Point, Double)
    }
    private var press: Press?
    private var hold: EventLoop.Timer?
    private var drag: (item: DockItem, loose: LoosePicture, size: Double, isOut: Bool, order: [DockItem])?
    private var held: DockItem? // Files are held over it.
    private var springs: EventLoop.Timer?
    private var isDropping = false

    init() {
        super.init()
        addSubview(bar)
        addSubview(label)
        accessibilityLabel = "Dock"
    }
    override var accessibility: Accessibility? { Accessibility(.toolbar, label: "Dock") }
    override func draw(_ canvas: Canvas) {
        // The bar clears its own area again, so this stays around it.
        canvas.shadow(bar.frame.offsetBy(0, 1), radius: bar.cornerRadius, blur: 9, Color(0, 0, 0, 0.26))
    }
    override var acceptsMouse: Bool { true }
    override var cursor: CursorShape {
        guard drag == nil else { return .arrow }
        if case .divider = press { return edge == .bottom ? .resizeVertical : .resizeHorizontal }
        return item(at: pointer)?.key == .divider && press == nil ? (edge == .bottom ? .resizeVertical : .resizeHorizontal) : .arrow
    }

    // MARK: Contents

    private var edge: ScreenEdge { settings.edge.screen }
    private var isFrozen: Bool { isOpen }

    func apply(_ new: DockSettings) {
        settings = new
        for item in items { item.showsDot = new.showsIndicators }
        setNeedsLayout()
    }

    /// Shows these items, in this order. `make` fills in those that are new.
    func show(_ keys: [DockItem.Key], _ update: (DockItem, _ isNew: Bool) -> Void) {
        let isFirst = items.isEmpty
        var out: [DockItem] = []
        for key in keys {
            // One that was about to go may come back.
            if let old = items.first(where: { $0.key == key }) {
                old.presence.target = 1
                update(old, false)
                out.append(old)
            } else {
                let new = DockItem(key, isNew: !isFirst && !Theme.reducesMotion)
                new.showsDot = settings.showsIndicators
                new.onPress = { [unowned self, unowned new] in actions?.press(new, []) }
                addSubview(new)
                update(new, true)
                out.append(new)
            }
        }
        // The others shrink away where they were.
        for (i, old) in items.enumerated() where !keys.contains(old.key) {
            old.presence.target = 0
            let before = items[..<i].last { item in out.contains { $0 === item } }
            let at = before.flatMap { before in out.firstIndex { $0 === before } }.map { $0 + 1 } ?? 0
            out.insert(old, at: at)
        }
        if out.map(ObjectIdentifier.init) != items.map(ObjectIdentifier.init) { reorder(out) }
        setNeedsLayout()
    }
    /// The name is above all of them.
    private func arrange() { arrangeSubviews([bar] + items + [label]) }

    /// Changes the order; what is in another place now moves there.
    private func reorder(_ new: [DockItem]) {
        func starts(_ list: [DockItem]) -> [ObjectIdentifier: Double] {
            var at = 0.0, out: [ObjectIdentifier: Double] = [:]
            for item in list { out[ObjectIdentifier(item)] = at; at += item.weight }
            return out
        }
        let common = new.filter { item in items.contains { $0 === item } }
        let old = items.filter { item in common.contains { $0 === item } }
        let (before, after) = (starts(old), starts(common))
        items = new
        arrange()
        guard !Theme.reducesMotion else { return }
        for item in common {
            let id = ObjectIdentifier(item), moved = (before[id]! - after[id]!) * size.value
            if abs(moved) > 0.5 {
                item.shift = Spring(item.shift.value + moved, response: 0.28, damping: 1)
                item.shift.target = 0
            }
        }
        setNeedsDisplay()
    }

    // MARK: Places

    private var length: Double { edge == .bottom ? bounds.width : bounds.height }
    private var isMirrored: Bool { edge == .bottom && Theme.isRightToLeft }

    /// The distances of a point along the edge and away from it.
    private func measure(_ p: Point) -> (along: Double, away: Double) {
        switch edge {
        case .bottom: (isMirrored ? bounds.width - p.x : p.x, bounds.height - p.y)
        case .left: (p.y, p.x)
        case .right: (p.y, bounds.width - p.x)
        }
    }
    private func rect(_ from: Double, _ to: Double, away near: Double, _ far: Double) -> Rect {
        switch edge {
        case .bottom: Rect(isMirrored ? bounds.width - to : from, bounds.height - far, to - from, far - near)
        case .left: Rect(near, from, far - near, to - from)
        case .right: Rect(bounds.width - far, from, far - near, to - from)
        }
    }
    private func item(at p: Double?) -> DockItem? {
        guard let p, let layoutNow, let i = layoutNow.index(at: p), items.indices.contains(i) else { return nil }
        return items[i]
    }

    /// Room for the largest icon and the name above it, or for a bounce.
    static func depth(_ settings: DockSettings) -> Double {
        let m = DockLayout.Metrics(size: settings.size)
        let tallest = max(settings.size * 1.72, settings.magnifies ? settings.magnifiedSize : 0)
        let name = settings.edge == .bottom ? DockLabel.height + 22 : 360
        return (m.base + tallest + name).rounded(.up)
    }

    private var isZooming: Bool { settings.magnifies && !Theme.reducesMotion && settings.magnifiedSize > wanted }
    private var lastWanted = 0.0, lastScale: Double?

    private func updateSizes() {
        let weight = items.filter { !$0.isLeaving }.reduce(0) { $0 + ($1.key == .divider ? DockLayout.divider : DockLayout.cell) }
        let zooms = settings.magnifies && !Theme.reducesMotion
        let fit = DockLayout.fit(weight: weight, size: settings.size, zoom: zooms ? settings.magnifiedSize : settings.size, length: length)
        (wanted, zoomed) = fit
        size.target = wanted
        if lastWanted == 0 || Theme.reducesMotion || isResizing { size = Spring(wanted, response: 0.28, damping: 1) }
        if wanted != lastWanted {
            lastWanted = wanted
            actions?.geometryChanged()
        }
        preparePictures()
    }
    private var isResizing: Bool { if case .divider = press { return true } else { return false } }

    /// A picture has a size that is right at rest, and enough for the zoom.
    private func preparePictures() {
        guard let scale = strip?.scale else { return }
        lastScale = scale
        var pixels = max(8, Int((wanted * scale).rounded()))
        // While it changes all the time, one size has to do.
        if isResizing { pixels = 256 }
        while Double(pixels) < zoomed * scale, pixels < 512 { pixels *= 2 }
        for item in items {
            let isSmall = item.minimized != nil
            item.prepare(pixels: isSmall ? max(8, Int((wanted * 0.42).rounded() * scale) * (zoomed > wanted ? 2 : 1)) : pixels)
        }
    }

    override func layout() { updateSizes(); place() }

    override func animate(by dt: Double) -> Bool {
        var moving = false
        size.advance(by: dt)
        if !size.isSettled { moving = true }
        zoom.target = isZooming && pointer != nil && chosen == nil && drag == nil && !isResizing ? 1 : 0
        zoom.advance(by: dt)
        if !zoom.isSettled { moving = true }
        for item in items where item.advance(by: dt) { moving = true }
        if strip?.scale != lastScale { updateSizes(); moving = true }
        let gone = items.filter { $0.isLeaving && $0.presence.value < 0.01 }
        if !gone.isEmpty {
            for item in gone { item.removeFromSuperview() }
            items.removeAll { item in gone.contains { $0 === item } }
            moving = true
        }
        if moving || needsPlacing { place() }
        return moving
    }
    private var needsPlacing = true

    /// Puts everything where it belongs in this frame.
    private func place() {
        needsPlacing = false
        guard let strip, bounds.width > 1 else { return }
        let at = zoom.value > 0.0005 ? pointer ?? lastPointer : nil
        let now = DockLayout(weights: items.map(\.weight), size: size.value, zoom: size.value + (zoomed - size.value) * min(1, zoom.value), pointer: at, length: length)
        layoutNow = now
        let m = now.metrics, scale = strip.scale
        func whole(_ v: Double) -> Double { (v * scale).rounded() / scale }
        let isStill = at == nil && size.isSettled
        // Its border stays on whole pixels, or it would flicker.
        let ends = (from: whole(now.bar.from), to: whole(now.bar.to))
        let thickness = whole(m.thickness)
        bar.cornerRadius = m.radius
        bar.frame = rect(ends.from, ends.to, away: m.margin, m.margin + thickness)
        var touchable = [rect(ends.from, ends.to, away: 0, m.margin + thickness)]
        for (i, item) in items.enumerated() {
            let cell = now.places[i + 1] - now.places[i], middle = (now.places[i] + now.places[i + 1]) / 2 + item.shift.value
            let side = item.key == .divider ? m.size : cell / DockLayout.cell
            var from = middle - side / 2
            if isStill, item.shift.isSettled, item.presence.isSettled { from = whole(from) }
            let base = isStill ? whole(m.base) : m.base
            let width = item.key == .divider ? cell : side
            let start = item.key == .divider ? middle - cell / 2 : from
            let frame = rect(start, start + width, away: base, base + side)
            item.place(frame, icon: item.key == .divider
                ? (edge == .bottom ? Rect(0, 0, width, side) : Rect(0, 0, side, width)) : Rect(0, 0, side, side), edge: edge, metrics: m)
            if side > m.size + 0.5, item.key != .divider {
                touchable.append(rect(now.places[i], now.places[i + 1], away: 0, base + side))
            }
        }
        strip.touchable = touchable
        placeLabel()
        if case .item(let item, _) = press { item.isPressed = isOver(item) && drag == nil }
    }

    private var lastPointer: Double?
    private func placeLabel() {
        let named: DockItem? = if let drag { drag.isOut ? nil : drag.item } else if let held { held }
            else { isFrozen || isResizing || isDropping ? nil : chosen ?? item(at: pointer) }
        guard let named, !named.title.isEmpty, named.key != .divider, !named.isLeaving, !named.isBouncing || Theme.reducesMotion else { label.isHidden = true; return }
        label.title = named.title
        let wanted = label.wanted, f = named.frame
        let scale = strip?.scale ?? 1, gap = 10.0
        func whole(_ v: Double) -> Double { (v * scale).rounded() / scale }
        var at: Point
        switch edge {
        case .bottom: at = Point(f.x + (f.width - wanted.width) / 2, min(f.y, bar.frame.y) - gap - wanted.height)
        case .left: at = Point(max(f.x + f.width, bar.frame.x + bar.frame.width) + gap, f.y + (f.height - wanted.height) / 2)
        case .right: at = Point(min(f.x, bar.frame.x) - gap - wanted.width, f.y + (f.height - wanted.height) / 2)
        }
        at.x = max(4, min(bounds.width - wanted.width - 4, at.x))
        at.y = max(4, min(bounds.height - wanted.height - 4, at.y))
        label.frame = Rect(whole(at.x), whole(at.y), wanted.width, wanted.height)
        label.isHidden = false
    }
    private func update() { needsPlacing = true; setNeedsLayoutSoon() }
    private func setNeedsLayoutSoon() { bar.setNeedsDisplay() }

    /// Tells the window server where the pictures of windows go.
    func placeWindows() {
        for item in items {
            guard let window = item.minimized else { continue }
            let p = item.presence.value
            guard p > 0.05 else { window.place(nil); continue }
            let r = item.thumbnail(in: item.icon)
            window.place(r.offsetBy(item.frame.x, item.frame.y))
        }
    }

    // MARK: Mouse

    private func follow(_ p: Point, isTouch: Bool = false) {
        isInside = true
        guard !isFrozen else { return }
        // A finger has no pointer to follow: the icons stay where they are under it.
        guard !isTouch else { return }
        let along = measure(p).along
        if chosen != nil, press == nil { choose(nil) }
        guard pointer != along else { return }
        (pointer, lastPointer) = (along, along)
        update()
    }
    override func mouseMoved(_ event: MouseEvent) { follow(event.location) }
    override func mouseExited() {
        isInside = false
        guard !isFrozen else { return }
        pointer = nil
        cancelPress()
        update()
    }

    private func isOver(_ item: DockItem) -> Bool { isInside && self.item(at: pointer) === item }
    private func cancelPress() {
        hold?.cancel()
        if case .item(let item, _) = press { item.isPressed = false }
        press = nil
    }

    override func mouseDown(_ event: MouseEvent) {
        follow(event.location, isTouch: event.isTouch)
        let at = event.isTouch ? measure(event.location).along : pointer
        guard !isFrozen, let item = item(at: at), !item.isLeaving else { return }
        if event.modifiers == .control { return openMenu(of: item) }
        if item.key == .divider {
            press = .divider(event.location, wanted)
            return
        }
        press = .item(item, event.location)
        item.isPressed = true
        hold?.cancel()
        hold = Application.shared.loop.schedule(after: 0.5) { [weak self, weak item] in
            guard let self, let item, case .item = press, drag == nil else { return }
            openMenu(of: item)
        }
        update()
    }

    override func mouseDragged(_ event: MouseEvent) {
        switch press {
        case .divider(let from, let before):
            let change = measure(event.location).away - measure(from).away
            actions?.resize(to: before + change)
            update()
        case .item(let item, let from):
            if drag != nil { return moveDrag(to: event.location) }
            let (dx, dy) = (event.location.x - from.x, event.location.y - from.y)
            if dx * dx + dy * dy > 25 { hold?.cancel(); beginDrag(item, at: event.location) }
        case nil: break
        }
    }

    override func mouseUp(_ event: MouseEvent) {
        hold?.cancel()
        let was = press
        if drag != nil { return endDrag() }
        cancelPress()
        let along = measure(event.location).along
        if !event.isTouch { pointer = along }
        if case .item(let item, _) = was, self.item(at: along) === item, measure(event.location).away <= metrics.base + zoomed + 8 {
            actions?.press(item, event.modifiers)
        }
        if case .divider = was { setNeedsLayout() }
        update()
    }

    override func menu(for event: MouseEvent) -> Menu? {
        follow(event.location, isTouch: event.isTouch)
        if let item = item(at: event.isTouch ? measure(event.location).along : pointer), !item.isLeaving { openMenu(of: item) }
        return nil
    }

    func openMenu(of item: DockItem, keys: Bool = false) {
        guard let actions, !isFrozen else { return }
        let menu = actions.menu(for: item)
        guard !menu.items.isEmpty else { return }
        cancelPress()
        hold(open: item) { close in menu.open(off: off(item), of: self, edge: edge, keys: keys, onClose: close) }
    }
    /// Keeps the zoom as it is while something belongs to an item.
    func hold(open item: DockItem, _ open: (_ close: @escaping () -> Void) -> Void) {
        isOpen = true
        item.isHighlighted = true
        open { [weak self, weak item] in
            guard let self else { return }
            isOpen = false
            item?.isHighlighted = item === chosen && chosen != nil
            if !isInside { pointer = nil }
            update()
        }
        update()
    }
    /// Where a menu of an item starts: the item, with a little room around.
    func off(_ item: DockItem) -> Rect { item.frame.insetBy(-8) }

    // MARK: Dragging

    var isDragging: Bool { drag != nil }

    /// The items that one may change places with.
    private func isMate(_ a: DockItem.Key, _ b: DockItem.Key) -> Bool {
        switch (a, b) { case (.app, .app), (.stack, .stack): true; default: false }
    }

    private func beginDrag(_ item: DockItem, at p: Point) {
        guard let strip, isMate(item.key, item.key) else { return cancelPress() }
        let side = max(item.frame.width, 24) * 1.08, room = 14.0
        let view = LooseView(item, side: side, room: room)
        guard let loose = LoosePicture(over: strip, size: Size(side + 2 * room, side + 2 * room), at: Point(p.x - side / 2 - room, p.y - side / 2 - room), content: view) else { return }
        item.isPressed = false
        item.isLifted = true
        drag = (item, loose, side + 2 * room, false, items)
        moveDrag(to: p)
    }

    private func moveDrag(to p: Point) {
        guard var now = drag else { return }
        now.loose.move(to: Point(p.x - now.size / 2, p.y - now.size / 2))
        let (along, away) = measure(p)
        let isOut = away > metrics.margin + metrics.thickness + max(40, wanted * 1.1)
        if isOut != now.isOut {
            now.isOut = isOut
            // Those that stay close the gap; a running app's icon would come back.
            now.item.presence.target = isOut ? 0.001 : 1
            (now.loose.content as? LooseView)?.leaves = isOut && (now.item.isKept || now.item.stack != nil)
        }
        drag = now
        (pointer, lastPointer) = (along, along)
        if !isOut, let layoutNow {
            let others = items.filter { $0 !== now.item }
            // Before the first mate whose middle lies beyond the pointer.
            var at: Int?, edge = layoutNow.rest[0], middles: [(Int, Double)] = []
            for (i, item) in items.enumerated() {
                let width = layoutNow.rest[i + 1] - layoutNow.rest[i]
                if item !== now.item { middles.append((middles.count, edge + width / 2)); edge += width }
            }
            let mates = middles.filter { isMate(others[$0.0].key, now.item.key) && !others[$0.0].isLeaving }
            // The mouse is in the middle of what it carries.
            at = mates.first { along - now.item.weight * size.value / 2 < $0.1 }?.0 ?? mates.last.map { $0.0 + 1 }
            if let at {
                var new = others
                new.insert(now.item, at: at)
                if !zip(new, items).allSatisfy({ $0 === $1 }) { reorder(new) }
            }
        }
        update()
    }

    private func endDrag() {
        guard let now = drag else { return }
        drag = nil
        press = nil
        now.item.isLifted = false
        if now.isOut, now.item.isKept || now.item.stack != nil {
            (now.loose.content as? LooseView)?.vanish { now.loose.close() }
            now.item.isKept = false
            if now.item.running.isEmpty { now.item.presence.target = 0 } else { now.item.presence.target = 1 }
            pointer = nil
            actions?.remove(now.item.key)
        } else {
            now.loose.close()
            now.item.presence.target = 1
            actions?.orderChanged(items.filter { !$0.isLeaving }.map(\.key), keeping: now.isOut ? nil : now.item.key)
        }
        update()
    }

    // MARK: Files

    private func setHeld(_ item: DockItem?) {
        guard held !== item else { return }
        held?.isHighlighted = false
        springs?.cancel()
        held = item
        item?.isHighlighted = true
        // Resting over an app brings its windows to the front, to drop there.
        if let item, case .app = item.key, !item.running.isEmpty {
            springs = Application.shared.loop.schedule(after: 1) { [weak self, weak item] in
                guard let self, let item, held === item else { return }
                item.running.first?.perform(.activate)
            }
        }
    }
    private var gap: DockItem? { items.first { $0.key == .gap } }
    private func removeGap() { gap?.presence.target = 0 }

    override func dropMoved(_ drop: Drop) -> Drop.Operation {
        guard drop.hasFiles, let actions else { return .none }
        isDropping = true
        let along = measure(drop.location).along
        pointer = nil
        defer { update() }
        guard let layoutNow, let i = layoutNow.index(at: max(layoutNow.places[0], min(along, layoutNow.places.last! - 0.01))) else { return .none }
        let item = items[i]
        if item.key == .gap { setHeld(nil); return .copy }
        // The middle of an icon is the icon; near its sides is a place between.
        let part = (along - layoutNow.places[i]) / max(1, layoutNow.places[i + 1] - layoutNow.places[i])
        let operation = actions.drop(on: item)
        if operation != .none, 0.2...0.8 ~= part || item.key == .trash {
            setHeld(item)
            removeGap()
            return operation
        }
        setHeld(nil)
        let at = part < 0.5 ? i : i + 1
        let before = at > 0 ? items[at - 1].key : nil, after = at < items.count ? items[at].key : nil
        func belongs(_ key: DockItem.Key?) -> Bool { if let key { isMate(key, key) } else { false } }
        guard belongs(before) || belongs(after) || before == .divider || after == .divider || after == .trash else { removeGap(); return .none }
        if let gap {
            gap.presence.target = 1
            var new = items.filter { $0 !== gap }
            let old = items.firstIndex { $0 === gap }!
            new.insert(gap, at: at > old ? at - 1 : at)
            reorder(new)
        } else {
            let new = DockItem(.gap, isNew: !Theme.reducesMotion)
            addSubview(new)
            var list = items
            list.insert(new, at: at)
            reorder(list)
        }
        return .copy
    }
    override func dropExited() {
        setHeld(nil)
        removeGap()
        isDropping = false
        update()
    }
    override func dropped(_ files: [String], _ drop: Drop) {
        guard let layoutNow, let actions else { return }
        let along = max(layoutNow.places[0], min(measure(drop.location).along, layoutNow.places.last! - 0.01))
        guard let i = layoutNow.index(at: along) else { return }
        let list = items, item = list[i]
        let part = (along - layoutNow.places[i]) / max(1, layoutNow.places[i + 1] - layoutNow.places[i])
        if item.key != .gap, actions.drop(on: item) != .none, 0.2...0.8 ~= part || item.key == .trash { return actions.dropped(files, on: item) }
        let at = list.firstIndex { $0.key == .gap } ?? i
        let divider = list.firstIndex { $0.key == .divider } ?? list.count
        let isApps = at <= divider
        let before = list[..<at].filter { isMate($0.key, isApps ? .app("") : .stack("")) && !$0.isLeaving }.count
        actions.dropped(files, before: before, among: isApps ? .app("") : .stack(""))
    }

    // MARK: Keyboard

    private var choices: [DockItem] { items.filter { !$0.isLeaving && $0.key != .divider && $0.key != .gap } }
    var hasChosen: Bool { chosen != nil }
    func choose(_ item: DockItem?) {
        chosen?.isHighlighted = false
        chosen = item
        item?.isHighlighted = true
        update()
    }
    func chooseFirst() { choose(choices.first) }

    func use(_ event: KeyEvent) {
        guard let chosen, let i = choices.firstIndex(where: { $0 === chosen }) else { return }
        let list = choices
        let (back, on): (Key, Key) = edge == .bottom ? (isMirrored ? (.right, .left) : (.left, .right)) : (.up, .down)
        let inward: Key = switch edge { case .bottom: .up; case .left: .right; case .right: .left }
        switch event.key {
        case back: choose(list[(i + list.count - 1) % list.count])
        case on: choose(list[(i + 1) % list.count])
        case .tab: choose(list[(i + (event.modifiers.contains(.shift) ? list.count - 1 : 1)) % list.count])
        case .home: choose(list.first)
        case .end: choose(list.last)
        case inward: openMenu(of: chosen, keys: true)
        case .returnKey, .space:
            actions?.leave()
            actions?.press(chosen, event.modifiers)
        case .escape: actions?.leave()
        default:
            guard !event.characters.isEmpty, event.modifiers.isSubset(of: .shift) else { return }
            let now = EventLoop.now
            typed = (now - typed.at < 1 ? typed.text + event.characters : event.characters, now)
            let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .anchored]
            if let found = list.first(where: { $0.title.range(of: typed.text, options: options) != nil }) { choose(found) }
        }
    }
}

/// What hangs on the mouse while an item is dragged.
private final class LooseView: View {
    private let item: DockItem, side: Double, room: Double
    private var fade = Spring(1, response: 0.22, damping: 1)
    private var done: (() -> Void)?
    private var text = CachedText()
    /// Letting go now removes it.
    var leaves = false { didSet { if leaves != oldValue { setNeedsDisplay() } } }
    init(_ item: DockItem, side: Double, room: Double) {
        (self.item, self.side, self.room) = (item, side, room)
        super.init()
        isAccessibilityHidden = true
    }
    func vanish(_ done: @escaping () -> Void) {
        self.done = done
        fade.target = 0
        setNeedsDisplay()
    }
    override func animate(by dt: Double) -> Bool {
        guard done != nil else { return false }
        fade.advance(by: dt)
        setNeedsDisplay()
        if fade.isSettled || Theme.reducesMotion {
            let done = done
            self.done = nil
            // Not while it is being drawn.
            Application.shared.loop.schedule(after: 0) { done?() }
            return false
        }
        return true
    }
    override func draw(_ canvas: Canvas) {
        let s = side * (0.5 + 0.5 * fade.value), at = room + (side - s) / 2
        canvas.faded(fade.value * 0.92) {
            item.drawPicture(canvas, in: Rect(at, at, s, s))
            guard leaves else { return }
            let pill = Rect((bounds.width - 62) / 2, 2, 62, 20)
            canvas.fill(pill, radius: 10, Color(0, 0, 0, 0.72))
            text.draw(tr("Remove"), in: pill, font: Font(size: 11, weight: 600), color: Color(1, 1, 1), alignment: .center, on: canvas)
        }
    }
}

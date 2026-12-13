import Foundation

/// A key with modifiers that does what a menu item does.
public struct Shortcut: Equatable, Sendable {
    public let key: Key, modifiers: Modifiers
    public init(_ key: Key, _ modifiers: Modifiers = .command) { self.key = key; self.modifiers = modifiers }
    public init(_ character: Character, _ modifiers: Modifiers = .command) { self.init(.character(character), modifiers) }

    /// As printed in menus, such as ⇧⌘S.
    public var description: String {
        var out = ""
        for (modifier, symbol) in [(Modifiers.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")] where modifiers.contains(modifier) {
            out += symbol
        }
        switch key {
        case .left: out += "←"
        case .right: out += "→"
        case .up: out += "↑"
        case .down: out += "↓"
        case .home: out += "↖"
        case .end: out += "↘"
        case .pageUp: out += "⇞"
        case .pageDown: out += "⇟"
        case .returnKey: out += "↩"
        case .tab: out += "⇥"
        case .escape: out += "⎋"
        case .space: out += "Space"
        case .deleteBackward: out += "⌫"
        case .deleteForward: out += "⌦"
        case .function(let n): out += "F\(n)"
        case .character(let c): out += c.uppercased()
        case .other: break
        }
        return out
    }
    func matches(_ event: KeyEvent) -> Bool { event.key == key && event.modifiers == modifiers }
}

public final class MenuItem {
    public enum State: Sendable { case off, on, mixed }
    public var title: String
    public var symbol: Symbol?
    /// Shown instead of a symbol.
    @_spi(Shell) public var image: Image?
    public var shortcut: Shortcut?
    public var isEnabled: Bool
    /// A check mark or dash before the title.
    public var state: State
    public var submenu: Menu?
    public var action: () -> Void
    /// Brings the item up to date each time its menu opens or a shortcut is looked for.
    public var update: ((MenuItem) -> Void)?
    /// What the system does for this item instead of `action`.
    var command: SystemCommand?
    /// Which of the standard menus this is the title of.
    var role: Role?
    enum Role { case app, file, edit, view, window, help }
    enum Kind { case item, separator, heading }
    private(set) var kind: Kind

    public init(_ title: String, symbol: Symbol? = nil, shortcut: Shortcut? = nil, isEnabled: Bool = true, state: State = .off,
                action: @escaping () -> Void) {
        (self.title, self.symbol, self.shortcut, self.isEnabled, self.state, self.action) = (title, symbol, shortcut, isEnabled, state, action)
        kind = .item
    }
    public init(_ title: String, symbol: Symbol? = nil, submenu: Menu) {
        (self.title, self.symbol, self.submenu) = (title, symbol, submenu)
        (shortcut, isEnabled, state, action, kind) = (nil, true, .off, {}, .item)
    }
    private init(_ kind: Kind, _ title: String) {
        (self.title, self.kind) = (title, kind)
        (symbol, shortcut, isEnabled, state, action) = (nil, nil, false, .off, {})
    }
    public static var separator: MenuItem { MenuItem(.separator, "") }
    /// A title for the items below it.
    public static func heading(_ title: String) -> MenuItem { MenuItem(.heading, title) }

    @_spi(Shell) public var isSeparator: Bool { kind == .separator }
    var canBeChosen: Bool { kind == .item && isEnabled }
}

/// A list of commands. It opens at the mouse, from a button, or beside another menu.
public final class Menu {
    public var items: [MenuItem]
    /// Runs before it opens, to bring the items up to date.
    public var willOpen: (Menu) -> Void = { _ in }
    public init(_ items: [MenuItem] = []) { self.items = items }

    /// Brings everything in it up to date.
    @_spi(Shell) public func refresh() {
        willOpen(self)
        for item in items { item.update?(item) }
    }

    /// Runs the item with this shortcut, here or in a submenu.
    public func perform(_ event: KeyEvent) -> Bool {
        guard let item = item(for: event) else { return false }
        item.action()
        return true
    }
    /// The item that a key would choose.
    func item(for event: KeyEvent) -> MenuItem? {
        refresh()
        for item in items {
            if let found = item.submenu?.item(for: event) { return found }
            if item.isEnabled, item.submenu == nil, item.shortcut?.matches(event) == true { return item }
        }
        return nil
    }

    /// What kinds of rows it has.
    var shape: [String] { items.map { "\($0.kind)\($0.submenu == nil ? "" : "+")" } }

    /// Takes over a newer version of the same menu, while it is open if need
    /// be. Returns false if it has other items than before.
    func update(from new: Menu) -> Bool {
        guard shape == new.shape else { return false }
        for (old, new) in zip(items, new.items) {
            (old.title, old.symbol, old.shortcut, old.isEnabled) = (new.title, new.symbol, new.shortcut, new.isEnabled)
            (old.state, old.action, old.command, old.update) = (new.state, new.action, new.command, new.update)
            if let submenu = old.submenu, let other = new.submenu {
                if !submenu.update(from: other) { submenu.items = other.items }
                submenu.willOpen = other.willOpen
            }
        }
        return true
    }

    /// The same for a menu that comes from elsewhere. One that has other items
    /// than before shows them when it opens again.
    @_spi(Shell) public func take(_ new: Menu) { if update(from: new) { MenuSession.current?.itemsChanged() } }

    /// Opens with its corner at a point of a view.
    public func open(at p: Point, in view: View) {
        let origin = view.convertToWindow(p)
        open(from: view, .at(Point(origin.x, origin.y)))
    }
    /// Opens below a view.
    public func open(below view: View, onClose: @escaping () -> Void = {}) {
        let origin = view.convertToWindow(Point(0, 0))
        open(from: view, .below(view.bounds.offsetBy(origin.x, origin.y)), minimumWidth: view.bounds.width, onClose: onClose)
    }
    /// Opens next to a part of a view at the edge of the screen. `keys` starts
    /// with the first item, for use with the keyboard.
    @_spi(Shell) public func open(off rect: Rect, of view: View, edge: ScreenEdge, keys: Bool = false, onClose: @escaping () -> Void = {}) {
        let origin = view.convertToWindow(Point(0, 0))
        open(from: view, .off(rect.offsetBy(origin.x, origin.y), edge), onClose: onClose)
        if keys { MenuSession.current?.highlightFirst() }
    }
    /// Opens right below a view in the menu bar.
    @_spi(Shell) public func open(hangingFrom view: View, keys: Bool = false, onClose: @escaping () -> Void = {}) {
        let origin = view.convertToWindow(Point(0, 0))
        open(from: view, .hanging(view.bounds.offsetBy(origin.x, origin.y)), onClose: onClose)
        if keys { MenuSession.current?.highlightFirst() }
    }
    /// Closes whatever menu is open.
    @_spi(Shell) public static func closeAll() { MenuSession.current?.close() }

    /// Opens over a view, so that an item's title lies on the view's own.
    func open(over view: View, item: Int, textAt x: Double, onClose: @escaping () -> Void) {
        let origin = view.convertToWindow(Point(0, 0)), r = view.bounds.offsetBy(origin.x, origin.y)
        refresh()
        let up = MenuPopup.top(of: item, in: self) + MenuPopup.rowHeight / 2 - r.height / 2
        let side = MenuPopup.textInset(self) - x
        open(from: view, .over(r, Point(Theme.isRightToLeft ? side : -side, -up)), minimumWidth: r.width + side, highlight: item, onClose: onClose)
    }

    private func open(from view: View, _ place: Popup.Place, minimumWidth: Double = 0, highlight: Int? = nil, onClose: @escaping () -> Void = {}) {
        MenuSession.current?.close()
        guard let host = view.host, !items.isEmpty || { refresh(); return !items.isEmpty }() else { return onClose() }
        MenuSession(self, host, place, minimumWidth: minimumWidth, highlight: highlight, onClose: onClose)
    }
}

/// Menus that are open, from the first one to its submenus.
final class MenuSession {
    private(set) static var current: MenuSession?

    private var levels: [MenuPopup] = []
    /// The menu bar it opened from, where the arrow keys go to the next menu.
    private(set) weak var bar: MenuBarView?
    private let onClose: () -> Void
    private let openedAt = EventLoop.now
    private var openedWhere: Point?
    private var isChoosing = false
    private var submenuTimer: EventLoop.Timer?
    private var typed = (text: "", time: 0.0)
    /// Where the mouse was before it left the item with the open submenu.
    private var lastMouse = Point(0, 0)

    @discardableResult
    init(_ menu: Menu, _ host: SurfaceHost, _ place: Popup.Place, minimumWidth: Double, highlight: Int?, bar: MenuBarView? = nil, onClose: @escaping () -> Void) {
        self.onClose = onClose
        self.bar = bar
        Self.current = self
        menu.refresh()
        let popup = MenuPopup(menu, parent: host, place: place, minimumWidth: minimumWidth, session: self)
        levels = [popup]
        if let highlight, menu.items.indices.contains(highlight), menu.items[highlight].canBeChosen { popup.highlighted = highlight }
    }

    func close() {
        guard Self.current === self else { return }
        Self.current = nil
        submenuTimer?.cancel()
        for level in levels.reversed() { level.close() }
        levels = []
        onClose()
    }
    func close(ifOn host: BaseHost) { if levels.first?.base === host { close() } }
    func highlightFirst() { levels.first?.move(1) }
    /// The items changed while they can be seen.
    func itemsChanged() {
        for (i, level) in levels.enumerated() {
            guard i > 0, level.shape != level.menu.shape else { level.itemsChanged(); continue }
            // A submenu with other items than before opens again.
            let parent = levels[i - 1], open = parent.openItem
            closeSubmenus(of: parent)
            parent.openItem = nil
            if parent.highlighted == open { openSubmenu(of: parent, highlightFirst: false) }
            return
        }
        if let (level, item, first) = awaited, levels.last === level, level.highlighted == item { openSubmenu(of: level, highlightFirst: first) }
    }
    /// A submenu that had nothing in it yet when it was to open.
    private var awaited: (level: MenuPopup, item: Int, highlightFirst: Bool)?

    func accessibilityFocus(in host: BaseHost) -> UInt64? {
        guard levels.first?.base === host else { return nil }
        return levels.last(where: { $0.highlighted != nil })?.highlightedID ?? levels.first?.listID
    }

    private func closeSubmenus(of level: MenuPopup) {
        submenuTimer?.cancel()
        guard let i = levels.firstIndex(where: { $0 === level }) else { return }
        for submenu in levels[(i + 1)...].reversed() { submenu.close() }
        levels.removeSubrange((i + 1)...)
    }

    private func openSubmenu(of level: MenuPopup, highlightFirst: Bool) {
        guard let i = level.highlighted, let submenu = level.menu.items[i].submenu, level.openItem != i else {
            if highlightFirst, let next = levels.last, next !== level, next.highlighted == nil { next.move(1) }
            return
        }
        closeSubmenus(of: level)
        submenu.refresh()
        guard !submenu.items.isEmpty else { awaited = (level, i, highlightFirst); return }
        awaited = nil
        let popup = MenuPopup(submenu, parent: level, place: .beside(level.rowFrame(i)), minimumWidth: 0, session: self)
        levels.append(popup)
        level.openItem = i
        if highlightFirst { popup.move(1) }
    }

    /// The mouse is over an item of a menu, or over none.
    func point(_ level: MenuPopup, at index: Int?, _ p: Point) {
        guard !isChoosing else { return }
        openedWhere = openedWhere ?? p
        defer { lastMouse = p }
        guard index != level.highlighted else { return }
        // On the way to an open submenu the mouse crosses other items. As long
        // as it heads there, they wait.
        if let i = levels.firstIndex(where: { $0 === level }), i + 1 < levels.count, level.openItem != nil, index != level.openItem {
            if heads(from: lastMouse, to: p, levels[i + 1]) {
                submenuTimer?.cancel()
                submenuTimer = Application.shared.loop.schedule(after: 0.25) { [weak self, weak level] in
                    guard let self, let level else { return }
                    select(level, level.item(at: lastMouse))
                }
                return
            }
        }
        select(level, index)
    }

    private func heads(from a: Point, to b: Point, _ submenu: MenuPopup) -> Bool {
        let atRight = submenu.position.x > 0
        let edge = atRight ? submenu.position.x : submenu.position.x + submenu.size.width
        guard atRight ? b.x > a.x : b.x < a.x, abs(edge - a.x) > 1 else { return false }
        // Where its path meets the submenu's near side.
        let y = a.y + (b.y - a.y) * (edge - a.x) / (b.x - a.x)
        return y > submenu.position.y - 20 && y < submenu.position.y + submenu.size.height + 20
    }

    private func select(_ level: MenuPopup, _ index: Int?) {
        submenuTimer?.cancel()
        if index == nil, level.openItem != nil { return }
        if level.openItem != nil, index != level.openItem { closeSubmenus(of: level); level.openItem = nil }
        level.highlighted = index.flatMap { level.menu.items[$0].canBeChosen ? $0 : nil }
        guard let i = level.highlighted, level.menu.items[i].submenu != nil else { return }
        submenuTimer = Application.shared.loop.schedule(after: 0.15) { [weak self, weak level] in
            if let self, let level { openSubmenu(of: level, highlightFirst: false) }
        }
    }

    /// The button came up over a menu.
    func release(_ level: MenuPopup, at index: Int?, _ p: Point) {
        // The click that opened the menu ends here too; it chooses nothing.
        let still = openedWhere.map { abs($0.x - p.x) < 4 && abs($0.y - p.y) < 4 } ?? true
        if still, bar == nil, EventLoop.now - openedAt < 0.35 { return }
        guard let index else { return }
        if level.menu.items[index].canBeChosen { level.highlighted = index; choose(level) }
    }

    private func choose(_ level: MenuPopup) {
        guard let i = level.highlighted, !isChoosing else { return }
        let item = level.menu.items[i]
        if item.submenu != nil { return openSubmenu(of: level, highlightFirst: false) }
        // A short blink shows which one was chosen.
        isChoosing = true
        let loop = Application.shared.loop
        level.highlighted = nil
        loop.schedule(after: 0.05) { [weak self, weak level] in
            level?.highlighted = i
            loop.schedule(after: 0.06) {
                guard let self, Self.current === self else { return }
                self.close()
                item.action()
            }
        }
    }
    /// Assistive software chose an item.
    func press(_ level: MenuPopup, _ index: Int) {
        guard level.menu.items[index].canBeChosen else { return }
        level.highlighted = index
        choose(level)
    }

    func keyDown(_ event: KeyEvent) {
        guard !isChoosing, let level = levels.last(where: { $0.highlighted != nil }) ?? levels.first else { return }
        let forward: Key = Theme.isRightToLeft ? .left : .right, back: Key = Theme.isRightToLeft ? .right : .left
        switch event.key {
        case .down: step(level, 1)
        case .up: step(level, -1)
        case .home, .pageUp: level.highlighted = nil; step(level, 1)
        case .end, .pageDown: level.highlighted = nil; step(level, -1)
        case forward:
            if let i = level.highlighted, level.menu.items[i].submenu != nil { return openSubmenu(of: level, highlightFirst: true) }
            bar?.move(1)
        case back:
            guard let i = levels.firstIndex(where: { $0 === level }), i > 0 else { bar?.move(-1); return }
            closeSubmenus(of: levels[i - 1])
            levels[i - 1].openItem = nil
        case .returnKey, .space:
            guard level.highlighted != nil else { return }
            if event.key == .space, !typed.text.isEmpty, EventLoop.now - typed.time < 1 { return type(" ", level) }
            if level.menu.items[level.highlighted!].submenu != nil { openSubmenu(of: level, highlightFirst: true) } else { choose(level) }
        case .escape: close()
        case .character(".") where event.modifiers == .command: close()
        case .tab: close()
        default:
            if event.modifiers.isSubset(of: .shift), !event.characters.isEmpty { type(event.characters, level) }
        }
    }

    private func step(_ level: MenuPopup, _ direction: Int) {
        closeSubmenus(of: level)
        level.openItem = nil
        level.move(direction)
    }

    /// Typing a few letters goes to the item that starts with them.
    private func type(_ characters: String, _ level: MenuPopup) {
        let now = EventLoop.now
        typed = (now - typed.time < 1 ? typed.text + characters : characters, now)
        let match = level.menu.items.firstIndex {
            $0.canBeChosen && $0.title.range(of: typed.text, options: [.anchored, .caseInsensitive, .diacriticInsensitive]) != nil
        }
        guard let match else { return }
        closeSubmenus(of: level)
        level.openItem = nil
        level.highlighted = match
        level.reveal(match)
    }
}

final class MenuPopup: Popup {
    static let rowHeight = 22.0, padding = 5.0
    private static let font = Font(size: 13)

    let menu: Menu
    private unowned let session: MenuSession
    private let background = MaterialView(.menu)
    /// The rows it was made with.
    let shape: [String]
    private let list: MenuList
    private let scroller: ScrollView
    private var autoscroll: EventLoop.Timer?
    private var lastPointer: Point?

    var highlighted: Int? {
        didSet {
            guard highlighted != oldValue else { return }
            for i in [oldValue, highlighted] { if let i { list.rows[i].setNeedsDisplay() } }
            base?.accessibilityNeedsUpdate()
        }
    }
    func itemsChanged() {
        if let i = highlighted, !menu.items[i].canBeChosen { highlighted = nil }
        for row in list.rows { row.setNeedsDisplay() }
        base?.accessibilityNeedsUpdate()
    }
    /// The item whose submenu is open.
    var openItem: Int?
    var listID: UInt64 { list.accessibilityID }
    var highlightedID: UInt64? { highlighted.map { list.rows[$0].accessibilityID } }
    override var cornerRadius: Double { 10 }

    init(_ menu: Menu, parent: SurfaceHost, place: Popup.Place, minimumWidth: Double, session: MenuSession) {
        self.menu = menu
        self.session = session
        shape = menu.shape
        list = MenuList(menu)
        scroller = ScrollView(list)
        var size = list.naturalSize()
        size.width = max(size.width, minimumWidth)
        super.init(parent: parent, size: size, place: place)
        list.popup = self
        root.addSubview(background)
        background.addSubview(scroller)
    }

    override func placeViews() {
        background.frame = Rect(size: size)
        scroller.frame = Rect(size: size)
        if let highlighted { reveal(highlighted) }
    }

    static func height(_ item: MenuItem) -> Double { item.kind == .separator ? 11 : rowHeight }
    /// Where an item starts, from the menu's top.
    static func top(of index: Int, in menu: Menu) -> Double { padding + menu.items.prefix(index).reduce(0) { $0 + height($1) } }
    static func textInset(_ menu: Menu) -> Double {
        let hasState = menu.items.contains { $0.state != .off }, hasSymbol = menu.items.contains { $0.symbol != nil || $0.image != nil }
        return padding + 10 + (hasState ? 16 : 0) + (hasSymbol ? 22 : 0)
    }

    func rowFrame(_ i: Int) -> Rect {
        let r = list.rows[i], origin = r.convertToWindow(Point(0, 0))
        return Rect(0, origin.y, size.width, r.bounds.height)
    }
    func item(at p: Point) -> Int? {
        guard Rect(size: size).contains(p) else { return nil }
        let y = p.y + scroller.offset.y
        return list.rows.firstIndex { $0.frame.y <= y && y < $0.frame.y + $0.frame.height }
    }
    func reveal(_ i: Int) { list.rows[i].scrollToVisible(list.rows[i].bounds.insetBy(0, -Self.padding)) }

    /// To the next item that can be chosen, going round at the ends.
    func move(_ direction: Int) {
        let n = menu.items.count
        var i = highlighted ?? (direction > 0 ? -1 : n)
        for _ in 0..<n {
            i = (i + direction + n) % n
            if menu.items[i].canBeChosen { highlighted = i; return reveal(i) }
        }
    }

    // MARK: Input

    override func keyDown(_ event: KeyEvent) { session.keyDown(event) }
    override func dismissed() { session.close() }

    override func pointerMoved(to p: Point, _ modifiers: Modifiers) {
        super.pointerMoved(to: p, modifiers)
        // A menu that opens under a resting mouse, or scrolls beneath it by
        // keys, keeps what was highlighted.
        let moved = lastPointer.map { $0 != p } ?? false
        if moved || lastPointer == nil && highlighted == nil { session.point(self, at: item(at: p), p) }
        lastPointer = p
        scrollNearEdges(p)
    }
    override func pointerLeft() {
        super.pointerLeft()
        lastPointer = nil
        autoscroll?.cancel()
        autoscroll = nil
        if openItem == nil { highlighted = nil }
    }
    override func pointerButton(pressed isDown: Bool, at p: Point, _ modifiers: Modifiers, clickCount: Int) {
        if !isDown { session.release(self, at: item(at: p), p) }
    }
    override func contextClick(at p: Point, _ modifiers: Modifiers) {}

    private func scrollNearEdges(_ p: Point) {
        let direction = p.y < 18 ? -1.0 : p.y > size.height - 18 ? 1 : 0
        autoscroll?.cancel()
        autoscroll = nil
        guard direction != 0, list.naturalSize().height > size.height else { return }
        autoscroll = Application.shared.loop.schedule(after: 0.1, every: 1.0 / 60) { [weak self] in
            guard let self else { return }
            scroller.scroll(to: Point(0, scroller.offset.y + direction * 5), animated: false)
            if let lastPointer { session.point(self, at: item(at: lastPointer), lastPointer) }
        }
    }

    // MARK: Items

    fileprivate final class MenuList: View {
        let rows: [Row]
        weak var popup: MenuPopup?
        private let size: Size
        init(_ menu: Menu) {
            rows = menu.items.indices.map { Row(menu, $0) }
            let widest = menu.items.map { item -> Double in
                guard item.kind != .separator else { return 0 }
                var width = TextLayout(item.title, font: Row.font(item), color: Color(0, 0, 0)).width + 14
                if let shortcut = item.shortcut { width += 28 + TextLayout(shortcut.description, font: MenuPopup.font, color: Color(0, 0, 0)).width }
                if item.submenu != nil { width += 26 }
                return width
            }.max() ?? 0
            size = Size(max(80, MenuPopup.textInset(menu) + widest + MenuPopup.padding).rounded(.up),
                        MenuPopup.top(of: menu.items.count, in: menu) + MenuPopup.padding)
            super.init()
            for row in rows { addSubview(row) }
        }
        override func naturalSize(forWidth width: Double? = nil) -> Size { size }
        override func layout() {
            var y = MenuPopup.padding
            for row in rows {
                let height = MenuPopup.height(row.item)
                row.frame = Rect(0, y, bounds.width, height)
                y += height
            }
        }
        override var accessibility: Accessibility? { Accessibility(.menu) }
    }

    fileprivate final class Row: View {
        let item: MenuItem
        private let menu: Menu, index: Int
        private var title = CachedText(), keys = CachedText()
        init(_ menu: Menu, _ index: Int) { self.menu = menu; self.index = index; item = menu.items[index] }
        private var popup: MenuPopup? { host as? MenuPopup }

        static func font(_ item: MenuItem) -> Font { item.kind == .heading ? Font(size: 11, weight: 600) : MenuPopup.font }

        override func draw(_ canvas: Canvas) {
            let edge = MenuPopup.padding, rtl = Theme.isRightToLeft
            if item.kind == .separator {
                return canvas.fill(Rect(edge + 10, (bounds.height / 2).rounded(.down), bounds.width - 2 * edge - 20, 1), theme.text.opacity(0.12))
            }
            let isOn = popup?.highlighted == index && item.canBeChosen
            if isOn { canvas.fill(bounds.insetBy(edge, 0), radius: 5, theme.accent) }
            let color = isOn ? theme.onAccent : item.kind == .heading ? theme.secondaryText : item.isEnabled ? theme.text : theme.disabledText
            // Laid out from the side where reading starts.
            func place(_ x: Double, _ width: Double) -> Rect { Rect(rtl ? bounds.width - x - width : x, 0, width, bounds.height) }
            var x = edge + 8
            if menu.items.contains(where: { $0.state != .off }) {
                if item.state != .off { canvas.draw(item.state == .on ? .check : .dash, in: place(x - 2, 14), size: 15, weight: 1.6, color) }
                x += 16
            }
            if menu.items.contains(where: { $0.symbol != nil || $0.image != nil }) {
                if let image = item.image {
                    let side = 16.0, r = place(x + 1, side), fit = side / Double(max(image.width, image.height, 1))
                    let (w, h) = (Double(image.width) * fit, Double(image.height) * fit)
                    canvas.draw(image, in: Rect(r.x + (side - w) / 2, (bounds.height - h) / 2, w, h))
                } else if let symbol = item.symbol { canvas.draw(symbol, in: place(x, 18), size: 17, weight: 1.2, color) }
                x += 22
            }
            let left = item.kind == .heading ? edge + 10 : MenuPopup.textInset(menu)
            title.draw(item.title, in: place(left, bounds.width - left - edge - 8), font: Self.font(item), color: color, on: canvas)
            if item.submenu != nil {
                canvas.draw(.forward, in: place(bounds.width - edge - 18, 12), size: 13, weight: 1.6, color)
            } else if let shortcut = item.shortcut {
                keys.draw(shortcut.description, in: place(bounds.width - edge - 110, 100), font: MenuPopup.font,
                          color: isOn ? color : color.opacity(0.5), alignment: .trailing, on: canvas)
            }
        }

        override var accessibility: Accessibility? {
            if item.kind == .separator { return nil }
            if item.kind == .heading { return Accessibility(.label, value: item.title) }
            var element = Accessibility(.menuItem, label: item.title)
            element.isEnabled = item.isEnabled
            element.actions = [.press]
            element.shortcut = item.shortcut?.description
            if menu.items.contains(where: { $0.state != .off }) { element.toggle = item.state == .on ? .on : item.state == .off ? .off : .mixed }
            if item.submenu != nil { (element.opensMenu, element.isExpanded) = (true, popup?.openItem == index) }
            let choices = menu.items.filter { $0.kind == .item }
            element.position = choices.firstIndex { $0 === item }.map { ($0, choices.count) }.map(Accessibility.Position.init)
            return element
        }
        override func accessibilityPress() { if let popup { popup.session.press(popup, index) } }
        override var accessibilityFocus: UInt64 { accessibilityID }
    }
}

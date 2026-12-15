import Foundation
@_spi(Shell) @_spi(Compat) import LarkspurKit

public protocol NSMenuDelegate: AnyObject {
    func menuNeedsUpdate(_ menu: NSMenu)
    func menuWillOpen(_ menu: NSMenu)
    func menuDidClose(_ menu: NSMenu)
    func numberOfItems(in menu: NSMenu) -> Int
    func menu(_ menu: NSMenu, update item: NSMenuItem, at index: Int, shouldCancel: Bool) -> Bool
    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?)
    func menuHasKeyEquivalent(_ menu: NSMenu, for event: NSEvent, target: AutoreleasingUnsafeMutablePointer<AnyObject?>, action: UnsafeMutablePointer<Selector?>) -> Bool
}
extension NSMenuDelegate {
    public func menuNeedsUpdate(_ menu: NSMenu) {}
    public func menuWillOpen(_ menu: NSMenu) {}
    public func menuDidClose(_ menu: NSMenu) {}
    /// -1: the delegate does not fill the menu itself.
    public func numberOfItems(in menu: NSMenu) -> Int { -1 }
    public func menu(_ menu: NSMenu, update item: NSMenuItem, at index: Int, shouldCancel: Bool) -> Bool { true }
    public func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {}
    public func menuHasKeyEquivalent(_ menu: NSMenu, for event: NSEvent, target: AutoreleasingUnsafeMutablePointer<AnyObject?>, action: UnsafeMutablePointer<Selector?>) -> Bool { false }
}

public protocol NSMenuItemValidation: AnyObject {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool
}

open class NSMenu: NSObject, NSCopying, NSCoding, NSUserInterfaceItemIdentification, @unchecked Sendable {
    public enum PresentationStyle: Int, Sendable { case regular, palette }
    public enum SelectionMode: Int, Sendable { case automatic, selectOne, selectAny }
    public struct Properties: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let title = Properties(rawValue: 1), attributedTitle = Properties(rawValue: 2), keyEquivalent = Properties(rawValue: 4), enabled = Properties(rawValue: 32) }
    public static let didChangeItemNotification = Notification.Name("NSMenuDidChangeItemNotification")
    public static let didAddItemNotification = Notification.Name("NSMenuDidAddItemNotification")
    public static let didRemoveItemNotification = Notification.Name("NSMenuDidRemoveItemNotification")
    public static let didSendActionNotification = Notification.Name("NSMenuDidSendActionNotification")
    public static let willSendActionNotification = Notification.Name("NSMenuWillSendActionNotification")
    public static let didBeginTrackingNotification = Notification.Name("NSMenuDidBeginTrackingNotification")
    public static let didEndTrackingNotification = Notification.Name("NSMenuDidEndTrackingNotification")

    open var title: String { didSet { changed() } }
    open var identifier: NSUserInterfaceItemIdentifier?
    public private(set) var items: [NSMenuItem] = []
    open weak var delegate: NSMenuDelegate?
    open weak var supermenu: NSMenu?
    open var autoenablesItems = true
    open var font: NSFont?
    open var minimumWidth: CGFloat = 0
    open var showsStateColumn = true
    open var allowsContextMenuPlugIns = false
    open var userInterfaceLayoutDirection = NSUserInterfaceLayoutDirection.leftToRight
    open var presentationStyle = PresentationStyle.regular
    open var selectionMode = SelectionMode.automatic
    open var highlightedItem: NSMenuItem? { nil }
    open var size: NSSize { NSSize(width: 200, height: CGFloat(items.count) * 22 + 10) }
    open var propertiesToUpdate: Properties { [] }
    open var menuBarHeight: CGFloat { 30 }

    public init(title: String) { self.title = title; super.init() }
    public convenience override init() { self.init(title: "") }
    public required init?(coder: NSCoder) { title = ""; super.init() }
    public func encode(with coder: NSCoder) {}
    public func copy(with zone: NSZone? = nil) -> Any {
        let m = NSMenu(title: title)
        for i in items { m.addItem(i.copy() as! NSMenuItem) }
        m.delegate = delegate
        m.autoenablesItems = autoenablesItems
        return m
    }

    open var numberOfItems: Int { items.count }
    open func addItem(_ item: NSMenuItem) { insertItem(item, at: items.count) }
    @discardableResult open func addItem(withTitle title: String, action: Selector?, keyEquivalent: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent); addItem(item); return item
    }
    open func insertItem(_ item: NSMenuItem, at index: Int) {
        if let old = item.menu, old !== self { old.removeItem(item) }
        item.menu = self
        items.insert(item, at: min(max(0, index), items.count))
        changed()
    }
    @discardableResult open func insertItem(withTitle title: String, action: Selector?, keyEquivalent: String, at index: Int) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent); insertItem(item, at: index); return item
    }
    open func removeItem(_ item: NSMenuItem) { let i = index(of: item); if i >= 0 { removeItem(at: i) } }
    open func removeItem(at index: Int) { guard items.indices.contains(index) else { return }; items[index].menu = nil; items.remove(at: index); changed() }
    open func removeAllItems() { for i in items { i.menu = nil }; items = []; changed() }
    open func item(at index: Int) -> NSMenuItem? { items.indices.contains(index) ? items[index] : nil }
    open func item(withTitle title: String) -> NSMenuItem? { items.first { $0.title == title } }
    open func item(withTag tag: Int) -> NSMenuItem? { items.first { $0.tag == tag } }
    open func index(of item: NSMenuItem) -> Int { items.firstIndex { $0 === item } ?? -1 }
    open func indexOfItem(withTitle title: String) -> Int { items.firstIndex { $0.title == title } ?? -1 }
    open func indexOfItem(withTag tag: Int) -> Int { items.firstIndex { $0.tag == tag } ?? -1 }
    open func indexOfItem(withRepresentedObject o: Any?) -> Int { items.firstIndex { ($0.representedObject as AnyObject?) === (o as AnyObject?) } ?? -1 }
    open func indexOfItem(withTarget target: Any?, andAction action: Selector?) -> Int {
        items.firstIndex { ($0.target as AnyObject?) === (target as AnyObject?) && $0.action == action } ?? -1
    }
    open func indexOfItem(withSubmenu submenu: NSMenu?) -> Int { items.firstIndex { $0.submenu === submenu } ?? -1 }
    open func setSubmenu(_ menu: NSMenu?, for item: NSMenuItem) { item.submenu = menu }
    open func itemChanged(_ item: NSMenuItem) { changed() }
    open func cancelTracking() { LarkspurKit.Menu.closeAll() }
    open func cancelTrackingWithoutAnimation() { cancelTracking() }
    open func performActionForItem(at index: Int) { item(at: index)?.perform() }

    /// Tells Larkspur's menu bar when the main menu changes.
    func changed() {
        var top: NSMenu = self
        while let s = top.supermenu { top = s }
        if top === NSApp?.mainMenu { NSApp.mainMenuChanged() }
    }

    /// Brings items up to date: the delegate's, and enabled as their targets allow.
    open func update() {
        delegate?.menuNeedsUpdate(self)
        if let d = delegate {
            let n = d.numberOfItems(in: self)
            if n >= 0 {
                while items.count < n { addItem(NSMenuItem(title: "", action: nil, keyEquivalent: "")) }
                while items.count > n { removeItem(at: items.count - 1) }
                for (i, item) in items.enumerated() { if !d.menu(self, update: item, at: i, shouldCancel: false) { break } }
            }
        }
        guard autoenablesItems else { return }
        for item in items where item.submenu == nil { item.isEnabled = item.validate() }
    }

    open func performKeyEquivalent(with event: NSEvent) -> Bool {
        for item in items {
            if let sub = item.submenu { if sub.performKeyEquivalent(with: event) { return true }; continue }
            guard item.matches(event) else { continue }
            update()
            guard item.isEnabled, !item.isHidden else { return false }
            item.perform()
            return true
        }
        return false
    }

    /// The menu as Larkspur shows it.
    func kit(_ role: ((NSMenuItem) -> Bool)? = nil) -> LarkspurKit.Menu {
        let m = LarkspurKit.Menu([])
        m.willOpen = { [weak self] kitMenu in
            guard let self else { return }
            self.delegate?.menuWillOpen(self)
            self.update()
            kitMenu.items = self.kitItems(role)
        }
        m.items = kitItems(role)
        return m
    }
    func kitItems(_ skip: ((NSMenuItem) -> Bool)? = nil) -> [MenuItem] {
        var out: [MenuItem] = []
        for item in items where !item.isHidden && !(skip?(item) ?? false) {
            if item.isSeparatorItem {
                if let last = out.last, !last.isSeparator { out.append(.separator) }
                continue
            }
            if item.isSectionHeader { out.append(.heading(item.title)); continue }
            out.append(item.kit())
        }
        while out.last?.isSeparator == true { out.removeLast() }
        while out.first?.isSeparator == true { out.removeFirst() }
        return out
    }

    // MARK: Showing a menu

    open class func popUpContextMenu(_ menu: NSMenu, with event: NSEvent, for view: NSView) {
        popUpContextMenu(menu, with: event, for: view, with: nil)
    }
    open class func popUpContextMenu(_ menu: NSMenu, with event: NSEvent, for view: NSView, with font: NSFont?) {
        let p = view.convert(event.locationInWindow, from: nil)
        _ = menu.popUp(positioning: nil, at: p, in: view)
    }
    /// Shows the menu and waits until it closes, as AppKit does. True if an item was chosen.
    @discardableResult open func popUp(positioning item: NSMenuItem?, at location: NSPoint, in view: NSView?) -> Bool {
        update()
        delegate?.menuWillOpen(self)
        let kitMenu = kit()
        var chosen = false
        for i in kitMenu.items { let a = i.action; i.action = { chosen = true; a() } }
        let host: View
        if let view { host = view.host } else if let w = NSApp.keyWindow?.contentView { host = w.host } else { return false }
        let p = view?.pointToHost(location) ?? Point(Double(location.x), Double(location.y))
        kitMenu.open(at: p, in: host)
        NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: self)
        kitApp.run(until: { !LarkspurKit.Menu.isOpen })
        NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: self)
        delegate?.menuDidClose(self)
        return chosen
    }
    open class func setMenuBarVisible(_ visible: Bool) {}
    open class func menuBarVisible() -> Bool { true }
}

open class NSMenuItem: NSObject, NSCopying, NSCoding, NSValidatedUserInterfaceItem, NSUserInterfaceItemIdentification, @unchecked Sendable {
    open var title: String { didSet { menu?.changed() } }
    open var attributedTitle: NSAttributedString?
    open var subtitle: String?
    open var action: Selector?
    open weak var target: AnyObject?
    open var tag = 0
    open var keyEquivalent: String { didSet { menu?.changed() } }
    open var keyEquivalentModifierMask: NSEvent.ModifierFlags = .command { didSet { menu?.changed() } }
    open var isEnabled = true
    open var isHidden = false { didSet { menu?.changed() } }
    open var isHiddenOrHasHiddenAncestor: Bool { isHidden }
    open var state = NSControl.StateValue.off
    open var image: NSImage?
    open var onStateImage: NSImage?, offStateImage: NSImage?, mixedStateImage: NSImage?
    open var representedObject: Any?
    open var toolTip: String?
    open var indentationLevel = 0
    open var isAlternate = false
    open var allowsKeyEquivalentWhenHidden = false
    open var allowsAutomaticKeyEquivalentLocalization = true
    open var view: NSView?
    open var identifier: NSUserInterfaceItemIdentifier?
    open var isHighlighted: Bool { false }
    public internal(set) var isSeparatorItem = false
    public private(set) var isSectionHeader = false
    open weak var menu: NSMenu?
    open var submenu: NSMenu? {
        didSet { submenu?.supermenu = menu; if let submenu, submenu.title.isEmpty { submenu.title = title }; menu?.changed() }
    }
    open var hasSubmenu: Bool { submenu != nil }
    open weak var parent: NSMenuItem? { menu?.supermenu?.items.first { $0.submenu === menu } }
    open var userKeyEquivalent: String { "" }
    open var badge: Any?

    public init(title: String, action: Selector?, keyEquivalent: String) {
        (self.title, self.action, self.keyEquivalent) = (title, action, keyEquivalent)
        super.init()
    }
    public convenience override init() { self.init(title: "", action: nil, keyEquivalent: "") }
    public required init?(coder: NSCoder) { (title, keyEquivalent) = ("", ""); super.init() }
    public func encode(with coder: NSCoder) {}
    open class func separator() -> NSMenuItem { let i = NSMenuItem(); i.isSeparatorItem = true; return i }
    open class func sectionHeader(title: String) -> NSMenuItem { let i = NSMenuItem(title: title, action: nil, keyEquivalent: ""); i.isSeparatorItem = false; i.isSectionHeader = true; return i }
    open class var usesUserKeyEquivalents: Bool { get { false } set {} }
    public func copy(with zone: NSZone? = nil) -> Any {
        let c = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        (c.target, c.tag, c.keyEquivalentModifierMask, c.isEnabled, c.isHidden, c.state, c.image, c.representedObject) =
            (target, tag, keyEquivalentModifierMask, isEnabled, isHidden, state, image, representedObject)
        c.isSeparatorItem = isSeparatorItem
        c.submenu = submenu?.copy() as? NSMenu
        return c
    }

    /// Whether its target would take it now, as AppKit's automatic enabling decides.
    func validate() -> Bool {
        guard let action else { return submenu != nil || view != nil ? true : false }
        guard let target = NSApp.target(forAction: action, to: target, from: self) else { return false }
        if let v = target as? NSMenuItemValidation { return v.validateMenuItem(self) }
        if let v = target as? NSUserInterfaceValidations { return v.validateUserInterfaceItem(self) }
        return true
    }
    func perform() {
        guard let action else { return }
        NotificationCenter.default.post(name: NSMenu.willSendActionNotification, object: menu, userInfo: ["MenuItem": self])
        NSApp.sendAction(action, to: target, from: self)
        NotificationCenter.default.post(name: NSMenu.didSendActionNotification, object: menu, userInfo: ["MenuItem": self])
    }

    /// The key that runs it, as Larkspur's menus spell keys.
    var shortcut: Shortcut? {
        guard let first = keyEquivalent.first else { return nil }
        var mods = keyEquivalentModifierMask.kit
        let key: Key
        switch first.unicodeScalars.first!.value {
        case 0x0D, 0x03: key = .returnKey
        case 0x09: key = .tab
        case 0x1B: key = .escape
        case 0x08, 0x7F: key = .deleteBackward
        case 0xF728: key = .deleteForward
        case 0xF700: key = .up
        case 0xF701: key = .down
        case 0xF702: key = .left
        case 0xF703: key = .right
        case 0xF729: key = .home
        case 0xF72B: key = .end
        case 0xF72C: key = .pageUp
        case 0xF72D: key = .pageDown
        case 0x20: key = .space
        case 0xF704...0xF70F: key = .function(Int(first.unicodeScalars.first!.value) - 0xF703)
        default:
            let lower = Character(first.lowercased())
            if first.isUppercase { mods.insert(.shift) }
            key = .character(lower)
        }
        return Shortcut(key, mods)
    }
    func matches(_ event: NSEvent) -> Bool {
        guard let s = shortcut, let k = event.kitKey else {
            guard !keyEquivalent.isEmpty, let chars = event.charactersIgnoringModifiers else { return false }
            let wanted = keyEquivalentModifierMask.intersection([.command, .option, .control, .shift])
            var have = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if keyEquivalent.first?.isUppercase == true { have.remove(.shift) }
            return chars.lowercased() == keyEquivalent.lowercased() && have == wanted.subtracting(keyEquivalent.first?.isUppercase == true ? .shift : [])
        }
        return s.key == k.key && s.modifiers == k.modifiers
    }

    /// The item as Larkspur's menus have it; it asks AppKit again each time it is shown.
    func kit() -> MenuItem {
        let item: MenuItem
        if let submenu {
            item = MenuItem(title, submenu: submenu.kit())
            item.isEnabled = isEnabled
        } else {
            item = MenuItem(title, shortcut: shortcut, isEnabled: isEnabled, state: state == .on ? .on : state == .mixed ? .mixed : .off) { [weak self] in self?.perform() }
            item.update = { [weak self] kit in
                guard let self else { return }
                if self.menu?.autoenablesItems ?? true { self.isEnabled = self.validate() }
                kit.isEnabled = self.isEnabled
                kit.title = self.title
                kit.state = self.state == .on ? .on : self.state == .mixed ? .mixed : .off
            }
        }
        if let image, case .symbol(let s) = image.content { item.symbol = s }
        return item
    }
}

/// What a menu or control's item is, to the code that validates it.
extension NSMenuItem {
    public var isOn: Bool { state == .on }
}

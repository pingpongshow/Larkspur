import Foundation
@_spi(Shell) @_spi(Compat) import LarkspurKit

// MARK: Toolbars

public protocol NSToolbarDelegate: AnyObject {
    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem?
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier]
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier]
    func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier]
    func toolbarWillAddItem(_ n: Notification)
    func toolbarDidRemoveItem(_ n: Notification)
}
extension NSToolbarDelegate {
    public func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? { nil }
    public func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [] }
    public func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { toolbarDefaultItemIdentifiers(toolbar) }
    public func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [] }
    public func toolbarWillAddItem(_ n: Notification) {}
    public func toolbarDidRemoveItem(_ n: Notification) {}
}

open class NSToolbarItem: NSObject, NSValidatedUserInterfaceItem, @unchecked Sendable {
    public struct Identifier: RawRepresentable, Hashable, Sendable, ExpressibleByStringLiteral {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public init(_ rawValue: String) { self.rawValue = rawValue }
        public init(stringLiteral v: String) { rawValue = v }
        public static let space = Identifier("NSToolbarSpaceItem"), flexibleSpace = Identifier("NSToolbarFlexibleSpaceItem"), separator = Identifier("NSToolbarSeparatorItem")
        public static let showColors = Identifier("NSToolbarShowColorsItem"), showFonts = Identifier("NSToolbarShowFontsItem"), print = Identifier("NSToolbarPrintItem")
        public static let toggleSidebar = Identifier("NSToolbarToggleSidebarItem"), sidebarTrackingSeparator = Identifier("NSToolbarSidebarTrackingSeparatorItem"), cloudSharing = Identifier("NSToolbarCloudSharingItem")
        public static let inspectorTrackingSeparator = Identifier("NSToolbarInspectorTrackingSeparatorItem"), toggleInspector = Identifier("NSToolbarToggleInspectorItem")
    }
    public struct VisibilityPriority: RawRepresentable, Hashable, Sendable { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }
        public static let standard = VisibilityPriority(rawValue: 0), low = VisibilityPriority(rawValue: -1000), high = VisibilityPriority(rawValue: 1000), user = VisibilityPriority(rawValue: 2000) }
    public let itemIdentifier: Identifier
    open weak var toolbar: NSToolbar?
    open var label = "" { didSet { toolbar?.changed() } }
    open var paletteLabel = ""
    open var toolTip: String?
    open var tag = 0
    open var target: AnyObject?
    open var action: Selector?
    open var isEnabled = true { didSet { (made as? Control)?.isEnabled = isEnabled } }
    open var image: NSImage? { didSet { toolbar?.changed() } }
    open var title = "" { didSet { toolbar?.changed() } }
    open var isBordered = true
    open var isNavigational = false
    open var view: NSView? { didSet { toolbar?.changed() } }
    open var minSize = NSSize.zero, maxSize = NSSize.zero
    open var visibilityPriority = VisibilityPriority.standard
    open var autovalidates = true
    open var allowsDuplicatesInToolbar = false
    open var menuFormRepresentation: NSMenuItem?
    open var isHidden = false { didSet { toolbar?.changed() } }
    open var possibleLabels: Set<String> = []
    open var style = 0
    weak var made: View?
    public init(itemIdentifier: Identifier) { self.itemIdentifier = itemIdentifier }
    open func validate() {
        guard autovalidates, let action else { return }
        let t = NSApp.target(forAction: action, to: target, from: self)
        var ok = t != nil
        if ok, let v = t as? NSToolbarItemValidation { ok = v.validateToolbarItem(self) }
        else if ok, let v = t as? NSUserInterfaceValidations { ok = v.validateUserInterfaceItem(self) }
        isEnabled = ok
    }
    /// Larkspur's view for it: the app's own view, or a toolbar button.
    func kitView(in window: NSWindow?) -> View? {
        switch itemIdentifier {
        case .space, .flexibleSpace, .separator, .sidebarTrackingSeparator, .inspectorTrackingSeparator: return nil
        default: break
        }
        if let view {
            let holder = EmbeddedViews(view)
            if view.frame.size == .zero { let s = view.fittingSize; view.setFrameSize(NSSize(width: max(minSize.width, s.width, 32), height: max(28, s.height))) }
            made = holder
            return holder
        }
        let symbol: Symbol = image.flatMap { if case .symbol(let s) = $0.content { return s }; return nil } ?? Self.symbol(for: itemIdentifier)
        let b = ToolbarButton(symbol, label.isEmpty ? title : label) { [weak self] in
            guard let self, let action else { return }
            NSApp.sendAction(action, to: target, from: self)
        }
        if let image, symbol == .more, case .symbol = image.content {} else if let image, image.content.isPicture {
            b.picture = { canvas, rect, color in NSImage.drawKit(image, in: canvas, rect: rect, tint: color) }
        }
        b.isEnabled = isEnabled
        made = b
        return b
    }
    static func symbol(for id: Identifier) -> Symbol {
        switch id {
        case .toggleSidebar: .sidebar
        case .print: .document
        default: .more
        }
    }
}
public protocol NSToolbarItemValidation: AnyObject { func validateToolbarItem(_ item: NSToolbarItem) -> Bool }
open class NSToolbarItemGroup: NSToolbarItem, @unchecked Sendable {
    open var subitems: [NSToolbarItem] = []
    open var selectedIndex = -1
}
open class NSSearchToolbarItem: NSToolbarItem, @unchecked Sendable {
    open var searchField = NSSearchField(frame: NSRect(x: 0, y: 0, width: 180, height: 22)) { didSet { view = searchField } }
    public override init(itemIdentifier: Identifier) { super.init(itemIdentifier: itemIdentifier); view = searchField }
}
open class NSTrackingSeparatorToolbarItem: NSToolbarItem, @unchecked Sendable {}

/// The window's toolbar: items lead from the left until a flexible space, then trail.
open class NSToolbar: NSObject, @unchecked Sendable {
    public typealias Identifier = String
    public enum DisplayMode: UInt, Sendable { case `default`, iconAndLabel, iconOnly, labelOnly }
    public enum SizeMode: UInt, Sendable { case `default`, regular, small }
    public let identifier: Identifier
    open weak var delegate: NSToolbarDelegate? { didSet { changed() } }
    open var isVisible = true { didSet { window?.toolbarChanged() } }
    open var displayMode = DisplayMode.default
    open var sizeMode = SizeMode.default
    open var allowsUserCustomization = false
    open var autosavesConfiguration = false
    open var showsBaselineSeparator = true
    open var allowsExtensionItems = false
    open var centeredItemIdentifiers: Set<NSToolbarItem.Identifier> = []
    open var selectedItemIdentifier: NSToolbarItem.Identifier?
    weak var window: NSWindow?
    private var itemsStore: [NSToolbarItem]?
    /// Items that a nib defined, which come before the delegate's.
    private var nibItems: [NSToolbarItem] = []
    func setItemsFromNib(_ items: [NSToolbarItem]) {
        nibItems = items
        for i in items { i.toolbar = self }
        itemsStore = nil
        changed()
    }
    open var items: [NSToolbarItem] {
        if let itemsStore { return itemsStore }
        let ids = delegate?.toolbarDefaultItemIdentifiers(self) ?? nibItems.map(\.itemIdentifier)
        let made = ids.compactMap { id -> NSToolbarItem? in
            if let fromNib = nibItems.first(where: { $0.itemIdentifier == id }) { return fromNib }
            if [.space, .flexibleSpace, .separator, .sidebarTrackingSeparator, .inspectorTrackingSeparator].contains(id) { return NSToolbarItem(itemIdentifier: id) }
            let item = delegate?.toolbar(self, itemForItemIdentifier: id, willBeInsertedIntoToolbar: true) ?? standardItem(id)
            item?.toolbar = self
            return item
        }
        itemsStore = made
        return made
    }
    open var visibleItems: [NSToolbarItem]? { items.filter { !$0.isHidden } }
    public init(identifier: Identifier) { self.identifier = identifier }
    public convenience override init() { self.init(identifier: "") }
    private func standardItem(_ id: NSToolbarItem.Identifier) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: id)
        switch id {
        case .toggleSidebar: item.label = "Sidebar"; item.action = Selector("toggleSidebar:")
        case .print: item.label = "Print"; item.action = Selector("print:")
        case .showColors: item.label = "Colors"; item.action = Selector("orderFrontColorPanel:")
        case .showFonts: item.label = "Fonts"; item.action = Selector("orderFrontFontPanel:")
        default: return nil
        }
        return item
    }
    open func insertItem(withItemIdentifier id: NSToolbarItem.Identifier, at i: Int) {
        var list = items
        guard let item = delegate?.toolbar(self, itemForItemIdentifier: id, willBeInsertedIntoToolbar: true) ?? standardItem(id) ?? ([.space, .flexibleSpace].contains(id) ? NSToolbarItem(itemIdentifier: id) : nil) else { return }
        item.toolbar = self
        list.insert(item, at: min(i, list.count))
        itemsStore = list
        changed()
    }
    open func removeItem(at i: Int) { var list = items; list.remove(at: i); itemsStore = list; changed() }
    open func validateVisibleItems() { for i in items { i.validate() } }
    open func runCustomizationPalette(_ sender: Any?) {}
    open var customizationPaletteIsRunning: Bool { false }
    func changed() { window?.toolbarChanged() }
    /// Larkspur's toolbar for the items.
    func kitToolbar() -> Toolbar {
        var leading: [View] = [], trailing: [View] = []
        var center: View?
        var afterFlexible = false
        for item in items where !item.isHidden {
            if item.itemIdentifier == .flexibleSpace { afterFlexible = true; continue }
            guard let v = item.kitView(in: window) else { continue }
            if centeredItemIdentifiers.contains(item.itemIdentifier) { center = v; continue }
            if afterFlexible { trailing.append(v) } else { leading.append(v) }
        }
        validateVisibleItems()
        let bar = Toolbar(leading: leading, trailing: trailing, center: center, search: nil)
        bar.showsTitle = displayMode != .iconOnly || window?.titleVisibility != .hidden
        return bar
    }
}

extension NSWindow {
    func toolbarChanged() { if kitWindow != nil, !isEmbedded { rebuild() } }
}

// MARK: Popovers

public protocol NSPopoverDelegate: AnyObject {
    func popoverShouldClose(_ popover: NSPopover) -> Bool
    func popoverWillShow(_ n: Notification)
    func popoverDidShow(_ n: Notification)
    func popoverWillClose(_ n: Notification)
    func popoverDidClose(_ n: Notification)
}
extension NSPopoverDelegate {
    public func popoverShouldClose(_ popover: NSPopover) -> Bool { true }
    public func popoverWillShow(_ n: Notification) {}
    public func popoverDidShow(_ n: Notification) {}
    public func popoverWillClose(_ n: Notification) {}
    public func popoverDidClose(_ n: Notification) {}
}

/// A panel beside part of a view, through Larkspur's popovers.
open class NSPopover: NSResponder {
    public enum Behavior: Int, Sendable { case applicationDefined, transient, semitransient }
    public static let willShowNotification = Notification.Name("NSPopoverWillShowNotification")
    public static let didShowNotification = Notification.Name("NSPopoverDidShowNotification")
    public static let willCloseNotification = Notification.Name("NSPopoverWillCloseNotification")
    public static let didCloseNotification = Notification.Name("NSPopoverDidCloseNotification")
    open var contentViewController: NSViewController?
    open var contentSize = NSSize.zero
    open var behavior = Behavior.applicationDefined
    open var animates = true
    open var appearance: NSAppearance?
    open weak var delegate: NSPopoverDelegate?
    open var positioningRect = NSRect.zero
    open var isDetached: Bool { false }
    open var hasFullSizeContent = false
    public private(set) var isShown = false
    private var kit: Popover?
    private var holder: EmbeddedViews?
    open func show(relativeTo rect: NSRect, of view: NSView, preferredEdge: NSRectEdge) {
        guard let vc = contentViewController else { return }
        if isShown { close() }
        let content = vc.view
        let size = contentSize != .zero ? contentSize : vc.preferredContentSize != .zero ? vc.preferredContentSize : content.frame.size
        content.setFrameSize(size)
        vc.popover = self
        post(NSPopover.willShowNotification, delegate?.popoverWillShow)
        // Beside something not in a window of the app (an item in the menu bar, whose button
        // the shell shows), no popup can hang from it: it opens as a small panel instead.
        if view.window?.isVisible != true { showAsPanel(vc, size: size); return }
        vc.viewWillAppear()
        let h = EmbeddedViews(content)
        holder = h
        h.holder.contentViewController = nil
        let r = view.rectToHost(rect.isEmpty ? view.bounds : rect)
        let p = Popover(h, width: Double(size.width), beside: r, of: view.host, preferredEdge == .minY || preferredEdge == .maxY ? .below : .next)
        p.onClose = { [weak self] in self?.closed() }
        kit = p
        isShown = true
        p.start(in: content.kitFocusTarget)
        vc.viewDidAppear()
        post(NSPopover.didShowNotification, delegate?.popoverDidShow)
    }
    private var panel: NSPanel?
    private var panelWatch: [NSObjectProtocol] = []
    private func showAsPanel(_ vc: NSViewController, size: NSSize) {
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: true)
        p.title = vc.title ?? NSApplication.shared.appName
        p.isReleasedWhenClosed = false
        p.contentViewController = vc
        panel = p
        isShown = true
        let center = NotificationCenter.default
        panelWatch = [center.addObserver(forName: NSWindow.willCloseNotification, object: p, queue: nil) { [weak self] _ in self?.closed() }]
        // A transient popover goes when the app's attention moves elsewhere.
        if behavior != .applicationDefined {
            panelWatch.append(center.addObserver(forName: NSWindow.didResignKeyNotification, object: p, queue: nil) { [weak self] _ in self?.close() })
        }
        vc.viewWillAppear()
        p.makeKeyAndOrderFront(nil)
        vc.viewDidAppear()
        post(NSPopover.didShowNotification, delegate?.popoverDidShow)
    }
    open func performClose(_ sender: Any?) { if delegate?.popoverShouldClose(self) ?? true { close() } }
    open func close() { if let panel { panel.close() } else { kit?.close() } }
    private func closed() {
        guard isShown else { return }
        if let p = panel {
            panel = nil
            panelWatch.forEach(NotificationCenter.default.removeObserver)
            panelWatch = []
            p.contentViewController = nil
        }
        post(NSPopover.willCloseNotification, delegate?.popoverWillClose)
        contentViewController?.viewWillDisappear()
        isShown = false
        kit = nil
        holder = nil
        contentViewController?.viewDidDisappear()
        post(NSPopover.didCloseNotification, delegate?.popoverDidClose)
    }
    private func post(_ name: Notification.Name, _ call: ((Notification) -> Void)?) {
        let n = Notification(name: name, object: self)
        call?(n)
        NotificationCenter.default.post(n)
    }
}

// MARK: The status bar

/// Items beside the clock. Larkspur shows them through the tray interface Linux apps
/// use (StatusNotifierItem); see StatusItems.swift.
open class NSStatusBar: NSObject, @unchecked Sendable {
    public static let system = NSStatusBar()
    open var thickness: CGFloat { 24 }
    open var isVertical: Bool { false }
    public private(set) var items: [NSStatusItem] = []
    open func statusItem(withLength length: CGFloat) -> NSStatusItem {
        let item = NSStatusItem(length: length)
        items.append(item)
        item.publish()
        return item
    }
    open func removeStatusItem(_ item: NSStatusItem) { items.removeAll { $0 === item }; item.unpublish() }
}
open class NSStatusBarButton: NSButton, @unchecked Sendable {
    weak var item: NSStatusItem?
    open override var title: String { didSet { item?.changed() } }
    open override var image: NSImage? { didSet { item?.changed() } }
    open var appearsDisabled = false
}
open class NSStatusItem: NSObject, @unchecked Sendable {
    public static let variableLength: CGFloat = -1, squareLength: CGFloat = -2
    public struct Behavior: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let removalAllowed = Behavior(rawValue: 2), terminationOnRemoval = Behavior(rawValue: 4) }
    open var length: CGFloat
    open var menu: NSMenu? { didSet { changed() } }
    public let button: NSStatusBarButton?
    open var isVisible = true { didSet { changed() } }
    open var behavior: Behavior = []
    open var autosaveName: String?
    open var statusBar: NSStatusBar? { .system }
    var tray: StatusNotifier?
    init(length: CGFloat) {
        self.length = length
        let b = NSStatusBarButton(frame: NSRect(x: 0, y: 0, width: 22, height: 22))
        b.title = ""
        b.isBordered = false
        button = b
        super.init()
        b.item = self
    }
    func publish() { tray = StatusNotifier(self) }
    func unpublish() { tray?.close(); tray = nil }
    func changed() { tray?.update() }
    /// A click on the item: its menu, or its button's action.
    func activated() {
        if let menu { NSApp.showStatusMenu(menu) }
        else if let b = button, let action = b.action { b.sendAction(action, to: b.target) }
    }
}

import Foundation
@_spi(Shell) @_spi(Compat) import LarkspurKit

/// Fills a Larkspur window's content and holds the NSWindow's content view.
final class WindowRoot: View {
    unowned(unsafe) let owner: NSWindow
    init(_ owner: NSWindow) { self.owner = owner; super.init() }
    override func layout() {
        if let superview {
            let top = Double(owner.tabBarHeight)
            frame = Rect(0, top, superview.bounds.width, max(0, superview.bounds.height - top))
            if let bar = owner.tabGroup?.bar, bar.superview === superview { bar.frame = Rect(0, 0, superview.bounds.width, top) }
        }
        owner.rootResized(to: NSSize(width: frame.width, height: frame.height))
    }
    override var acceptsFocus: Bool { true }
    override func keyDown(_ e: KeyEvent) -> Bool {
        guard let focused = base?.focusedView else { return owner.dispatchKey(e, down: true) }
        var near: View? = focused
        while let v = near, !(v is ViewHost), v !== self { near = v.superview }
        guard near === self || near == nil else { return false }
        return owner.dispatchKey(e, down: true)
    }
    override func windowActivityChanged() { owner.activityChanged() }
    override func draw(_ canvas: Canvas) {
        if let bg = owner.backgroundColor, owner.drawsBackground { canvas.fill(bounds, bg.kit) }
    }
}

public protocol NSWindowDelegate: AnyObject {
    func windowShouldClose(_ sender: NSWindow) -> Bool
    func windowWillClose(_ notification: Notification)
    func windowDidBecomeKey(_ notification: Notification)
    func windowDidResignKey(_ notification: Notification)
    func windowDidBecomeMain(_ notification: Notification)
    func windowDidResignMain(_ notification: Notification)
    func windowDidResize(_ notification: Notification)
    func windowWillStartLiveResize(_ notification: Notification)
    func windowDidEndLiveResize(_ notification: Notification)
    func windowDidMove(_ notification: Notification)
    func windowDidMiniaturize(_ notification: Notification)
    func windowDidDeminiaturize(_ notification: Notification)
    func windowWillEnterFullScreen(_ notification: Notification)
    func windowDidEnterFullScreen(_ notification: Notification)
    func windowWillExitFullScreen(_ notification: Notification)
    func windowDidExitFullScreen(_ notification: Notification)
    func windowDidChangeOcclusionState(_ notification: Notification)
    func windowDidUpdate(_ notification: Notification)
    func windowDidChangeScreen(_ notification: Notification)
    func windowDidChangeBackingProperties(_ notification: Notification)
    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize
    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager?
    func windowWillReturnFieldEditor(_ sender: NSWindow, to client: Any?) -> Any?
    func windowWillUseStandardFrame(_ window: NSWindow, defaultFrame: NSRect) -> NSRect
    func windowShouldZoom(_ window: NSWindow, toFrame: NSRect) -> Bool
    func windowWillBeginSheet(_ notification: Notification)
    func windowDidEndSheet(_ notification: Notification)
    func window(_ window: NSWindow, willPositionSheet sheet: NSWindow, using rect: NSRect) -> NSRect
}
extension NSWindowDelegate {
    public func windowShouldClose(_ sender: NSWindow) -> Bool { true }
    public func windowWillClose(_ notification: Notification) {}
    public func windowDidBecomeKey(_ notification: Notification) {}
    public func windowDidResignKey(_ notification: Notification) {}
    public func windowDidBecomeMain(_ notification: Notification) {}
    public func windowDidResignMain(_ notification: Notification) {}
    public func windowDidResize(_ notification: Notification) {}
    public func windowWillStartLiveResize(_ notification: Notification) {}
    public func windowDidEndLiveResize(_ notification: Notification) {}
    public func windowDidMove(_ notification: Notification) {}
    public func windowDidMiniaturize(_ notification: Notification) {}
    public func windowDidDeminiaturize(_ notification: Notification) {}
    public func windowWillEnterFullScreen(_ notification: Notification) {}
    public func windowDidEnterFullScreen(_ notification: Notification) {}
    public func windowWillExitFullScreen(_ notification: Notification) {}
    public func windowDidExitFullScreen(_ notification: Notification) {}
    public func windowDidChangeOcclusionState(_ notification: Notification) {}
    public func windowDidUpdate(_ notification: Notification) {}
    public func windowDidChangeScreen(_ notification: Notification) {}
    public func windowDidChangeBackingProperties(_ notification: Notification) {}
    public func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize { frameSize }
    public func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? { nil }
    public func windowWillReturnFieldEditor(_ sender: NSWindow, to client: Any?) -> Any? { nil }
    public func windowWillUseStandardFrame(_ window: NSWindow, defaultFrame: NSRect) -> NSRect { defaultFrame }
    public func windowShouldZoom(_ window: NSWindow, toFrame: NSRect) -> Bool { true }
    public func windowWillBeginSheet(_ notification: Notification) {}
    public func windowDidEndSheet(_ notification: Notification) {}
    public func window(_ window: NSWindow, willPositionSheet sheet: NSWindow, using rect: NSRect) -> NSRect { rect }
}

open class NSWindow: NSResponder, NSAppearanceCustomization, NSUserInterfaceItemIdentification, NSUserInterfaceValidations {
    public struct StyleMask: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let borderless: StyleMask = [], titled = StyleMask(rawValue: 1), closable = StyleMask(rawValue: 2), miniaturizable = StyleMask(rawValue: 4)
        public static let resizable = StyleMask(rawValue: 8), texturedBackground = StyleMask(rawValue: 1 << 8), unifiedTitleAndToolbar = StyleMask(rawValue: 1 << 12)
        public static let fullScreen = StyleMask(rawValue: 1 << 14), fullSizeContentView = StyleMask(rawValue: 1 << 15), utilityWindow = StyleMask(rawValue: 1 << 4)
        public static let docModalWindow = StyleMask(rawValue: 1 << 6), nonactivatingPanel = StyleMask(rawValue: 1 << 7), hudWindow = StyleMask(rawValue: 1 << 13)
    }
    public enum BackingStoreType: UInt, Sendable { case retained, nonretained, buffered }
    public enum OrderingMode: Int, Sendable { case below = -1, out = 0, above = 1 }
    public struct Level: RawRepresentable, Hashable, Comparable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public init(_ v: Int) { rawValue = v }
        public static let normal = Level(0), floating = Level(3), submenu = Level(3), tornOffMenu = Level(3), modalPanel = Level(8)
        public static let mainMenu = Level(24), statusBar = Level(25), popUpMenu = Level(101), screenSaver = Level(1000)
        public static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
    }
    public struct CollectionBehavior: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let canJoinAllSpaces = CollectionBehavior(rawValue: 1), moveToActiveSpace = CollectionBehavior(rawValue: 2), managed = CollectionBehavior(rawValue: 4)
        public static let transient = CollectionBehavior(rawValue: 8), stationary = CollectionBehavior(rawValue: 16), participatesInCycle = CollectionBehavior(rawValue: 32)
        public static let ignoresCycle = CollectionBehavior(rawValue: 64), fullScreenPrimary = CollectionBehavior(rawValue: 128), fullScreenAuxiliary = CollectionBehavior(rawValue: 256)
        public static let fullScreenNone = CollectionBehavior(rawValue: 512)
    }
    public enum TitleVisibility: Int, Sendable { case visible, hidden }
    public enum ToolbarStyle: Int, Sendable { case automatic, expanded, preference, unified, unifiedCompact }
    public enum TabbingMode: Int, Sendable { case automatic, preferred, disallowed }
    public enum TitlebarSeparatorStyle: Int, Sendable { case automatic, none, line, shadow }
    public enum ButtonType: UInt, Sendable { case closeButton, miniaturizeButton, zoomButton, toolbarButton, documentIconButton, documentVersionsButton }
    public enum AnimationBehavior: Int, Sendable { case `default`, none, documentWindow, utilityWindow, alertPanel }
    public enum SelectionDirection: UInt, Sendable { case directSelection, selectingNext, selectingPrevious }
    public enum OcclusionState {}
    public typealias PersistableFrameDescriptor = String
    public typealias FrameAutosaveName = String
    public typealias TabbingIdentifier = String

    public static let didBecomeKeyNotification = Notification.Name("NSWindowDidBecomeKeyNotification")
    public static let didResignKeyNotification = Notification.Name("NSWindowDidResignKeyNotification")
    public static let didBecomeMainNotification = Notification.Name("NSWindowDidBecomeMainNotification")
    public static let didResignMainNotification = Notification.Name("NSWindowDidResignMainNotification")
    public static let willCloseNotification = Notification.Name("NSWindowWillCloseNotification")
    public static let didResizeNotification = Notification.Name("NSWindowDidResizeNotification")
    public static let didMoveNotification = Notification.Name("NSWindowDidMoveNotification")
    public static let didMiniaturizeNotification = Notification.Name("NSWindowDidMiniaturizeNotification")
    public static let didDeminiaturizeNotification = Notification.Name("NSWindowDidDeminiaturizeNotification")
    public static let didEnterFullScreenNotification = Notification.Name("NSWindowDidEnterFullScreenNotification")
    public static let didExitFullScreenNotification = Notification.Name("NSWindowDidExitFullScreenNotification")
    public static let willEnterFullScreenNotification = Notification.Name("NSWindowWillEnterFullScreenNotification")
    public static let willExitFullScreenNotification = Notification.Name("NSWindowWillExitFullScreenNotification")
    public static let didChangeOcclusionStateNotification = Notification.Name("NSWindowDidChangeOcclusionStateNotification")
    public static let didUpdateNotification = Notification.Name("NSWindowDidUpdateNotification")
    public static let didChangeScreenNotification = Notification.Name("NSWindowDidChangeScreenNotification")
    public static let didChangeBackingPropertiesNotification = Notification.Name("NSWindowDidChangeBackingPropertiesNotification")
    public static let willBeginSheetNotification = Notification.Name("NSWindowWillBeginSheetNotification")
    public static let didEndSheetNotification = Notification.Name("NSWindowDidEndSheetNotification")

    open var identifier: NSUserInterfaceItemIdentifier?
    open weak var delegate: NSWindowDelegate?
    open var styleMask: StyleMask { didSet { if styleMask != oldValue, kit != nil { rebuild() } } }
    lazy var root = WindowRoot(self)
    /// The Larkspur window, while the window is on screen.
    private(set) var kit: Window?
    /// Holds views shown inside Larkspur's own windows, such as an alert's accessory view.
    var isEmbedded = false
    /// The Larkspur window the views are in.
    var kitWindow: Window? { kit ?? (isEmbedded ? root.base as? Window : nil) }
    private var focusHost: BaseHost? { kit ?? (isEmbedded ? root.base : nil) }
    private var _frame: NSRect
    public private(set) var windowNumber: Int
    nonisolated(unsafe) static var lastNumber = 0

    public init(contentRect: NSRect, styleMask: StyleMask, backing: BackingStoreType, defer flag: Bool) {
        Startup.once()
        self.styleMask = styleMask
        NSWindow.lastNumber += 1
        windowNumber = NSWindow.lastNumber
        _frame = NSRect(origin: contentRect.origin, size: NSSize(width: contentRect.width, height: contentRect.height + NSWindow.titleHeight(styleMask)))
        super.init()
        contentView = NSView(frame: NSRect(origin: .zero, size: contentRect.size))
        NSApplication.shared.register(self)
    }
    public convenience init(contentRect: NSRect, styleMask: StyleMask, backing: BackingStoreType, defer flag: Bool, screen: NSScreen?) {
        self.init(contentRect: contentRect, styleMask: styleMask, backing: backing, defer: flag)
    }
    public convenience init(contentViewController vc: NSViewController) {
        let size = vc.preferredContentSize != .zero ? vc.preferredContentSize : vc.view.frame.size
        self.init(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        contentViewController = vc
        if let t = vc.title { title = t }
    }
    public convenience override init() { self.init(contentRect: NSRect(x: 0, y: 0, width: 480, height: 270), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false) }
    public required init?(coder: NSCoder) {
        styleMask = [.titled, .closable, .miniaturizable, .resizable]
        NSWindow.lastNumber += 1
        windowNumber = NSWindow.lastNumber
        _frame = NSRect(x: 0, y: 0, width: 480, height: 298)
        super.init(coder: coder)
        contentView = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 270))
        NSApplication.shared.register(self)
    }
    static func titleHeight(_ mask: StyleMask) -> CGFloat {
        mask.contains(.titled) && !mask.contains(.fullSizeContentView) ? CGFloat(Theme.titleBarHeight) : 0
    }
    /// The title bar and, while the window is one of several tabs, the tab bar under it.
    var titleHeight: CGFloat { (kit.map { CGFloat($0.isFullHeight ? 0 : $0.titleBarHeight) } ?? NSWindow.titleHeight(styleMask)) + tabBarHeight }
    /// What the Larkspur window holds: the content and the tab bar.
    var kitContentSize: Size { Size(Double(contentRectSize.width), Double(contentRectSize.height + tabBarHeight)) }

    // MARK: Content

    open var contentView: NSView? {
        didSet {
            guard contentView !== oldValue else { return }
            if let old = oldValue { old.propagateWillMove(toWindow: nil); old.host.removeFromSuperview(); old.nextResponder = nil; old.propagateDidMove(toWindow: nil) }
            if let v = contentView {
                v.removeFromSuperview()
                v.propagateWillMove(toWindow: self)
                v.frame = NSRect(origin: .zero, size: contentRectSize)
                v.autoresizingMask = [.width, .height]
                root.addSubview(v.host)
                v.syncHostFrame()
                v.nextResponder = self
                v.propagateDidMove(toWindow: self)
            }
            layoutChanged()
        }
    }
    open var contentViewController: NSViewController? {
        didSet {
            guard contentViewController !== oldValue else { return }
            oldValue?.viewWillDisappearIfLoaded()
            if let vc = contentViewController {
                let view = vc.view
                let size = vc.preferredContentSize != .zero ? vc.preferredContentSize : view.frame.size
                if size.width > 0, size.height > 0, kit == nil { setContentSize(size) }
                contentView = view
                vc.windowAttached(self)
                if let t = vc.title, !t.isEmpty, title.isEmpty || title == "Window" { title = t }
            }
            oldValue?.viewDidDisappearIfLoaded()
        }
    }
    open var windowController: NSWindowController?
    var contentRectSize: NSSize { NSSize(width: _frame.width, height: max(0, _frame.height - titleHeight)) }
    open var contentLayoutRect: NSRect { NSRect(origin: .zero, size: contentRectSize) }
    public private(set) lazy var contentLayoutGuide: Any? = contentView?.safeAreaLayoutGuide

    open var title = "" { didSet { kit?.title = title.isEmpty ? NSApplication.shared.appName : title; tabGroup?.refresh() } }
    open var subtitle = ""
    open var representedURL: URL? { didSet { kit?.document = (representedURL, isDocumentEdited) } }
    open var representedFilename: String { get { representedURL?.path ?? "" } set { representedURL = newValue.isEmpty ? nil : URL(fileURLWithPath: newValue) } }
    open func setTitleWithRepresentedFilename(_ path: String) { representedFilename = path; title = (path as NSString).lastPathComponent }
    open var isDocumentEdited = false { didSet { kit?.document = (representedURL, isDocumentEdited) } }
    open var miniwindowTitle: String { title }
    open var titleVisibility = TitleVisibility.visible
    open var titlebarAppearsTransparent = false { didSet { kit?.hasClearTitleBar = titlebarAppearsTransparent } }
    open var titlebarSeparatorStyle = TitlebarSeparatorStyle.automatic
    open var toolbarStyle = ToolbarStyle.automatic
    open var toolbar: NSToolbar? { didSet { toolbar?.window = self; if kit != nil { rebuild() } } }
    open func toggleToolbarShown(_ sender: Any?) { toolbar?.isVisible.toggle() }
    open func runToolbarCustomizationPalette(_ sender: Any?) {}
    open var showsToolbarButton = false
    open var titlebarAccessoryViewControllers: [NSTitlebarAccessoryViewController] = []
    open func addTitlebarAccessoryViewController(_ vc: NSTitlebarAccessoryViewController) { titlebarAccessoryViewControllers.append(vc) }
    open func removeTitlebarAccessoryViewController(at i: Int) { titlebarAccessoryViewControllers.remove(at: i) }
    open func standardWindowButton(_ b: ButtonType) -> NSButton? { nil }
    open class func standardWindowButton(_ b: ButtonType, for mask: StyleMask) -> NSButton? { nil }
    open var backgroundColor: NSColor? = .windowBackgroundColor { didSet { root.setNeedsDisplay() } }
    var drawsBackground = true
    open var isOpaque = true
    open var hasShadow = true
    open func invalidateShadow() {}
    open var alphaValue: CGFloat = 1 { didSet { root.opacity = Double(alphaValue) } }
    open var level = Level.normal
    open var collectionBehavior: CollectionBehavior = []
    open var animationBehavior = AnimationBehavior.default
    open var isMovableByWindowBackground = false
    open var isMovable = true
    open var isRestorable = false
    open var restorationClass: AnyClass?
    open var isExcludedFromWindowsMenu = false
    open var hidesOnDeactivate = false
    open var canHide = true
    open var worksWhenModal: Bool { false }
    open var preventsApplicationTerminationWhenModal = true
    open var ignoresMouseEvents = false
    open var acceptsMouseMovedEvents = false
    open var allowsToolTipsWhenApplicationIsInactive = false
    open var isReleasedWhenClosed = true
    open var displaysWhenScreenProfileChanges = false
    open var allowsConcurrentViewDrawing = true
    open var sharingType = 1
    open var tabbingMode = TabbingMode.automatic
    open var tabbingIdentifier: TabbingIdentifier = ""
    open class var allowsAutomaticWindowTabbing: Bool { get { tabbingAllowed } set { tabbingAllowed = newValue } }
    nonisolated(unsafe) static var tabbingAllowed = true
    open class var userTabbingPreference: UserTabbingPreference { .inFullScreen }
    public enum UserTabbingPreference: Int, Sendable { case manual, always, inFullScreen }
    open var appearance: NSAppearance? { didSet { contentView?.appearanceChanged() } }
    open var effectiveAppearance: NSAppearance { appearance ?? NSApp?.effectiveAppearance ?? NSAppearance.current }
    open var appearanceSource: Any?
    open var depthLimit = 0
    open var colorSpace: NSColorSpace? = .sRGB
    open var hasDynamicDepthLimit = false
    open var orderedIndex = 0
    open var backingScaleFactor: CGFloat { CGFloat(root.pixelScale) }
    open var screen: NSScreen? { NSScreen.main }
    open var deepestScreen: NSScreen? { NSScreen.main }
    open var initialFirstResponder: NSView?
    open var autorecalculatesKeyViewLoop = true
    open var defaultButtonCell: NSButtonCell?
    open var viewsNeedDisplay = false
    open var occlusionState: OcclusionStateOptions { isVisible ? .visible : [] }
    public struct OcclusionStateOptions: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }; public static let visible = OcclusionStateOptions(rawValue: 2) }
    open var userActivity_: NSUserActivity?
    open var isOnActiveSpace: Bool { true }
    open var isZoomed: Bool { kit?.isMaximized ?? false }
    open var isMiniaturized: Bool { false }
    open var isMiniaturizable: Bool { styleMask.contains(.miniaturizable) }
    open var isZoomable: Bool { styleMask.contains(.resizable) }
    open var isResizable: Bool { styleMask.contains(.resizable) }
    open var isFloatingPanel: Bool { false }
    open var isModalPanel: Bool { false }
    open var isSheet: Bool { sheetParent != nil }
    open var isVisible: Bool { kit != nil }
    open var isKeyWindow: Bool { kit?.isKey ?? false }
    open var isMainWindow: Bool { kit?.isMain ?? false }
    open var canBecomeKey: Bool { styleMask.contains(.titled) || self is NSPanel }
    open var canBecomeMain: Bool { styleMask.contains(.titled) && !(self is NSPanel) }
    open var canBecomeVisibleWithoutLogin = false
    open var frameAutosaveName: FrameAutosaveName { autosave ?? "" }
    private var autosave: String?
    @discardableResult open func setFrameAutosaveName(_ name: FrameAutosaveName) -> Bool {
        autosave = name
        if let saved = UserDefaults.standard.string(forKey: "NSWindow Frame \(name)") { setFrame(from: saved) }
        return true
    }
    open func saveFrame(usingName name: FrameAutosaveName) { UserDefaults.standard.set(frameDescriptor, forKey: "NSWindow Frame \(name)") }
    open func setFrameUsingName(_ name: FrameAutosaveName) -> Bool {
        guard let saved = UserDefaults.standard.string(forKey: "NSWindow Frame \(name)") else { return false }
        setFrame(from: saved); return true
    }
    open var frameDescriptor: PersistableFrameDescriptor { "\(Int(_frame.minX)) \(Int(_frame.minY)) \(Int(_frame.width)) \(Int(_frame.height))" }
    open func setFrame(from string: PersistableFrameDescriptor) {
        let n = string.split(separator: " ").compactMap { Double($0) }
        if n.count >= 4 { setFrame(NSRect(x: n[0], y: n[1], width: n[2], height: n[3]), display: true) }
    }
    open class func removeFrame(usingName name: FrameAutosaveName) { UserDefaults.standard.removeObject(forKey: "NSWindow Frame \(name)") }

    // MARK: Size and place

    /// Wayland leaves the place of windows to the window server; it is kept only for the app's sake.
    open var frame: NSRect { _frame }
    open var minSize = NSSize(width: 120, height: 60) { didSet { applyLimits() } }
    open var maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    open var contentMinSize: NSSize {
        get { NSSize(width: minSize.width, height: max(0, minSize.height - titleHeight)) }
        set { minSize = NSSize(width: newValue.width, height: newValue.height + titleHeight) }
    }
    open var contentMaxSize: NSSize {
        get { maxSize }
        set { maxSize = NSSize(width: newValue.width, height: newValue.height + titleHeight) }
    }
    open var resizeIncrements = NSSize(width: 1, height: 1)
    open var contentResizeIncrements = NSSize(width: 1, height: 1)
    open var aspectRatio = NSSize.zero
    open var contentAspectRatio = NSSize.zero
    open func setContentSize(_ size: NSSize) {
        setFrame(NSRect(origin: _frame.origin, size: NSSize(width: size.width, height: size.height + titleHeight)), display: true)
    }
    open func setFrame(_ rect: NSRect, display: Bool) {
        let old = _frame
        _frame = rect
        if old.size != rect.size {
            contentView?.frame = NSRect(origin: .zero, size: contentRectSize)
            kit?.resizeContent(to: kitContentSize)
            post(NSWindow.didResizeNotification, delegate?.windowDidResize)
        }
        if old.origin != rect.origin { post(NSWindow.didMoveNotification, delegate?.windowDidMove) }
    }
    open func setFrame(_ rect: NSRect, display: Bool, animate: Bool) { setFrame(rect, display: display) }
    open func setFrameOrigin(_ p: NSPoint) { setFrame(NSRect(origin: p, size: _frame.size), display: true) }
    open func setFrameTopLeftPoint(_ p: NSPoint) { setFrameOrigin(NSPoint(x: p.x, y: p.y - _frame.height)) }
    open func cascadeTopLeft(from p: NSPoint) -> NSPoint {
        let next = p == .zero ? NSPoint(x: _frame.minX, y: _frame.maxY) : NSPoint(x: p.x + 22, y: p.y - 22)
        setFrameTopLeftPoint(next)
        return next
    }
    open func center() {
        let s = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        setFrameOrigin(NSPoint(x: (s.midX - _frame.width / 2).rounded(), y: (s.minY + s.height * 2 / 3 - _frame.height / 2).rounded()))
    }
    open func contentRect(forFrameRect r: NSRect) -> NSRect { NSRect(x: r.minX, y: r.minY, width: r.width, height: r.height - titleHeight) }
    open func frameRect(forContentRect r: NSRect) -> NSRect { NSRect(x: r.minX, y: r.minY, width: r.width, height: r.height + titleHeight) }
    open class func frameRect(forContentRect r: NSRect, styleMask: StyleMask) -> NSRect { NSRect(x: r.minX, y: r.minY, width: r.width, height: r.height + titleHeight(styleMask)) }
    open class func contentRect(forFrameRect r: NSRect, styleMask: StyleMask) -> NSRect { NSRect(x: r.minX, y: r.minY, width: r.width, height: r.height - titleHeight(styleMask)) }
    open func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }
    private func applyLimits() {}

    /// The Larkspur window's content got a new size.
    func rootResized(to size: NSSize) {
        if size != contentRectSize, size.width > 0, size.height > 0 {
            _frame.size = NSSize(width: size.width, height: size.height + titleHeight)
            contentView?.frame = NSRect(origin: .zero, size: size)
            post(NSWindow.didResizeNotification, delegate?.windowDidResize)
        }
        layoutIfNeeded()
    }

    // MARK: Layout

    private let engine = LayoutEngine()
    private var layoutPending = true
    func layoutChanged() { layoutPending = true; root.setNeedsLayout(); contentView?.needsLayoutFlag = true }
    open func layoutIfNeeded() {
        guard let content = contentView else { return }
        updateConstraintsIfNeeded()
        // Twice, so that views that change what they need when they are laid out are placed by it.
        for _ in 0..<2 {
            guard layoutPending || content.needsLayoutFlag else { break }
            layoutPending = false
            let size = contentRectSize
            engine.solve(root: content, size: size, strength: kit == nil ? 500 : 999)
            // Constraints may want the window larger or smaller.
            let solved = NSSize(width: CGFloat(content.layoutVars.w.value).rounded(), height: CGFloat(content.layoutVars.h.value).rounded())
            if solved != size, solved.width > 0, solved.height > 0, !engine.solver.hasEdit(content.layoutVars.x) {
                if kit == nil || abs(solved.width - size.width) > 0.5 || abs(solved.height - size.height) > 0.5 {
                    if kit == nil || !styleMask.contains(.resizable) || solved.width > size.width || solved.height > size.height { setContentSizeFromLayout(solved) }
                }
            }
            content.layoutTree()
        }
    }
    private func setContentSizeFromLayout(_ size: NSSize) {
        _frame.size = NSSize(width: size.width, height: size.height + titleHeight)
        contentView?.setFrameFromLayout(NSRect(origin: .zero, size: size))
        kit?.resizeContent(to: Size(Double(size.width), Double(size.height)))
    }
    open func updateConstraintsIfNeeded() { contentView?.updateConstraintsForSubtreeIfNeeded() }
    open func layoutIfNeeded_() { layoutIfNeeded() }
    open func update() { post(NSWindow.didUpdateNotification, delegate?.windowDidUpdate) }
    open func display() { contentView?.needsDisplay = true }
    open func displayIfNeeded() { layoutIfNeeded() }
    open func disableScreenUpdatesUntilFlush() {}
    open func enableFlushing() {}
    open func disableFlushing() {}
    open func flushWindow() {}
    open func invalidateCursorRects(for view: NSView) {}
    open func resetCursorRects() {}
    open func disableCursorRects() {}
    open func enableCursorRects() {}
    open func recalculateKeyViewLoop() {}
    open var anchorAttribute: NSLayoutConstraint.Attribute = .notAnAttribute

    // MARK: Showing

    private func makeKit() {
        guard kit == nil else { return }
        let size = contentRectSize
        layoutIfNeeded()
        let content = kitContentSize
        _ = size
        let kind: Window.Kind
        if let parent = sheetParent, let parentKit = parent.kit { kind = .sheet(on: parentKit) }
        else if NSApp.modalWindow === self { kind = .modal }
        else if self is NSPanel, !styleMask.contains(.titled) || (self as! NSPanel).isFloatingPanel || styleMask.contains(.utilityWindow) { kind = .panel }
        else if !styleMask.contains(.titled) { kind = .alert }
        else { kind = .document }
        let minimum: Size
        if styleMask.contains(.resizable) {
            let m = contentMinSize
            minimum = Size(min(Double(max(m.width, 60)), content.width), min(Double(max(m.height, 30)), content.height))
        } else { minimum = content }
        let w = Window(title: title.isEmpty ? NSApplication.shared.appName : title, size: content, minimumSize: minimum, kind: kind,
                       toolbar: toolbar?.isVisible == true ? toolbar?.kitToolbar() : nil, isFullHeight: styleMask.contains(.fullSizeContentView))
        kit = w
        attach(w, isSheet: { if case .sheet = kind { return true }; return false }())
    }
    /// Puts the window into a Larkspur window: its own, or the one its tab group shows.
    private func attach(_ w: Window, isSheet: Bool = false) {
        w.content.addSubview(root)
        w.title = title.isEmpty ? NSApplication.shared.appName : title
        w.document = (representedURL, isDocumentEdited)
        w.hasClearTitleBar = titlebarAppearsTransparent
        // The close button closes the tab in front when there are several.
        w.shouldClose = { [weak self] in
            guard let self else { return true }
            if self.tabGroupWindows.count > 1 { self.performClose(nil); return false }
            return self.userWantsToClose()
        }
        w.onClose = { [weak self] in self?.kitClosed() }
        if !isSheet, styleMask.contains(.titled) {
            w.onCloseTab = tabGroupWindows.count > 1 ? { [weak self] in self?.performClose(nil) } : nil
        }
        tabGroup?.placeBar()
        // What has the keyboard.
        if let r = firstResponder as? NSView { focusKit(on: r) }
        else if let initial = initialFirstResponder { _ = makeFirstResponder(initial) }
        else { w.focus(root) }
    }
    /// Shows the window in the Larkspur window that showed another tab of its group, which
    /// stays where it is on the screen; the other is hidden.
    func takeOver(from old: NSWindow) {
        guard let w = old.kit, old !== self else { return }
        old.kit = nil
        old.root.removeFromSuperview()
        old.activityChanged()
        NSApplication.shared.windowHidden(old)
        if let mine = kit { kit = nil; root.removeFromSuperview(); mine.onClose = {}; mine.close() }
        let oldSize = _frame.size
        _frame = old._frame
        if oldSize != _frame.size { contentView?.frame = NSRect(origin: .zero, size: contentRectSize) }
        kit = w
        layoutIfNeeded()
        attach(w)
        NSApplication.shared.windowShown(self)
        activityChanged()
    }
    /// Shows the window under a new Larkspur window, for changes that need one.
    func rebuild() {
        guard let old = kit else { return }
        kit = nil
        root.removeFromSuperview()
        old.onClose = {}
        old.close()
        makeKit()
    }
    open func makeKeyAndOrderFront(_ sender: Any?) {
        orderFront(sender)
        makeKey()
    }
    open func orderFront(_ sender: Any?) {
        guard !isEmbedded else { return }
        // A tab behind another: it comes to the front of its group's window.
        if kit == nil, let group = tabGroup, let shown = group.selectedWindow, shown !== self, shown.kit != nil {
            group.select(self)
            return
        }
        if kit == nil {
            makeKit()
            NSApplication.shared.windowShown(self)
            post(NSWindow.didChangeOcclusionStateNotification, delegate?.windowDidChangeOcclusionState)
        } else {
            kit?.activate()
        }
    }
    open func orderFrontRegardless() { orderFront(nil) }
    open func orderBack(_ sender: Any?) { if kit == nil { orderFront(sender) } }
    open func orderOut(_ sender: Any?) {
        guard let w = kit else { return }
        kit = nil
        root.removeFromSuperview()
        w.onClose = {}
        w.close()
        NSApplication.shared.windowHidden(self)
    }
    open func order(_ place: OrderingMode, relativeTo other: Int) { place == .out ? orderOut(nil) : orderFront(nil) }
    open func makeKey() { kit?.activate() }
    open func makeMain() { kit?.activate() }
    open func becomeKey() { firstResponder?.becomeKeyWindowSubstitute() }
    open func resignKey() {}
    open func becomeMain() {}
    open func resignMain() {}
    private var wasKey = false
    func activityChanged() {
        let key = kit?.isActive ?? false
        guard key != wasKey else { return }
        wasKey = key
        if key {
            becomeKey(); post(NSWindow.didBecomeKeyNotification, delegate?.windowDidBecomeKey)
            if canBecomeMain { becomeMain(); post(NSWindow.didBecomeMainNotification, delegate?.windowDidBecomeMain); NSApp.mainWindowChanged(self) }
            NSApp.keyWindowChanged(self)
        } else {
            resignKey(); post(NSWindow.didResignKeyNotification, delegate?.windowDidResignKey)
            if canBecomeMain { resignMain(); post(NSWindow.didResignMainNotification, delegate?.windowDidResignMain) }
            NSApp.keyWindowChanged(nil)
        }
        contentView?.needsDisplay = true
    }

    /// The close button, or Command-W.
    private func userWantsToClose() -> Bool {
        if let sheet = attachedSheet, sheet.isVisible { NSSound.beep(); return false }
        if let doc = windowController?.document as? NSDocument, windowController?.shouldCloseDocument ?? false || doc.windowControllers.count == 1 {
            if doc.isDocumentEdited {
                doc.canClose(withDelegate: nil, shouldClose: nil, contextInfo: nil) { [weak self] ok in if ok { self?.close() } }
                return false
            }
        }
        guard delegate?.windowShouldClose(self) ?? true else { return false }
        if let wc = windowController, !wc.windowShouldCloseFromController() { return false }
        post(NSWindow.willCloseNotification, delegate?.windowWillClose)
        closing = true
        return true
    }
    private var closing = false
    private func kitClosed() {
        kit = nil
        root.removeFromSuperview()
        if !closing { post(NSWindow.willCloseNotification, delegate?.windowWillClose) }
        closing = false
        finishClose()
    }
    private func finishClose() {
        if let parent = sheetParent { parent.sheetEnded(self, .cancel) }
        windowController?.windowClosed()
        NSApplication.shared.windowHidden(self)
        if isReleasedWhenClosed || true { NSApplication.shared.windowClosed(self) }
        NSApp.afterWindowClosed()
    }
    open func performClose(_ sender: Any?) {
        guard isVisible || tabGroupWindows.count > 1 else { return }
        if userWantsToClose() {
            leaveTabGroup()
            let w = kit
            kit = nil
            root.removeFromSuperview()
            w?.onClose = {}
            w?.close()
            finishClose()
        }
    }
    open func close() {
        leaveTabGroup(closing: true)
        guard isVisible else { NSApplication.shared.windowClosed(self); return }
        post(NSWindow.willCloseNotification, delegate?.windowWillClose)
        let w = kit
        kit = nil
        root.removeFromSuperview()
        w?.onClose = {}
        w?.close()
        finishClose()
    }
    open func miniaturize(_ sender: Any?) { kit?.minimize(); post(NSWindow.didMiniaturizeNotification, delegate?.windowDidMiniaturize) }
    open func performMiniaturize(_ sender: Any?) { miniaturize(sender) }
    open func deminiaturize(_ sender: Any?) { kit?.activate() }
    open func zoom(_ sender: Any?) { kit?.toggleMaximized() }
    open func performZoom(_ sender: Any?) { zoom(sender) }
    open func toggleFullScreen(_ sender: Any?) {
        let entering = !(kit?.isFullscreen ?? false)
        post(entering ? NSWindow.willEnterFullScreenNotification : NSWindow.willExitFullScreenNotification, entering ? delegate?.windowWillEnterFullScreen : delegate?.windowWillExitFullScreen)
        kit?.toggleFullscreen()
        post(entering ? NSWindow.didEnterFullScreenNotification : NSWindow.didExitFullScreenNotification, entering ? delegate?.windowDidEnterFullScreen : delegate?.windowDidExitFullScreen)
    }
    open func toggleTabBar(_ sender: Any?) {}
    open func toggleTabOverview(_ sender: Any?) {}

    func post(_ name: Notification.Name, _ call: ((Notification) -> Void)?) {
        let n = Notification(name: name, object: self)
        call?(n)
        NotificationCenter.default.post(n)
    }

    // MARK: Sheets and child windows

    public private(set) weak var sheetParent: NSWindow?
    public private(set) var attachedSheet: NSWindow?
    open var sheets: [NSWindow] { attachedSheet.map { [$0] } ?? [] }
    private var sheetHandlers: [ObjectIdentifier: (NSApplication.ModalResponse) -> Void] = [:]
    open func beginSheet(_ sheet: NSWindow, completionHandler: ((NSApplication.ModalResponse) -> Void)? = nil) {
        guard attachedSheet == nil else {
            // AppKit queues further sheets; they wait until the one shown is done.
            queuedSheets.append((sheet, completionHandler)); return
        }
        attachedSheet = sheet
        sheet.sheetParent = self
        if let completionHandler { sheetHandlers[ObjectIdentifier(sheet)] = completionHandler }
        post(NSWindow.willBeginSheetNotification, delegate?.windowWillBeginSheet)
        if kit == nil { orderFront(nil) }
        sheet.makeKeyAndOrderFront(nil)
    }
    private var queuedSheets: [(NSWindow, ((NSApplication.ModalResponse) -> Void)?)] = []
    open func beginCriticalSheet(_ sheet: NSWindow, completionHandler: ((NSApplication.ModalResponse) -> Void)? = nil) { beginSheet(sheet, completionHandler: completionHandler) }
    open func endSheet(_ sheet: NSWindow) { endSheet(sheet, returnCode: .stop) }
    open func endSheet(_ sheet: NSWindow, returnCode: NSApplication.ModalResponse) {
        guard attachedSheet === sheet else { return }
        sheet.orderOut(nil)
        sheetEnded(sheet, returnCode)
    }
    fileprivate func sheetEnded(_ sheet: NSWindow, _ code: NSApplication.ModalResponse) {
        guard attachedSheet === sheet else { return }
        attachedSheet = nil
        sheet.sheetParent = nil
        let handler = sheetHandlers.removeValue(forKey: ObjectIdentifier(sheet))
        post(NSWindow.didEndSheetNotification, delegate?.windowDidEndSheet)
        handler?(code)
        if NSApp.sheetReturn == nil { NSApp.sheetReturn = code }
        if !queuedSheets.isEmpty { let (s, h) = queuedSheets.removeFirst(); beginSheet(s, completionHandler: h) }
    }
    public private(set) var childWindows: [NSWindow]? = []
    public private(set) weak var parent: NSWindow?
    open func addChildWindow(_ child: NSWindow, ordered: OrderingMode) { childWindows?.append(child); child.parent = self; child.orderFront(nil) }
    open func removeChildWindow(_ child: NSWindow) { childWindows?.removeAll { $0 === child }; child.parent = nil }

    // MARK: Tabs

    /// Windows shown as tabs of one another, as on the Mac: one Larkspur window shows the tab
    /// in front, with a tab bar under its title bar while there is more than one; the others
    /// are hidden (not visible) until chosen.
    var tabGroupWindows: [NSWindow] { tabGroup?.windows ?? [self] }
    var tabGroup: NSWindowTabGroup?
    var tabBarHeight: CGFloat { tabGroup?.barShown == true ? CGFloat(TabBar.height) : 0 }
    open var tabbedWindows: [NSWindow]? { tabGroup.flatMap { $0.windows.count > 1 ? $0.windows : nil } }
    open var tab: NSWindowTab { NSWindowTab(self) }
    open func addTabbedWindow(_ window: NSWindow, ordered: OrderingMode) {
        guard window !== self, ordered != .out else { return }
        if window.tabGroup != nil { window.moveTabOut() }
        if window.isVisible { window.orderOut(nil) }
        let group = tabGroup ?? {
            let g = NSWindowTabGroup(identifier: tabbingIdentifier)
            g.insert(self, at: 0)
            g.selectedWindow = self
            tabGroup = g
            return g
        }()
        let at = (group.windows.firstIndex { $0 === self } ?? group.windows.count - 1) + (ordered == .below ? 0 : 1)
        window.tabGroup = group
        window._frame = _frame
        window.contentView?.frame = NSRect(origin: .zero, size: window.contentRectSize)
        group.insert(window, at: at)
        group.refresh()
        if ordered == .above, isVisible { group.select(window) }
    }
    /// The window's frame gains or loses the tab bar; its content keeps its size.
    func tabBarChanged(by delta: CGFloat) {
        _frame.size.height += delta
        kit?.resizeContent(to: kitContentSize)
        root.setNeedsLayout()
    }
    /// Takes the window out of its group; another tab takes its place on the screen.
    private func leaveTabGroup(closing: Bool = false) {
        guard let group = tabGroup else { return }
        let index = group.windows.firstIndex { $0 === self } ?? 0
        let shown = group.selectedWindow === self && kit != nil
        group.remove(self)
        if group.barShown { _frame.size.height -= CGFloat(TabBar.height) }
        tabGroup = nil
        if shown, !group.windows.isEmpty {
            let next = group.windows[min(index, group.windows.count - 1)]
            group.selectedWindow = next
            next.takeOver(from: self)
        } else if group.selectedWindow === self {
            group.selectedWindow = group.windows.first
        }
        group.refresh()
        if group.windows.count == 1 { group.windows[0].tabGroup = nil; group.remove(group.windows[0]) }
    }
    /// Out of the group and into a window of its own.
    func moveTabOut() {
        let shown = isVisible
        leaveTabGroup()
        if shown { makeKeyAndOrderFront(nil) }
    }
    open func selectNextTab(_ sender: Any?) { tabGroup?.select(offset: 1, from: self) }
    open func selectPreviousTab(_ sender: Any?) { tabGroup?.select(offset: -1, from: self) }
    open func moveTabToNewWindow(_ sender: Any?) { moveTabOut() }
    open func mergeAllWindows(_ sender: Any?) {
        for w in NSApp.windows where w !== self && (w.isVisible || w.tabGroup != nil) && w.tabbingIdentifier == tabbingIdentifier && (w.tabGroup == nil || w.tabGroup !== tabGroup) {
            addTabbedWindow(w, ordered: .above)
        }
    }
    open func newWindowForTab(_ sender: Any?) {}

    // MARK: The first responder

    private var _firstResponder: NSResponder?
    private weak var syncedFocus: View?
    open var firstResponder: NSResponder? {
        // Larkspur may have moved the keyboard, as with Tab or a click into a field.
        if let focused = focusHost?.focusedView, focused !== syncedFocus {
            syncedFocus = focused
            var v: View? = focused
            while let c = v, !(c is ViewHost) { v = c.superview }
            if let owner = (v as? ViewHost)?.owner, owner.acceptsFirstResponder, owner !== _firstResponder {
                _firstResponder = owner.firstResponderTarget
            }
        }
        return _firstResponder ?? self
    }
    @discardableResult open func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        let current = firstResponder
        if responder === current, responder != nil { return true }
        if let current, current !== self {
            guard current.resignFirstResponder() else { return false }
        }
        if let responder, responder !== self {
            guard responder.acceptsFirstResponder || responder is NSWindow, responder.becomeFirstResponder() else {
                _firstResponder = nil; focusKit(on: nil); return false
            }
        }
        _firstResponder = responder === self ? nil : responder
        focusKit(on: responder as? NSView)
        return true
    }
    private func focusKit(on view: NSView?) {
        guard let host = focusHost else { return }
        let target: View = view?.kitFocusTarget ?? root
        if host.focusedView !== target { host.focus(target) }
        syncedFocus = host.focusedView
    }
    func hostFocusChanged(_ host: ViewHost) { _ = firstResponder }
    open func selectNextKeyView(_ sender: Any?) { _ = selectKeyView(after: firstResponder as? NSView, forward: true) }
    open func selectPreviousKeyView(_ sender: Any?) { _ = selectKeyView(after: firstResponder as? NSView, forward: false) }
    open func selectKeyView(following view: NSView) { _ = selectKeyView(after: view, forward: true) }
    open func selectKeyView(preceding view: NSView) { _ = selectKeyView(after: view, forward: false) }
    private func selectKeyView(after view: NSView?, forward: Bool) -> Bool {
        var all: [NSView] = []
        func walk(_ v: NSView) { if v.canBecomeKeyView { all.append(v) }; for s in v.subviews where !s.isHidden { walk(s) } }
        if let c = contentView { walk(c) }
        guard !all.isEmpty else { return false }
        let i = view.flatMap { v in all.firstIndex { $0 === v } }
        let next = i.map { (forward ? $0 + 1 : $0 - 1 + all.count) % all.count } ?? (forward ? 0 : all.count - 1)
        return makeFirstResponder(all[next])
    }
    open func fieldEditor(_ create: Bool, for object: Any?) -> NSText? { (object as? NSTextField)?.currentEditor() }
    open func endEditing(for object: Any?) { if let f = firstResponder as? NSView, f is NSTextView || f is NSTextField { _ = makeFirstResponder(nil) } }

    open override var undoManager: UndoManager? {
        if let u = delegate?.windowWillReturnUndoManager(self) { return u }
        if let doc = windowController?.document as? NSDocument { return doc.undoManager }
        return windowUndoManager
    }
    private lazy var windowUndoManager = UndoManager()

    // MARK: Events

    public enum MouseKind { case down, dragged, up, moved, context, otherDown, otherUp }
    private weak var mouseTarget: NSView?
    private var lastClick: (time: TimeInterval, count: Int, at: NSPoint) = (0, 0, .zero)
    var cursorShape: CursorShape = .arrow
    open var mouseLocationOutsideOfEventStream: NSPoint = .zero
    var lastMouseContent = Point(0, 0)

    /// From Larkspur's content coordinates, top left first, to the window's, bottom left first.
    func windowPoint(_ p: Point) -> NSPoint { NSPoint(x: CGFloat(p.x), y: contentRectSize.height - CGFloat(p.y)) }
    func contentPoint(_ p: NSPoint) -> Point { Point(Double(p.x), Double(contentRectSize.height - p.y)) }

    func hostMouse(_ kind: MouseKind, _ e: MouseEvent, _ host: ViewHost) {
        let content = host.convertToWindow(e.location)
        lastMouseContent = content
        let p = windowPoint(content)
        mouseLocationOutsideOfEventStream = p
        let flags = NSEvent.ModifierFlags(e.modifiers)
        let type: NSEvent.EventType
        switch kind {
        case .down: type = .leftMouseDown
        case .dragged: type = .leftMouseDragged
        case .up: type = .leftMouseUp
        case .moved: type = .mouseMoved
        case .context: type = .rightMouseDown
        case .otherDown: type = .otherMouseDown
        case .otherUp: type = .otherMouseUp
        }
        if kind == .down || kind == .context { NSApplication.mouseIsDown = kind == .down }
        if kind == .up { NSApplication.mouseIsDown = false }
        let event = NSEvent(type: type, location: p, modifiers: flags, window: self, clickCount: max(1, e.clickCount), button: kind == .context ? 1 : kind == .otherDown || kind == .otherUp ? 2 : 0)
        NSApp.currentEvent = event
        if NSApp.trackingQueue != nil { NSApp.trackingQueue?.append(event); if kind == .context { NSApp.trackingQueue?.append(NSEvent(type: .rightMouseUp, location: p, modifiers: flags, window: self, clickCount: 1, button: 1)) }; return }
        sendEvent(event)
        if kind == .context {
            sendEvent(NSEvent(type: .rightMouseUp, location: p, modifiers: flags, window: self, clickCount: 1, button: 1))
        }
    }
    func hostMouseLeft() {
        for (area, view) in activeTrackingAreas() where area.isInside {
            area.isInside = false
            let ev = NSEvent(type: .mouseExited, location: mouseLocationOutsideOfEventStream, modifiers: [], window: self)
            ev.trackingArea = area
            (area.owner as? NSResponder ?? view).mouseExited(with: ev)
        }
    }
    private func activeTrackingAreas() -> [(NSTrackingArea, NSView)] {
        var found: [(NSTrackingArea, NSView)] = []
        func walk(_ v: NSView) {
            guard !v.isHidden else { return }
            for t in v.trackingAreasList { found.append((t, v)) }
            for s in v.subviews { walk(s) }
        }
        if let c = contentView { walk(c) }
        return found
    }

    /// Hands an event to the view it is for, as AppKit's windows do.
    open func sendEvent(_ event: NSEvent) {
        guard let event = NSEvent.monitored(event) else { return }
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            guard let content = contentView, let hit = content.hitTest(content.superview.map { content.convert(event.locationInWindow, to: $0) } ?? convertedToContentSuper(event.locationInWindow)) else { return }
            mouseTarget = hit
            if event.type == .leftMouseDown, hit.acceptsFirstResponder, firstResponder !== hit { _ = makeFirstResponder(hit) }
            switch event.type {
            case .leftMouseDown: hit.mouseDown(with: event)
            case .rightMouseDown: hit.rightMouseDown(with: event)
            default: hit.otherMouseDown(with: event)
            }
        case .leftMouseDragged: mouseTarget?.mouseDragged(with: event); updateTracking(event, dragging: true)
        case .rightMouseDragged: mouseTarget?.rightMouseDragged(with: event)
        case .otherMouseDragged: mouseTarget?.otherMouseDragged(with: event)
        case .leftMouseUp: mouseTarget?.mouseUp(with: event); mouseTarget = nil; updateTracking(event, dragging: false)
        case .rightMouseUp: mouseTarget?.rightMouseUp(with: event)
        case .otherMouseUp: mouseTarget?.otherMouseUp(with: event)
        case .mouseMoved: updateTracking(event, dragging: false)
        case .keyDown: _ = keyEvent(event)
        case .keyUp: firstResponder?.keyUp(with: event)
        case .flagsChanged: firstResponder?.flagsChanged(with: event)
        case .scrollWheel:
            guard let content = contentView, let hit = content.hitTest(convertedToContentSuper(event.locationInWindow)) else { return }
            hit.scrollWheel(with: event)
        default: break
        }
    }
    private func convertedToContentSuper(_ p: NSPoint) -> NSPoint {
        guard let c = contentView else { return p }
        // The content view fills the window, so its frame is the window's coordinates.
        return NSPoint(x: p.x + c.frame.minX, y: p.y + c.frame.minY)
    }
    open func postEvent(_ event: NSEvent, atStart: Bool) { DispatchQueue.main.async { self.sendEvent(event) } }
    open func nextEvent(matching mask: NSEvent.EventTypeMask) -> NSEvent? { NSApp.nextEvent(matching: mask, until: .distantFuture, inMode: .default, dequeue: true) }
    open func nextEvent(matching mask: NSEvent.EventTypeMask, until date: Date?, inMode mode: RunLoop.Mode, dequeue: Bool) -> NSEvent? {
        NSApp.nextEvent(matching: mask, until: date, inMode: mode, dequeue: dequeue)
    }
    open func trackEvents(matching mask: NSEvent.EventTypeMask, timeout: TimeInterval, mode: RunLoop.Mode, handler: (NSEvent?, inout Bool) -> Void) {
        var stop = false
        while !stop {
            let e = NSApp.nextEvent(matching: mask, until: Date(timeIntervalSinceNow: timeout), inMode: mode, dequeue: true)
            handler(e, &stop)
        }
    }
    open func discardEvents(matching mask: NSEvent.EventTypeMask, before event: NSEvent?) {}

    private func updateTracking(_ event: NSEvent, dragging: Bool) {
        guard let content = contentView else { return }
        var cursor: NSCursor?
        for (area, view) in activeTrackingAreas() {
            if dragging, !area.options.contains(.enabledDuringMouseDrag) { continue }
            let local = view.convert(event.locationInWindow, from: nil)
            let inside = area.area.contains(local) && !view.isHiddenOrHasHiddenAncestor
            let target = area.owner as? NSResponder ?? view
            func send(_ type: NSEvent.EventType) {
                let ev = NSEvent(type: type, location: event.locationInWindow, modifiers: event.modifierFlags, window: self)
                ev.trackingArea = area
                switch type {
                case .mouseEntered: target.mouseEntered(with: ev)
                case .mouseExited: target.mouseExited(with: ev)
                case .cursorUpdate: target.cursorUpdate(with: ev)
                default: target.mouseMoved(with: ev)
                }
            }
            if inside != area.isInside {
                area.isInside = inside
                if area.options.contains(.mouseEnteredAndExited) { send(inside ? .mouseEntered : .mouseExited) }
                if inside, area.options.contains(.cursorUpdate) { send(.cursorUpdate) }
            }
            if inside, area.options.contains(.mouseMoved), event.type == .mouseMoved { send(.mouseMoved) }
        }
        if acceptsMouseMovedEvents, event.type == .mouseMoved { firstResponder?.mouseMoved(with: event) }
        // Cursor rectangles.
        func cursorWalk(_ v: NSView) {
            guard !v.isHidden else { return }
            v.discardCursorRects()
            v.resetCursorRects()
            let local = v.convert(event.locationInWindow, from: nil)
            for (r, c) in v.cursorRects where r.contains(local) { cursor = c }
            for s in v.subviews { cursorWalk(s) }
        }
        cursorWalk(content)
        rectCursor = cursor
        updateCursor()
    }
    private var rectCursor: NSCursor?
    func updateCursor() {
        let shape: CursorShape = NSCursor.hidden ? .hidden : (NSCursor.stack.last ?? rectCursor ?? NSCursor.set_ ?? .arrow).shape
        if shape != cursorShape { cursorShape = shape; root.cursorChanged(); contentView?.host.cursorChanged() }
    }

    /// A key from Larkspur; true if something took it.
    func dispatchKey(_ e: KeyEvent, down: Bool) -> Bool {
        let event = NSEvent.key(e, down: down, window: self)
        NSApp.currentEvent = event
        if NSApp.trackingQueue != nil { NSApp.trackingQueue?.append(event); return true }
        guard let monitored = NSEvent.monitored(event) else { return true }
        if !down { firstResponder?.keyUp(with: monitored); return true }
        return keyEvent(monitored)
    }
    private func keyEvent(_ event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command) || event.modifierFlags.contains(.control) || event.specialKey == .enter || event.charactersIgnoringModifiers == "\u{1b}" {
            if performKeyEquivalent(with: event) { return true }
        }
        NSResponder.unhandled = false
        let target = firstResponder ?? self
        target.keyDown(with: event)
        return !NSResponder.unhandled
    }
    open override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if contentView?.performKeyEquivalent(with: event) ?? false { return true }
        if let menu = NSApp.mainMenu, menu.performKeyEquivalent(with: event) { return true }
        return false
    }
    open override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers == "\u{1b}" { cancelOperation(nil); return }
        if let next = nextResponder { next.keyDown(with: event) } else { NSResponder.unhandled = true }
    }
    open override func cancelOperation(_ sender: Any?) {
        if let parent = sheetParent { _ = parent; NSResponder.unhandled = true; return }
        NSResponder.unhandled = true
    }
    open override func noResponder(for selector: Selector) { NSResponder.unhandled = true }

    // MARK: The Edit menu of Larkspur

    func canPerform(_ command: EditCommand) -> Bool {
        let action = Self.action(for: command)
        return NSApp.target(forAction: action, to: nil, from: nil) != nil
    }
    func perform(_ command: EditCommand) { _ = NSApp.sendAction(Self.action(for: command), to: nil, from: nil) }
    static func action(for command: EditCommand) -> Selector {
        switch command {
        case .undo: "undo:"
        case .redo: "redo:"
        case .cut: "cut:"
        case .copy: "copy:"
        case .paste: "paste:"
        case .delete: "delete:"
        case .selectAll: "selectAll:"
        }
    }
    open func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        guard let action = item.action else { return true }
        switch action.name {
        case "performClose:": return styleMask.contains(.closable) || isSheet
        case "performMiniaturize:": return styleMask.contains(.miniaturizable)
        case "performZoom:", "zoom:": return styleMask.contains(.resizable)
        case "toggleFullScreen:": return styleMask.contains(.resizable)
        case "undo:": return undoManager?.canUndo ?? false
        case "redo:": return undoManager?.canRedo ?? false
        case "selectNextTab:", "selectPreviousTab:", "moveTabToNewWindow:": return (tabbedWindows?.count ?? 0) > 1
        case "mergeAllWindows:": return NSApp.windows.filter { $0.isVisible && $0 !== self }.count > 0
        default: return true
        }
    }
    open func undo(_ sender: Any?) { undoManager?.undo() }
    open func redo(_ sender: Any?) { undoManager?.redo() }

    // MARK: Screens

    open func convertPoint(toScreen p: NSPoint) -> NSPoint { NSPoint(x: p.x + _frame.minX, y: p.y + _frame.minY) }
    open func convertPoint(fromScreen p: NSPoint) -> NSPoint { NSPoint(x: p.x - _frame.minX, y: p.y - _frame.minY) }
    open func convertToScreen(_ r: NSRect) -> NSRect { NSRect(origin: convertPoint(toScreen: r.origin), size: r.size) }
    open func convertFromScreen(_ r: NSRect) -> NSRect { NSRect(origin: convertPoint(fromScreen: r.origin), size: r.size) }
    open func convertToBacking(_ r: NSRect) -> NSRect { NSRect(x: r.minX * backingScaleFactor, y: r.minY * backingScaleFactor, width: r.width * backingScaleFactor, height: r.height * backingScaleFactor) }
    open func backingAlignedRect(_ r: NSRect, options: NSView.AlignmentOptions) -> NSRect { r.integral }
    open class func windowNumbers(options: NSWindowNumberListOptions) -> [NSNumber]? { NSApp.windows.filter(\.isVisible).map { NSNumber(value: $0.windowNumber) } }
    public struct NSWindowNumberListOptions: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }; public static let allApplications = NSWindowNumberListOptions(rawValue: 1), allSpaces = NSWindowNumberListOptions(rawValue: 16) }
    open class func windowNumber(at p: NSPoint, belowWindowWithWindowNumber n: Int) -> Int { NSApp.keyWindow?.windowNumber ?? 0 }
    open func dragImage(_ image: NSImage, at p: NSPoint, offset: NSSize, event: NSEvent, pasteboard: NSPasteboard, source: Any, slideBack: Bool) {}
    open func registerForDraggedTypes(_ types: [NSPasteboard.PasteboardType]) { contentView?.registerForDraggedTypes(types) }
    open func performDrag(with event: NSEvent) { kit?.beginMove() }
    open func print(_ sender: Any?) { contentView?.print(sender) }
    open func dataWithPDF(inside rect: NSRect) -> Data { contentView?.dataWithPDF(inside: rect) ?? Data() }
    open func makeTouchBar() -> Any? { nil }
}

extension NSResponder {
    /// What the window gives the keyboard to when it becomes key again.
    func becomeKeyWindowSubstitute() {}
}

/// Kept only so sources that spell out tab groups build.
open class NSWindowTabGroup: NSObject, @unchecked Sendable {
    public let identifier: NSWindow.TabbingIdentifier
    public private(set) var windows: [NSWindow] = []
    /// The tab in front.
    public internal(set) var selectedWindow: NSWindow?
    public var isOverviewVisible = false
    public var isTabBarVisible: Bool { barShown }
    /// Whether the windows' frames make room for the bar now.
    private(set) var barShown = false
    init(identifier: String) { self.identifier = identifier }

    lazy var bar: TabBar = {
        let b = TabBar()
        b.onSelect = { [unowned self] i in if i < windows.count { select(windows[i]) } }
        b.onClose = { [unowned self] i in if i < windows.count { windows[i].performClose(nil) } }
        b.onMove = { [unowned self] from, to in
            guard from < windows.count, to < windows.count else { return }
            windows.insert(windows.remove(at: from), at: to)
        }
        // The "+": the Mac sends newWindowForTab: up from the window in front.
        b.onNew = { [unowned self] in
            guard let front = selectedWindow else { return }
            _ = NSApp.sendAction(Selector("newWindowForTab:"), to: nil, from: front)
        }
        return b
    }()

    func insert(_ w: NSWindow, at i: Int) {
        windows.removeAll { $0 === w }
        windows.insert(w, at: min(max(0, i), windows.count))
    }
    func remove(_ w: NSWindow) { windows.removeAll { $0 === w } }
    public func addWindow(_ w: NSWindow) { (selectedWindow ?? windows.last)?.addTabbedWindow(w, ordered: .above) }
    public func insertWindow(_ w: NSWindow, at i: Int) {
        addWindow(w)
        insert(w, at: i)
        refresh()
    }
    public func removeWindow(_ w: NSWindow) { if w.tabGroup === self { w.moveTabOut() } }

    /// Brings a tab to the front, in the Larkspur window that showed the one before.
    func select(_ w: NSWindow) {
        guard windows.contains(where: { $0 === w }) else { return }
        let before = selectedWindow
        selectedWindow = w
        if let before, before !== w, before.kit != nil { w.takeOver(from: before) }
        else if w.kit == nil { w.orderFront(nil) }
        refresh()
        w.makeKey()
    }
    func select(offset: Int, from w: NSWindow) {
        guard let i = windows.firstIndex(where: { $0 === w }), !windows.isEmpty else { return }
        select(windows[(i + offset + windows.count) % windows.count])
    }
    /// The bar and the frames after a change.
    func refresh() {
        let show = windows.count > 1
        if show != barShown {
            barShown = show
            for w in windows { w.tabBarChanged(by: show ? CGFloat(TabBar.height) : -CGFloat(TabBar.height)) }
        }
        bar.show(windows.map { TabBar.Tab(ObjectIdentifier($0), $0.title.isEmpty ? NSApplication.shared.appName : $0.title) },
                 selected: windows.firstIndex { $0 === selectedWindow } ?? 0)
        for w in windows { w.kit?.onCloseTab = show ? { [weak w] in w?.performClose(nil) } : nil }
        placeBar()
    }
    /// In the Larkspur window of the tab in front, while there is more than one.
    func placeBar() {
        guard barShown, let front = selectedWindow, let kit = front.kit else { bar.removeFromSuperview(); return }
        if bar.superview !== kit.content { bar.removeFromSuperview(); kit.content.addSubview(bar) }
        front.root.setNeedsLayout()
    }
}
open class NSWindowTab: NSObject, @unchecked Sendable {
    unowned let window: NSWindow
    init(_ w: NSWindow) { window = w }
    public var title: String { get { window.title } set {} }
    public var attributedTitle: NSAttributedString?
    public var toolTip: String?
    public var accessoryView: NSView?
}

open class NSPanel: NSWindow {
    open override var isFloatingPanel: Bool { get { floating } }
    private var floating = false
    public func setFloatingPanel(_ on: Bool) { floating = on }
    open var becomesKeyOnlyIfNeeded = false
    open override var worksWhenModal: Bool { worksWhenModal_ }
    open var worksWhenModal_ = false
    open override var canBecomeMain: Bool { false }
}

open class NSTitlebarAccessoryViewController: NSViewController {
    open var layoutAttribute = NSLayoutConstraint.Attribute.bottom
    open var fullScreenMinHeight: CGFloat = 0
    open var isHidden = false
    open var automaticallyAdjustsSize = true
}

/// A monitor, as AppKit has it: bottom left first, in points.
open class NSScreen: NSObject, @unchecked Sendable {
    let kit: Screen?
    init(_ kit: Screen?) { self.kit = kit }
    open class var main: NSScreen? { screens.first }
    open class var screens: [NSScreen] {
        let all = kitApp.screens
        return all.isEmpty ? [NSScreen(nil)] : all.map { NSScreen($0) }
    }
    open class var deepest: NSScreen? { main }
    open class var screensHaveSeparateSpaces: Bool { false }
    open var frame: NSRect {
        let p = kit?.pixels ?? Size(2880, 1800)
        let scale = backingScaleFactor
        return NSRect(x: 0, y: 0, width: CGFloat(p.width) / scale, height: CGFloat(p.height) / scale)
    }
    /// Without the menu bar and the Dock.
    open var visibleFrame: NSRect { let f = frame; return NSRect(x: 0, y: 70, width: f.width, height: f.height - 70 - 30) }
    open var backingScaleFactor: CGFloat { (kit?.pixels.width ?? 2880) >= 2560 ? 2 : 1 }
    open var localizedName: String { kit?.name ?? "Display" }
    open var deviceDescription: [NSDeviceDescriptionKey: Any] { [.init("NSScreenNumber"): NSNumber(value: 1), .size: NSValue(size: frame.size), .resolution: NSValue(size: NSSize(width: 72 * backingScaleFactor, height: 72 * backingScaleFactor))] }
    open var colorSpace: NSColorSpace? { .sRGB }
    open var depth: Int { 24 }
    open var safeAreaInsets: NSEdgeInsets { NSEdgeInsets() }
    open var maximumFramesPerSecond: Int { Int(kit?.rate ?? 60) }
    open var maximumExtendedDynamicRangeColorComponentValue: CGFloat { 1 }
    open func convertRectToBacking(_ r: NSRect) -> NSRect { NSRect(x: r.minX * backingScaleFactor, y: r.minY * backingScaleFactor, width: r.width * backingScaleFactor, height: r.height * backingScaleFactor) }
    public static let colorSpaceDidChangeNotification = Notification.Name("NSScreenColorSpaceDidChangeNotification")
}
public struct NSDeviceDescriptionKey: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ v: String) { rawValue = v }
    public static let size = NSDeviceDescriptionKey("NSDeviceSize"), resolution = NSDeviceDescriptionKey("NSDeviceResolution")
    public static let isScreen = NSDeviceDescriptionKey("NSDeviceIsScreen"), colorSpaceName = NSDeviceDescriptionKey("NSDeviceColorSpaceName")
}

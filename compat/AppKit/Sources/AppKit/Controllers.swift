import Foundation
@_spi(Shell) @_spi(Compat) import LarkspurKit

public typealias NSNibName = String
public typealias NSStoryboardSceneIdentifier = String

/// Things a controller has: where its interface comes from.
public protocol NSSeguePerforming: AnyObject {
    func prepare(for segue: NSStoryboardSegue, sender: Any?)
    func performSegue(withIdentifier id: NSStoryboardSegue.Identifier, sender: Any?)
    func shouldPerformSegue(withIdentifier id: NSStoryboardSegue.Identifier, sender: Any?) -> Bool
}

// MARK: View controllers

open class NSViewController: NSResponder, NSSeguePerforming, NSUserInterfaceItemIdentification {
    open var nibName: NSNibName? { nibNameStore }
    open var nibBundle: Bundle? { nibBundleStore }
    private var nibNameStore: NSNibName?
    private var nibBundleStore: Bundle?
    open var identifier: NSUserInterfaceItemIdentifier?
    open var representedObject: Any?
    open var title: String? { didSet { if let t = title, view_?.window?.contentViewController === self { view_?.window?.title = t } } }
    open var preferredContentSize = NSSize.zero
    open var preferredMinimumSize: NSSize { .zero }
    open var preferredMaximumSize: NSSize { NSSize(width: 1e5, height: 1e5) }
    open var storyboard: NSStoryboard? { storyboardStore }
    var storyboardStore: NSStoryboard?
    public private(set) var children: [NSViewController] = []
    open private(set) weak var parent: NSViewController?
    open var presentingViewController: NSViewController? { presenter }
    private weak var presenter: NSViewController?
    open var presentedViewControllers: [NSViewController]? { presented.isEmpty ? nil : presented }
    private var presented: [NSViewController] = []
    private var presentedWindows: [ObjectIdentifier: NSWindow] = [:]
    open var sourceItemView: NSView?

    private var view_: NSView?
    open var isViewLoaded: Bool { view_ != nil }
    open var viewIfLoaded: NSView? { view_ }
    /// Loaded from the nib, or made by `loadView`, the first time it is asked for.
    open var view: NSView {
        get {
            if view_ == nil { loadViewIfNeeded() }
            return view_!
        }
        set {
            view_ = newValue
            newValue.nextResponder = self
            viewOwner[ObjectIdentifier(newValue)] = self
        }
    }
    open func loadViewIfNeeded() {
        guard view_ == nil else { return }
        loadView()
        if view_ == nil { view = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 270)) }
        viewDidLoad()
    }
    open func loadView() {
        let name = nibName ?? (storyboard == nil ? NSViewController.defaultNibName(for: self) : nil)
        if let name, let nib = NSNib(nibNamed: name, bundle: nibBundle) {
            var objects: NSArray?
            _ = nib.instantiate(withOwner: self, topLevelObjects: &objects)
        }
    }
    static func defaultNibName(for vc: NSViewController) -> String? {
        let name = String(describing: type(of: vc))
        return Bundle.app.path(forResource: name, ofType: "xib") != nil || Bundle.app.path(forResource: name, ofType: "nib") != nil ? name : nil
    }
    public init(nibName: NSNibName?, bundle: Bundle?) { nibNameStore = nibName; nibBundleStore = bundle; super.init() }
    public convenience override init() { self.init(nibName: nil, bundle: nil) }
    public required init?(coder: NSCoder) { super.init(coder: coder) }
    open func viewDidLoad() {}
    open func viewWillAppear() {}
    open func viewDidAppear() {}
    open func viewWillDisappear() {}
    open func viewDidDisappear() {}
    open func updateViewConstraints() {}
    open func viewWillLayout() {}
    open func viewDidLayout() {}
    open func viewWillTransition(to size: NSSize) {}
    open func preferredContentSizeDidChange(for vc: NSViewController) {}
    open func commitEditing() -> Bool { true }
    open func discardEditing() {}

    func windowAttached(_ window: NSWindow) {
        nextResponder = window
        view.nextResponder = self
        viewWillAppear()
        DispatchQueue.main.async { [weak self] in self?.viewDidAppear() }
    }
    func viewWillDisappearIfLoaded() { if isViewLoaded { viewWillDisappear() } }
    func viewDidDisappearIfLoaded() { if isViewLoaded { viewDidDisappear() } }

    open func addChild(_ child: NSViewController) { insertChild(child, at: children.count) }
    open func insertChild(_ child: NSViewController, at i: Int) { child.removeFromParent(); children.insert(child, at: min(i, children.count)); child.parent = self }
    open func removeChild(at i: Int) { let c = children.remove(at: i); c.parent = nil }
    open func removeFromParent() { if let p = parent, let i = p.children.firstIndex(where: { $0 === self }) { p.removeChild(at: i) } }
    open func transition(from a: NSViewController, to b: NSViewController, options: TransitionOptions = [], completionHandler: (() -> Void)? = nil) {
        if let sup = a.view.superview { b.view.frame = a.view.frame; sup.replaceSubview(a.view, with: b.view) }
        completionHandler?()
    }
    public struct TransitionOptions: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let crossfade = TransitionOptions(rawValue: 1), slideUp = TransitionOptions(rawValue: 0x10), slideDown = TransitionOptions(rawValue: 0x20), slideLeft = TransitionOptions(rawValue: 0x40), slideRight = TransitionOptions(rawValue: 0x80), slideForward = TransitionOptions(rawValue: 0x140), slideBackward = TransitionOptions(rawValue: 0x180), allowUserInteraction = TransitionOptions(rawValue: 0x1000) }

    // Presenting other controllers: as sheets, windows, modal windows or popovers.
    open func presentAsSheet(_ vc: NSViewController) {
        guard let parentWindow = view.window else { return presentAsModalWindow(vc) }
        let w = NSWindow(contentViewController: vc)
        w.styleMask = [.titled]
        remember(vc, w)
        parentWindow.beginSheet(w)
    }
    open func presentAsModalWindow(_ vc: NSViewController) {
        let w = NSWindow(contentViewController: vc)
        w.styleMask = [.titled, .closable]
        remember(vc, w)
        NSApp.runModal(for: w)
    }
    open func present(_ vc: NSViewController, asPopoverRelativeTo rect: NSRect, of view: NSView, preferredEdge: NSRectEdge, behavior: NSPopover.Behavior) {
        let p = NSPopover()
        p.contentViewController = vc
        p.behavior = behavior
        presented.append(vc); vc.presenter = self
        p.show(relativeTo: rect, of: view, preferredEdge: preferredEdge)
    }
    open func present(_ vc: NSViewController, animator: Any) { presentAsModalWindow(vc) }
    open func presentViewControllerInWidget(_ vc: NSViewController) { presentAsSheet(vc) }
    private func remember(_ vc: NSViewController, _ w: NSWindow) {
        presented.append(vc)
        vc.presenter = self
        presentedWindows[ObjectIdentifier(vc)] = w
    }
    open func dismiss(_ vc: NSViewController) {
        presented.removeAll { $0 === vc }
        vc.presenter = nil
        guard let w = presentedWindows.removeValue(forKey: ObjectIdentifier(vc)) ?? vc.viewIfLoaded?.window else { return }
        if let parent = w.sheetParent { parent.endSheet(w) }
        else { if NSApp.modalWindow === w { NSApp.stopModal() }; w.close() }
        if let pop = vc.popover { pop.close() }
    }
    open func dismiss(_ sender: Any?) { if let presenter { presenter.dismiss(self) } else if let w = viewIfLoaded?.window { if let p = w.sheetParent { p.endSheet(w) } else { w.close() } } }
    weak var popover: NSPopover?

    // Segues from the storyboard.
    open func prepare(for segue: NSStoryboardSegue, sender: Any?) {}
    open func shouldPerformSegue(withIdentifier id: NSStoryboardSegue.Identifier, sender: Any?) -> Bool { true }
    open func performSegue(withIdentifier id: NSStoryboardSegue.Identifier, sender: Any?) {
        guard shouldPerformSegue(withIdentifier: id, sender: sender), let segue = storyboard?.segue(id, from: self) else { return }
        prepare(for: segue, sender: sender)
        segue.perform()
    }
    open override func supplementalTarget(forAction action: Selector, sender: Any?) -> Any? { nil }
}
/// Which controller a view belongs to, for the responder chain.
nonisolated(unsafe) var viewOwner: [ObjectIdentifier: NSViewController] = [:]

open class NSTitlebarAccessoryHolder {}

// MARK: Window controllers

open class NSWindowController: NSResponder, NSSeguePerforming {
    private var window_: NSWindow?
    open var window: NSWindow? {
        get { if window_ == nil, !loading { loadWindowIfNeeded() }; return window_ }
        set {
            window_?.windowController = nil
            window_ = newValue
            if let w = newValue {
                w.windowController = self
                w.nextResponder = self
                if let doc = document as? NSDocument { synchronizeWindowTitleWithDocumentName(); w.isDocumentEdited = doc.isDocumentEdited }
            }
        }
    }
    open var windowNibName: NSNibName? { nibNameStore }
    open var windowNibPath: String? { nil }
    private var nibNameStore: NSNibName?
    private weak var nibOwner: AnyObject?
    open var owner: Any? { nibOwner ?? self }
    open var windowFrameAutosaveName = ""
    open var shouldCascadeWindows = true
    open var shouldCloseDocument = false
    open var isWindowLoaded: Bool { window_ != nil }
    open var contentViewController: NSViewController? {
        get { window?.contentViewController }
        set { window?.contentViewController = newValue }
    }
    open var storyboard: NSStoryboard? { storyboardStore }
    var storyboardStore: NSStoryboard?
    open var document: AnyObject? {
        didSet { if isWindowLoaded { synchronizeWindowTitleWithDocumentName() } }
    }
    private var loading = false

    public init(window: NSWindow?) { super.init(); self.window = window }
    public convenience override init() { self.init(window: nil) }
    public convenience init(windowNibName: NSNibName) { self.init(window: nil); nibNameStore = windowNibName }
    public convenience init(windowNibName: NSNibName, owner: Any) { self.init(windowNibName: windowNibName); nibOwner = owner as AnyObject }
    public required init?(coder: NSCoder) { super.init(coder: coder) }
    open func loadWindow() {
        guard let name = windowNibName, let nib = NSNib(nibNamed: name, bundle: nil) else { return }
        var objects: NSArray?
        _ = nib.instantiate(withOwner: owner, topLevelObjects: &objects)
        if window_ == nil, let w = (objects as? [Any])?.compactMap({ $0 as? NSWindow }).first { window = w }
    }
    open func loadWindowIfNeeded() {
        guard window_ == nil, !loading else { return }
        loading = true
        windowWillLoad()
        loadWindow()
        loading = false
        if window_ != nil { windowDidLoad() }
    }
    open func windowWillLoad() {}
    open func windowDidLoad() {}
    open func showWindow(_ sender: Any?) {
        guard let w = window else { return }
        if shouldCascadeWindows, !w.isVisible, let last = NSApp.windows.last(where: { $0 !== w && $0.isVisible }) {
            w.setFrameTopLeftPoint(w.cascadeTopLeft(from: NSPoint(x: last.frame.minX, y: last.frame.maxY)))
        }
        w.makeKeyAndOrderFront(sender)
    }
    open func close() { window_?.close() }
    open func dismissController(_ sender: Any?) { close() }
    open func setDocumentEdited(_ edited: Bool) { window_?.isDocumentEdited = edited }
    open func synchronizeWindowTitleWithDocumentName() {
        guard let w = window_, let doc = document as? NSDocument else { return }
        w.title = windowTitle(forDocumentDisplayName: doc.displayName)
        w.representedURL = doc.fileURL
    }
    open func windowTitle(forDocumentDisplayName name: String) -> String { name }
    func windowShouldCloseFromController() -> Bool { true }
    /// The window closed: the document may go too.
    func windowClosed() {
        if let doc = document as? NSDocument {
            doc.removeWindowController(self)
            if shouldCloseDocument || doc.windowControllers.isEmpty { doc.close() }
        }
    }
    open func prepare(for segue: NSStoryboardSegue, sender: Any?) {}
    open func shouldPerformSegue(withIdentifier id: NSStoryboardSegue.Identifier, sender: Any?) -> Bool { true }
    open func performSegue(withIdentifier id: NSStoryboardSegue.Identifier, sender: Any?) {
        guard shouldPerformSegue(withIdentifier: id, sender: sender), let segue = storyboard?.segue(id, from: self) else { return }
        prepare(for: segue, sender: sender)
        segue.perform()
    }
    open func newWindowForTab(_ sender: Any?) {}
}

// MARK: Split views

public protocol NSSplitViewDelegate: AnyObject {
    func splitView(_ splitView: NSSplitView, canCollapseSubview subview: NSView) -> Bool
    func splitView(_ splitView: NSSplitView, constrainMinCoordinate p: CGFloat, ofSubviewAt i: Int) -> CGFloat
    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate p: CGFloat, ofSubviewAt i: Int) -> CGFloat
    func splitView(_ splitView: NSSplitView, shouldAdjustSizeOfSubview view: NSView) -> Bool
    func splitViewDidResizeSubviews(_ n: Notification)
}
extension NSSplitViewDelegate {
    public func splitView(_ splitView: NSSplitView, canCollapseSubview subview: NSView) -> Bool { false }
    public func splitView(_ splitView: NSSplitView, constrainMinCoordinate p: CGFloat, ofSubviewAt i: Int) -> CGFloat { p }
    public func splitView(_ splitView: NSSplitView, constrainMaxCoordinate p: CGFloat, ofSubviewAt i: Int) -> CGFloat { p }
    public func splitView(_ splitView: NSSplitView, shouldAdjustSizeOfSubview view: NSView) -> Bool { true }
    public func splitViewDidResizeSubviews(_ n: Notification) {}
}

/// Views side by side or one above another, with dividers the user drags.
open class NSSplitView: NSView, @unchecked Sendable {
    public enum DividerStyle: Int, Sendable { case thick = 1, thin, paneSplitter }
    public static let didResizeSubviewsNotification = Notification.Name("NSSplitViewDidResizeSubviewsNotification")
    public static let willResizeSubviewsNotification = Notification.Name("NSSplitViewWillResizeSubviewsNotification")
    open var isVertical = false { didSet { adjustSubviews() } }
    open var dividerStyle = DividerStyle.thin { didSet { adjustSubviews() } }
    open var dividerThickness: CGFloat { dividerStyle == .thick ? 9 : dividerStyle == .paneSplitter ? 6 : 1 }
    open var dividerColor: NSColor { .separatorColor }
    open weak var delegate: NSSplitViewDelegate?
    open var arrangesAllSubviews = true
    open var autosaveName: String?
    public private(set) var arrangedSubviews: [NSView] = []
    /// What part of the length each view had, to keep as the split view grows.
    private var holding: [ObjectIdentifier: Float] = [:]
    open override var isFlipped: Bool { true }
    private var dragging: (index: Int, start: CGFloat, positions: [CGFloat])?

    open func addArrangedSubview(_ v: NSView) { insertArrangedSubview(v, at: arrangedSubviews.count) }
    open func insertArrangedSubview(_ v: NSView, at i: Int) {
        arrangedSubviews.insert(v, at: min(i, arrangedSubviews.count))
        if v.superview !== self { addSubview(v) }
        v.translatesAutoresizingMaskIntoConstraints = true
        adjustSubviews()
    }
    open func removeArrangedSubview(_ v: NSView) { arrangedSubviews.removeAll { $0 === v }; adjustSubviews() }
    open override func didAddSubview(_ v: NSView) {
        super.didAddSubview(v)
        if arrangesAllSubviews, !arrangedSubviews.contains(where: { $0 === v }) { arrangedSubviews.append(v); v.translatesAutoresizingMaskIntoConstraints = true; adjustSubviews() }
    }
    open override func willRemoveSubview(_ v: NSView) { arrangedSubviews.removeAll { $0 === v }; super.willRemoveSubview(v) }
    open func setHoldingPriority(_ p: NSLayoutConstraint.Priority, forSubviewAt i: Int) { if arrangedSubviews.indices.contains(i) { holding[ObjectIdentifier(arrangedSubviews[i])] = p.rawValue } }
    open func holdingPriorityForSubview(at i: Int) -> NSLayoutConstraint.Priority { .init(arrangedSubviews.indices.contains(i) ? holding[ObjectIdentifier(arrangedSubviews[i])] ?? 250 : 250) }
    open func isSubviewCollapsed(_ v: NSView) -> Bool { v.isHidden }
    private func length(_ r: NSRect) -> CGFloat { isVertical ? r.width : r.height }
    /// Shares the length out: views keep their sizes, and the one most willing to change takes up the rest.
    open func adjustSubviews() {
        let shown = arrangedSubviews.filter { !$0.isHidden }
        guard !shown.isEmpty else { return }
        let total = length(bounds) - dividerThickness * CGFloat(shown.count - 1)
        var sizes = shown.map { max(0, length($0.frame)) }
        let sum = sizes.reduce(0, +)
        if sum <= 0 { sizes = Array(repeating: total / CGFloat(shown.count), count: shown.count) }
        else if abs(sum - total) > 0.5 {
            let lowest = shown.indices.min { (holding[ObjectIdentifier(shown[$0])] ?? 250) < (holding[ObjectIdentifier(shown[$1])] ?? 250) } ?? shown.count - 1
            let others = sizes.enumerated().filter { $0.offset != lowest }.reduce(0) { $0 + $1.element }
            sizes[lowest] = max(0, total - others)
            if total - others < 0 { let s = total / sum; sizes = sizes.map { $0 * s } }
        }
        place(shown, sizes)
    }
    private func place(_ shown: [NSView], _ sizes: [CGFloat]) {
        var at: CGFloat = 0
        for (v, s) in zip(shown, sizes) {
            v.frame = isVertical ? NSRect(x: at, y: 0, width: s, height: bounds.height) : NSRect(x: 0, y: at, width: bounds.width, height: s)
            at += s + dividerThickness
        }
        let n = Notification(name: NSSplitView.didResizeSubviewsNotification, object: self)
        delegate?.splitViewDidResizeSubviews(n)
        needsDisplay = true
    }
    open override func resizeSubviews(withOldSize old: NSSize) { adjustSubviews() }
    open func minPossiblePositionOfDivider(at i: Int) -> CGFloat { 0 }
    open func maxPossiblePositionOfDivider(at i: Int) -> CGFloat { length(bounds) }
    open func setPosition(_ p: CGFloat, ofDividerAt i: Int) {
        let shown = arrangedSubviews.filter { !$0.isHidden }
        guard i >= 0, i < shown.count - 1 else { return }
        var p = p
        if let d = delegate {
            p = max(p, d.splitView(self, constrainMinCoordinate: minPossiblePositionOfDivider(at: i), ofSubviewAt: i))
            p = min(p, d.splitView(self, constrainMaxCoordinate: maxPossiblePositionOfDivider(at: i), ofSubviewAt: i))
        }
        var sizes = shown.map { length($0.frame) }
        let start = shown[..<i].reduce(0) { $0 + length($1.frame) + dividerThickness }
        let pair = sizes[i] + sizes[i + 1]
        sizes[i] = max(0, min(pair, p - start))
        sizes[i + 1] = pair - sizes[i]
        place(shown, sizes)
    }
    open func drawDivider(in rect: NSRect) { dividerColor.setFill(); NSRectFill(rect) }
    open override func draw(_ dirtyRect: NSRect) {
        for v in arrangedSubviews.filter({ !$0.isHidden }).dropLast() {
            let r = isVertical ? NSRect(x: v.frame.maxX, y: 0, width: dividerThickness, height: bounds.height) : NSRect(x: 0, y: v.frame.maxY, width: bounds.width, height: dividerThickness)
            drawDivider(in: r)
        }
    }
    private func divider(at p: NSPoint) -> Int? {
        for (i, v) in arrangedSubviews.filter({ !$0.isHidden }).dropLast().enumerated() {
            let edge = isVertical ? v.frame.maxX : v.frame.maxY
            if abs((isVertical ? p.x : p.y) - edge - dividerThickness / 2) < max(4, dividerThickness) { return i }
        }
        return nil
    }
    open override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        if bounds.contains(local), divider(at: local) != nil { return self }
        return super.hitTest(point)
    }
    open override func resetCursorRects() {
        for v in arrangedSubviews.filter({ !$0.isHidden }).dropLast() {
            let r = isVertical ? NSRect(x: v.frame.maxX - 3, y: 0, width: dividerThickness + 6, height: bounds.height) : NSRect(x: 0, y: v.frame.maxY - 3, width: bounds.width, height: dividerThickness + 6)
            addCursorRect(r, cursor: isVertical ? .resizeLeftRight : .resizeUpDown)
        }
    }
    open override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let i = divider(at: p) { dragging = (i, isVertical ? p.x : p.y, []) }
    }
    open override func mouseDragged(with event: NSEvent) {
        guard let d = dragging else { return }
        let p = convert(event.locationInWindow, from: nil)
        setPosition(isVertical ? p.x : p.y, ofDividerAt: d.index)
    }
    open override func mouseUp(with event: NSEvent) { dragging = nil }
}

open class NSSplitViewItem: NSObject, @unchecked Sendable {
    public enum Behavior: Int, Sendable { case `default`, sidebar, contentList, inspector }
    public enum CollapseBehavior: Int, Sendable { case `default`, preferResizingSplitViewWithFixedSiblings, preferResizingSiblingsWithFixedSplitView, useConstraints }
    public let viewController: NSViewController
    public let behavior: Behavior
    open var isCollapsed = false { didSet { viewController.view.isHidden = isCollapsed; owner?.splitView.adjustSubviews() } }
    open var canCollapse = false
    open var collapseBehavior = CollapseBehavior.default
    open var minimumThickness: CGFloat = -1
    open var maximumThickness: CGFloat = -1
    open var preferredThicknessFraction: CGFloat = -1
    open var holdingPriority = NSLayoutConstraint.Priority(250)
    open var automaticMaximumThickness: CGFloat = -1
    open var isSpringLoaded = false
    open var allowsFullHeightLayout = true
    open var titlebarSeparatorStyle = 0
    weak var owner: NSSplitViewController?
    public init(viewController: NSViewController) { self.viewController = viewController; behavior = .default }
    init(viewController: NSViewController, behavior: Behavior) { (self.viewController, self.behavior) = (viewController, behavior); if behavior == .sidebar { canCollapse = true; holdingPriority = .init(260) } }
    public static func sidebarWithViewController(_ vc: NSViewController) -> NSSplitViewItem { NSSplitViewItem(viewController: vc, behavior: .sidebar) }
    public convenience init(sidebarWithViewController vc: NSViewController) { self.init(viewController: vc, behavior: .sidebar) }
    public convenience init(contentListWithViewController vc: NSViewController) { self.init(viewController: vc, behavior: .contentList) }
    public convenience init(inspectorWithViewController vc: NSViewController) { self.init(viewController: vc, behavior: .inspector) }
}

open class NSSplitViewController: NSViewController, NSSplitViewDelegate {
    open var splitView = NSSplitView(frame: NSRect(x: 0, y: 0, width: 600, height: 400)) { didSet { splitView.delegate = self } }
    public private(set) var splitViewItems: [NSSplitViewItem] = []
    open var minimumThicknessForInlineSidebars: CGFloat = 0
    open override func loadView() {
        super.loadView()
        if !isViewLoaded {
            splitView.isVertical = true
            splitView.delegate = self
            view = splitView
        }
    }
    open func addSplitViewItem(_ item: NSSplitViewItem) { insertSplitViewItem(item, at: splitViewItems.count) }
    open func insertSplitViewItem(_ item: NSSplitViewItem, at i: Int) {
        item.owner = self
        splitViewItems.insert(item, at: min(i, splitViewItems.count))
        addChild(item.viewController)
        let v = item.viewController.view
        if item.preferredThicknessFraction > 0 || v.frame.width == 0 { v.frame.size.width = item.behavior == .sidebar ? 220 : 400 }
        splitView.insertArrangedSubview(v, at: i)
        splitView.setHoldingPriority(item.holdingPriority, forSubviewAt: i)
    }
    open func removeSplitViewItem(_ item: NSSplitViewItem) {
        splitViewItems.removeAll { $0 === item }
        item.viewController.view.removeFromSuperview()
        item.viewController.removeFromParent()
    }
    open func splitViewItem(for vc: NSViewController) -> NSSplitViewItem? { splitViewItems.first { $0.viewController === vc } }
    open func toggleSidebar(_ sender: Any?) { if let s = splitViewItems.first(where: { $0.behavior == .sidebar }) { s.isCollapsed.toggle() } }
    open func toggleInspector(_ sender: Any?) { if let s = splitViewItems.first(where: { $0.behavior == .inspector }) { s.isCollapsed.toggle() } }
    open func splitView(_ splitView: NSSplitView, canCollapseSubview subview: NSView) -> Bool { splitViewItems.first { $0.viewController.view === subview }?.canCollapse ?? false }
    open func splitView(_ splitView: NSSplitView, constrainMinCoordinate p: CGFloat, ofSubviewAt i: Int) -> CGFloat {
        guard splitViewItems.indices.contains(i) else { return p }
        let start = splitViewItems[..<i].reduce(0) { $0 + $1.viewController.view.frame.width + splitView.dividerThickness }
        return max(p, start + max(0, splitViewItems[i].minimumThickness))
    }
    open func splitView(_ splitView: NSSplitView, constrainMaxCoordinate p: CGFloat, ofSubviewAt i: Int) -> CGFloat {
        guard splitViewItems.indices.contains(i), splitViewItems[i].maximumThickness > 0 else { return p }
        let start = splitViewItems[..<i].reduce(0) { $0 + $1.viewController.view.frame.width + splitView.dividerThickness }
        return min(p, start + splitViewItems[i].maximumThickness)
    }
    open func splitView(_ splitView: NSSplitView, shouldAdjustSizeOfSubview view: NSView) -> Bool { true }
    open func splitViewDidResizeSubviews(_ n: Notification) {}
}

// MARK: Tab views

public protocol NSTabViewDelegate: AnyObject {
    func tabView(_ tabView: NSTabView, shouldSelect item: NSTabViewItem?) -> Bool
    func tabView(_ tabView: NSTabView, willSelect item: NSTabViewItem?)
    func tabView(_ tabView: NSTabView, didSelect item: NSTabViewItem?)
    func tabViewDidChangeNumberOfTabViewItems(_ tabView: NSTabView)
}
extension NSTabViewDelegate {
    public func tabView(_ tabView: NSTabView, shouldSelect item: NSTabViewItem?) -> Bool { true }
    public func tabView(_ tabView: NSTabView, willSelect item: NSTabViewItem?) {}
    public func tabView(_ tabView: NSTabView, didSelect item: NSTabViewItem?) {}
    public func tabViewDidChangeNumberOfTabViewItems(_ tabView: NSTabView) {}
}

open class NSTabViewItem: NSObject, @unchecked Sendable {
    open var identifier: Any?
    open var label = "" { didSet { tabView?.tabsChanged() } }
    open var toolTip: String?
    open var image: NSImage?
    open var view: NSView?
    open var viewController: NSViewController? { didSet { view = viewController?.view } }
    open var initialFirstResponder: NSView?
    open weak var tabView: NSTabView?
    public init(identifier: Any?) { self.identifier = identifier }
    public convenience override init() { self.init(identifier: nil) }
    public convenience init(viewController vc: NSViewController) { self.init(identifier: nil); viewController = vc; view = vc.view; label = vc.title ?? "" }
}

/// Pages chosen with a segmented control along the top, as in settings windows.
open class NSTabView: NSView, @unchecked Sendable {
    public enum TabType: UInt, Sendable { case topTabsBezelBorder, leftTabsBezelBorder, bottomTabsBezelBorder, rightTabsBezelBorder, noTabsBezelBorder, noTabsLineBorder, noTabsNoBorder }
    public enum TabPosition: UInt, Sendable { case none, top, left, bottom, right }
    open weak var delegate: NSTabViewDelegate?
    public private(set) var tabViewItems: [NSTabViewItem] = []
    public private(set) var selectedTabViewItem: NSTabViewItem?
    open var tabViewType = TabType.topTabsBezelBorder { didSet { tabsChanged() } }
    open var tabPosition = TabPosition.top
    open var drawsBackground = true
    open var allowsTruncatedLabels = true
    open var font = NSFont.systemFont(ofSize: 13)
    open var controlSize = NSControl.ControlSize.regular
    open var numberOfTabViewItems: Int { tabViewItems.count }
    open override var isFlipped: Bool { true }
    private var bar: NSSegmentedControl?
    open func addTabViewItem(_ item: NSTabViewItem) { insertTabViewItem(item, at: tabViewItems.count) }
    open func insertTabViewItem(_ item: NSTabViewItem, at i: Int) {
        item.tabView = self
        tabViewItems.insert(item, at: min(i, tabViewItems.count))
        tabsChanged()
        if selectedTabViewItem == nil { selectTabViewItem(item) }
        delegate?.tabViewDidChangeNumberOfTabViewItems(self)
    }
    open func removeTabViewItem(_ item: NSTabViewItem) {
        tabViewItems.removeAll { $0 === item }
        if selectedTabViewItem === item { item.view?.removeFromSuperview(); selectedTabViewItem = nil; if let f = tabViewItems.first { selectTabViewItem(f) } }
        tabsChanged()
        delegate?.tabViewDidChangeNumberOfTabViewItems(self)
    }
    open func indexOfTabViewItem(_ item: NSTabViewItem) -> Int { tabViewItems.firstIndex { $0 === item } ?? NSNotFound }
    open func indexOfTabViewItem(withIdentifier id: Any) -> Int { tabViewItems.firstIndex { ($0.identifier as? AnyHashable) == (id as? AnyHashable) } ?? NSNotFound }
    open func tabViewItem(at i: Int) -> NSTabViewItem { tabViewItems[i] }
    open func selectTabViewItem(at i: Int) { if tabViewItems.indices.contains(i) { selectTabViewItem(tabViewItems[i]) } }
    open func selectTabViewItem(withIdentifier id: Any) { selectTabViewItem(at: indexOfTabViewItem(withIdentifier: id)) }
    open func selectFirstTabViewItem(_ sender: Any?) { selectTabViewItem(at: 0) }
    open func selectLastTabViewItem(_ sender: Any?) { selectTabViewItem(at: tabViewItems.count - 1) }
    open func selectNextTabViewItem(_ sender: Any?) { if let s = selectedTabViewItem { selectTabViewItem(at: indexOfTabViewItem(s) + 1) } }
    open func selectPreviousTabViewItem(_ sender: Any?) { if let s = selectedTabViewItem { selectTabViewItem(at: indexOfTabViewItem(s) - 1) } }
    open func selectTabViewItem(_ item: NSTabViewItem?) {
        guard item !== selectedTabViewItem, delegate?.tabView(self, shouldSelect: item) ?? true else { return }
        delegate?.tabView(self, willSelect: item)
        selectedTabViewItem?.view?.removeFromSuperview()
        selectedTabViewItem = item
        if let v = item?.view { addSubview(v); v.frame = contentRect; v.autoresizingMask = [.width, .height] }
        if let item, let i = tabViewItems.firstIndex(where: { $0 === item }) { bar?.selectedSegment = i }
        delegate?.tabView(self, didSelect: item)
    }
    open var contentRect: NSRect {
        let top: CGFloat = showsTabs ? 34 : 0
        return NSRect(x: 0, y: top, width: bounds.width, height: max(0, bounds.height - top))
    }
    private var showsTabs: Bool { [.topTabsBezelBorder, .bottomTabsBezelBorder, .leftTabsBezelBorder, .rightTabsBezelBorder].contains(tabViewType) }
    func tabsChanged() {
        bar?.removeFromSuperview()
        bar = nil
        guard showsTabs, !tabViewItems.isEmpty else { return }
        let b = NSSegmentedControl(labels: tabViewItems.map(\.label), trackingMode: .selectOne, target: nil, action: nil)
        b.onSelect = { [weak self] i in self?.selectTabViewItem(at: i) }
        if let s = selectedTabViewItem { b.selectedSegment = indexOfTabViewItem(s) }
        addSubview(b)
        bar = b
        resizeSubviews(withOldSize: bounds.size)
    }
    open override func resizeSubviews(withOldSize old: NSSize) {
        if let bar { let w = min(bounds.width - 20, max(120, bar.intrinsicContentSize.width)); bar.frame = NSRect(x: (bounds.width - w) / 2, y: 4, width: w, height: 26) }
        selectedTabViewItem?.view?.frame = contentRect
    }
    open override func draw(_ dirtyRect: NSRect) {
        guard tabViewType != .noTabsNoBorder else { return }
        let r = contentRect.insetBy(dx: 0.5, dy: 0.5)
        let p = NSBezierPath(roundedRect: showsTabs ? NSRect(x: r.minX, y: r.minY - 16, width: r.width, height: r.height + 16) : r, xRadius: 6, yRadius: 6)
        NSColor.labelColor.withAlphaComponent(0.03).setFill(); p.fill()
        NSColor.separatorColor.setStroke(); p.stroke()
    }
}

open class NSTabViewController: NSViewController, NSTabViewDelegate {
    public enum TabStyle: Int, Sendable { case segmentedControlOnTop, segmentedControlOnBottom, toolbar, unspecified }
    open var tabStyle = TabStyle.segmentedControlOnTop
    open var tabView = NSTabView(frame: NSRect(x: 0, y: 0, width: 500, height: 400))
    open var tabViewItems: [NSTabViewItem] { tabView.tabViewItems }
    open var selectedTabViewItemIndex: Int {
        get { tabView.selectedTabViewItem.map { tabView.indexOfTabViewItem($0) } ?? -1 }
        set { tabView.selectTabViewItem(at: newValue) }
    }
    open var transitionOptions: TransitionOptions = []
    open var canPropagateSelectedChildViewControllerTitle = true
    open override func loadView() { super.loadView(); if !isViewLoaded { tabView.delegate = self; view = tabView } }
    open func addTabViewItem(_ item: NSTabViewItem) { if let vc = item.viewController { addChild(vc) }; tabView.addTabViewItem(item) }
    open func insertTabViewItem(_ item: NSTabViewItem, at i: Int) { if let vc = item.viewController { addChild(vc) }; tabView.insertTabViewItem(item, at: i) }
    open func removeTabViewItem(_ item: NSTabViewItem) { item.viewController?.removeFromParent(); tabView.removeTabViewItem(item) }
    open func tabViewItem(for vc: NSViewController) -> NSTabViewItem? { tabViewItems.first { $0.viewController === vc } }
    open override func addChild(_ child: NSViewController) {
        super.addChild(child)
        if tabViewItem(for: child) == nil, isViewLoaded { tabView.addTabViewItem(NSTabViewItem(viewController: child)) }
    }
    open func tabView(_ tabView: NSTabView, shouldSelect item: NSTabViewItem?) -> Bool { true }
    open func tabView(_ tabView: NSTabView, willSelect item: NSTabViewItem?) {}
    open func tabView(_ tabView: NSTabView, didSelect item: NSTabViewItem?) {
        if canPropagateSelectedChildViewControllerTitle, let t = item?.viewController?.title { title = t }
    }
}

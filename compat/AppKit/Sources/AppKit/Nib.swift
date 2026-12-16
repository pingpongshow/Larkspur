import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
import UniformTypeIdentifiers

/// Reads Interface Builder's source files, `.xib` and `.storyboard`, which a port keeps
/// as they are (there is no `ibtool` here to compile them to `.nib`): the objects they
/// describe are made, their attributes set, and outlets, actions and constraints connected.
open class NSNib: NSObject, @unchecked Sendable {
    public typealias Name = String
    let objects: XMLElement
    let bundle: Bundle
    /// For a table's cell views: the objects of the nib around them, which their connections may name.
    weak var outer: NibLoader?
    nonisolated(unsafe) static var cellTemplates: [ObjectIdentifier: [String: NSNib]] = [:]

    init(objects: XMLElement, bundle: Bundle, outer: NibLoader? = nil) { (self.objects, self.bundle, self.outer) = (objects, bundle, outer) }
    public convenience init?(nibNamed name: Name, bundle: Bundle?) {
        let b = bundle ?? .app
        let base = (name as NSString).deletingPathExtension
        guard let path = b.path(forResource: base, ofType: "xib") ?? b.path(forResource: name, ofType: nil) ?? NSNib.localized(base, b),
              let data = FileManager.default.contents(atPath: path) else { return nil }
        self.init(nibData: data, bundle: b)
    }
    public convenience init?(nibData data: Data, bundle: Bundle?) {
        guard let doc = try? XMLDocument(data: data, options: []), let objects = doc.rootElement()?.elements(forName: "objects").first else { return nil }
        self.init(objects: objects, bundle: bundle ?? .app)
    }
    static func localized(_ name: String, _ b: Bundle) -> String? {
        for lang in ["Base", "en", "English"] { if let p = b.path(forResource: name, ofType: "xib", inDirectory: "\(lang).lproj") { return p } }
        return nil
    }
    @discardableResult
    open func instantiate(withOwner owner: Any?, topLevelObjects: AutoreleasingUnsafeMutablePointer<NSArray?>?) -> Bool {
        let loader = NibLoader(owner: owner as AnyObject?, bundle: bundle, outer: outer)
        let top = loader.load(objects)
        topLevelObjects?.pointee = top as NSArray
        return true
    }
}

extension Bundle {
    @discardableResult
    public func loadNibNamed(_ name: NSNib.Name, owner: Any?, topLevelObjects: AutoreleasingUnsafeMutablePointer<NSArray?>?) -> Bool {
        guard let nib = NSNib(nibNamed: name, bundle: self) else { return false }
        return nib.instantiate(withOwner: owner, topLevelObjects: topLevelObjects)
    }
}

/// A coder that a nib's objects are made with: what `init?(coder:)` gets.
final class NibCoder: NSCoder, @unchecked Sendable {
    let element: XMLElement
    init(_ element: XMLElement) { self.element = element; super.init() }
    override var allowsKeyedCoding: Bool { true }
    override func containsValue(forKey key: String) -> Bool { element.attribute(forName: key) != nil }
    override func decodeObject(forKey key: String) -> Any? { element.attribute(forName: key)?.stringValue }
    override func decodeBool(forKey key: String) -> Bool { element.attribute(forName: key)?.stringValue == "YES" }
    override func decodeInteger(forKey key: String) -> Int { Int(element.attribute(forName: key)?.stringValue ?? "") ?? 0 }
    override func decodeDouble(forKey key: String) -> Double { Double(element.attribute(forName: key)?.stringValue ?? "") ?? 0 }
}

// MARK: Storyboards

open class NSStoryboard: NSObject, @unchecked Sendable {
    public typealias Name = String
    public typealias SceneIdentifier = String
    nonisolated(unsafe) public private(set) static var main: NSStoryboard? = (Bundle.app.object(forInfoDictionaryKey: "NSMainStoryboardFile") as? String).flatMap { NSStoryboard(file: $0, bundle: .app) }
    let root: XMLElement
    let bundle: Bundle
    /// Objects made for one scene, so its segues can find the controllers.
    var scenes: [String: XMLElement] = [:]

    public convenience init(name: Name, bundle: Bundle?) {
        if let made = NSStoryboard(file: name, bundle: bundle ?? .app) { self.init(copying: made) }
        else { fatalError("There is no storyboard named “\(name)” in \((bundle ?? .app).bundlePath).") }
    }
    private init(copying other: NSStoryboard) { (root, bundle, scenes) = (other.root, other.bundle, other.scenes) }
    init?(file name: String, bundle: Bundle) {
        let base = (name as NSString).deletingPathExtension
        var path = bundle.path(forResource: base, ofType: "storyboard")
        if path == nil { for lang in ["Base", "en"] { path = path ?? bundle.path(forResource: base, ofType: "storyboard", inDirectory: "\(lang).lproj") } }
        guard let path, let data = FileManager.default.contents(atPath: path), let doc = try? XMLDocument(data: data, options: []), let root = doc.rootElement() else { return nil }
        (self.root, self.bundle) = (root, bundle)
        for scene in root.elements(forName: "scenes").first?.elements(forName: "scene") ?? [] {
            guard let objects = scene.elements(forName: "objects").first else { continue }
            for e in objects.children?.compactMap({ $0 as? XMLElement }) ?? [] {
                if let id = e.attribute(forName: "id")?.stringValue { scenes[id] = objects }
                if let sid = e.attribute(forName: "storyboardIdentifier")?.stringValue { scenes["sb:" + sid] = objects }
            }
        }
    }
    open func instantiateInitialController() -> Any? {
        guard let id = root.attribute(forName: "initialViewController")?.stringValue else {
            // A storyboard with only the app scene: make that, for its menu and delegate.
            loadApplicationScene()
            return nil
        }
        loadApplicationScene()
        return instantiate(sceneWith: id)
    }
    open func instantiateInitialController<T>(creator: ((NSCoder) -> T?)? = nil) -> T? { instantiateInitialController() as? T }
    open func instantiateController(withIdentifier id: SceneIdentifier) -> Any {
        guard let objects = scenes["sb:" + id] else { fatalError("Storyboard has no scene with identifier “\(id)”.") }
        let controller = objects.children?.compactMap({ $0 as? XMLElement }).first { $0.attribute(forName: "storyboardIdentifier")?.stringValue == id }
        return instantiate(sceneWith: controller?.attribute(forName: "id")?.stringValue ?? "") as Any
    }
    open func instantiateController<T>(identifier id: SceneIdentifier, creator: ((NSCoder) -> T?)? = nil) -> T { instantiateController(withIdentifier: id) as! T }
    private var applicationLoaded = false
    /// The scene with the application object: the main menu and the app's delegate.
    func loadApplicationScene() {
        guard !applicationLoaded else { return }
        applicationLoaded = true
        for scene in root.elements(forName: "scenes").first?.elements(forName: "scene") ?? [] {
            guard let objects = scene.elements(forName: "objects").first, !objects.elements(forName: "application").isEmpty else { continue }
            let loader = NibLoader(owner: NSApp, bundle: bundle, outer: nil)
            loader.storyboard = self
            _ = loader.load(objects)
        }
    }
    /// Makes the controller with this id, and what its scene holds.
    func instantiate(sceneWith id: String) -> AnyObject? {
        guard let objects = scenes[id] else { return nil }
        let loader = NibLoader(owner: nil, bundle: bundle, outer: nil)
        loader.storyboard = self
        _ = loader.load(objects)
        return loader.objects[id]
    }
    /// The segue with this identifier from a controller of this storyboard.
    func segue(_ identifier: String, from source: AnyObject) -> NSStoryboardSegue? {
        segues[ObjectIdentifier(source)]?[identifier].map { make in make() }
    }
    var segues: [ObjectIdentifier: [String: () -> NSStoryboardSegue]] = [:]
}

open class NSStoryboardSegue: NSObject, @unchecked Sendable {
    public typealias Identifier = String
    public let identifier: Identifier?
    public let sourceController: Any
    public let destinationController: Any
    let kind: String
    var anchor: NSView?
    public init(identifier: Identifier, source: Any, destination: Any) { (self.identifier, sourceController, destinationController, kind) = (identifier, source, destination, "custom") }
    init(identifier: Identifier?, source: Any, destination: Any, kind: String) { (self.identifier, sourceController, destinationController, self.kind) = (identifier, source, destination, kind) }
    open func perform() {
        let src = sourceController as? NSViewController ?? (sourceController as? NSWindowController)?.contentViewController
        if let wc = destinationController as? NSWindowController {
            if kind == "sheet", let parent = src?.view.window ?? (sourceController as? NSWindowController)?.window, let w = wc.window { parent.beginSheet(w) }
            else if kind == "modal", let w = wc.window { NSApp.runModal(for: w) }
            else { wc.showWindow(sourceController) }
            return
        }
        guard let vc = destinationController as? NSViewController, let src else { return }
        switch kind {
        case "sheet": src.presentAsSheet(vc)
        case "modal": src.presentAsModalWindow(vc)
        case "popover":
            let anchor = self.anchor ?? src.view
            src.present(vc, asPopoverRelativeTo: anchor.bounds, of: anchor, preferredEdge: .maxX, behavior: .transient)
        default:
            let w = NSWindow(contentViewController: vc)
            w.makeKeyAndOrderFront(sourceController)
        }
    }
}

// MARK: Loading

final class NibLoader {
    let owner: AnyObject?
    let bundle: Bundle
    weak var outer: NibLoader?
    weak var storyboard: NSStoryboard?
    var objects: [String: AnyObject] = [:]
    private var made: [AnyObject] = []
    /// View controllers the file makes (not its owner), for viewDidLoad.
    private var controllers: [NSViewController] = []
    private var windowControllers: [NSWindowController] = []
    private var connections: [(XMLElement, AnyObject)] = []
    private var constraintLists: [(XMLElement, NSView)] = []
    private var later: [() -> Void] = []
    private var visibleWindows: [NSWindow] = []

    init(owner: AnyObject?, bundle: Bundle, outer: NibLoader?) { (self.owner, self.bundle, self.outer) = (owner, bundle, outer) }

    /// Makes what `<objects>` holds; the top-level objects come back.
    func load(_ list: XMLElement) -> [Any] {
        var top: [Any] = []
        for e in elements(list) {
            switch e.attribute(forName: "id")?.stringValue {
            case "-2": if let owner { objects["-2"] = owner; record(e, owner) }; continue
            case "-1": continue
            case "-3": objects["-3"] = NSApp; record(e, NSApp); continue
            default: break
            }
            if e.attribute(forName: "sceneMemberID")?.stringValue == "firstResponder" { continue }
            if let o = make(e, parent: nil) { top.append(o) }
        }
        connect()
        for o in made { (o as? NSResponder)?.awakeFromNib(); if !(o is NSResponder) { _ = ObjCRuntime.perform(o, Selector("awakeFromNib")) } }
        // A controller whose view came with it from the file has it loaded now, outlets and all:
        // as in AppKit, it hears viewDidLoad once, after awakeFromNib and before its window shows.
        for vc in controllers where vc.isViewLoaded { vc.viewDidLoad() }
        // So with a window controller and the window that came with it: windowDidLoad.
        for wc in windowControllers where wc.isWindowLoaded { wc.windowDidLoad() }
        for w in visibleWindows { w.makeKeyAndOrderFront(nil) }
        return top
    }
    private func elements(_ e: XMLElement) -> [XMLElement] { e.children?.compactMap { $0 as? XMLElement } ?? [] }
    private func attr(_ e: XMLElement, _ name: String) -> String? { e.attribute(forName: name)?.stringValue }
    private func yes(_ e: XMLElement, _ name: String) -> Bool? { attr(e, name).map { $0 == "YES" } }
    private func number(_ e: XMLElement, _ name: String) -> CGFloat? { attr(e, name).flatMap { Double($0) }.map { CGFloat($0) } }
    private func keyed(_ e: XMLElement, _ key: String) -> XMLElement? { elements(e).first { attr($0, "key") == key } }
    private func record(_ e: XMLElement, _ o: AnyObject) {
        if !elements(e).filter({ $0.name == "connections" || $0.name == "userDefinedRuntimeAttributes" }).isEmpty { connections.append((e, o)) }
    }
    func object(_ id: String) -> AnyObject? {
        if id == "-1" { return nil }
        return objects[id] ?? outer?.object(id)
    }

    // MARK: Values

    private func rect(_ e: XMLElement?) -> NSRect {
        guard let e else { return .zero }
        return NSRect(x: number(e, "x") ?? 0, y: number(e, "y") ?? 0, width: number(e, "width") ?? 0, height: number(e, "height") ?? 0)
    }
    private func size(_ e: XMLElement?) -> NSSize? {
        guard let e else { return nil }
        return NSSize(width: number(e, "width") ?? 0, height: number(e, "height") ?? 0)
    }
    func color(_ e: XMLElement?) -> NSColor? {
        guard let e else { return nil }
        if let name = attr(e, "name") {
            if attr(e, "catalog") == "System" || attr(e, "colorSpace") == "catalog" { return NSColor.system(named: name) ?? NSColor(named: name, bundle: bundle) }
            return NSColor(named: name, bundle: bundle) ?? NSColor.system(named: name)
        }
        let a = number(e, "alpha") ?? 1
        if let w = number(e, "white") { return NSColor(white: w, alpha: a) }
        if let r = number(e, "red"), let g = number(e, "green"), let b = number(e, "blue") {
            return attr(e, "customColorSpace") == "displayP3" ? NSColor(displayP3Red: r, green: g, blue: b, alpha: a) : NSColor(srgbRed: r, green: g, blue: b, alpha: a)
        }
        return nil
    }
    func font(_ e: XMLElement?) -> NSFont? {
        guard let e else { return nil }
        let size = number(e, "size")
        if let meta = attr(e, "metaFont") {
            switch meta {
            case "system", "message", "controlContent", "cellTitle": return .systemFont(ofSize: size ?? 13)
            case "systemBold": return .boldSystemFont(ofSize: size ?? 13)
            case "systemSemibold": return .systemFont(ofSize: size ?? 13, weight: .semibold)
            case "smallSystem", "toolTip", "label": return .systemFont(ofSize: size ?? 11)
            case "smallSystemBold": return .boldSystemFont(ofSize: size ?? 11)
            case "miniSystem": return .systemFont(ofSize: size ?? 9)
            case "menu", "menuBar", "titleBar": return .menuFont(ofSize: size ?? 13)
            case "fixedUser", "fixedSystem": return .userFixedPitchFont(ofSize: size ?? 12) ?? .monospacedSystemFont(ofSize: size ?? 12, weight: .regular)
            case "user": return .userFont(ofSize: size ?? 12) ?? .systemFont(ofSize: size ?? 12)
            default: return .systemFont(ofSize: size ?? 13)
            }
        }
        if let name = attr(e, "name") { return NSFont(name: name, size: size ?? 13) ?? .systemFont(ofSize: size ?? 13) }
        if let style = attr(e, "textStyle") {
            switch style {
            case "largeTitle": return .systemFont(ofSize: 26)
            case "title1": return .systemFont(ofSize: 22)
            case "title2": return .systemFont(ofSize: 17)
            case "title3": return .systemFont(ofSize: 15)
            case "headline": return .boldSystemFont(ofSize: 13)
            case "subheadline", "footnote", "caption1", "caption2": return .systemFont(ofSize: style.hasPrefix("caption") ? 10 : 11)
            default: return .systemFont(ofSize: 13)
            }
        }
        return nil
    }
    private func image(_ name: String?) -> NSImage? {
        guard let name, !name.isEmpty else { return nil }
        return NSImage(named: name) ?? NSImage(systemSymbolName: name, accessibilityDescription: nil)
    }
    private func alignment(_ s: String?) -> NSTextAlignment? {
        switch s { case "left": .left; case "right": .right; case "center": .center; case "justified": .justified; case "natural": .natural; default: nil }
    }
    private func lineBreak(_ s: String?) -> NSLineBreakMode? {
        switch s {
        case "clipping": .byClipping; case "truncatingTail": .byTruncatingTail; case "truncatingHead": .byTruncatingHead
        case "truncatingMiddle": .byTruncatingMiddle; case "charWrapping": .byCharWrapping; case "wordWrapping": .byWordWrapping; default: nil
        }
    }
    private func priority(_ s: String?) -> Float? { s.flatMap(Float.init) }

    // MARK: Objects

    /// The class the element asks for: its custom class, if the app registered one.
    private func custom(_ e: XMLElement) -> ObjCRuntime.ClassInfo? {
        guard let name = attr(e, "customClass") else { return nil }
        if let c = ObjCRuntime.classes[name] { return c }
        if let module = attr(e, "customModule"), let c = ObjCRuntime.classes[module + "." + name] { return c }
        FileHandle.standardError.write(Data("AppKit: the nib asks for class \(name), which was not registered.\n".utf8))
        return nil
    }
    private func instance<T: AnyObject>(_ e: XMLElement, _ standard: () -> T) -> T {
        if let c = custom(e), let o = c.make(NibCoder(e)) as? T { return o }
        return standard()
    }

    @discardableResult
    func make(_ e: XMLElement, parent: AnyObject?) -> AnyObject? {
        if let ref = attr(e, "reference") { return object(ref) }
        let tag = e.name ?? ""
        let o: AnyObject?
        switch tag {
        case "window", "panel":
            let w: NSWindow = instance(e) { tag == "panel" ? NSPanel(coder: NibCoder(e))! : NSWindow(coder: NibCoder(e))! }
            setUpWindow(w, e)
            o = w
        case "menu":
            let m: NSMenu = instance(e) { NSMenu(title: attr(e, "title") ?? "") }
            setUpMenu(m, e)
            o = m
        case "menuItem":
            let mi: NSMenuItem = instance(e) { NSMenuItem(title: "", action: nil, keyEquivalent: "") }
            setUpMenuItem(mi, e)
            o = mi
        case "customObject", "userDefaultsController", "arrayController", "objectController", "treeController", "dictionaryController":
            if attr(e, "customClass") == "NSFontManager" { o = NSFontManager.shared }
            else if let c = custom(e) { o = c.make(nil) }
            else { o = NSObject() }
        case "viewController", "splitViewController", "tabViewController", "pagecontroller":
            let vc: NSViewController = instance(e) {
                tag == "splitViewController" ? NSSplitViewController(coder: NibCoder(e))! : tag == "tabViewController" ? NSTabViewController(coder: NibCoder(e))! : NSViewController(coder: NibCoder(e))!
            }
            vc.storyboardStore = storyboard
            if let t = attr(e, "title") { vc.title = t }
            if let s = size(keyed(e, "preferredContentSize")) { vc.preferredContentSize = s }
            o = vc
            objects[attr(e, "id") ?? ""] = vc
            controllers.append(vc)
            if let v = keyed(e, "view"), let view = make(v, parent: vc) as? NSView { vc.view = view }
            if let sv = keyed(e, "splitView"), let split = make(sv, parent: vc) as? NSSplitView, let svc = vc as? NSSplitViewController { svc.splitView = split }
            if let tv = keyed(e, "tabView"), let tabs = make(tv, parent: vc) as? NSTabView, let tvc = vc as? NSTabViewController { tvc.tabView = tabs }
            later.append { [unowned self] in self.relationships(e, vc) }
        case "windowController":
            let wc: NSWindowController = instance(e) { NSWindowController(coder: NibCoder(e))! }
            wc.storyboardStore = storyboard
            o = wc
            objects[attr(e, "id") ?? ""] = wc
            windowControllers.append(wc)
            if let we = keyed(e, "window"), let w = make(we, parent: wc) as? NSWindow { visibleWindows.removeAll { $0 === w }; wc.window = w }
            later.append { [unowned self] in self.relationships(e, wc) }
        case "application":
            o = NSApp
            if let m = keyed(e, "mainMenu"), let menu = make(m, parent: NSApp) as? NSMenu { NSApp.mainMenu = menu }
        case "toolbar":
            let t = NSToolbar(identifier: attr(e, "implicitIdentifier") ?? attr(e, "identifier") ?? "")
            setUpToolbar(t, e)
            o = t
        case "toolbarItem", "searchToolbarItem", "toolbarItemGroup":
            let id = NSToolbarItem.Identifier(attr(e, "implicitItemIdentifier") ?? attr(e, "identifier") ?? UUID().uuidString)
            let item: NSToolbarItem = tag == "searchToolbarItem" ? NSSearchToolbarItem(itemIdentifier: id) : NSToolbarItem(itemIdentifier: id)
            item.label = attr(e, "label") ?? ""
            item.paletteLabel = attr(e, "paletteLabel") ?? item.label
            item.toolTip = attr(e, "toolTip")
            item.tag = Int(attr(e, "tag") ?? "") ?? 0
            item.image = image(attr(e, "image"))
            item.isBordered = yes(e, "bordered") ?? true
            if let ve = keyed(e, "view"), ve.name != "nil", let v = make(ve, parent: item) as? NSView { item.view = v }
            if let s = size(keyed(e, "minSize")) { item.minSize = s }
            o = item
        case "tableColumn":
            // A column given no identifier in Interface Builder has the one Interface Builder gives it.
            let index = (parent as? NSTableView)?.tableColumns.count ?? 0
            let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(attr(e, "identifier") ?? "AutomaticTableColumnIdentifier.\(index)"))
            setUpColumn(c, e, parent as? NSTableView)
            o = c
        case "tabViewItem":
            let item = NSTabViewItem(identifier: attr(e, "identifier"))
            item.label = attr(e, "label") ?? ""
            if let ve = keyed(e, "view"), let v = make(ve, parent: item) as? NSView { item.view = v }
            o = item
        case "splitViewItem":
            o = nil
        default:
            o = makeView(e, parent: parent)
        }
        guard let o else { return nil }
        if let id = attr(e, "id") { objects[id] = o }
        made.append(o)
        record(e, o)
        return o
    }

    // MARK: Windows and menus

    private func setUpWindow(_ w: NSWindow, _ e: XMLElement) {
        if let id = attr(e, "id") { objects[id] = w }
        if let mask = keyed(e, "styleMask") {
            var m: NSWindow.StyleMask = []
            if yes(mask, "titled") == true { m.insert(.titled) }
            if yes(mask, "closable") == true { m.insert(.closable) }
            if yes(mask, "miniaturizable") == true { m.insert(.miniaturizable) }
            if yes(mask, "resizable") == true { m.insert(.resizable) }
            if yes(mask, "fullSizeContentView") == true { m.insert(.fullSizeContentView) }
            if yes(mask, "utility") == true { m.insert(.utilityWindow) }
            if yes(mask, "HUD") == true { m.insert(.hudWindow) }
            if yes(mask, "nonactivatingPanel") == true { m.insert(.nonactivatingPanel) }
            if yes(mask, "docModal") == true { m.insert(.docModalWindow) }
            w.styleMask = m
        }
        let content = rect(keyed(e, "contentRect"))
        if content.width > 0 { w.setContentSize(content.size) }
        w.title = attr(e, "title") ?? ""
        if let s = attr(e, "subtitle") { w.subtitle = s }
        if let s = size(keyed(e, "minSize")) { w.minSize = s }
        if let s = size(keyed(e, "maxSize")) { w.maxSize = s }
        if let s = size(keyed(e, "contentMinSize")) { w.contentMinSize = s }
        if let s = size(keyed(e, "contentMaxSize")) { w.contentMaxSize = s }
        for v in elements(e) where v.name == "value" {
            if attr(v, "key") == "minSize", let s = size(v) { w.minSize = s }
            if attr(v, "key") == "maxSize", let s = size(v) { w.maxSize = s }
        }
        if let name = attr(e, "frameAutosaveName") { w.setFrameAutosaveName(name) }
        if yes(e, "releasedWhenClosed") == false { w.isReleasedWhenClosed = false }
        if attr(e, "titleVisibility") == "hidden" { w.titleVisibility = .hidden }
        if yes(e, "titlebarAppearsTransparent") == true { w.titlebarAppearsTransparent = true }
        if yes(e, "hasShadow") == false { w.hasShadow = false }
        if let t = attr(e, "tabbingMode") { w.tabbingMode = t == "disallowed" ? .disallowed : t == "preferred" ? .preferred : .automatic }
        if let t = attr(e, "tabbingIdentifier") { w.tabbingIdentifier = t }
        if let c = color(keyed(e, "backgroundColor")) { w.backgroundColor = c }
        if let cv = keyed(e, "contentView"), let v = make(cv, parent: w) as? NSView { w.contentView = v }
        if let te = keyed(e, "toolbar"), let t = make(te, parent: w) as? NSToolbar { w.toolbar = t }
        if yes(e, "visibleAtLaunch") ?? true, storyboard == nil { visibleWindows.append(w) }
        if let r = attr(e, "initialFirstResponder") { later.append { [unowned self] in w.initialFirstResponder = self.object(r) as? NSView } }
    }
    private func setUpMenu(_ m: NSMenu, _ e: XMLElement) {
        m.title = attr(e, "title") ?? ""
        if yes(e, "autoenablesItems") == false { m.autoenablesItems = false }
        for items in elements(e) where items.name == "items" {
            for ie in elements(items) { if let mi = make(ie, parent: m) as? NSMenuItem { m.addItem(mi) } }
        }
        switch attr(e, "systemMenu") {
        case "main": if storyboard == nil { later.append { NSApp.mainMenu = m } }
        case "window": NSApp.windowsMenu = m
        case "help": NSApp.helpMenu = m
        case "services": NSApp.servicesMenu = m
        default: break
        }
    }
    private func setUpMenuItem(_ mi: NSMenuItem, _ e: XMLElement) {
        if yes(e, "isSeparatorItem") == true { mi.isSeparatorItem = true }
        mi.title = attr(e, "title") ?? ""
        mi.keyEquivalent = attr(e, "keyEquivalent") ?? ""
        mi.tag = Int(attr(e, "tag") ?? "") ?? 0
        if attr(e, "state") == "on" { mi.state = .on } else if attr(e, "state") == "mixed" { mi.state = .mixed }
        if yes(e, "hidden") == true { mi.isHidden = true }
        if yes(e, "enabled") == false { mi.isEnabled = false }
        if yes(e, "alternate") == true { mi.isAlternate = true }
        if let i = attr(e, "indentationLevel").flatMap(Int.init) { mi.indentationLevel = i }
        mi.image = image(attr(e, "image"))
        mi.toolTip = attr(e, "toolTip")
        if let mask = keyed(e, "keyEquivalentModifierMask") {
            var f: NSEvent.ModifierFlags = []
            if yes(mask, "command") ?? false { f.insert(.command) }
            if yes(mask, "option") ?? false { f.insert(.option) }
            if yes(mask, "shift") ?? false { f.insert(.shift) }
            if yes(mask, "control") ?? false { f.insert(.control) }
            mi.keyEquivalentModifierMask = f
        } else if !mi.keyEquivalent.isEmpty { mi.keyEquivalentModifierMask = .command }
        if let se = keyed(e, "submenu"), let sub = make(se, parent: mi) as? NSMenu { mi.submenu = sub }
    }
    private func setUpToolbar(_ t: NSToolbar, _ e: XMLElement) {
        if let mode = attr(e, "displayMode") { t.displayMode = mode == "iconOnly" ? .iconOnly : mode == "labelOnly" ? .labelOnly : mode == "iconAndLabel" ? .iconAndLabel : .default }
        t.allowsUserCustomization = yes(e, "allowsUserCustomization") ?? false
        if let ve = e.elements(forName: "visible").first { _ = ve }
        var allowed: [NSToolbarItem] = []
        for a in elements(e) where a.name == "allowedToolbarItems" { for ie in elements(a) { if let i = make(ie, parent: t) as? NSToolbarItem { allowed.append(i) } } }
        later.append { [unowned self] in
            var shown: [NSToolbarItem] = []
            for d in self.elements(e) where d.name == "defaultToolbarItems" {
                for ie in self.elements(d) { if let i = self.make(ie, parent: t) as? NSToolbarItem { shown.append(i) } }
            }
            t.setItemsFromNib(shown.isEmpty ? allowed : shown)
        }
    }
    private func setUpColumn(_ c: NSTableColumn, _ e: XMLElement, _ table: NSTableView?) {
        if let w = number(e, "width") { c.width = w }
        if let w = number(e, "minWidth") { c.minWidth = w }
        if let w = number(e, "maxWidth") { c.maxWidth = w }
        if yes(e, "editable") == false { c.isEditable = false }
        if yes(e, "hidden") == true { c.isHidden = true }
        if let h = keyed(e, "headerCell") {
            c.title = attr(h, "title") ?? ""
            if let a = alignment(attr(h, "alignment")) { c.headerCell.alignment = a }
        }
        if let d = keyed(e, "dataCell") {
            let cell = NSTextFieldCell()
            applyCell(d, to: cell)
            c.dataCell = cell
        }
        if let s = keyed(e, "sortDescriptorPrototype"), let key = attr(s, "key") { c.sortDescriptorPrototype = NSSortDescriptor(key: key, ascending: yes(s, "ascending") ?? true) }
        if let m = keyed(e, "resizingMask") {
            var r: NSTableColumn.ResizingOptions = []
            if yes(m, "resizeWithTable") ?? false { r.insert(.autoresizingMask) }
            if yes(m, "userResizable") ?? false { r.insert(.userResizingMask) }
            c.resizingMask = r
        }
        // Cell views to copy for each row.
        for p in elements(e) where p.name == "prototypeCellViews" {
            for cv in elements(p) {
                // A cell view without an identifier is the column's own: it is found by the column's.
                guard let table, let id = attr(cv, "identifier") ?? (c.identifier.rawValue.isEmpty ? attr(cv, "id") : c.identifier.rawValue) else { continue }
                let holder = XMLElement(name: "objects")
                holder.addChild(cv.copy() as! XMLElement)
                NSNib.cellTemplates[ObjectIdentifier(table), default: [:]][id] = NSNib(objects: holder, bundle: bundle, outer: self)
            }
        }
    }
    private func applyCell(_ e: XMLElement, to cell: NSCell) {
        if let a = alignment(attr(e, "alignment")) { cell.alignment = a }
        if let l = lineBreak(attr(e, "lineBreakMode")) { cell.lineBreakMode = l }
        if let f = font(keyed(e, "font")) { cell.font = f }
        if let t = attr(e, "title") { cell.stringValue = t }
        if let c = color(keyed(e, "textColor")) { cell.textColorStore = c }
        if let fe = keyed(e, "formatter") { cell.formatter = formatter(fe) }
    }
    private func formatter(_ e: XMLElement) -> Formatter? {
        switch e.name {
        case "numberFormatter":
            let f = NumberFormatter()
            if let s = attr(e, "numberStyle") { f.numberStyle = s == "decimal" ? .decimal : s == "percent" ? .percent : s == "currency" ? .currency : .none }
            if let m = attr(e, "maximumFractionDigits").flatMap(Int.init) { f.maximumFractionDigits = m }
            if let m = attr(e, "minimumFractionDigits").flatMap(Int.init) { f.minimumFractionDigits = m }
            return f
        case "dateFormatter":
            let f = DateFormatter()
            if let s = attr(e, "dateStyle") { f.dateStyle = s == "short" ? .short : s == "medium" ? .medium : s == "long" ? .long : s == "full" ? .full : .none }
            if let s = attr(e, "timeStyle") { f.timeStyle = s == "short" ? .short : s == "medium" ? .medium : s == "long" ? .long : s == "full" ? .full : .none }
            if let s = attr(e, "dateFormat") { f.dateFormat = s }
            return f
        case "byteCountFormatter": return ByteCountFormatter()
        default: return nil
        }
    }

    // MARK: Views

    private func makeView(_ e: XMLElement, parent: AnyObject?) -> NSView? {
        let tag = e.name ?? ""
        let frame = rect(keyed(e, "frame"))
        let v: NSView
        func std(_ make: () -> NSView) -> NSView { instance(e, make) }
        switch tag {
        case "view", "customView", "visualEffectView", "collectionView", "webView", "wkWebView", "openGLView", "sceneView", "mtkView", "avPlayerView", "matrix", "browser", "pdfView", "glkView": v = std { NSView(frame: frame) }
        case "button": v = std { NSButton(frame: frame) }
        case "textField": v = std { NSTextField(frame: frame) }
        case "secureTextField": v = std { NSSecureTextField(frame: frame) }
        case "searchField": v = std { NSSearchField(frame: frame) }
        case "comboBox": v = std { NSComboBox(frame: frame) }
        case "popUpButton": v = std { NSPopUpButton(frame: frame) }
        case "slider": v = std { NSSlider(frame: frame) }
        case "segmentedControl": v = std { NSSegmentedControl(frame: frame) }
        case "progressIndicator": v = std { NSProgressIndicator(frame: frame) }
        case "imageView": v = std { NSImageView(frame: frame) }
        case "box": v = std { NSBox(frame: frame) }
        case "stackView": v = std { NSStackView(frame: frame) }
        case "scrollView": v = std { NSScrollView(frame: frame) }
        case "clipView": v = std { NSClipView(frame: frame) }
        case "scroller": v = std { NSScroller(frame: frame) }
        case "tableView": v = std { NSTableView(frame: frame) }
        case "outlineView": v = std { NSOutlineView(frame: frame) }
        case "tableHeaderView": v = std { NSTableHeaderView(frame: frame) }
        case "tableCellView": v = std { NSTableCellView(frame: frame) }
        case "tableRowView": v = std { NSTableRowView(frame: frame) }
        case "textView": v = std { NSTextView(frame: frame) }
        case "splitView": v = std { NSSplitView(frame: frame) }
        case "tabView": v = std { NSTabView(frame: frame) }
        case "colorWell": v = std { NSColorWell(frame: frame) }
        case "datePicker": v = std { NSDatePicker(frame: frame) }
        case "stepper": v = std { NSStepper(frame: frame) }
        case "levelIndicator": v = std { NSLevelIndicator(frame: frame) }
        case "switch": v = std { NSSwitch(frame: frame) }
        case "pathControl": v = std { NSPathControl(frame: frame) }
        default:
            FileHandle.standardError.write(Data("AppKit: nib element <\(tag)> is not known; an empty view stands in.\n".utf8))
            v = std { NSView(frame: frame) }
        }
        if let id = attr(e, "id") { objects[id] = v }
        v.frame = frame
        common(v, e)
        if let c = v as? NSControl { control(c, e) }
        switch v {
        case let s as NSScrollView: scrollView(s, e)
        case let c as NSClipView: if let d = elements(e).first(where: { $0.name == "subviews" }).flatMap({ elements($0).first }), let doc = make(d, parent: c) as? NSView { c.documentView = doc }
            c.drawsBackground = yes(e, "drawsBackground") ?? true
            if let col = color(keyed(e, "backgroundColor")) { c.backgroundColor = col }
        case let t as NSTableView: table(t, e)
        case let s as NSStackView: stack(s, e)
        case let b as NSBox: box(b, e)
        case let t as NSTextView: textView(t, e)
        case let s as NSSplitView:
            s.isVertical = yes(e, "vertical") ?? false
            if let d = attr(e, "dividerStyle") { s.dividerStyle = d == "thick" ? .thick : d == "paneSplitter" ? .paneSplitter : .thin }
            s.arrangesAllSubviews = yes(e, "arrangesAllSubviews") ?? true
            subviews(s, e)
            if let hp = elements(e).first(where: { $0.name == "holdingPriorities" }) {
                for (i, r) in elements(hp).enumerated() { if let p = number(r, "value") { s.setHoldingPriority(.init(Float(p)), forSubviewAt: i) } }
            }
        case let t as NSTabView:
            if let ty = attr(e, "type") { t.tabViewType = ty == "noTabsNoBorder" ? .noTabsNoBorder : ty == "noTabsBezelBorder" ? .noTabsBezelBorder : ty == "noTabsLineBorder" ? .noTabsLineBorder : .topTabsBezelBorder }
            for items in elements(e) where items.name == "tabViewItems" {
                for ie in elements(items) { if let item = make(ie, parent: t) as? NSTabViewItem { t.addTabViewItem(item) } }
            }
        default:
            subviews(v, e)
        }
        if let cl = elements(e).first(where: { $0.name == "constraints" }) { constraintLists.append((cl, v)) }
        return v
    }
    private func subviews(_ v: NSView, _ e: XMLElement) {
        for list in elements(e) where list.name == "subviews" {
            for se in elements(list) { if let s = make(se, parent: v) as? NSView, s.superview !== v { v.addSubview(s) } }
        }
    }
    /// What every view may have.
    private func common(_ v: NSView, _ e: XMLElement) {
        // A view with a fixed frame keeps it through its autoresizing mask, whatever else the file says.
        if yes(e, "translatesAutoresizingMaskIntoConstraints") == false, yes(e, "fixedFrame") != true { v.translatesAutoresizingMaskIntoConstraints = false }
        if yes(e, "hidden") == true { v.isHidden = true }
        if let a = number(e, "alphaValue") { v.alphaValue = a }
        if let t = attr(e, "toolTip") { v.toolTip = t }
        if let i = attr(e, "identifier") ?? attr(e, "userInterfaceIdentifier") { v.identifier = NSUserInterfaceItemIdentifier(i) }
        if yes(e, "wantsLayer") == true { v.wantsLayer = true }
        if attr(e, "focusRingType") == "none" { v.focusRingType = .none }
        if let m = keyed(e, "autoresizingMask") {
            var r: NSView.AutoresizingMask = []
            if yes(m, "widthSizable") ?? false { r.insert(.width) }
            if yes(m, "heightSizable") ?? false { r.insert(.height) }
            if yes(m, "flexibleMinX") ?? false { r.insert(.minXMargin) }
            if yes(m, "flexibleMaxX") ?? false { r.insert(.maxXMargin) }
            if yes(m, "flexibleMinY") ?? false { r.insert(.minYMargin) }
            if yes(m, "flexibleMaxY") ?? false { r.insert(.maxYMargin) }
            v.autoresizingMask = r
        }
        if let p = priority(attr(e, "horizontalHuggingPriority")) { v.setContentHuggingPriority(.init(p), for: .horizontal) }
        if let p = priority(attr(e, "verticalHuggingPriority")) { v.setContentHuggingPriority(.init(p), for: .vertical) }
        if let p = priority(attr(e, "horizontalCompressionResistancePriority")) { v.setContentCompressionResistancePriority(.init(p), for: .horizontal) }
        if let p = priority(attr(e, "verticalCompressionResistancePriority")) { v.setContentCompressionResistancePriority(.init(p), for: .vertical) }
        if let a = attr(e, "appearanceType") { v.appearance = NSAppearance(named: a == "darkAqua" ? .darkAqua : .aqua) }
    }
    /// A control and its cell.
    private func control(_ c: NSControl, _ e: XMLElement) {
        if let t = attr(e, "tag").flatMap(Int.init) { c.tag = t }
        let cell = keyed(e, "cell")
        if let cell { cellAttributes(c, cell) }
        // Outlets may point at the cell.
        if let cell, let id = attr(cell, "id"), let object = c.cell { objects[id] = object; record(cell, object) }
        if yes(e, "enabled") == false || cell.flatMap({ yes($0, "enabled") }) == false { c.isEnabled = false }
        if let ce = cell, yes(ce, "continuous") == true { c.isContinuous = true }
    }
    private func cellAttributes(_ c: NSControl, _ e: XMLElement) {
        if let t = attr(e, "tag").flatMap(Int.init) { c.tag = t }
        if let f = font(keyed(e, "font")) { c.font = f }
        if let a = alignment(attr(e, "alignment")) { c.alignment = a }
        if let l = lineBreak(attr(e, "lineBreakMode")) { c.lineBreakMode = l }
        if let fe = keyed(e, "formatter") { c.formatter = formatter(fe) }
        switch c {
        case let b as NSPopUpButton:
            b.pullsDown = yes(e, "pullsDown") ?? false
            if let me = keyed(e, "menu"), let m = make(me, parent: b) as? NSMenu { b.menu = m }
            if let sel = attr(e, "selectedItem"), let mi = object(sel) as? NSMenuItem { b.select(mi) } else if b.numberOfItems > 0, b.indexOfSelectedItem < 0 { b.selectItem(at: 0) }
            later.append { [unowned self] in if let sel = self.attr(e, "selectedItem"), let mi = self.object(sel) as? NSMenuItem { b.select(mi) } }
        case let b as NSButton:
            let type = attr(e, "type") ?? "push"
            switch type {
            case "check": b.setButtonType(.switch)
            case "radio": b.setButtonType(.radio)
            case "toggle", "pushOnPushOff", "onOff": b.setButtonType(.pushOnPushOff)
            case "momentaryChange": b.setButtonType(.momentaryChange)
            case "inline", "recessed", "roundRect", "square", "smallSquare", "bevel", "disclosure", "roundTextured", "help", "disclosureTriangle": b.setButtonType(.momentaryPushIn)
            default: break
            }
            if let style = attr(e, "bezelStyle") {
                b.bezelStyle = ["rounded": .rounded, "regularSquare": .regularSquare, "shadowlessSquare": .shadowlessSquare, "circular": .circular, "texturedSquare": .texturedSquare, "helpButton": .helpButton,
                                "smallSquare": .smallSquare, "texturedRounded": .texturedRounded, "roundRect": .roundRect, "recessed": .recessed, "inline": .inline, "disclosure": .disclosure, "roundedDisclosure": .roundedDisclosure, "push": .push, "flexiblePush": .flexiblePush, "badge": .badge][style] ?? .rounded
            }
            let border = attr(e, "borderStyle")
            b.isBordered = border != nil && border != "none" || type == "push"
            if yes(e, "transparent") == true { b.isTransparent = true }
            b.title = attr(e, "title") ?? ""
            if let a = attr(e, "alternateTitle") { b.alternateTitle = a }
            if let i = image(attr(e, "image")) { b.image = i }
            if let i = image(attr(e, "alternateImage")) { b.alternateImage = i }
            if let p = attr(e, "imagePosition") {
                b.imagePosition = ["only": .imageOnly, "left": .imageLeft, "right": .imageRight, "above": .imageAbove, "below": .imageBelow, "overlaps": .imageOverlaps, "leading": .imageLeading, "trailing": .imageTrailing, "noImage": .noImage][p] ?? .noImage
            } else if b.image != nil { b.imagePosition = b.title.isEmpty ? .imageOnly : .imageLeading }
            if attr(e, "state") == "on" { b.state = .on } else if attr(e, "state") == "mixed" { b.state = .mixed }
            if yes(e, "allowsMixedState") == true { b.allowsMixedState = true }
            if let k = attr(e, "keyEquivalent") { b.keyEquivalent = k }
            if let m = keyed(e, "keyEquivalentModifierMask") {
                var f: NSEvent.ModifierFlags = []
                if yes(m, "command") ?? false { f.insert(.command) }
                if yes(m, "option") ?? false { f.insert(.option) }
                b.keyEquivalentModifierMask = f
            }
        case let s as NSSearchField:
            s.placeholderString = attr(e, "placeholderString") ?? "Search"
            s.stringValue = attr(e, "title") ?? ""
            if yes(e, "sendsWholeSearchString") == true { s.sendsWholeSearchString = true }
        case let t as NSTextField:
            let editable = yes(e, "editable") ?? false
            let bezeled = attr(e, "borderStyle") == "bezel" || yes(e, "bezeled") == true
            if !editable && !bezeled {
                t.isEditable = false; t.isBezeled = false; t.isBordered = attr(e, "borderStyle") == "border"; t.drawsBackground = yes(e, "drawsBackground") ?? false
            } else {
                t.isBezeled = bezeled
                t.isEditable = editable
                t.drawsBackground = yes(e, "drawsBackground") ?? bezeled
            }
            t.isSelectable = yes(e, "selectable") ?? editable
            t.stringValue = attr(e, "title") ?? ""
            t.placeholderString = attr(e, "placeholderString")
            if let c = color(keyed(e, "textColor")), !(attr(keyed(e, "textColor")!, "name") ?? "").hasPrefix("controlTextColor") { t.textColor = c }
            if let c = color(keyed(e, "backgroundColor")), t.drawsBackground { t.backgroundColor = c }
            if yes(e, "sendsActionOnEndEditing") == true { t.cell?.sendsActionOnEndEditing = true }
            if yes(e, "truncatesLastVisibleLine") == true { t.cell?.truncatesLastVisibleLine = true }
            if attr(e, "lineBreakMode") == "wordWrapping" || attr(e, "lineBreakMode") == "charWrapping" { t.cell?.wraps = true; t.maximumNumberOfLines = 0 }
            if let combo = t as? NSComboBox { for list in elements(e) where list.name == "objectValues" { for v in elements(list) { if let s = attr(v, "value") { combo.addItem(withObjectValue: s) } } } }
        case let s as NSSlider:
            if let v = number(e, "minValue") { s.minValue = Double(v) }
            if let v = number(e, "maxValue") { s.maxValue = Double(v) }
            if let v = number(e, "doubleValue") { s.doubleValue = Double(v) }
            if let n = attr(e, "numberOfTickMarks").flatMap(Int.init) { s.numberOfTickMarks = n }
            if yes(e, "allowsTickMarkValuesOnly") == true { s.allowsTickMarkValuesOnly = true }
            if attr(e, "sliderType") == "circular" { s.sliderType = .circular }
        case let s as NSSegmentedControl:
            let segs = elements(e).first { $0.name == "segments" }.map(elements) ?? []
            s.segmentCount = segs.count
            for (i, se) in segs.enumerated() {
                if let l = attr(se, "label") { s.setLabel(l, forSegment: i) }
                if let im = image(attr(se, "image")) { s.setImage(im, forSegment: i) }
                if let t = attr(se, "tag").flatMap(Int.init) { s.setTag(t, forSegment: i) }
                if yes(se, "enabled") == false { s.setEnabled(false, forSegment: i) }
                if yes(se, "selected") == true { s.selectedSegment = i }
                if let me = keyed(se, "menu"), let m = make(me, parent: s) as? NSMenu { s.setMenu(m, forSegment: i) }
            }
            if let t = attr(e, "trackingMode") { s.trackingMode = t == "selectAny" ? .selectAny : t == "momentary" ? .momentary : .selectOne }
        case let i as NSImageView:
            if let im = image(attr(e, "image")) { i.image = im }
            if let s = attr(e, "imageScaling") { i.imageScaling = ["proportionallyDown": .scaleProportionallyDown, "axesIndependently": .scaleAxesIndependently, "none": .scaleNone, "proportionallyUpOrDown": .scaleProportionallyUpOrDown][s] ?? .scaleProportionallyDown }
        case let d as NSDatePicker:
            d.datePickerElements = yes(e, "hourMinute") == true ? .hourMinute : .yearMonthDay
        case let l as NSLevelIndicator:
            if let v = number(e, "maxValue") { l.maxValue = Double(v) }
            if let v = number(e, "doubleValue") { l.doubleValue = Double(v) }
        case let s as NSStepper:
            if let v = number(e, "maxValue") { s.maxValue = Double(v) }
            if let v = number(e, "minValue") { s.minValue = Double(v) }
            if let v = number(e, "increment") { s.increment = Double(v) }
            if let v = number(e, "doubleValue") { s.doubleValue = Double(v) }
        case let w as NSColorWell:
            if let c = color(keyed(e, "color")) { w.color = c }
        default: break
        }
    }
    private func scrollView(_ s: NSScrollView, _ e: XMLElement) {
        s.hasVerticalScroller = yes(e, "hasVerticalScroller") ?? true
        s.hasHorizontalScroller = yes(e, "hasHorizontalScroller") ?? true
        s.autohidesScrollers = yes(e, "autohidesScrollers") ?? false
        if let b = attr(e, "borderType") { s.borderType = b == "none" ? .noBorder : b == "line" ? .lineBorder : .bezelBorder } else { s.borderType = .bezelBorder }
        if let ve = keyed(e, "verticalScroller") { s.hasVerticalScroller = s.hasVerticalScroller && yes(ve, "hidden") != true }
        if let he = keyed(e, "horizontalScroller") { s.hasHorizontalScroller = s.hasHorizontalScroller && yes(he, "hidden") != true }
        if let ce = keyed(e, "contentView"), let clip = make(ce, parent: s) as? NSClipView { s.contentView = clip }
        if let he = keyed(e, "headerView"), let header = make(he, parent: s) as? NSTableHeaderView, let t = s.documentView as? NSTableView { t.headerView = header }
        if keyed(e, "headerView") == nil, let t = s.documentView as? NSTableView, (keyed(e, "contentView").flatMap { ce in elements(ce).first { $0.name == "subviews" }.flatMap { elements($0).first } }).map({ keyed($0, "headerView") == nil }) ?? false {
            t.headerView = nil
        }
        s.tile()
    }
    private func table(_ t: NSTableView, _ e: XMLElement) {
        if let h = number(e, "rowHeight") { t.rowHeight = h }
        if let s = attr(e, "rowSizeStyle") { t.rowSizeStyle = s == "small" ? .small : s == "large" ? .large : s == "medium" ? .medium : s == "custom" ? .custom : .default }
        t.usesAlternatingRowBackgroundColors = yes(e, "alternatingRowBackgroundColors") ?? false
        t.allowsMultipleSelection = yes(e, "multipleSelection") ?? false
        t.allowsEmptySelection = yes(e, "emptySelection") ?? true
        t.allowsColumnReordering = yes(e, "columnReordering") ?? true
        t.allowsColumnResizing = yes(e, "columnResizing") ?? true
        t.allowsTypeSelect = yes(e, "typeSelect") ?? true
        t.usesAutomaticRowHeights = yes(e, "usesAutomaticRowHeights") ?? false
        if let s = attr(e, "columnAutoresizingStyle") {
            t.columnAutoresizingStyle = ["lastColumnOnly": .lastColumnOnlyAutoresizingStyle, "firstColumnOnly": .firstColumnOnlyAutoresizingStyle, "none": .noColumnAutoresizing, "sequential": .sequentialColumnAutoresizingStyle, "reverseSequential": .reverseSequentialColumnAutoresizingStyle, "uniform": .uniformColumnAutoresizingStyle][s] ?? .uniformColumnAutoresizingStyle
        }
        if attr(e, "selectionHighlightStyle") == "sourceList" { t.selectionHighlightStyle = .sourceList; t.style = .sourceList }
        if attr(e, "selectionHighlightStyle") == "none" { t.selectionHighlightStyle = .none }
        if let st = attr(e, "tableStyle") { t.style = ["fullWidth": .fullWidth, "inset": .inset, "sourceList": .sourceList, "plain": .plain][st] ?? .automatic }
        if let s = size(keyed(e, "intercellSpacing")) { t.intercellSpacing = s }
        if let c = color(keyed(e, "backgroundColor")) { t.backgroundColor = c }
        if let g = keyed(e, "gridStyleMask") {
            var m: NSTableView.GridLineStyle = []
            if yes(g, "vertical") ?? false { m.insert(.solidVerticalGridLineMask) }
            if yes(g, "horizontal") ?? false { m.insert(.solidHorizontalGridLineMask) }
            t.gridStyleMask = m
        }
        if let h = attr(e, "headerView"), h.isEmpty { t.headerView = nil }
        for cols in elements(e) where cols.name == "tableColumns" {
            for ce in elements(cols) { if let c = make(ce, parent: t) as? NSTableColumn { t.addTableColumn(c) } }
        }
        if let o = t as? NSOutlineView, let oc = attr(e, "outlineTableColumn") { later.append { [unowned self] in o.outlineTableColumn = self.object(oc) as? NSTableColumn } }
        if let o = t as? NSOutlineView, let ind = number(e, "indentationPerLevel") { o.indentationPerLevel = ind }
    }
    private func stack(_ s: NSStackView, _ e: XMLElement) {
        s.orientation = attr(e, "orientation") == "vertical" ? .vertical : .horizontal
        if let sp = number(e, "spacing") { s.spacing = sp }
        if let d = attr(e, "distribution") {
            s.distribution = ["fill": .fill, "fillEqually": .fillEqually, "fillProportionally": .fillProportionally, "equalSpacing": .equalSpacing, "equalCentering": .equalCentering, "gravityAreas": .gravityAreas][d] ?? .gravityAreas
        }
        if let a = attr(e, "alignment") {
            s.alignment = ["leading": .leading, "trailing": .trailing, "top": .top, "bottom": .bottom, "centerX": .centerX, "centerY": .centerY, "firstBaseline": .firstBaseline, "lastBaseline": .lastBaseline, "width": .width, "height": .height, "left": .left, "right": .right][a] ?? (s.orientation == .vertical ? .centerX : .centerY)
        }
        s.detachesHiddenViews = yes(e, "detachesHiddenViews") ?? true
        if let p = priority(attr(e, "horizontalStackHuggingPriority")) { s.setHuggingPriority(.init(p), for: .horizontal) }
        if let p = priority(attr(e, "verticalStackHuggingPriority")) { s.setHuggingPriority(.init(p), for: .vertical) }
        if let ins = keyed(e, "edgeInsets") { s.edgeInsets = NSEdgeInsets(top: number(ins, "top") ?? 0, left: number(ins, "left") ?? 0, bottom: number(ins, "bottom") ?? 0, right: number(ins, "right") ?? 0) }
        var arranged: [NSView] = []
        for name in ["subviews", "beginningViews", "middleViews", "endViews"] {
            for list in elements(e) where list.name == name {
                for se in elements(list) {
                    guard let v = make(se, parent: s) as? NSView else { continue }
                    if name == "subviews" { s.addArrangedSubview(v) } else { s.addView(v, in: name == "beginningViews" ? .leading : name == "middleViews" ? .center : .trailing) }
                    arranged.append(v)
                }
            }
        }
        if let custom = elements(e).first(where: { $0.name == "customSpacing" }) {
            for (i, r) in elements(custom).enumerated() where i < arranged.count {
                if let v = number(r, "value"), v < 1e30 { s.setCustomSpacing(v, after: arranged[i]) }
            }
        }
    }
    private func box(_ b: NSBox, _ e: XMLElement) {
        b.title = attr(e, "title") ?? ""
        if let t = attr(e, "boxType") { b.boxType = t == "separator" ? .separator : t == "custom" ? .custom : t == "secondary" ? .secondary : .primary }
        if attr(e, "titlePosition") == "noTitle" { b.titlePosition = .noTitle }
        if let c = color(keyed(e, "fillColor")) { b.fillColor = c }
        if let c = color(keyed(e, "borderColor")) { b.borderColor = c }
        if let r = number(e, "cornerRadius") { b.cornerRadius = r }
        if let w = number(e, "borderWidth") { b.borderWidth = w }
        if attr(e, "borderType") == "none" { b.borderWidth = 0 }
        if let ce = keyed(e, "contentView"), let v = make(ce, parent: b) as? NSView { b.contentView = v; let f = rect(keyed(ce, "frame")); if f.width > 0 { v.frame = f } }
    }
    private func textView(_ t: NSTextView, _ e: XMLElement) {
        t.isEditable = yes(e, "editable") ?? true
        t.isSelectable = yes(e, "selectable") ?? true
        t.isRichText = yes(e, "richText") ?? true
        t.allowsUndo = yes(e, "allowsUndo") ?? false
        t.isVerticallyResizable = yes(e, "verticallyResizable") ?? true
        t.importsGraphics = yes(e, "importsGraphics") ?? false
        if yes(e, "drawsBackground") == false { t.drawsBackground = false }
        if let c = color(keyed(e, "backgroundColor")) { t.backgroundColor = c }
        if let c = color(keyed(e, "textColor")) { t.textColor = c }
        if let s = size(keyed(e, "minSize")) { t.minSize = s }
        if let s = size(keyed(e, "maxSize")) { t.maxSize = s }
        if let s = size(keyed(e, "textContainerInset")) { t.textContainerInset = s }
        if let f = font(keyed(e, "font")) { t.font = f }
        if let txt = keyed(e, "attributedString") ?? keyed(e, "textStorage") {
            let words = elements(txt).compactMap { attr($0, "content") }.joined()
            if !words.isEmpty { t.string = words }
        }
    }

    // MARK: Connections

    private func relationships(_ e: XMLElement, _ controller: AnyObject) {
        for list in elements(e) where list.name == "connections" {
            for s in elements(list) where s.name == "segue" {
                guard let dest = attr(s, "destination") else { continue }
                if attr(s, "kind") == "relationship" {
                    guard let made = storyboard?.instantiate(sceneWith: dest) else { continue }
                    switch attr(s, "relationship") {
                    case "window.shadowedContentViewController":
                        if let wc = controller as? NSWindowController, let vc = made as? NSViewController { wc.contentViewController = vc }
                    case "splitItems":
                        if let svc = controller as? NSSplitViewController, let vc = made as? NSViewController { svc.addSplitViewItem(NSSplitViewItem(viewController: vc)) }
                    case "tabItems":
                        if let tvc = controller as? NSTabViewController, let vc = made as? NSViewController { tvc.addTabViewItem(NSTabViewItem(viewController: vc)) }
                    default: break
                    }
                } else if let id = attr(s, "identifier") {
                    let kind = attr(s, "kind") ?? "show", sb = storyboard
                    storyboard?.segues[ObjectIdentifier(controller), default: [:]][id] = { [weak controller] in
                        NSStoryboardSegue(identifier: id, source: controller as Any, destination: sb?.instantiate(sceneWith: dest) as Any, kind: kind)
                    }
                }
            }
        }
    }
    /// Outlets, actions, runtime attributes and constraints, once everything is made.
    private func connect() {
        for step in later { step() }
        later = []
        for (e, o) in connections {
            for list in elements(e) {
                if list.name == "userDefinedRuntimeAttributes" {
                    for a in elements(list) {
                        guard let key = attr(a, "keyPath") else { continue }
                        let value: Any?
                        switch attr(a, "type") {
                        case "boolean": value = yes(a, "value") ?? false
                        case "number": value = elements(a).first.flatMap { number($0, "value") } ?? number(a, "value")
                        case "color": value = color(elements(a).first)
                        case "image": value = image(attr(a, "value"))
                        default: value = attr(a, "value")
                        }
                        _ = ObjCRuntime.setValue(value, forKey: key, of: o)
                    }
                }
                guard list.name == "connections" else { continue }
                for c in elements(list) {
                    switch c.name {
                    case "outlet":
                        guard let prop = attr(c, "property"), let dest = attr(c, "destination") else { continue }
                        outlet(o, prop, object(dest))
                    case "outletCollection":
                        guard let prop = attr(c, "property"), let dest = attr(c, "destination"), let d = object(dest) else { continue }
                        let current = (ObjCRuntime.value(forKey: prop, of: o) ?? nil) as? [AnyObject] ?? []
                        _ = ObjCRuntime.setValue(current + [d], forKey: prop, of: o)
                    case "action":
                        guard let sel = attr(c, "selector") else { continue }
                        let target = attr(c, "target").flatMap(object)
                        action(o, Selector(sel), target)
                    case "segue":
                        if attr(c, "kind") != "relationship", let id = attr(c, "identifier") ?? attr(c, "id"), let dest = attr(c, "destination") {
                            // A control's segue runs when it is clicked.
                            let kind = attr(c, "kind") ?? "show", sb = storyboard
                            let anchor = o as? NSView
                            action(o, Selector("_performSegue:"), SegueRunner(storyboard: sb, destination: dest, kind: kind, identifier: id, anchor: anchor))
                        }
                    default: break
                    }
                }
            }
        }
        for (list, view) in constraintLists { constraints(list, view) }
    }
    /// Sets an outlet: through the app's registered setters first, then AppKit's own properties.
    private func outlet(_ o: AnyObject, _ prop: String, _ value: AnyObject?) {
        if ObjCRuntime.setValue(value, forKey: prop, of: o) { return }
        switch (o, prop) {
        case (let a as NSApplication, "delegate"): a.strongDelegate = value as? NSApplicationDelegate; a.delegate = value as? NSApplicationDelegate
        case (let w as NSWindow, "delegate"): w.delegate = value as? NSWindowDelegate
        case (let w as NSWindow, "initialFirstResponder"): w.initialFirstResponder = value as? NSView
        case (let w as NSWindow, "contentView"): if let v = value as? NSView { w.contentView = v }
        case (let wc as NSWindowController, "window"): wc.window = value as? NSWindow
        case (let vc as NSViewController, "view"): if let v = value as? NSView { vc.view = v }
        case (let t as NSTableView, "dataSource"): t.dataSource = value
        case (let t as NSTableView, "delegate"): t.delegate = value
        case (let c as NSTableCellView, "textField"): c.textField = value as? NSTextField
        case (let c as NSTableCellView, "imageView"): c.imageView = value as? NSImageView
        case (let t as NSTextField, "delegate"): t.delegate = value as? NSTextFieldDelegate
        case (let t as NSTextView, "delegate"): t.delegate = value
        case (let m as NSMenu, "delegate"): m.delegate = value as? NSMenuDelegate
        case (let s as NSSplitView, "delegate"): s.delegate = value as? NSSplitViewDelegate
        case (let t as NSTabView, "delegate"): t.delegate = value as? NSTabViewDelegate
        case (let t as NSToolbar, "delegate"): t.delegate = value as? NSToolbarDelegate
        case (let p as NSPopover, "contentViewController"): p.contentViewController = value as? NSViewController
        case (let p as NSPopover, "delegate"): p.delegate = value as? NSPopoverDelegate
        case (let v as NSView, "menu"): v.menu = value as? NSMenu
        case (let v as NSView, "nextKeyView"): v.nextKeyView = value as? NSView
        case (let c as NSControl, "target"): c.target = value
        case (let c as NSControl, "formatter"): c.formatter = value as? Formatter
        case (let mi as NSMenuItem, "submenu"): mi.submenu = value as? NSMenu
        case (let mi as NSMenuItem, "target"): mi.target = value
        default:
            FileHandle.standardError.write(Data("AppKit: outlet “\(prop)” of \(type(of: o)) could not be set; the class did not register it.\n".utf8))
        }
    }
    private func action(_ o: AnyObject, _ sel: Selector, _ target: AnyObject?) {
        switch o {
        case let c as NSControl: (c.target, c.action) = (target, sel)
        case let mi as NSMenuItem: (mi.target, mi.action) = (target, sel)
        case let ti as NSToolbarItem: (ti.target, ti.action) = (target, sel)
        default: break
        }
    }
    private func constraints(_ list: XMLElement, _ view: NSView) {
        let attributes: [String: NSLayoutConstraint.Attribute] = [
            "left": .left, "right": .right, "top": .top, "bottom": .bottom, "leading": .leading, "trailing": .trailing, "width": .width, "height": .height,
            "centerX": .centerX, "centerY": .centerY, "baseline": .lastBaseline, "lastBaseline": .lastBaseline, "firstBaseline": .firstBaseline,
        ]
        for c in elements(list) where c.name == "constraint" {
            guard let firstAttr = attributes[attr(c, "firstAttribute") ?? ""] else { continue }
            let first: AnyObject? = attr(c, "firstItem").flatMap(object) ?? view
            let second: AnyObject? = attr(c, "secondItem").flatMap(object)
            let secondAttr = attributes[attr(c, "secondAttribute") ?? ""] ?? .notAnAttribute
            let relation: NSLayoutConstraint.Relation = attr(c, "relation") == "greaterThanOrEqual" ? .greaterThanOrEqual : attr(c, "relation") == "lessThanOrEqual" ? .lessThanOrEqual : .equal
            guard let first else { continue }
            let made = NSLayoutConstraint(item: first, attribute: firstAttr, relatedBy: relation, toItem: second ?? (secondAttr == .notAnAttribute ? nil : view), attribute: secondAttr,
                                          multiplier: number(c, "multiplier").map { $0 } ?? multiplier(attr(c, "multiplier")), constant: number(c, "constant") ?? 0)
            if let p = priority(attr(c, "priority")) { made.priority = .init(p) }
            made.identifier = attr(c, "identifier")
            if let id = attr(c, "id") { objects[id] = made }
            view.addConstraint(made)
        }
    }
    /// Multipliers such as "16:9".
    private func multiplier(_ s: String?) -> CGFloat {
        guard let s else { return 1 }
        let parts = s.split(separator: ":").compactMap { Double($0) }
        return parts.count == 2 && parts[1] != 0 ? CGFloat(parts[0] / parts[1]) : CGFloat(Double(s) ?? 1)
    }
}

/// Runs a segue that a control in a storyboard has.
final class SegueRunner: NSObject, @unchecked Sendable {
    weak var storyboard: NSStoryboard?
    let destination: String, kind: String, identifier: String
    weak var anchor: NSView?
    init(storyboard: NSStoryboard?, destination: String, kind: String, identifier: String, anchor: NSView?) {
        (self.storyboard, self.destination, self.kind, self.identifier, self.anchor) = (storyboard, destination, kind, identifier, anchor)
        super.init()
        SegueRunner.kept.append(self)
        ObjCRuntime.register("_performSegue:", SegueRunner.self) { runner, args in runner.run(args.first ?? nil); return nil }
    }
    nonisolated(unsafe) static var kept: [SegueRunner] = []
    func run(_ sender: Any?) {
        guard let sb = storyboard, let dest = sb.instantiate(sceneWith: destination) else { return }
        // The controller the control is in is the source.
        var source: AnyObject? = nil
        var r: NSResponder? = anchor
        while let cur = r { if cur is NSViewController || cur is NSWindowController { source = cur; break }; r = cur.nextResponder }
        if let v = anchor, source == nil { source = viewOwner[ObjectIdentifier(v)] }
        let segue = NSStoryboardSegue(identifier: identifier, source: source as Any, destination: dest, kind: kind)
        segue.anchor = anchor
        if let s = source as? NSSeguePerforming {
            guard s.shouldPerformSegue(withIdentifier: identifier, sender: sender) else { return }
            s.prepare(for: segue, sender: sender)
        }
        segue.perform()
    }
}

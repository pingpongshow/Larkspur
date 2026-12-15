import Foundation
@_spi(Shell) @_spi(Compat) import LarkspurKit
import LarkspurSystem

/// One status item on the bus, as Linux apps offer tray icons: the item itself
/// (org.kde.StatusNotifierItem) and its menu (com.canonical.dbusmenu), which
/// Larkspur's menu bar shows beside the clock.
final class StatusNotifier {
    nonisolated(unsafe) private static var count = 0
    private static let itemInterface = "org.kde.StatusNotifierItem", menuInterface = "com.canonical.dbusmenu"
    private static let itemPath = "/StatusNotifierItem", menuPath = "/MenuBar"
    private unowned let item: NSStatusItem
    private let name: String
    private var revision: UInt32 = 1
    /// The menu items by the numbers the bus knows them by.
    private var ids: [Int32: NSMenuItem] = [:]
    private var nextID: Int32 = 1
    private var closed = false

    init(_ item: NSStatusItem) {
        self.item = item
        StatusNotifier.count += 1
        name = "org.kde.StatusNotifierItem-\(ProcessInfo.processInfo.processIdentifier)-\(StatusNotifier.count)"
        Bus.session.serve(name, Self.itemPath) { [weak self] in self?.handleItem($0) }
        Bus.session.serve(name, Self.menuPath) { [weak self] in self?.handleMenu($0) }
        Bus.session.call("org.kde.StatusNotifierWatcher", "/StatusNotifierWatcher", "org.kde.StatusNotifierWatcher", "RegisterStatusNotifierItem", [.string(name)])
    }
    func close() {
        closed = true
        Bus.session.emit(Self.itemPath, Self.itemInterface, "NewStatus", [.string("Passive")])
    }
    /// The title, picture or menu changed.
    func update() {
        guard !closed else { return }
        for signal in ["NewIcon", "NewTitle", "NewToolTip", "NewStatus"] {
            Bus.session.emit(Self.itemPath, Self.itemInterface, signal, signal == "NewStatus" ? [.string(status)] : [])
        }
        revision += 1
        Bus.session.emit(Self.menuPath, Self.menuInterface, "LayoutUpdated", [.uint32(revision), .int32(0)])
    }
    private var status: String { closed || !item.isVisible ? "Passive" : "Active" }

    // MARK: The item

    private func property(_ key: String) -> BusValue? {
        let title = item.button?.title ?? ""
        switch key {
        case "Category": return .string("ApplicationStatus")
        case "Id": return .string(Bundle.app.bundleIdentifier ?? NSApplication.shared.appName)
        case "Title": return .string(title.isEmpty ? NSApplication.shared.appName : title)
        case "Status": return .string(status)
        case "WindowId": return .int32(0)
        case "IconName", "OverlayIconName", "AttentionIconName", "AttentionMovieName", "IconThemePath": return .string("")
        case "IconPixmap": return .array("(iiay)", pixmaps())
        case "OverlayIconPixmap", "AttentionIconPixmap": return .array("(iiay)", [])
        case "ToolTip": return .structure([.string(""), .array("(iiay)", []), .string(item.button?.toolTip ?? title), .string("")])
        case "ItemIsMenu": return .bool(item.menu != nil)
        case "Menu": return .path(Self.menuPath)
        default: return nil
        }
    }
    private static let itemKeys = ["Category", "Id", "Title", "Status", "WindowId", "IconName", "IconPixmap", "OverlayIconName", "OverlayIconPixmap",
                                   "AttentionIconName", "AttentionIconPixmap", "AttentionMovieName", "ToolTip", "ItemIsMenu", "Menu", "IconThemePath"]
    private func handleItem(_ m: BusMessage) -> [BusValue]? {
        switch (m.interface, m.member) {
        case ("org.freedesktop.DBus.Properties", "Get"): return m.arguments.last?.string.flatMap(property).map { [.variant($0)] }
        case ("org.freedesktop.DBus.Properties", "GetAll"):
            return [.array("{sv}", Self.itemKeys.compactMap { k in property(k).map { .entry(.string(k), .variant($0)) } })]
        case (_, "Activate"), (_, "SecondaryActivate"):
            DispatchQueue.main.async { [weak self] in self?.item.activated() }
            return []
        case (_, "ContextMenu"), (_, "Scroll"), (_, "ProvideXdgActivationToken"): return []
        default: return nil
        }
    }
    /// The button's picture, or its title as text, in a few sizes, as ARGB in network order.
    private func pixmaps() -> [BusValue] {
        [22, 44].compactMap { height -> BusValue? in
            guard let (w, h, argb) = render(height: height) else { return nil }
            return .structure([.int32(Int32(w)), .int32(Int32(h)), .bytes(argb)])
        }
    }
    static func scaled(_ text: NSAttributedString, font: NSFont, scale: CGFloat) -> NSAttributedString {
        // Made afresh run by run: Foundation on Linux stops at changes to a copied string.
        let out = NSMutableAttributedString(string: "")
        let whole = NSRange(location: 0, length: text.length)
        text.enumerateAttributes(in: whole, options: []) { attributes, range, _ in
            var a = attributes
            a[.font] = (attributes[.font] as? NSFont).map { NSFont(descriptor: $0.fontDescriptor, size: $0.pointSize * scale) ?? font } ?? font
            if a[.foregroundColor] == nil { a[.foregroundColor] = NSColor.labelColor }
            out.append(NSAttributedString(string: (text.string as NSString).substring(with: range), attributes: a))
        }
        return out
    }
    private func render(height: Int) -> (Int, Int, Data)? {
        guard let button = item.button else { return nil }
        let scale = CGFloat(height) / 22
        let font = NSFont.menuBarFont(ofSize: 14 * scale)
        let image = button.image
        // The title as the app styled it, at this size; plain parts in the menu bar's text colour.
        let title = Self.scaled(button.attributedTitle, font: font, scale: scale)
        let textWidth = title.length == 0 ? 0 : ceil(title.size().width)
        let imageWidth = image.map { ceil($0.size.width * min(1, 18 / max(1, $0.size.height)) * scale) } ?? 0
        let width = max(height, Int(imageWidth + textWidth + (imageWidth > 0 && textWidth > 0 ? 4 * scale : 0)))
        guard let cg = Drawing.render(width: width, height: height, { canvas in
            NSGraphicsContext.making(canvas: canvas, size: NSSize(width: width, height: height), flipped: true) {
                var x: CGFloat = 0
                if let image {
                    let h = min(CGFloat(height), 18 * scale), w = image.size.width * h / max(1, image.size.height)
                    if textWidth == 0 { x = (CGFloat(width) - w) / 2 }
                    NSImage.tint = image.isTemplate ? .labelColor : nil
                    image.draw(in: NSRect(x: x, y: (CGFloat(height) - h) / 2, width: w, height: h))
                    NSImage.tint = nil
                    x += w + 4 * scale
                }
                if title.length > 0 {
                    title.draw(at: NSPoint(x: x, y: (CGFloat(height) - title.size().height) / 2))
                }
            }
        }) else { return nil }
        // RGBA to ARGB.
        guard let rgba = cg.pixels, rgba.count >= width * height * 4 else { return nil }
        var out = Data(count: width * height * 4)
        out.withUnsafeMutableBytes { (to: UnsafeMutableRawBufferPointer) in
            for i in 0..<(width * height) {
                to[i * 4] = rgba[i * 4 + 3]
                for c in 0..<3 { to[i * 4 + 1 + c] = rgba[i * 4 + c] }
            }
        }
        return (width, height, out)
    }

    // MARK: The menu

    private func handleMenu(_ m: BusMessage) -> [BusValue]? {
        switch (m.interface, m.member) {
        case ("org.freedesktop.DBus.Properties", "Get"):
            switch m.arguments.last?.string {
            case "Version": return [.variant(.uint32(3))]
            case "TextDirection": return [.variant(.string("ltr"))]
            case "Status": return [.variant(.string("normal"))]
            case "IconThemePath": return [.variant(.array("s", []))]
            default: return nil
            }
        case ("org.freedesktop.DBus.Properties", "GetAll"):
            return [.array("{sv}", [.entry(.string("Version"), .variant(.uint32(3))), .entry(.string("TextDirection"), .variant(.string("ltr"))), .entry(.string("Status"), .variant(.string("normal")))])]
        case (_, "GetLayout"):
            guard let root = item.menu else { return [.uint32(revision), node(0, nil, [])] }
            root.update()
            let parent: Int32
            if case .int32(let p)? = m.arguments.first { parent = p } else { parent = 0 }
            if parent != 0, let mi = ids[parent], let sub = mi.submenu { sub.update(); return [.uint32(revision), node(parent, mi, children(sub))] }
            ids = [:]
            nextID = 1
            return [.uint32(revision), node(0, nil, children(root))]
        case (_, "GetGroupProperties"):
            let wanted: [Int32] = m.arguments.first?.items.compactMap { if case .int32(let i) = $0 { return i }; return nil } ?? []
            return [.array("(ia{sv})", wanted.compactMap { id in ids[id].map { .structure([.int32(id), properties($0)]) } })]
        case (_, "GetProperty"):
            guard case .int32(let id)? = m.arguments.first, let mi = ids[id], let key = m.arguments.last?.string,
                  let value = properties(mi).items.first(where: { $0.items.first?.string == key })?.items.last else { return nil }
            return [value]
        case (_, "Event"):
            if case .int32(let id)? = m.arguments.first, m.arguments.count > 1, m.arguments[1].string == "clicked", let mi = ids[id] {
                DispatchQueue.main.async { mi.perform() }
            }
            return []
        case (_, "EventGroup"):
            for e in m.arguments.first?.items ?? [] {
                if case .int32(let id)? = e.items.first, e.items.count > 1, e.items[1].string == "clicked", let mi = ids[id] { DispatchQueue.main.async { mi.perform() } }
            }
            return [.array("i", [])]
        case (_, "AboutToShow"):
            item.menu?.delegate?.menuWillOpen(item.menu!)
            return [.bool(false)]
        case (_, "AboutToShowGroup"): return [.array("i", []), .array("i", [])]
        default: return nil
        }
    }
    private func children(_ menu: NSMenu) -> [BusValue] {
        menu.items.filter { !$0.isHidden }.map { mi in
            let id = nextID
            nextID += 1
            ids[id] = mi
            return .variant(node(id, mi, mi.submenu.map { sub in sub.update(); return children(sub) } ?? []))
        }
    }
    private func node(_ id: Int32, _ mi: NSMenuItem?, _ kids: [BusValue]) -> BusValue {
        .structure([.int32(id), mi.map(properties) ?? .array("{sv}", [.entry(.string("children-display"), .variant(.string("submenu")))]), .array("v", kids)])
    }
    private func properties(_ mi: NSMenuItem) -> BusValue {
        var p: [(String, BusValue)] = []
        if mi.isSeparatorItem { p.append(("type", .string("separator"))) }
        else {
            p.append(("label", .string(mi.title.replacingOccurrences(of: "_", with: "__"))))
            p.append(("enabled", .bool(mi.isEnabled && (mi.action != nil || mi.submenu != nil))))
            if mi.state != .off || mi.onStateImage != nil, mi.submenu == nil { p.append(("toggle-type", .string("checkmark"))); p.append(("toggle-state", .int32(mi.state == .on ? 1 : 0))) }
            if mi.submenu != nil { p.append(("children-display", .string("submenu"))) }
            if !mi.keyEquivalent.isEmpty {
                var keys: [BusValue] = []
                if mi.keyEquivalentModifierMask.contains(.command) { keys.append(.string("Super")) }
                if mi.keyEquivalentModifierMask.contains(.control) { keys.append(.string("Control")) }
                if mi.keyEquivalentModifierMask.contains(.option) { keys.append(.string("Alt")) }
                if mi.keyEquivalentModifierMask.contains(.shift) || mi.keyEquivalent != mi.keyEquivalent.lowercased() { keys.append(.string("Shift")) }
                keys.append(.string(mi.keyEquivalent.uppercased()))
                p.append(("shortcut", .array("as", [.array("s", keys)])))
            }
        }
        if mi.isHidden { p.append(("visible", .bool(false))) }
        return .array("{sv}", p.map { .entry(.string($0.0), .variant($0.1)) })
    }
}

extension NSApplication {
    /// A status item without a bus menu shows its menu by the pointer, in a window of its own.
    func showStatusMenu(_ menu: NSMenu) {
        menu.update()
        if let item = menu.items.first(where: { $0.isEnabled && $0.action != nil }), menu.items.count == 1 { item.perform() }
    }
}

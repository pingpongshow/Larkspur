import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// The icons that Linux apps put beside the clock, by the interface that KDE
/// introduced and all of them use.
final class TrayItems {
    final class Item {
        /// Whose it is on the bus, and where.
        let owner: String, path: String
        fileprivate var object: BusObject!
        fileprivate var signals: [Bus.Subscription] = []
        fileprivate var menus: DBusMenus?, menuPath = ""
        fileprivate(set) var image: Image?
        fileprivate var shown = ""
        fileprivate init(_ owner: String, _ path: String) { (self.owner, self.path) = (owner, path) }

        fileprivate func text(_ key: String) -> String { object[key]?.string ?? "" }
        var id: String { text("Id") }
        var title: String {
            let tip = object["ToolTip"]?.items ?? []
            return [text("Title"), tip.count > 2 ? NoticeText.plain(tip[2].string ?? "", most: 100) : "", id].first { !$0.isEmpty } ?? tr("App")
        }
        /// Words beside the icon, as Ayatana's indicators have them: a timer's time, a download's progress.
        var label: String { String(text("XAyatanaLabel").prefix(40)).replacingOccurrences(of: "\n", with: " ") }
        /// One that has nothing to say stays out of sight.
        var isShown: Bool { object.exists && text("Status") != "Passive" && image != nil }
        fileprivate var needsAttention: Bool { text("Status") == "NeedsAttention" }
    }
    private static let name = "org.kde.StatusNotifierWatcher", path = "/StatusNotifierWatcher", itemInterface = "org.kde.StatusNotifierItem"
    private(set) var items: [Item] = []
    var onChange: () -> Void = {}
    /// How many pixels an icon needs on the sharpest screen.
    var pixels = 36 { didSet { if pixels != oldValue { items.forEach(update) } } }
    /// Icons of one colour are drawn in that of the text.
    func themeChanged() { items.forEach(update) }
    private var subscription: Bus.Subscription?
    private static let size = 18.0

    func start() {
        Bus.session.serve(Self.name, Self.path) { [unowned self] in handle($0) }
        // Those that started before us look out for this.
        Bus.session.emit(Self.path, Self.name, "StatusNotifierHostRegistered")
        subscription = Bus.session.subscribe("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "NameOwnerChanged") { [unowned self] message in
            guard message.arguments.count == 3, message.arguments[2].string == "", let gone = message.arguments[0].string else { return }
            for item in items where item.owner == gone { remove(item) }
        }
    }

    private func handle(_ message: BusMessage) -> [BusValue]? {
        let names = { [unowned self] in BusValue.array("s", items.map { .string($0.owner + $0.path) }) }
        func property(_ name: String) -> BusValue? {
            switch name {
            case "RegisteredStatusNotifierItems": names()
            case "IsStatusNotifierHostRegistered": .bool(true)
            case "ProtocolVersion": .int32(0)
            default: nil
            }
        }
        switch (message.interface, message.member) {
        case ("org.freedesktop.DBus.Introspectable", "Introspect"): return [.string(Self.description)]
        case ("org.freedesktop.DBus.Properties", "Get"):
            return message.arguments.last?.string.flatMap(property).map { [.variant($0)] }
        case ("org.freedesktop.DBus.Properties", "GetAll"):
            return [.array("{sv}", ["RegisteredStatusNotifierItems", "IsStatusNotifierHostRegistered", "ProtocolVersion"].map { .entry(.string($0), .variant(property($0)!)) })]
        case (_, "RegisterStatusNotifierHost"): return []
        case (_, "RegisterStatusNotifierItem"):
            guard let text = message.arguments.first?.string, items.count < 60 else { return nil }
            // It gives its name, or only where the object is. Whose it is, the bus says.
            add(message.sender, text.hasPrefix("/") ? text : "/StatusNotifierItem")
            return []
        default: return nil
        }
    }

    private func add(_ owner: String, _ path: String) {
        guard !items.contains(where: { $0.owner == owner && $0.path == path }) else { return }
        let item = Item(owner, path)
        items.append(item)
        item.object = BusObject(.session, owner, path, Self.itemInterface, isWatched: false) { [unowned self, unowned item] in update(item) }
        // Most do not say what has changed in the usual way.
        for signal in ["NewIcon", "NewAttentionIcon", "NewStatus", "NewTitle", "NewToolTip", "NewIconThemePath", "NewMenu", "XAyatanaNewLabel"] {
            item.signals.append(Bus.session.subscribe(owner, path, Self.itemInterface, signal) { [weak item] _ in item?.object.read() })
        }
        Bus.session.emit(Self.path, Self.name, "StatusNotifierItemRegistered", [.string(owner + path)])
    }
    private func remove(_ item: Item) {
        items.removeAll { $0 === item }
        Bus.session.emit(Self.path, Self.name, "StatusNotifierItemUnregistered", [.string(item.owner + item.path)])
        onChange()
    }

    // MARK: Icons

    private func update(_ item: Item) {
        let menu = item.text("Menu")
        if menu != item.menuPath {
            item.menuPath = menu
            item.menus = menu.isEmpty || menu == "/" || menu == "/NO_DBUSMENU" ? nil : DBusMenus(item.owner, menu)
        }
        let attention = item.needsAttention && (!item.text("AttentionIconName").isEmpty || !(item.object["AttentionIconPixmap"]?.items.isEmpty ?? true))
        let name = item.text(attention ? "AttentionIconName" : "IconName"), folder = item.text("IconThemePath")
        let pictures = item.object[attention ? "AttentionIconPixmap" : "IconPixmap"], pixels = pixels
        let state = "\(name) \(folder) \(pixels) \(attention) \(Theme.appearance) \(pictures.map { $0.items.count } ?? 0) \(pictures?.items.last?.items.last?.data?.hashValue ?? 0)"
        guard state != item.shown else { return onChange() }
        item.shown = state
        let ink = Theme.current.text
        Application.shared.loop.inBackground({ () -> Image? in
            if let file = TrayIcons.find(name, in: folder, pixels: pixels), let image = PictureFile.image(file, fitting: pixels, pixels) {
                // Made of one colour, to be given that of the text around it.
                return file.contains("-symbolic") ? TrayIcons.inked(image, ink) : image
            }
            return TrayIcons.picture(pictures, pixels: pixels)
        }) { [weak self, weak item] image in
            guard let self, let item, item.shown == state else { return }
            item.image = image ?? Image(width: pixels, height: pixels, scale: Double(pixels) / 100) { Artwork.letter($0, item.title) }
            onChange()
        }
    }

    // MARK: Use

    /// As the app wants it: it does something, or has a menu.
    func press(_ item: Item, from view: View, onClose: @escaping () -> Void) {
        if item.object["ItemIsMenu"]?.bool == true, item.menus != nil { return showMenu(item, from: view, onClose: onClose) }
        Application.shared.activationToken { [weak self] token in
            if let token { item.object.call("ProvideXdgActivationToken", [.string(token)]) }
            item.object.call("Activate", [.int32(0), .int32(0)]) { result in
                if case .failure = result { self?.showMenu(item, from: view, onClose: onClose) } else { onClose() }
            }
        }
    }
    func showMenu(_ item: Item, from view: View, onClose: @escaping () -> Void) {
        guard let menus = item.menus else {
            item.object.call("ContextMenu", [.int32(0), .int32(0)])
            return onClose()
        }
        menus.prepareWhole { [weak view] menu in
            guard let view, !menu.items.isEmpty else { return onClose() }
            // It may fill up while it is open.
            menus.onChange = { [weak menus] in if let menus { menu.take(menus.whole) } }
            menu.open(hangingFrom: view) { menus.onChange = {}; menus.didClose(0); onClose() }
        }
    }
    func scroll(_ item: Item, by steps: Int, isVertical: Bool) {
        item.object.call("Scroll", [.int32(Int32(steps)), .string(isVertical ? "vertical" : "horizontal")])
    }

    private static let description = """
        <!DOCTYPE node PUBLIC "-//freedesktop//DTD D-BUS Object Introspection 1.0//EN" "http://www.freedesktop.org/standards/dbus/1.0/introspect.dtd">
        <node><interface name="org.kde.StatusNotifierWatcher">
        <method name="RegisterStatusNotifierItem"><arg type="s" direction="in"/></method>
        <method name="RegisterStatusNotifierHost"><arg type="s" direction="in"/></method>
        <property name="RegisteredStatusNotifierItems" type="as" access="read"/>
        <property name="IsStatusNotifierHostRegistered" type="b" access="read"/>
        <property name="ProtocolVersion" type="i" access="read"/>
        <signal name="StatusNotifierItemRegistered"><arg type="s"/></signal>
        <signal name="StatusNotifierItemUnregistered"><arg type="s"/></signal>
        <signal name="StatusNotifierHostRegistered"/>
        </interface></node>
        """
}

enum TrayIcons {
    private static let endings = ["svg", "png"]

    /// Anywhere in the themes, as these icons are of all kinds.
    static func find(_ name: String, in folder: String, pixels: Int) -> String? {
        if name.hasPrefix("/") { return access(name, R_OK) == 0 ? name : nil }
        guard !name.isEmpty, !name.contains("/") else { return nil }
        var found: [(file: String, folder: IconTheme.Folder)] = []
        func look(_ path: String, _ size: Int, _ scalable: Bool) {
            for ending in endings where access("\(path)/\(name).\(ending)", R_OK) == 0 { found.append(("\(path)/\(name).\(ending)", .init(path: path, size: size, isScalable: scalable))) }
        }
        let files = FileManager.default
        if folder.hasPrefix("/") { look(folder, 48, true) }
        let shared = DesktopEntry.folders.map { String($0.dropLast("applications".count)) + "icons" }
        for root in (folder.hasPrefix("/") ? [folder] : []) + [NSHomeDirectory() + "/.icons"] + shared {
            for theme in ["Larkspur", "hicolor", "Adwaita", "breeze"] where found.isEmpty {
                for size in (try? files.contentsOfDirectory(atPath: "\(root)/\(theme)")) ?? [] {
                    let number = size.prefix { $0.isNumber }, scalable = size == "scalable" || size == "symbolic"
                    guard scalable || !number.isEmpty else { continue }
                    for context in (try? files.contentsOfDirectory(atPath: "\(root)/\(theme)/\(size)")) ?? [] { look("\(root)/\(theme)/\(size)/\(context)", Int(number) ?? 512, scalable) }
                }
            }
            if !found.isEmpty { break }
        }
        return IconTheme.best(found, pixels: pixels)
    }

    /// Width, height and pixels as alpha, red, green and blue, in several sizes.
    static func picture(_ value: BusValue?, pixels: Int) -> Image? {
        let all = (value?.items ?? []).compactMap { entry -> (Int, Int, Data)? in
            let parts = entry.items
            guard parts.count == 3, let w = parts[0].int, let h = parts[1].int, let data = parts[2].data,
                  (1...1024).contains(w), (1...1024).contains(h), data.count >= w * h * 4 else { return nil }
            return (w, h, data)
        }
        guard let (w, h, data) = all.filter({ $0.0 >= pixels }).min(by: { $0.0 < $1.0 }) ?? all.max(by: { $0.0 < $1.0 }) else { return nil }
        var out = [UInt8](repeating: 0, count: w * h * 4)
        data.withUnsafeBytes { from in
            for i in 0..<w * h {
                let alpha = Int(from[i * 4])
                for channel in 0..<3 { out[i * 4 + channel] = UInt8((Int(from[i * 4 + 3 - channel]) * alpha + 127) / 255) }
                out[i * 4 + 3] = UInt8(alpha)
            }
        }
        return out.withUnsafeBytes { Image(pixels: $0, width: w, height: h) }
    }

    /// The same shape in one colour.
    static func inked(_ image: Image, _ ink: Color) -> Image? {
        let (w, h) = (image.width, image.height)
        guard var pixels = Image.render(width: w, height: h, { $0.draw(image, in: Rect(0, 0, Double(w), Double(h))) }) else { return nil }
        for i in pixels.indices {
            let alpha = Double(pixels[i] >> 24) * ink.a
            func part(_ v: Double) -> UInt32 { UInt32((v * alpha).rounded()) }
            pixels[i] = UInt32(alpha.rounded()) << 24 | part(ink.r) << 16 | part(ink.g) << 8 | part(ink.b)
        }
        return pixels.withUnsafeBytes { Image(pixels: $0, width: w, height: h) }
    }
}

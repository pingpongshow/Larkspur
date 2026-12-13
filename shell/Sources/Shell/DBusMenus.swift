import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Menus in the form that Qt and KDE apps and Firefox use.
final class DBusMenus: MenuSource {
    private struct Node {
        var id: Int32 = 0
        var properties: [String: BusValue] = [:]
        var children: [Node] = []
        var isMenu: Bool { !children.isEmpty || properties["children-display"]?.string == "submenu" }
        var isVisible: Bool { properties["visible"]?.bool != false }

        init?(_ value: BusValue) {
            let parts = value.items
            guard parts.count == 3, case .int32(let id) = parts[0] else { return nil }
            (self.id, properties) = (id, parts[1].dictionary)
            children = parts[2].items.compactMap(Node.init)
        }
        init() {}
        /// Replaces the part that starts at the same item.
        mutating func replace(_ part: Node) -> Bool {
            if id == part.id {
                let old = properties
                self = part
                // Asked for a part only, some leave out what it says itself.
                if part.properties.isEmpty { properties = old }
                return true
            }
            for i in children.indices where children[i].replace(part) { return true }
            return false
        }
        mutating func update(_ changes: [Int32: [String: BusValue?]]) {
            for (key, value) in changes[id] ?? [:] { properties[key] = value }
            for i in children.indices { children[i].update(changes) }
        }
    }

    private static let interface = "com.canonical.dbusmenu"
    private let name: String, path: String
    private var root = Node()
    private var subscriptions: [Bus.Subscription] = []
    private var opened: [Int32: Double] = [:]
    private var isReading = false

    init(_ name: String, _ path: String) {
        (self.name, self.path) = (name, path)
        super.init()
        subscriptions = [
            Bus.session.subscribe(name, path, Self.interface, "LayoutUpdated") { [weak self] message in
                // Several often come in a row.
                guard let self, !isReading else { return }
                isReading = true
                Application.shared.loop.schedule(after: 0.02) { [weak self] in
                    self?.isReading = false
                    self?.read(0)
                }
            },
            Bus.session.subscribe(name, path, Self.interface, "ItemsPropertiesUpdated") { [weak self] message in
                guard let self, message.arguments.count == 2 else { return }
                var changes: [Int32: [String: BusValue?]] = [:]
                for item in message.arguments[0].items {
                    guard case .int32(let id)? = item.items.first else { continue }
                    for (key, value) in item.items[1].dictionary { changes[id, default: [:]][key] = .some(value) }
                }
                for item in message.arguments[1].items {
                    guard case .int32(let id)? = item.items.first else { continue }
                    for key in item.items[1].items { if let key = key.string { changes[id, default: [:]][key] = .some(nil) } }
                }
                root.update(changes)
                onChange()
            },
        ]
        read(0)
    }

    private func read(_ id: Int32, _ done: @escaping () -> Void = {}) {
        Bus.session.call(name, path, Self.interface, "GetLayout", [.int32(id), .int32(-1), .array("s", [])]) { [weak self] result in
            if let self, case .success(let values) = result, values.count == 2, let node = Node(values[1]) {
                if id == 0 { root = node } else { _ = root.replace(node) }
                onChange()
            }
            done()
        }
    }

    private var titles: [Node] { root.children.filter { $0.isVisible && $0.isMenu } }

    override var menus: [(title: String, menu: Menu)] {
        titles.map { (MenuText.plain($0.properties["label"]?.string ?? ""), menu($0)) }
    }

    /// All of it as one menu, as the icon of an app in the menu bar has it.
    func prepareWhole(_ ready: @escaping (Menu) -> Void) {
        var isReady = false
        let once = { [self] in if !isReady { isReady = true; ready(menu(root)) } }
        open(0, once)
        Application.shared.loop.schedule(after: root.children.isEmpty ? 1 : 0.2, once)
    }
    var whole: Menu { menu(root) }

    private func menu(_ node: Node, depth: Int = 0) -> Menu {
        var items: [MenuItem] = []
        guard depth <= MenuDescription.depth else { return Menu([]) }
        for child in node.children where child.isVisible {
            if child.properties["type"]?.string == "separator" {
                if let last = items.last, !last.isSeparator { items.append(.separator) }
                continue
            }
            let title = MenuText.plain(child.properties["label"]?.string ?? "")
            let item: MenuItem, id = child.id
            if child.isMenu {
                let submenu = menu(child, depth: depth + 1)
                // Some fill a submenu only when it opens.
                submenu.willOpen = { [weak self] _ in self?.open(id) }
                item = MenuItem(title, submenu: submenu)
            } else {
                let keys = child.properties["shortcut"]?.items.first?.items.compactMap(\.string) ?? []
                item = MenuItem(title, shortcut: MenuText.shortcut(keys, rules)) { [weak self] in self?.send(id, "clicked") }
                if !(child.properties["toggle-type"]?.string ?? "").isEmpty {
                    item.state = child.properties["toggle-state"]?.int == 1 ? .on : .off
                }
            }
            item.isEnabled = child.properties["enabled"]?.bool != false
            items.append(item)
        }
        if items.last?.isSeparator == true { items.removeLast() }
        return Menu(items)
    }

    private func send(_ id: Int32, _ event: String) {
        Bus.session.call(name, path, Self.interface, "Event", [.int32(id), .string(event), .variant(.int32(0)), .uint32(UInt32(truncatingIfNeeded: Int(EventLoop.now * 1000)))])
    }

    /// Tells the app that a menu opens, and reads what it has then.
    private func open(_ id: Int32, _ ready: @escaping () -> Void = {}) {
        // Reading it again may open it again.
        guard EventLoop.now - (opened[id] ?? 0) > 1 else { return ready() }
        opened[id] = EventLoop.now
        Bus.session.call(name, path, Self.interface, "AboutToShow", [.int32(id)]) { [weak self] _ in
            guard let self else { return ready() }
            send(id, "opened")
            read(id, ready)
        }
    }

    override func prepare(_ index: Int, _ ready: @escaping () -> Void) {
        guard titles.indices.contains(index) else { return ready() }
        open(titles[index].id, ready)
    }
    override func didClose(_ index: Int) {
        for id in opened.keys { send(id, "closed") }
        opened = [:]
    }
}

/// Where Qt apps announce the menu of each window. They do not say which of
/// their Wayland windows it is, so that is worked out from the order.
final class MenuRegistrar {
    private struct Entry: Codable {
        var sender: String, window: UInt32, path: String
        var pid: UInt32?
    }
    private static let service = "com.canonical.AppMenu.Registrar"
    private var entries: [Entry] = []
    private var subscription: Bus.Subscription?
    var onChange: () -> Void = {}
    /// Remembers the entries, as apps announce them only once.
    private let file = ProcessInfo.processInfo.environment["XDG_RUNTIME_DIR"].map { $0 + "/larkspur-menus.json" }

    init() {
        Bus.session.serve(Self.service, "/com/canonical/AppMenu/Registrar") { [unowned self] call in
            guard call.interface == Self.service else { return nil }
            let window: UInt32? = if case .uint32(let id)? = call.arguments.first { id } else { nil }
            switch call.member {
            case "RegisterWindow":
                guard let window, let path = call.arguments.last?.string, entries.count < 1000 else { return nil }
                entries.removeAll { $0.sender == call.sender && $0.window == window }
                entries.append(Entry(sender: call.sender, window: window, path: path))
                findProcess(call.sender)
                return []
            case "UnregisterWindow":
                entries.removeAll { $0.sender == call.sender && $0.window == window }
                changed()
                return []
            case "GetMenuForWindow":
                guard let entry = entries.first(where: { $0.window == window }) else { return [.string(""), .path("/")] }
                return [.string(entry.sender), .path(entry.path)]
            default: return nil
            }
        }
        subscription = Bus.session.subscribe("org.freedesktop.DBus", nil, "org.freedesktop.DBus", "NameOwnerChanged") { [weak self] message in
            guard let self, message.arguments.count == 3, message.arguments[2].string == "", let name = message.arguments[0].string,
                  entries.contains(where: { $0.sender == name }) else { return }
            entries.removeAll { $0.sender == name }
            changed()
        }
        if let file, let data = FileManager.default.contents(atPath: file), let old = try? JSONDecoder().decode([Entry].self, from: data) {
            entries = old.map { Entry(sender: $0.sender, window: $0.window, path: $0.path) }
            for sender in Set(entries.map(\.sender)) { findProcess(sender) }
        }
    }

    private func findProcess(_ sender: String) {
        Bus.session.call("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "GetConnectionUnixProcessID", [.string(sender)]) { [weak self] result in
            guard let self else { return }
            if case .success(let values) = result, case .uint32(let pid)? = values.first {
                for i in entries.indices where entries[i].sender == sender { entries[i].pid = pid }
            } else { entries.removeAll { $0.sender == sender } }
            changed()
        }
    }
    private func changed() {
        if let file, let data = try? JSONEncoder().encode(entries) { try? data.write(to: URL(fileURLWithPath: file), options: .atomic) }
        onChange()
    }

    /// The menu of an app's window, by its place among the app's windows.
    func menu(of app: RunningApp, rank: Int) -> (name: String, path: String)? {
        let theirs: [Entry]
        if app.pid != 0 {
            theirs = entries.filter { $0.pid == app.pid }
        } else {
            // An X11 app, whose process the window server does not know.
            let id = app.id.lowercased()
            theirs = entries.filter { entry in
                guard let pid = entry.pid, let comm = try? String(contentsOfFile: "/proc/\(pid)/comm", encoding: .utf8) else { return false }
                let name = comm.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                return !name.isEmpty && (id.hasPrefix(name) || id.hasSuffix("." + name) || name.hasPrefix(id))
            }
        }
        let sorted = theirs.sorted { $0.window < $1.window }
        guard !sorted.isEmpty else { return nil }
        let entry = sorted[min(rank, sorted.count - 1)]
        return (entry.sender, entry.path)
    }
}

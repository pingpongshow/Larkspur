import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

struct GtkMenuAddress: Equatable {
    var bus = "", menuBar = "", appMenu = "", appActions = "", windowActions = ""
}

/// Menus that a GTK app offers over D-Bus, with the actions behind them.
final class GtkMenus: MenuSource {
    private let address: GtkMenuAddress
    private var menuBar: Model?, appMenu: Model?
    private var actions: [String: Actions] = [:]
    private var isTelling = false

    init(_ address: GtkMenuAddress) {
        self.address = address
        super.init()
        let changed = { [weak self] in self?.changed() ?? () }
        if !address.menuBar.isEmpty { menuBar = Model(address.bus, address.menuBar, changed) }
        if !address.appMenu.isEmpty { appMenu = Model(address.bus, address.appMenu, changed) }
        if !address.appActions.isEmpty { actions["app"] = Actions(address.bus, address.appActions, changed) }
        if !address.windowActions.isEmpty { actions["win"] = Actions(address.bus, address.windowActions, changed) }
    }

    /// Much arrives at once, so this tells about all of it together.
    private func changed() {
        guard !isTelling else { return }
        isTelling = true
        Application.shared.loop.schedule(after: 0.005) { [weak self] in
            guard let self else { return }
            isTelling = false
            onChange()
        }
    }

    override var menus: [(title: String, menu: Menu)] {
        guard let menuBar else { return [] }
        return items(menuBar, .init(group: 0, menu: 0)).compactMap { item in item.submenu.map { (item.title, $0) } }
    }
    override var appItems: [MenuItem] {
        guard let appMenu else { return [] }
        // Ours has an item for this.
        return items(appMenu, .init(group: 0, menu: 0), without: "app.quit")
    }

    private func items(_ model: Model, _ place: Model.Place, without: String? = nil, depth: Int = 0) -> [MenuItem] {
        guard depth <= MenuDescription.depth else { return [] }
        var sections: [[MenuItem]] = [[]]
        for entry in model.entries(place) {
            let label = entry.attributes["label"]?.string.map(MenuText.plain) ?? ""
            if let section = entry.section {
                let contents = items(model, section, without: without, depth: depth + 1)
                if !contents.isEmpty { sections.append((label.isEmpty ? [] : [.heading(label)]) + contents) }
                sections.append([])
                continue
            }
            let name = entry.attributes["action"]?.string
            if let name, name == without { continue }
            let action = name.flatMap(state)
            switch entry.attributes["hidden-when"]?.string {
            case "macos-menubar": continue
            case "action-missing" where action == nil: continue
            case "action-disabled" where action?.isEnabled != true: continue
            default: break
            }
            let item: MenuItem
            if let submenu = entry.submenu {
                item = MenuItem(label, submenu: Menu(items(model, submenu, depth: depth + 1)))
            } else {
                let target = entry.attributes["target"]
                item = MenuItem(label, shortcut: entry.attributes["accel"]?.string.flatMap { MenuText.shortcut(gtk: $0, rules) }, isEnabled: action?.isEnabled == true) { [weak self] in
                    if let name { self?.activate(name, target) }
                }
                if let current = action?.state {
                    item.state = (target.map { $0.plain == current } ?? (current.bool == true)) ? .on : .off
                }
            }
            sections[sections.count - 1].append(item)
        }
        return Array(sections.filter { !$0.isEmpty }.joined(separator: [.separator]))
    }

    private func split(_ name: String) -> (Actions, String)? {
        guard let dot = name.firstIndex(of: "."), let group = actions[String(name[..<dot])] else { return nil }
        return (group, String(name[name.index(after: dot)...]))
    }
    private func state(_ name: String) -> Actions.State? { split(name).flatMap { $0.states[$1] } }
    private func activate(_ name: String, _ target: BusValue?) {
        guard let (group, action) = split(name) else { return }
        let target = target.map { [BusValue.variant($0.plain)] } ?? []
        Bus.session.call(address.bus, group.path, "org.gtk.Actions", "Activate",
                         [.string(action), .array("v", target), .array("{sv}", [])])
    }

    /// A tree of menus in numbered groups. Only those in use are sent.
    private final class Model {
        struct Place: Hashable { var group: UInt32, menu: UInt32 }
        struct Entry {
            var attributes: [String: BusValue]
            var section: Place? { place(":section") }
            var submenu: Place? { place(":submenu") }
            private func place(_ key: String) -> Place? {
                guard let parts = attributes[key]?.items, parts.count == 2, case .uint32(let group) = parts[0], case .uint32(let menu) = parts[1] else { return nil }
                return Place(group: group, menu: menu)
            }
        }
        private let bus: String, path: String, changed: () -> Void
        private var menus: [Place: [Entry]] = [:]
        private var started: Set<UInt32> = []
        private var subscription: Bus.Subscription?
        private static let interface = "org.gtk.Menus"

        init(_ bus: String, _ path: String, _ changed: @escaping () -> Void) {
            (self.bus, self.path, self.changed) = (bus, path, changed)
            subscription = Bus.session.subscribe(bus, path, Self.interface, "Changed") { [weak self] in self?.update($0.arguments) }
            start([0])
        }
        deinit { Bus.session.call(bus, path, Self.interface, "End", [.array("u", started.map { .uint32($0) })]) }

        func entries(_ place: Place) -> [Entry] { menus[place] ?? [] }

        private func start(_ groups: Set<UInt32>) {
            // An app could go on for ever naming new groups.
            let new = groups.subtracting(started)
            guard !new.isEmpty, started.count < 1000 else { return }
            started.formUnion(new)
            Bus.session.call(bus, path, Self.interface, "Start", [.array("u", new.sorted().map { .uint32($0) })]) { [weak self] result in
                guard let self, case .success(let values) = result else { return }
                for menu in values.first?.items ?? [] {
                    let parts = menu.items
                    guard parts.count == 3, let place = Self.place(parts) else { continue }
                    set(place, parts[2].items.map { Entry(attributes: $0.dictionary) })
                }
                changed()
            }
        }
        private static func place(_ parts: [BusValue]) -> Place? {
            guard case .uint32(let group) = parts[0], case .uint32(let menu) = parts[1] else { return nil }
            return Place(group: group, menu: menu)
        }
        private func set(_ place: Place, _ entries: [Entry]) {
            menus[place] = entries
            start(Set(entries.flatMap { [$0.section?.group, $0.submenu?.group].compactMap { $0 } }))
        }
        private func update(_ arguments: [BusValue]) {
            for change in arguments.first?.items ?? [] {
                let parts = change.items
                guard parts.count == 5, let place = Self.place(parts), let at = parts[2].int, let removed = parts[3].int else { continue }
                var entries = entries(place)
                guard at <= entries.count, removed <= entries.count - at else { continue }
                entries.replaceSubrange(at..<(at + removed), with: parts[4].items.map { Entry(attributes: $0.dictionary) })
                set(place, entries)
            }
            changed()
        }
    }

    /// What can be done now, and what is switched on.
    private final class Actions {
        struct State { var isEnabled: Bool, state: BusValue? }
        let path: String
        private(set) var states: [String: State] = [:]
        private var subscription: Bus.Subscription?

        init(_ bus: String, _ path: String, _ changed: @escaping () -> Void) {
            self.path = path
            subscription = Bus.session.subscribe(bus, path, "org.gtk.Actions", "Changed") { [weak self] message in
                guard let self, message.arguments.count == 4 else { return }
                for name in message.arguments[0].items { if let name = name.string { states[name] = nil } }
                for (name, isEnabled) in message.arguments[1].dictionary { states[name]?.isEnabled = isEnabled.bool ?? false }
                for (name, state) in message.arguments[2].dictionary { states[name]?.state = state }
                add(message.arguments[3])
                changed()
            }
            Bus.session.call(bus, path, "org.gtk.Actions", "DescribeAll") { [weak self] result in
                guard let self, case .success(let values) = result, let all = values.first else { return }
                add(all)
                changed()
            }
        }
        private func add(_ all: BusValue) {
            for (name, description) in all.dictionary {
                let parts = description.items
                guard parts.count == 3 else { continue }
                states[name] = State(isEnabled: parts[0].bool ?? false, state: parts[2].items.first?.plain)
            }
        }
    }
}

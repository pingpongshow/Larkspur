import Foundation

/// Commands that the window server carries out, also for a busy app.
public enum SystemCommand: String, Sendable {
    case hide, hideOthers, showAll, quit, close, minimize, zoom, fullscreen, bringAllToFront
}

extension Key {
    private static let names: [(String, Key)] = [
        ("left", .left), ("right", .right), ("up", .up), ("down", .down), ("home", .home), ("end", .end),
        ("pageUp", .pageUp), ("pageDown", .pageDown), ("return", .returnKey), ("tab", .tab), ("escape", .escape),
        ("space", .space), ("deleteBackward", .deleteBackward), ("deleteForward", .deleteForward),
    ]
    /// As in `larkspur_app_v1.set_menu`.
    @_spi(Shell) public var name: String? {
        if case .character(let c) = self { return String(c) }
        if case .function(let n) = self { return "f\(n)" }
        return Self.names.first { $0.1 == self }?.0
    }
    @_spi(Shell) public init?(name: String) {
        if let named = Self.names.first(where: { $0.0 == name }) { self = named.1 }
        else if name.hasPrefix("f"), let n = Int(name.dropFirst()), (1...12).contains(n) { self = .function(n) }
        else if name.count == 1, let c = name.lowercased().first { self = .character(c) }
        else { return nil }
    }
}

/// Menus as they travel from an app to the menu bar, in the form that
/// `larkspur_app_v1.set_menu` describes.
@_spi(Shell) public struct MenuDescription: Codable, Equatable {
    public struct Item: Codable, Equatable {
        public var id: UInt32?
        public var title: String?
        public var kind: String?
        public var enabled: Bool?
        public var state: String?
        public var symbol: String?
        /// The English of a translated title, for the drawing that goes with it.
        public var english: String?
        public var key: String?
        public var modifiers: UInt8?
        public var command: String?
        public var items: [Item]?
        /// Such as `ff5b52`, for one in a row of colours.
        public var color: String?
        public init() {}
    }
    public var menus: [Item]
    public var dock: [Item]?
    public init(menus: [Item] = []) { self.menus = menus }

    /// Menus deeper than this are left out; a folder tree could go on for ever.
    public static let depth = 6

    /// `id` gives the number of an item.
    init(_ menus: [MenuItem], dock: [MenuItem] = [], id: (MenuItem) -> UInt32) {
        func describe(_ item: MenuItem, _ depth: Int) -> Item {
            var out = Item()
            switch item.kind {
            case .separator: out.kind = "separator"; return out
            case .heading: (out.kind, out.title) = ("heading", item.title); return out
            case .dots: (out.kind, out.title, out.items) = ("dots", item.title, item.dots.map { describe($0, depth + 1) }); if !item.isEnabled { out.enabled = false }; return out
            case .item: break
            }
            out.color = item.color?.hex
            out.title = item.title
            if !item.isEnabled { out.enabled = false }
            if item.state != .off { out.state = item.state == .on ? "on" : "mixed" }
            out.symbol = item.symbol?.path
            if item.symbol == nil, case let english = Language.english(of: item.title), english != item.title { out.english = english }
            if let shortcut = item.shortcut { (out.key, out.modifiers) = (shortcut.key.name, shortcut.modifiers.rawValue) }
            out.command = item.command?.rawValue
            if let submenu = item.submenu {
                out.items = depth < Self.depth ? submenu.items.map { describe($0, depth + 1) } : []
            }
            out.id = id(item)
            return out
        }
        self.menus = menus.map { describe($0, 0) }
        if !dock.isEmpty { self.dock = dock.map { describe($0, 0) } }
    }

    /// Builds menus that report what was chosen.
    public func makeItems(fromDock: Bool = false, choose: @escaping (UInt32) -> Void, command: @escaping (SystemCommand) -> Void) -> [MenuItem] {
        func make(_ item: Item, _ depth: Int) -> MenuItem? {
            if item.kind == "separator" { return .separator }
            let title = String((item.title ?? "").prefix(300))
            if item.kind == "heading" { return .heading(title) }
            if item.kind == "dots" {
                let out = MenuItem.dots(title, (item.items ?? []).prefix(12).compactMap { make($0, depth + 1) })
                out.isEnabled = item.enabled ?? true
                return out
            }
            let symbol = item.symbol.map { Symbol(path: $0) }
            if let items = item.items {
                guard depth <= Self.depth else { return nil }
                let out = MenuItem(title, symbol: symbol, submenu: Menu(items.compactMap { make($0, depth + 1) }))
                out.isEnabled = item.enabled ?? true
                return out
            }
            let shortcut = item.key.flatMap(Key.init(name:)).map { Shortcut($0, Modifiers(rawValue: item.modifiers ?? 0)) }
            let state: MenuItem.State = item.state == "on" ? .on : item.state == "mixed" ? .mixed : .off
            let action = {
                if let known = item.command.flatMap(SystemCommand.init(rawValue:)) { command(known) }
                else if let id = item.id { choose(id) }
            }
            if let color = item.color.flatMap({ UInt32($0, radix: 16) }) { return MenuItem(title, color: Color(hex: color & 0xFFFFFF), state: state, action: action) }
            let out = MenuItem(title, symbol: symbol, shortcut: shortcut, isEnabled: item.enabled ?? true, state: state, action: action)
            out.english = item.english
            out.command = item.command.flatMap(SystemCommand.init(rawValue:))
            return out
        }
        return (fromDock ? dock ?? [] : menus).compactMap { make($0, 0) }
    }
}

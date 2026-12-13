import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Where the menus of the app in use come from.
class MenuSource {
    /// What was read so far, each with a title.
    var menus: [(title: String, menu: Menu)] { [] }
    /// More for the menu with the app's name.
    var appItems: [MenuItem] { [] }
    var onChange: () -> Void = {}
    /// What the user changed for the app, with its own shortcuts as they are.
    var rules: [(press: Shortcut, gets: Shortcut)] = []

    /// A menu is about to open. `ready` is called when it is up to date.
    func prepare(_ index: Int, _ ready: @escaping () -> Void) { ready() }
    func didClose(_ index: Int) {}
}

/// The menus of an app made with LarkspurKit. It also describes the one with
/// its name.
final class NativeMenus: MenuSource {
    private unowned let app: RunningApp
    private var serial: UInt32 = 0
    private var waiting: (serial: UInt32, ready: () -> Void)?
    /// A shortcut ran an item of this menu.
    var onUse: (_ index: Int) -> Void = { _ in }

    init(_ app: RunningApp) {
        self.app = app
        super.init()
        app.onMenu = { [weak self] serial in
            guard let self else { return }
            onChange()
            if let waiting, waiting.serial == serial { self.waiting = nil; waiting.ready() }
        }
        app.onMenuUsed = { [weak self] item in
            guard let self else { return }
            func has(_ entry: MenuDescription.Item) -> Bool { entry.id == item || entry.items?.contains(where: has) == true }
            if let index = app.menu.menus.firstIndex(where: has) { onUse(index) }
        }
    }

    override var menus: [(title: String, menu: Menu)] {
        app.menu.makeItems(choose: { [weak app] in app?.choose($0) }, command: { [weak app] in app?.perform(.init($0)) })
            .compactMap { item in item.submenu.map { (item.title, $0) } }
    }

    override func prepare(_ index: Int, _ ready: @escaping () -> Void) {
        guard !app.isBusy else { return ready() }
        serial = serial == .max ? 1 : serial + 1
        waiting = (serial, ready)
        app.updateMenu(serial)
    }
}

extension RunningApp.Command {
    init(_ command: SystemCommand) {
        self = switch command {
        case .hide: .hide
        case .hideOthers: .hideOthers
        case .showAll: .showAll
        case .quit: .quit
        case .close: .closeWindow
        case .minimize: .minimize
        case .zoom: .zoom
        case .fullscreen: .fullscreen
        case .bringAllToFront: .bringAllToFront
        }
    }
}

/// Menus for apps that do not say what theirs are. They hold what nearly every
/// app understands, as shortcuts.
enum BasicMenus {
    static func menus(for app: RunningApp, _ window: WindowServer.Window) -> [(title: String, menu: Menu)] {
        func key(_ title: String, _ shortcut: Shortcut) -> MenuItem {
            MenuItem(title, shortcut: shortcut, isEnabled: window.exists) { [weak app] in app?.press(shortcut) }
        }
        let close = MenuItem("Close Window", shortcut: app.kind == .browser ? Shortcut("w", [.command, .shift]) : Shortcut("w"),
                             isEnabled: window.canClose) { [weak app] in app?.perform(.closeWindow) }
        let larger = key("Make Text Bigger", Shortcut("+")), smaller = key("Make Text Smaller", Shortcut("-"))
        let actual = key("Actual Size", Shortcut("0"))
        switch app.kind {
        case .raw: return []
        case .browser:
            return [
                ("File", Menu([key("New Tab", Shortcut("t")), key("New Window", Shortcut("n")), key("Open File…", Shortcut("o")), .separator,
                               key("Close Tab", Shortcut("w")), close, key("Save Page As…", Shortcut("s")), .separator, key("Print…", Shortcut("p"))])),
                ("Edit", edit(key, find: true)),
                ("View", Menu([key("Reload Page", Shortcut("r")), .separator, actual, key("Zoom In", Shortcut("+")), key("Zoom Out", Shortcut("-")),
                               .separator, fullscreen(app, window)])),
                ("History", Menu([key("Back", Shortcut("[")), key("Forward", Shortcut("]"))])),
            ]
        case .terminal:
            return [
                ("Shell", Menu([key("New Window", Shortcut("n")), .separator, close])),
                ("Edit", Menu([key("Copy", Shortcut("c")), key("Paste", Shortcut("v")), .separator, key("Find…", Shortcut("f"))])),
                ("View", Menu([actual, larger, smaller, .separator, fullscreen(app, window)])),
            ]
        default:
            return [
                ("File", Menu([key("New", Shortcut("n")), key("Open…", Shortcut("o")), .separator, close, key("Save", Shortcut("s")),
                               key("Save As…", Shortcut("s", [.command, .shift])), .separator, key("Print…", Shortcut("p"))])),
                ("Edit", edit(key, find: true)),
                ("View", Menu([fullscreen(app, window)])),
            ]
        }
    }

    private static func edit(_ key: (String, Shortcut) -> MenuItem, find: Bool) -> Menu {
        Menu([key("Undo", Shortcut("z")), key("Redo", Shortcut("z", [.command, .shift])), .separator,
              key("Cut", Shortcut("x")), key("Copy", Shortcut("c")), key("Paste", Shortcut("v")), key("Select All", Shortcut("a")),
              .separator, key("Find…", Shortcut("f"))])
    }

    static func fullscreen(_ app: RunningApp, _ window: WindowServer.Window) -> MenuItem {
        MenuItem(window.isFullscreen ? "Exit Full Screen" : "Enter Full Screen", shortcut: Shortcut("f", [.command, .control]),
                 isEnabled: window.canZoom) { [weak app] in app?.perform(.fullscreen) }
    }

    /// The menu with the name of an app that is not a native one.
    static func app(_ app: RunningApp, _ items: [MenuItem]) -> Menu {
        func command(_ title: String, _ shortcut: Shortcut?, _ command: RunningApp.Command) -> MenuItem {
            MenuItem(title, shortcut: shortcut) { [weak app] in app?.perform(command) }
        }
        return Menu((items.isEmpty ? [] : items + [.separator]) + [
            command("Hide \(app.name)", Shortcut("h"), .hide),
            command("Hide Others", Shortcut("h", [.command, .option]), .hideOthers),
            command("Show All", nil, .showAll),
            .separator,
            command("Quit \(app.name)", Shortcut("q"), .quit),
        ])
    }

    static func window(_ app: RunningApp, _ window: WindowServer.Window, withFullscreen: Bool) -> Menu {
        Menu([
            MenuItem("Minimize", shortcut: Shortcut("m"), isEnabled: window.canMinimize) { [weak app] in app?.perform(.minimize) },
            MenuItem("Zoom", isEnabled: window.canZoom && !window.isFullscreen) { [weak app] in app?.perform(.zoom) },
        ] + (withFullscreen ? [fullscreen(app, window)] : []) + [
            .separator,
            MenuItem("Bring All to Front") { [weak app] in app?.perform(.bringAllToFront) },
        ])
    }
}

enum MenuText {
    /// Without the underscore that marks a letter to press. Two stand for one.
    static func plain(_ label: String) -> String {
        var out = "", isMarked = false
        for c in label {
            if c == "_", !isMarked { isMarked = true; continue }
            isMarked = false
            out.append(c)
        }
        // East Asian menus put the letter in brackets at the end.
        if label.contains("(_"), let open = out.lastIndex(of: "("), out[open...].count <= 3 || out.hasSuffix(")…") || out.hasSuffix(")...") {
            let rest = out[open...].drop { $0 != ")" }.dropFirst()
            out = String(out[..<open]).trimmingCharacters(in: .whitespaces) + rest
        }
        return out.replacingOccurrences(of: "...", with: "…")
    }

    private static let keys: [String: Key] = [
        "left": .left, "right": .right, "up": .up, "down": .down, "home": .home, "end": .end, "page_up": .pageUp, "pageup": .pageUp,
        "pgup": .pageUp, "page_down": .pageDown, "pagedown": .pageDown, "pgdown": .pageDown, "return": .returnKey, "enter": .returnKey,
        "tab": .tab, "escape": .escape, "esc": .escape, "space": .space, "backspace": .deleteBackward, "delete": .deleteForward,
        "del": .deleteForward, "plus": .character("+"), "minus": .character("-"), "equal": .character("="), "comma": .character(","),
        "period": .character("."), "slash": .character("/"), "question": .character("?"), "bracketleft": .character("["),
        "bracketright": .character("]"), "semicolon": .character(";"), "apostrophe": .character("'"), "backslash": .character("\\"),
    ]

    /// A shortcut of a Linux app as the user types it here: Control becomes
    /// Command. Nil for what cannot be typed that way.
    static func shortcut(_ parts: [String], _ rules: [(press: Shortcut, gets: Shortcut)] = []) -> Shortcut? {
        guard let last = parts.last else { return nil }
        var modifiers: Modifiers = [], own: Modifiers = []
        for part in parts.dropLast() {
            switch part.lowercased() {
            case "control", "ctrl", "primary": modifiers.insert(.command); own.insert(.control)
            case "shift": modifiers.insert(.shift); own.insert(.shift)
            case "alt", "mod1": modifiers.insert(.option); own.insert(.option)
            case "super", "meta": modifiers.insert(.command)
            default: return nil
            }
        }
        guard let key = keys[last.lowercased()] ?? Key(name: last.lowercased()) else { return nil }
        let found = Shortcut(key, modifiers)
        if let rule = rules.first(where: { $0.gets == Shortcut(key, own) }) { return rule.press }
        // These do something else here: hide, minimize, and move by words.
        if [Shortcut("h"), Shortcut("m")].contains(found) || rules.contains(where: { $0.press == found }) { return nil }
        if modifiers.contains(.option), !modifiers.contains(.command), [.left, .right, .deleteBackward, .deleteForward].contains(key) { return nil }
        return found
    }
    /// Written like <Primary><Shift>s.
    static func shortcut(gtk text: String, _ rules: [(press: Shortcut, gets: Shortcut)] = []) -> Shortcut? {
        shortcut(text.split(whereSeparator: { "<>".contains($0) }).map(String.init), rules)
    }
}

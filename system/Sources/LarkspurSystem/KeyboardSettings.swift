import Foundation
@_spi(Shell) import LarkspurKit

/// What the user chose for the keyboard. The window server reads the same file.
public struct KeyboardSettings: Codable, Equatable {
    /// What the system does itself, with the usual shortcuts.
    public enum Action: String, CaseIterable {
        case search, overview, appWindows, showDesktop, previousSpace, nextSpace
        case desktop1, desktop2, desktop3, desktop4, desktop5, desktop6, desktop7, desktop8, desktop9
        case screenPicture, screenPictureToClipboard, areaPicture, areaPictureToClipboard, capturePanel, stopRecording
        case switchApps, switchWindows, layout, menuBar, statusMenus, notifications, controlCenter, focus, dock, dockHiding, lock, logOut
        public static let desktops: [Action] = [.desktop1, .desktop2, .desktop3, .desktop4, .desktop5, .desktop6, .desktop7, .desktop8, .desktop9]
        public var isForDesktops: Bool {
            switch self {
            case .overview, .appWindows, .showDesktop, .previousSpace, .nextSpace: true
            default: Self.desktops.contains(self)
            }
        }
        public var isForPictures: Bool {
            switch self {
            case .screenPicture, .screenPictureToClipboard, .areaPicture, .areaPictureToClipboard, .capturePanel, .stopRecording: true
            default: false
            }
        }
        public var title: String {
            switch self {
            case .search: tr("Search")
            case .overview: tr("Overview")
            case .appWindows: tr("Show the windows of an app")
            case .showDesktop: tr("Show the desktop")
            case .previousSpace: tr("Go one desktop to the left")
            case .nextSpace: tr("Go one desktop to the right")
            case .desktop1, .desktop2, .desktop3, .desktop4, .desktop5, .desktop6, .desktop7, .desktop8, .desktop9:
                tr("Go to Desktop \(Self.desktops.firstIndex(of: self)! + 1)")
            case .screenPicture: tr("Save a picture of the screen")
            case .screenPictureToClipboard: tr("Copy a picture of the screen")
            case .areaPicture: tr("Save a picture of a selected area")
            case .areaPictureToClipboard: tr("Copy a picture of a selected area")
            case .capturePanel: tr("Screenshot and recording options")
            case .stopRecording: tr("Stop recording the screen")
            case .switchApps: tr("Switch between apps")
            case .switchWindows: tr("Switch between windows of an app")
            case .layout: tr("Change to the next keyboard layout")
            case .menuBar: tr("Use the menu bar with the keyboard")
            case .statusMenus: tr("Use the status menus with the keyboard")
            case .notifications: tr("Show or hide notifications")
            case .controlCenter: tr("Show or hide Control Center")
            case .focus: tr("Turn Do Not Disturb on or off")
            case .dock: tr("Use the Dock with the keyboard")
            case .dockHiding: tr("Turn Dock hiding on or off")
            case .lock: tr("Lock the screen")
            case .logOut: tr("Log out")
            }
        }
        /// Some only exist once the user wants them.
        public var usual: Shortcut? {
            switch self {
            case .search: Shortcut(.space)
            case .overview: Shortcut(.up, .control)
            case .appWindows: Shortcut(.down, .control)
            case .showDesktop: Shortcut(.function(11), [])
            case .previousSpace: Shortcut(.left, .control)
            case .nextSpace: Shortcut(.right, .control)
            case .desktop1, .desktop2, .desktop3, .desktop4, .desktop5, .desktop6, .desktop7, .desktop8, .desktop9: nil
            case .screenPicture: Shortcut("3", [.command, .shift])
            case .screenPictureToClipboard: Shortcut("3", [.command, .control, .shift])
            case .areaPicture: Shortcut("4", [.command, .shift])
            case .areaPictureToClipboard: Shortcut("4", [.command, .control, .shift])
            case .capturePanel: Shortcut("5", [.command, .shift])
            case .stopRecording: Shortcut(.escape, [.command, .control])
            case .switchApps: Shortcut(.tab)
            case .switchWindows: Shortcut("`")
            case .layout: Shortcut(.space, .control)
            case .menuBar: Shortcut(.function(2), .control)
            case .statusMenus: Shortcut(.function(8), .control)
            case .notifications, .controlCenter, .focus: nil
            case .dock: Shortcut(.function(3), .control)
            case .dockHiding: Shortcut("d", [.command, .option])
            case .lock: Shortcut("q", [.command, .control])
            case .logOut: Shortcut("q", [.command, .shift])
            }
        }
    }
    public enum Role: String, CaseIterable {
        case control, option, command, capsLock, escape, none
        /// The keys that can be changed.
        public static let keys: [Role] = [.capsLock, .control, .option, .command]
        public var title: String {
            switch self {
            case .control: tr("⌃ Control")
            case .option: tr("⌥ Option")
            case .command: tr("⌘ Command")
            case .capsLock: tr("⇪ Caps Lock")
            case .escape: tr("⎋ Escape")
            case .none: tr("No Action")
            }
        }
    }
    public struct App: Codable, Equatable {
        public static let all = "*"
        public var id: String
        /// Empty, or `raw` to leave its keys as they are, or `translated` never to.
        public var style = ""
        /// What is pressed, and what the app gets.
        public var keys: [String: String] = [:]

        public init(id: String) { self.id = id }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            style = (try? c.decode(String.self, forKey: .style)) ?? ""
            keys = (try? c.decode([String: String].self, forKey: .keys)) ?? [:]
        }
    }

    public static let store = SettingsStore<KeyboardSettings>("keyboard", initial: .init())

    /// Only those that differ from the usual.
    public var modifiers: [String: String] = [:]
    public var controlEdits = true
    public var system: [String: String] = [:]
    public var apps: [App] = []
    /// Names as in `KeyboardLayout`; none for that of the computer.
    public var layouts: [String] = []
    /// How long a key is held before it repeats, in milliseconds, and how often a second.
    public var repeatDelay = 400, repeatRate = 30

    public init() {}
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) { if let new = try? c.decode(T.self, forKey: key) { value = new } }
        read(.modifiers, &modifiers); read(.controlEdits, &controlEdits); read(.system, &system); read(.apps, &apps)
        read(.layouts, &layouts); read(.repeatDelay, &repeatDelay); read(.repeatRate, &repeatRate)
    }

    public func shortcut(for action: Action) -> Shortcut? {
        guard let text = system[action.rawValue] else { return action.usual }
        return Shortcut(text: text)
    }
    /// A shortcut can only do one thing, so another that had it loses it.
    public mutating func set(_ shortcut: Shortcut?, for action: Action) {
        for other in Action.allCases where other != action && shortcut != nil && self.shortcut(for: other) == shortcut { system[other.rawValue] = "" }
        system[action.rawValue] = shortcut == action.usual ? nil : shortcut?.text ?? ""
    }

    public func role(of key: Role) -> Role { modifiers[key.rawValue].flatMap(Role.init) ?? key }
    public mutating func set(_ role: Role, for key: Role) { modifiers[key.rawValue] = role == key ? nil : role.rawValue }
    /// As on a keyboard for Windows, where the key beside Space is Alt.
    public var hasSwappedCommand: Bool { role(of: .command) == .option && role(of: .option) == .command }

    /// For the labels in the menus of an app.
    public func rules(for id: String) -> [(press: Shortcut, gets: Shortcut)] {
        // As the window server compares them.
        func short(_ id: String) -> String { (id.hasSuffix(".desktop") ? id.dropLast(8) : id[...]).split(separator: ".").last?.lowercased() ?? "" }
        let name = short(id), general = app(App.all).keys
        let own = apps.first { $0.id != App.all && !name.isEmpty && short($0.id) == name }?.keys ?? [:]
        return general.merging(own) { $1 }.sorted { $0.key < $1.key }.compactMap { press, gets in
            guard let press = Shortcut(text: press), let gets = Shortcut(text: gets) else { return nil }
            return (press, gets)
        }
    }

    public func app(_ id: String) -> App { apps.first { $0.id == id } ?? App(id: id) }
    public mutating func change(_ id: String, _ edit: (inout App) -> Void) {
        var new = app(id)
        edit(&new)
        let index = apps.firstIndex { $0.id == id }
        let isEmpty = new.style.isEmpty && new.keys.isEmpty
        if let index { if isEmpty { apps.remove(at: index) } else { apps[index] = new } } else if !isEmpty { apps.append(new) }
    }
}

extension Shortcut {
    private static let names: [(String, Modifiers)] = [("ctrl", .control), ("option", .option), ("shift", .shift), ("cmd", .command)]
    /// As in the settings file, such as `cmd+shift+]`.
    public var text: String? {
        key.name.map { name in (Self.names.filter { modifiers.contains($0.1) }.map(\.0) + [name]).joined(separator: "+") }
    }
    public init?(text: String) {
        var parts = text.split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        if text.hasSuffix("+") { parts = parts.dropLast(text == "+" ? 2 : 2) + ["+"] }
        guard let last = parts.last, let key = Key(name: last) else { return nil }
        var modifiers: Modifiers = []
        for part in parts.dropLast() {
            guard let known = Self.names.first(where: { $0.0 == part.lowercased() }) else { return nil }
            modifiers.insert(known.1)
        }
        self.init(key, modifiers)
    }
    /// Several, one after the other.
    public static func describe(_ text: String) -> String {
        let all = text.split(separator: " ").map { Shortcut(text: String($0))?.description ?? "?" }
        return all.isEmpty ? tr("Nothing") : all.joined(separator: "  ")
    }
}

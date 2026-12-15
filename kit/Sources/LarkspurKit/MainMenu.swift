import CWayland
import Foundation

/// What the standard Edit menu can do with the view that has the keyboard.
public enum EditCommand: Sendable, CaseIterable { case undo, redo, cut, copy, paste, delete, selectAll }

extension MenuItem {
    fileprivate convenience init(_ role: Role, _ title: String, _ items: [MenuItem]) {
        self.init(title, submenu: Menu(items))
        self.role = role
    }
    fileprivate convenience init(_ title: String, _ shortcut: Shortcut? = nil, command: SystemCommand, action: @escaping () -> Void = {}) {
        self.init(title, shortcut: shortcut, action: action)
        self.command = command
    }

    /// The File menu with the app's items; Close Window follows.
    public static func file(_ items: [MenuItem]) -> MenuItem { MenuItem(.file, tr("File"), items) }
    /// The Edit menu with more items after the standard ones.
    public static func edit(_ items: [MenuItem]) -> MenuItem { MenuItem(.edit, tr("Edit"), items) }
    /// The View menu; Enter Full Screen follows.
    public static func view(_ items: [MenuItem]) -> MenuItem { MenuItem(.view, tr("View"), items) }
    /// The Window menu with more items after the standard ones; the list of windows follows.
    public static func window(_ items: [MenuItem]) -> MenuItem { MenuItem(.window, tr("Window"), items) }
    public static func help(_ items: [MenuItem]) -> MenuItem { MenuItem(.help, tr("Help"), items) }
}

/// An app's menus as the menu bar shows them: its own, completed with those
/// that every app has.
final class AppMenuBar {
    private var app: Application { Application.shared }
    private var needsExport = true
    private var lastExport = Data()
    /// The items of the last two descriptions by number: the menu bar may still
    /// show the one before.
    private var known: [UInt32: MenuItem] = [:], older: [UInt32: MenuItem] = [:]
    private var numbers: [ObjectIdentifier: UInt32] = [:]
    private var lastNumber: UInt32 = 0

    func changed() { needsExport = true }

    // MARK: Contents

    private lazy var appMenu: MenuItem = {
        let item = MenuItem(.app, app.name, [])
        let about = MenuItem(tr("About \(app.name)")) { AboutWindow.show() }
        let settings = MenuItem(tr("Settings…"), shortcut: Shortcut(",")) { [unowned self] in app.onSettings?() }
        let rest = [
            MenuItem(tr("Hide \(app.name)"), Shortcut("h"), command: .hide) { [unowned self] in app.hide() },
            MenuItem(tr("Hide Others"), Shortcut("h", [.command, .option]), command: .hideOthers),
            MenuItem(tr("Show All"), command: .showAll),
        ]
        let quit = MenuItem(tr("Quit \(app.name)"), Shortcut("q"), command: .quit) { [unowned self] in app.requestQuit() }
        item.submenu!.willOpen = { [unowned self] in
            $0.items = [about, .separator] + (app.onSettings == nil ? [] : [settings, .separator]) + rest + (app.staysOpen ? [] : [.separator, quit])
        }
        return item
    }()

    private lazy var standardFile = MenuItem.file([])
    private lazy var standardEdit = MenuItem.edit([])
    private lazy var standardView = MenuItem.view([])
    private lazy var standardWindow = MenuItem.window([])

    private lazy var closeItem = MenuItem(tr("Close Window"), Shortcut("w"), command: .close) { [unowned self] in app.activeWindow?.requestClose() }
    private lazy var closeTabItem = MenuItem(tr("Close Tab"), shortcut: Shortcut("w")) { [unowned self] in app.activeWindow?.onCloseTab?() }
    private lazy var fullscreenItem = MenuItem(tr("Enter Full Screen"), Shortcut("f", [.command, .control]), command: .fullscreen) { [unowned self] in
        app.activeWindow?.toggleFullscreen()
    }
    private lazy var minimizeItem = MenuItem(tr("Minimize"), Shortcut("m"), command: .minimize) { [unowned self] in app.activeWindow?.minimize() }
    private lazy var zoomItem = MenuItem(tr("Zoom"), command: .zoom) { [unowned self] in app.activeWindow?.toggleMaximized() }
    private lazy var frontItem = MenuItem(tr("Bring All to Front"), command: .bringAllToFront)
    private lazy var editItems: [(EditCommand, String, MenuItem)] = [
        (.undo, tr("Undo"), Shortcut("z")), (.redo, tr("Redo"), Shortcut("z", [.command, .shift])),
        (.cut, tr("Cut"), Shortcut("x")), (.copy, tr("Copy"), Shortcut("c")), (.paste, tr("Paste"), Shortcut("v")),
        (.delete, tr("Delete"), nil), (.selectAll, tr("Select All"), Shortcut("a")),
    ].map { command, title, shortcut in
        (command, title, MenuItem(title, shortcut: shortcut) { [unowned self] in target(of: command)?.perform(command) })
    }

    /// The view with the keyboard, or the nearest one around it, that can do this.
    private func target(of command: EditCommand) -> View? {
        guard let window = app.commandBase, (window as? Window)?.isBlocked != true else { return nil }
        return sequence(first: window.focusedView, next: { $0?.superview }).lazy.compactMap { $0 }.first { $0.canPerform(command) }
    }

    /// What follows the app's own items in a standard menu, brought up to date.
    private func standardItems(_ role: MenuItem.Role) -> (before: [MenuItem], after: [MenuItem]) {
        let window = app.activeWindow
        switch role {
        case .file:
            closeItem.isEnabled = window != nil && window?.canClose == true
            let hasTabs = window?.onCloseTab != nil && closeItem.isEnabled
            closeItem.shortcut = Shortcut("w", hasTabs ? [.command, .shift] : .command)
            return ([], hasTabs ? [closeTabItem, closeItem] : [closeItem])
        case .edit:
            for (command, title, item) in editItems {
                let target = target(of: command)
                (item.isEnabled, item.title) = (target != nil, target?.title(of: command) ?? title)
            }
            let items = editItems.map(\.2)
            return (Array(items[..<2]) + [.separator] + items[2...], [])
        case .view:
            fullscreenItem.title = window?.isFullscreen == true ? tr("Exit Full Screen") : tr("Enter Full Screen")
            fullscreenItem.isEnabled = window?.isResizable == true
            return ([], [fullscreenItem])
        case .window:
            let isDocument = window?.isDocument == true && window?.isFullscreen == false
            (minimizeItem.isEnabled, zoomItem.isEnabled) = (isDocument && window?.canMinimize == true, isDocument && window?.isResizable == true)
            let windows = app.windows.filter(\.isDocument).sorted { $0.number < $1.number }
            let list = windows.map { window in
                let item = window.menuItem
                (item.title, item.state) = (window.title, window.isMain ? .on : .off)
                return item
            }
            return ([minimizeItem, zoomItem, .separator, frontItem], list)
        case .app, .help: return ([], [])
        }
    }

    /// The menus in their usual order.
    private func menus() -> [MenuItem] {
        var out = app.mainMenu?.items.filter { $0.submenu != nil } ?? []
        func index(_ role: MenuItem.Role) -> Int? { out.firstIndex { $0.role == role } }
        if index(.file) == nil { out.insert(standardFile, at: 0) }
        if index(.edit) == nil { out.insert(standardEdit, at: index(.file)! + 1) }
        if index(.view) == nil { out.insert(standardView, at: index(.edit)! + 1) }
        if index(.window) == nil { out.insert(standardWindow, at: index(.help) ?? out.count) }
        return [appMenu] + out
    }

    /// Calls `visit` with every menu and the items it has now.
    private func refresh(_ menus: [MenuItem]) -> [MenuItem] {
        func copy(_ menu: Menu, _ depth: Int) -> Menu {
            menu.refresh()
            return Menu(menu.items.map { item in
                guard let submenu = item.submenu, depth < MenuDescription.depth else { return item }
                let out = MenuItem(item.title, symbol: item.symbol, submenu: copy(submenu, depth + 1))
                out.isEnabled = item.isEnabled
                return out
            })
        }
        return menus.map { title in
            let menu = copy(title.submenu!, 1)
            if let role = title.role {
                let (before, after) = standardItems(role)
                let parts = [before, menu.items, after].filter { !$0.isEmpty }
                menu.items = Array(parts.joined(separator: [.separator]))
            }
            return MenuItem(title.title, submenu: menu)
        }
    }

    // MARK: Use

    /// Runs the item with this shortcut.
    func perform(_ event: KeyEvent) -> Bool {
        guard event.modifiers != [], let item = Menu(refresh(menus())).item(for: event) else { return false }
        if let number = numbers[ObjectIdentifier(item)], known[number] === item { app.menuUsed(number) }
        item.action()
        return true
    }

    func exportIfChanged() { if needsExport { export(serial: 0) } }

    /// Describes the menus to the menu bar, as an answer to `serial` if not 0.
    func export(serial: UInt32) {
        needsExport = false
        (older, known) = (known, [:])
        var kept: [ObjectIdentifier: UInt32] = [:]
        let dock = app.dockMenu.map { refresh([MenuItem("", submenu: $0)]).first?.submenu?.items ?? [] } ?? []
        let description = MenuDescription(refresh(menus()), dock: dock) { [self] item in
            let id = ObjectIdentifier(item)
            let number = numbers[id].flatMap { older[$0] === item ? $0 : nil } ?? { lastNumber &+= 1; return lastNumber }()
            kept[id] = number
            known[number] = item
            return number
        }
        numbers = kept
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let data = try? encoder.encode(description), serial != 0 || data != lastExport else { return }
        lastExport = data
        let fd = cwl_shared_memory(data.count)
        guard fd >= 0 else { return }
        defer { close(fd) }
        let sent = data.withUnsafeBytes { pwrite(fd, $0.baseAddress, $0.count, 0) }
        if sent == data.count { app.sendMenu(fd, size: data.count, serial: serial) }
    }

    /// The user chose an item of the menu bar.
    func choose(_ number: UInt32) {
        guard let item = known[number] ?? older[number], item.canBeChosen else { return }
        item.action()
    }
}

/// The small window behind "About" in the app's menu.
enum AboutWindow {
    private weak static var open: Window?

    static func show() {
        if let open { return open.activate() }
        let app = Application.shared
        let name = Label(app.name, font: Font(size: 17, weight: 700), alignment: .center)
        name.isHeading = true
        var views: [View] = [name]
        if !app.version.isEmpty { views.append(Label(tr("Version \(app.version)"), font: Font(size: 12), isSecondary: true, alignment: .center)) }
        if !app.copyright.isEmpty { views.append(Label(app.copyright, font: Font(size: 11), isSecondary: true, alignment: .center, maxLines: 0)) }
        let stack = Stack(.vertical, spacing: 6, insets: Insets(24), alignment: .fill, views)
        let width = 280.0
        let size = Size(width, stack.naturalSize(forWidth: width).height.rounded(.up))
        let window = Window(title: tr("About \(app.name)"), size: size, minimumSize: size)
        stack.frame = Rect(size: size)
        window.content.addSubview(stack)
        open = window
    }
}

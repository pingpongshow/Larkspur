import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// The choices for the keyboard, until Larkspur has an app for all settings.
final class KeyboardSettingsWindow {
    private let store = KeyboardSettings.store, server: WindowServer
    private weak var window: Window?

    private var fields: [(KeyboardSettings.Action, ShortcutField)] = []
    private var edits: Switch?, swaps: Switch?
    private var roles: [(KeyboardSettings.Role, PopUpButton)] = []

    /// The app whose shortcuts are on show.
    private var shown = KeyboardSettings.App.all
    private var choices: [(id: String, name: String)] = []
    private var rules: [(from: String, to: String)] = []
    private var appButton: PopUpButton?, raw: Switch?, table: TableView?, removeButton: Button?, addButton: Button?
    private var from: ShortcutField?, to: ShortcutField?

    init(_ server: WindowServer) {
        self.server = server
        store.onChange = { [unowned self] in update() }
        store.onStored = { server.settingsChanged() }
    }

    func show() {
        if let window { return window.activate() }
        fields = []
        let width = 520.0, pages = [("Shortcuts", shortcuts()), ("Desktops", desktops()), ("Modifier Keys", modifierKeys()), ("App Shortcuts", appShortcuts())]
        let tabs = TabView(pages.map { (title: $0.0, view: $0.1) })
        let height = tabs.naturalSize(forWidth: width - 40).height.rounded(.up)
        let size = Size(width, height + 32)
        let window = Window(title: "Keyboard", size: size, minimumSize: size)
        tabs.frame = Rect(20, 16, width - 40, height)
        window.content.addSubview(tabs)
        self.window = window
        window.onClose = { [unowned self] in server.captureKeys(false) }
        update()
    }

    private static func label(_ text: String) -> Label { Label(text, font: Font(size: 13)) }
    private static func note(_ text: String) -> Label { Label(text, font: Font(size: 11), isSecondary: true, maxLines: 4) }
    private static func row(_ title: String, _ control: View) -> Stack {
        control.accessibilityLabel = title
        return Stack(.horizontal, spacing: 16, [label(title), Spacer(), control])
    }
    private static func page(_ views: [View]) -> Stack { Stack(.vertical, spacing: 12, insets: Insets(top: 18, left: 4, bottom: 4, right: 4), alignment: .fill, views) }
    private func recorder(_ onChange: @escaping (Shortcut?) -> Void) -> ShortcutField {
        let field = ShortcutField(nil, onChange: onChange)
        field.onRecord = { [unowned self] in server.captureKeys($0) }
        return field
    }

    // MARK: Pages

    private func fields(for actions: [KeyboardSettings.Action]) -> [View] {
        let new = actions.map { action in
            (action, recorder { [unowned self] new in
                // Switching lasts as long as a key is held.
                if action == .switchApps, let new, new.modifiers.subtracting(.shift).isEmpty { return update() }
                store.change { $0.set(new, for: action) }
            })
        }
        fields += new
        let restore = Button("Restore Defaults") { [unowned self] in
            store.change { now in for action in actions { now.set(action.usual, for: action) } }
        }
        return new.map { Self.row($0.0.title, $0.1) } + [Stack(.horizontal, spacing: 0, [Spacer(), restore])]
    }

    private func desktops() -> View {
        Self.page(fields(for: KeyboardSettings.Action.allCases.filter(\.isForDesktops)))
    }

    private func shortcuts() -> View {
        let edits = Switch { [unowned self] on in store.change { $0.controlEdits = on } }
        self.edits = edits
        return Self.page(fields(for: KeyboardSettings.Action.allCases.filter { !$0.isForDesktops }) + [
            Self.row("Control key works as on a Mac in Linux apps", edits),
            Self.note("Control-A and Control-E go to the start and end of a line, Control-K deletes the rest of it, and Control-click opens a menu. Terminals keep their own keys."),
        ])
    }

    private func modifierKeys() -> View {
        typealias Role = KeyboardSettings.Role
        roles = Role.keys.map { key in
            (key, PopUpButton(Role.allCases.map(\.title)) { [unowned self] i in store.change { $0.set(Role.allCases[i], for: key) } })
        }
        let swaps = Switch { [unowned self] on in
            store.change {
                $0.set(on ? .option : .command, for: .command)
                $0.set(on ? .command : .option, for: .option)
            }
        }
        self.swaps = swaps
        return Self.page([
            Self.note("On a keyboard made for Windows, ⌘ is the Windows key and ⌥ is Alt."),
        ] + roles.map { Self.row($0.0.title, $0.1) } + [
            Self.row("Swap Command and Option", swaps),
            Self.note("Puts Command next to the space bar on a keyboard made for Windows."),
        ])
    }

    private func appShortcuts() -> View {
        let app = PopUpButton([]) { [unowned self] i in
            shown = choices[i].id
            update()
        }
        let raw = Switch { [unowned self] on in
            store.change { [shown] in $0.change(shown) {
                // Some are known to need it, and have no style of their own.
                $0.style = on ? ($0.style == "mac" ? "" : "raw") : ($0.style == "raw" ? "" : "mac")
            } }
        }
        let table = TableView([
            TableColumn("When you press", width: 200) { [unowned self] in Shortcut.describe(rules[$0].from) },
            TableColumn("The app gets", isFlexible: true) { [unowned self] in Shortcut.describe(rules[$0].to) },
        ])
        table.emptyMessage = "No shortcuts of your own"
        table.accessibilityLabel = "Shortcuts"
        let from = recorder { [unowned self] _ in updateButtons() }, to = recorder { [unowned self] _ in updateButtons() }
        (from.placeholder, to.placeholder) = ("Press", "Gets")
        (from.accessibilityLabel, to.accessibilityLabel) = ("Shortcut to press", "Shortcut the app gets")
        to.allowsPlainKeys = true
        let add = Button("Add") { [unowned self] in
            guard let press = self.from?.shortcut?.text, let get = self.to?.shortcut?.text else { return }
            store.change { [shown] in $0.change(shown) { $0.keys[press] = get } }
            self.from?.set(nil)
            self.to?.set(nil)
            updateButtons()
        }
        let remove = Button("Remove") { [unowned self] in
            let gone = table.selectedRows.map { rules[$0].from }
            store.change { [shown] in $0.change(shown) { app in for key in gone { app.keys[key] = nil } } }
        }
        table.onSelect = { [unowned self] _ in updateButtons() }
        (appButton, self.raw, self.table, self.from, self.to, addButton, removeButton) = (app, raw, table, from, to, add, remove)
        let page = Self.page([
            Self.row("App", app),
            Self.row("Send keys unchanged", raw),
            table,
            Stack(.horizontal, spacing: 8, [from, Self.label("→"), to, add, Spacer(), remove]),
        ])
        return page.stretching(table)
    }

    // MARK: Keeping it current

    private func entry(_ app: RunningApp) -> String { DesktopEntry.find(app.id)?.id ?? app.id }

    private func updateChoices() {
        let now = store.settings
        var ids = now.apps.map(\.id)
        for app in server.apps where app.kind != .native && !app.isShell { ids.append(entry(app)) }
        if shown != KeyboardSettings.App.all { ids.append(shown) }
        var seen: Set<String> = [KeyboardSettings.App.all, ""]
        choices = ids.filter { seen.insert($0).inserted }.map { (id: $0, name: DesktopEntry.find($0)?.name ?? $0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        choices.insert((KeyboardSettings.App.all, "All Linux Apps"), at: 0)
    }

    private func updateButtons() {
        addButton?.isEnabled = from?.shortcut != nil && to?.shortcut != nil
        removeButton?.isEnabled = table?.selectedRows.isEmpty == false
    }

    /// Also when apps come and go.
    func update() {
        guard window != nil else { return }
        let now = store.settings
        for (action, field) in fields { field.set(now.shortcut(for: action)) }
        edits?.isOn = now.controlEdits
        for (key, button) in roles { button.selected = KeyboardSettings.Role.allCases.firstIndex(of: now.role(of: key)) ?? 0 }
        swaps?.isOn = now.hasSwappedCommand
        updateChoices()
        if appButton?.choices != choices.map(\.name) { appButton?.choices = choices.map(\.name) }
        appButton?.selected = choices.firstIndex { $0.id == shown } ?? 0
        let app = now.app(shown)
        let isKnownRaw = server.apps.contains { $0.kind == .raw && entry($0) == shown }
        raw?.isOn = app.style == "raw" || app.style.isEmpty && isKnownRaw
        raw?.isEnabled = shown != KeyboardSettings.App.all
        let new = app.keys.sorted { $0.key < $1.key }.map { (from: $0.key, to: $0.value) }
        if !new.elementsEqual(rules, by: ==) {
            rules = new
            table?.selectedRows = []
            table?.rowCount = rules.count
            table?.reload()
        }
        updateButtons()
    }
}

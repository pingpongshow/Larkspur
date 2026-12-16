import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

final class KeyboardPage: Page {
    private let store = KeyboardSettings.store

    private lazy var delay = Slider(1000 - Double(store.settings.repeatDelay), in: 0...850, step: 50) { [unowned self] v in store.change { $0.repeatDelay = 1000 - Int(v) } }
    private lazy var rate = Slider(Double(store.settings.repeatRate), in: 5...70, step: 5) { [unowned self] v in store.change { $0.repeatRate = Int(v) } }
    private var layouts: Card!, shownLayouts: [String]?

    private var fields: [(KeyboardSettings.Action, ShortcutField)] = []
    private lazy var edits = Switch { [unowned self] on in store.change { $0.controlEdits = on } }
    private lazy var swaps = Switch { [unowned self] on in
        store.change {
            $0.set(on ? .option : .command, for: .command)
            $0.set(on ? .command : .option, for: .option)
        }
    }
    private var roles: [(KeyboardSettings.Role, PopUpButton)] = []

    /// The app whose shortcuts are on show.
    private var shown = KeyboardSettings.App.all
    private var choices: [(id: String, name: String)] = []
    private var rules: [(from: String, to: String)] = []
    private static let styles = ["", "raw", "translated"]
    private var table: TableView!, removeButton: Button!, addButton: Button!, from: ShortcutField!, to: ShortcutField!
    private lazy var appButton = PopUpButton([]) { [unowned self] i in shown = choices[i].id; refresh() }
    private lazy var style = PopUpButton([tr("Automatic"), tr("Always"), tr("Never")]) { [unowned self] i in store.change { [shown] in $0.change(shown) { $0.style = Self.styles[i] } } }
    private lazy var styleRow = Row(tr("Send keys unchanged"), style)

    override func build() {
        sections([(tr("Typing"), typing), (tr("Shortcuts"), shortcuts), (tr("Modifier Keys"), modifierKeys), (tr("Linux Apps"), appShortcuts)])
    }

    // MARK: Typing

    private func typing() {
        add(tr("Repeating Keys"), [
            Row(tr("Delay until a key repeats"), share: 0.6, ends(delay, tr("Long"), tr("Short"))),
            Row(tr("Speed"), share: 0.6, ends(rate, tr("Slow"), tr("Fast"))),
            Row(tr("Try it here"), share: 0.6, TextField(placeholder: tr("Hold a key"))),
        ])
        layouts = add(tr("Layouts"), [], note: tr("With more than one, the menu bar shows which is in use. Up to four can be used at a time."))
    }
    private func showLayouts(_ ids: [String]) {
        guard ids != shownLayouts else { return }
        shownLayouts = ids
        let usual = KeyboardLayouts.usual
        func set(_ new: [String]) { store.change { $0.layouts = new == usual ? [] : new } }
        let rows = ids.enumerated().map { i, id -> View in
            let layout = KeyboardLayout.find(id)
            let more = MoreButton(tr("Options for \(layout.title)")) {
                Menu([
                    MenuItem(tr("Move Up"), isEnabled: i > 0) { var new = ids; new.swapAt(i, i - 1); set(new) },
                    MenuItem(tr("Move Down"), isEnabled: i < ids.count - 1) { var new = ids; new.swapAt(i, i + 1); set(new) },
                    .separator,
                    MenuItem(tr("Remove"), isEnabled: ids.count > 1) { set(ids.filter { $0 != id }) },
                ])
            }
            return Row(layout.title, more)
        }
        let add = Button(tr("Add…")) { [unowned self] in
            let rest = KeyboardLayout.all.filter { !ids.contains($0.id) }
            Chooser(tr("Add a Layout"), list: tr("Layouts"), choices: rest.map { ($0.title, $0.id) }, confirm: tr("Add")) { set(ids + [rest[$0].id]) }.show(on: owner.window)
        }
        add.isEnabled = ids.count < 4
        layouts.show(rows + [Inset(Stack(.horizontal, [Spacer(), add]), Insets(top: 8, left: 12, bottom: 8, right: 12))])
    }

    // MARK: Shortcuts

    private func shortcuts() {
        func group(_ title: String, _ actions: [KeyboardSettings.Action]) {
            let new = actions.map { action in
                (action, ShortcutField(nil) { [unowned self] new in
                    // Switching lasts as long as a key is held.
                    if action == .switchApps, let new, new.modifiers.subtracting(.shift).isEmpty { return refresh() }
                    store.change { $0.set(new, for: action) }
                })
            }
            fields += new
            let restore = Button(tr("Restore Defaults")) { [unowned self] in store.change { now in for action in actions { now.set(action.usual, for: action) } } }
            add(title, new.map { Row($0.0.title, $0.1) } + [Inset(Stack(.horizontal, [Spacer(), restore]), Insets(top: 8, left: 12, bottom: 8, right: 12))])
        }
        group(tr("System"), KeyboardSettings.Action.allCases.filter { !$0.isForDesktops && !$0.isForPictures })
        group(tr("Windows and Desktops"), KeyboardSettings.Action.allCases.filter(\.isForDesktops))
        group(tr("Screenshots"), KeyboardSettings.Action.allCases.filter(\.isForPictures))
    }

    private func modifierKeys() {
        typealias Role = KeyboardSettings.Role
        roles = Role.keys.map { key in
            (key, PopUpButton(Role.allCases.map(\.title)) { [unowned self] i in store.change { $0.set(Role.allCases[i], for: key) } })
        }
        add(tr("What They Do"), roles.map { Row($0.0.title, $0.1) })
        add(nil, [Row(tr("Swap Command and Option"), note: tr("Puts Command next to the space bar on a keyboard made for Windows, where ⌘ is the Windows key and ⌥ is Alt."), swaps)])
    }

    private func appShortcuts() {
        add(nil, [Row(tr("Control key edits text"), note: tr("Control-A and Control-E go to the start and end of a line, Control-K deletes the rest of it, and Control-click opens a menu. Terminals keep their own keys."), edits)])
        table = TableView([
            TableColumn(tr("When you press"), width: 200) { [unowned self] in Shortcut.describe(rules[$0].from) },
            TableColumn(tr("The app gets"), isFlexible: true) { [unowned self] in Shortcut.describe(rules[$0].to) },
        ])
        table.emptyMessage = tr("No shortcuts of your own")
        table.accessibilityLabel = tr("Shortcuts")
        from = ShortcutField(nil) { [unowned self] _ in updateButtons() }
        to = ShortcutField(nil) { [unowned self] _ in updateButtons() }
        (from.placeholder, to.placeholder) = (tr("Press"), tr("Gets"))
        (from.accessibilityLabel, to.accessibilityLabel) = (tr("Shortcut to press"), tr("Shortcut the app gets"))
        to.allowsPlainKeys = true
        addButton = Button(tr("Add")) { [unowned self] in
            guard let press = from.shortcut?.text, let get = to.shortcut?.text else { return }
            store.change { [shown] in $0.change(shown) { $0.keys[press] = get } }
            from.set(nil)
            to.set(nil)
            updateButtons()
        }
        removeButton = Button(tr("Remove")) { [unowned self] in
            let gone = table.selectedRows.map { rules[$0].from }
            store.change { [shown] in $0.change(shown) { app in for key in gone { app.keys[key] = nil } } }
        }
        table.onSelect = { [unowned self] _ in updateButtons() }
        let arrow = Label("→", font: Font(size: 13))
        arrow.isAccessibilityHidden = true
        add(tr("Shortcuts of Apps"), [
            Row(tr("App"), appButton), styleRow, Inset(Tall(table, 170)),
            Inset(Stack(.horizontal, spacing: 8, [from, arrow, to, addButton, Spacer(), removeButton])),
        ], note: tr("Larkspur translates ⌘ shortcuts for apps made for Linux. Some, such as remote desktops, need the keys as they are."))
    }

    // MARK: Keeping it current

    private func updateChoices() {
        let now = store.settings
        // Ours know ⌘ themselves.
        var ids = now.apps.map(\.id) + FileApps.all().map(\.id).filter { !$0.hasPrefix("org.larkspur.") }
        if shown != KeyboardSettings.App.all { ids.append(shown) }
        var seen: Set<String> = [KeyboardSettings.App.all, ""]
        choices = ids.filter { seen.insert($0).inserted }.map { (id: $0, name: DesktopEntry.find($0)?.name ?? $0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        choices.insert((KeyboardSettings.App.all, tr("All Linux Apps")), at: 0)
    }
    private func updateButtons() {
        addButton.isEnabled = from.shortcut != nil && to.shortcut != nil
        removeButton.isEnabled = !table.selectedRows.isEmpty
    }

    override func refresh() {
        let now = store.settings
        delay.set(1000 - Double(now.repeatDelay))
        rate.set(Double(now.repeatRate))
        showLayouts(now.layouts.isEmpty ? KeyboardLayouts.usual : now.layouts)
        for (action, field) in fields { field.set(now.shortcut(for: action)) }
        edits.isOn = now.controlEdits
        for (key, button) in roles { button.selected = KeyboardSettings.Role.allCases.firstIndex(of: now.role(of: key)) ?? 0 }
        swaps.isOn = now.hasSwappedCommand
        updateChoices()
        if appButton.choices != choices.map(\.name) { appButton.choices = choices.map(\.name) }
        appButton.selected = choices.firstIndex { $0.id == shown } ?? 0
        let app = now.app(shown)
        style.selected = Self.styles.firstIndex(of: app.style) ?? 0
        styleRow.isHidden = shown == KeyboardSettings.App.all
        let new = app.keys.sorted { $0.key < $1.key }.map { (from: $0.key, to: $0.value) }
        if !new.elementsEqual(rules, by: ==) {
            rules = new
            table.selectedRows = []
            table.rowCount = rules.count
            table.reload()
        }
        updateButtons()
    }
}

/// All layouts there are, with a field to find one.

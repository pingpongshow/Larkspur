import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

enum MainMenu {
    private static var window: EditorWindow? { EditorWindow.front }
    private static let shift: Modifiers = [.command, .shift], option: Modifiers = [.command, .option]

    private static func item(_ title: String, _ shortcut: Shortcut? = nil, if enabled: @escaping () -> Bool = { window != nil }, _ action: @escaping () -> Void) -> MenuItem {
        let item = MenuItem(title, shortcut: shortcut, action: action)
        item.update = { $0.isEnabled = enabled() }
        return item
    }
    private static func toggle(_ title: String, _ shortcut: Shortcut? = nil, _ setting: WritableKeyPath<EditorSettings, Bool>) -> MenuItem {
        let item = MenuItem(title, shortcut: shortcut) { EditorSettings.change { $0[keyPath: setting].toggle() } }
        item.update = { $0.state = EditorSettings.now[keyPath: setting] ? .on : .off }
        return item
    }
    /// A submenu that is made when it opens.
    private static func list(_ title: String, _ items: @escaping () -> [MenuItem]) -> MenuItem {
        let menu = Menu()
        menu.willOpen = { $0.items = items() }
        let item = MenuItem(title, submenu: menu)
        item.update = { $0.isEnabled = !items().isEmpty }
        return item
    }

    static func make() -> Menu {
        let always = { true }, hasFile = { window?.document.path != nil }, tabs = { (window?.tabs.count ?? 0) > 1 }, hasSelection = { window?.document.view.selectedRange.isEmpty == false }
        let file = MenuItem.file([
            item(tr("New"), Shortcut("n"), if: always) { EditorWindow.new() },
            item(tr("New Tab"), Shortcut("t"), if: always) { EditorWindow.new(inTab: true) },
            item(tr("Open…"), Shortcut("o"), if: always) { EditorWindow.askToOpen() },
            list(tr("Open Recent")) {
                let recent = EditorSettings.now.recent.filter { FileManager.default.fileExists(atPath: $0) }
                return recent.isEmpty ? [] : recent.map { path in MenuItem((path as NSString).lastPathComponent) { EditorWindow.open([path]) } }
                    + [.separator, MenuItem(tr("Clear Menu")) { EditorSettings.change { $0.recent = [] } }]
            },
            .separator,
            item(tr("Save"), Shortcut("s")) { if let window { window.save(window.document) } },
            item(tr("Duplicate"), Shortcut("s", shift)) { window?.duplicate() },
            item(tr("Rename…"), if: hasFile) { window?.rename() },
            item(tr("Move To…"), if: hasFile) { window?.moveTo() },
            item(tr("Save As…"), Shortcut("s", [.command, .option, .shift])) { if let window { window.saveAs(window.document) } },
            item(tr("Revert to Saved"), if: { hasFile() && window?.document.isEdited == true }) { window?.revert() },
            .separator,
            item(tr("Show in Home"), Shortcut("r", shift), if: hasFile) { if let path = window?.document.path { FilesApp.show([path]) } },
            .separator,
            item(tr("Export as PDF…")) { window?.exportPDF() },
            item(tr("Print…"), Shortcut("p")) { window?.print() },
        ])
        let edit = MenuItem.edit([
            .separator,
            MenuItem(tr("Find"), submenu: Menu([
                item(tr("Find…"), Shortcut("f")) { window?.beginFinding() },
                item(tr("Find and Replace…"), Shortcut("f", option)) { window?.beginFinding(replaces: true) },
                item(tr("Find Next"), Shortcut("g")) { window?.findNext(up: false) },
                item(tr("Find Previous"), Shortcut("g", shift)) { window?.findNext(up: true) },
                item(tr("Use Selection for Find"), Shortcut("e"), if: hasSelection) { window?.findSelection() },
            ])),
            item(tr("Go to Line…"), Shortcut("l")) { window?.goToLine() },
            MenuItem(tr("Transformations"), submenu: Menu([
                item(tr("Make Upper Case")) { window?.transform { $0.uppercased() } },
                item(tr("Make Lower Case")) { window?.transform { $0.lowercased() } },
                item(tr("Capitalize")) { window?.transform { $0.capitalized } },
            ])),
        ])
        let format = MenuItem(tr("Format"), submenu: Menu([
            item(tr("Shift Right"), Shortcut("]")) { window?.document.view.shiftLines(right: true) },
            item(tr("Shift Left"), Shortcut("[")) { window?.document.view.shiftLines(right: false) },
            .separator,
            list(tr("Indentation")) { window?.tabItems ?? [] },
            list(tr("Line Endings")) { window?.endingItems ?? [] },
            list(tr("Text Encoding")) { window?.encodingItems ?? [] },
        ]))
        func size(_ title: String, _ key: Character, _ new: @escaping (Double) -> Double) -> MenuItem {
            func next() -> Double { max(EditorSettings.sizes.lowerBound, min(EditorSettings.sizes.upperBound, new(EditorSettings.now.size))) }
            return item(title, Shortcut(key), if: { next() != EditorSettings.now.size }) { EditorSettings.change { $0.size = next() } }
        }
        let view = MenuItem.view([
            size(tr("Bigger"), "=") { $0 + 1 }, size(tr("Smaller"), "-") { $0 - 1 }, size(tr("Default Font Size"), "0") { _ in EditorSettings().size }, .separator,
            toggle(tr("Wrap Lines"), Shortcut("w", option), \.wraps), toggle(tr("Show Line Numbers"), Shortcut("l", shift), \.showsNumbers), toggle(tr("Show Status Bar"), Shortcut("/"), \.showsStatus),
        ])
        let windows = MenuItem.window([
            item(tr("Show Next Tab"), Shortcut(.tab, .control), if: tabs) { window?.step(1) },
            item(tr("Show Previous Tab"), Shortcut(.tab, [.control, .shift]), if: tabs) { window?.step(-1) },
            item(tr("Move Tab to New Window"), if: tabs) { if let window { window.moveToWindow(window.current) } },
        ])
        return Menu([file, edit, format, view, windows])
    }
}

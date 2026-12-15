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
            item("New", Shortcut("n"), if: always) { EditorWindow.new() },
            item("New Tab", Shortcut("t"), if: always) { EditorWindow.new(inTab: true) },
            item("Open…", Shortcut("o"), if: always) { EditorWindow.askToOpen() },
            list("Open Recent") {
                let recent = EditorSettings.now.recent.filter { FileManager.default.fileExists(atPath: $0) }
                return recent.isEmpty ? [] : recent.map { path in MenuItem((path as NSString).lastPathComponent) { EditorWindow.open([path]) } }
                    + [.separator, MenuItem("Clear Menu") { EditorSettings.change { $0.recent = [] } }]
            },
            .separator,
            item("Save", Shortcut("s")) { if let window { window.save(window.document) } },
            item("Save As…", Shortcut("s", shift)) { if let window { window.saveAs(window.document) } },
            item("Revert to Saved", if: { hasFile() && window?.document.isEdited == true }) { window?.revert() },
            .separator,
            item("Show in Files", Shortcut("r", shift), if: hasFile) { if let path = window?.document.path { FilesApp.show([path]) } },
            .separator,
            item("Export as PDF…") { window?.exportPDF() },
            item("Print…", Shortcut("p")) { window?.print() },
        ])
        let edit = MenuItem.edit([
            .separator,
            MenuItem("Find", submenu: Menu([
                item("Find…", Shortcut("f")) { window?.beginFinding() },
                item("Find and Replace…", Shortcut("f", option)) { window?.beginFinding(replaces: true) },
                item("Find Next", Shortcut("g")) { window?.findNext(up: false) },
                item("Find Previous", Shortcut("g", shift)) { window?.findNext(up: true) },
                item("Use Selection for Find", Shortcut("e"), if: hasSelection) { window?.findSelection() },
            ])),
            item("Go to Line…", Shortcut("l")) { window?.goToLine() },
            MenuItem("Transformations", submenu: Menu([
                item("Make Upper Case") { window?.transform { $0.uppercased() } },
                item("Make Lower Case") { window?.transform { $0.lowercased() } },
                item("Capitalize") { window?.transform { $0.capitalized } },
            ])),
        ])
        let format = MenuItem("Format", submenu: Menu([
            item("Shift Right", Shortcut("]")) { window?.document.view.shiftLines(right: true) },
            item("Shift Left", Shortcut("[")) { window?.document.view.shiftLines(right: false) },
            .separator,
            list("Indentation") { window?.tabItems ?? [] },
            list("Line Endings") { window?.endingItems ?? [] },
            list("Text Encoding") { window?.encodingItems ?? [] },
        ]))
        func size(_ title: String, _ key: Character, _ new: @escaping (Double) -> Double) -> MenuItem {
            func next() -> Double { max(EditorSettings.sizes.lowerBound, min(EditorSettings.sizes.upperBound, new(EditorSettings.now.size))) }
            return item(title, Shortcut(key), if: { next() != EditorSettings.now.size }) { EditorSettings.change { $0.size = next() } }
        }
        let view = MenuItem.view([
            size("Bigger", "=") { $0 + 1 }, size("Smaller", "-") { $0 - 1 }, size("Default Font Size", "0") { _ in EditorSettings().size }, .separator,
            toggle("Wrap Lines", Shortcut("w", option), \.wraps), toggle("Show Line Numbers", Shortcut("l", shift), \.showsNumbers), toggle("Show Status Bar", Shortcut("/"), \.showsStatus),
        ])
        let windows = MenuItem.window([
            item("Show Next Tab", Shortcut(.tab, .control), if: tabs) { window?.step(1) },
            item("Show Previous Tab", Shortcut(.tab, [.control, .shift]), if: tabs) { window?.step(-1) },
            item("Move Tab to New Window", if: tabs) { if let window { window.moveToWindow(window.current) } },
        ])
        return Menu([file, edit, format, view, windows])
    }
}

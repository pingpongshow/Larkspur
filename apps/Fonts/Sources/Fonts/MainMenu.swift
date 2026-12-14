import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

enum MainMenu {
    private static let file = MenuItem.file([]), edit = MenuItem.edit([]), view = MenuItem.view([])
    static func refresh() {
        let window = FontsWindow.current, family = window?.detail?.family
        file.submenu!.items = [MenuItem("Add Fonts…", shortcut: Shortcut("o")) { FontsWindow.show(); FontsWindow.add() }, MenuItem("Show in Files", shortcut: Shortcut("r"), isEnabled: family != nil) { if let family { FilesApp.show([family.main.path]) } }, .separator,
                               MenuItem(family?.isOff == true ? "Turn On" : "Turn Off", isEnabled: family.map { !$0.isNeeded } ?? false) { if let family { window?.toggle(family) } },
                               MenuItem("Remove…", isEnabled: family?.isOwn == true) { if let family { window?.remove(family) } }]
        edit.submenu!.items = [MenuItem("Find Font", shortcut: Shortcut("f")) { FontsWindow.show(); FontsWindow.current?.find() }]
        view.submenu!.items = [MenuItem("All Fonts", shortcut: Shortcut("[")) { FontsWindow.current?.close() }]
    }
    static func make() -> Menu {
        refresh()
        return Menu([file, edit, view, .window([MenuItem("Fonts", shortcut: Shortcut("0")) { FontsWindow.show() }])])
    }
}

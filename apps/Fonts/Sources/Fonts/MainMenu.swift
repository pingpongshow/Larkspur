import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

enum MainMenu {
    private static let file = MenuItem.file([]), edit = MenuItem.edit([]), view = MenuItem.view([])
    static func refresh() {
        let window = FontsWindow.current, family = window?.detail?.family
        let collection = window?.collectionID
        file.submenu!.items = [MenuItem(tr("New Collection…"), shortcut: Shortcut("n")) { FontsWindow.show(); FontsWindow.current?.newCollection() },
                               MenuItem(tr("Rename Collection…"), isEnabled: collection != nil) { window?.renameCollection() },
                               MenuItem(tr("Delete Collection"), isEnabled: collection != nil) { window?.deleteCollection() }, .separator,
                               MenuItem(tr("Add Fonts…"), shortcut: Shortcut("o")) { FontsWindow.show(); FontsWindow.add() }, MenuItem(tr("Show in Home"), shortcut: Shortcut("r"), isEnabled: family != nil) { if let family { FilesApp.show([family.main.path]) } }, .separator,
                               MenuItem(family?.isOff == true ? tr("Turn On") : tr("Turn Off"), isEnabled: family.map { !$0.isNeeded } ?? false) { if let family { window?.toggle(family) } },
                               MenuItem(tr("Remove…"), isEnabled: family?.isOwn == true) { if let family { window?.remove(family) } }, .separator,
                               MenuItem(tr("Export as PDF…"), isEnabled: family != nil) { if let window, let family { PrintDialog.saveAsPDF(samples(family), on: window.window) } },
                               MenuItem(tr("Print…"), shortcut: Shortcut("p"), isEnabled: family != nil) { if let window, let family { PrintDialog.show(samples(family), on: window.window) } }]
        edit.submenu!.items = [MenuItem(tr("Find Font"), shortcut: Shortcut("f")) { FontsWindow.show(); FontsWindow.current?.find() }]
        view.submenu!.items = [MenuItem(tr("All Fonts"), shortcut: Shortcut("[")) { FontsWindow.current?.close() }]
    }
    /// Each style of a typeface with the sample text, in several sizes.
    static func samples(_ family: Family) -> PrintPages {
        let pages = PrintPages(title: family.name), sample = FontsSettings.store.settings.sample
        let text = sample.trimmingCharacters(in: .whitespaces).isEmpty ? tr("The quick brown fox jumps over the lazy dog", context: "sample") + ". 0123456789" : sample
        pages.heading(family.name, size: 20)
        let faces = family.faces.sorted { ($0.isSlanted ? 1 : 0, $0.weight) < ($1.isSlanted ? 1 : 0, $1.weight) }
        for face in faces {
            guard let file = FontFile(face.path, index: face.index) else { continue }
            pages.space(8)
            pages.text(face.style, font: Font(size: 9, weight: 600), color: Color(hex: 0x555A62))
            for size in [12.0, 18, 28] { pages.text(text, font: Font(file, size: size)) }
        }
        return pages
    }
    static func make() -> Menu {
        refresh()
        return Menu([file, edit, view, .window([MenuItem(tr("Fonts"), shortcut: Shortcut("0")) { FontsWindow.show() }])])
    }
}

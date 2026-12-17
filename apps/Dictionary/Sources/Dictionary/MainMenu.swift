import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

enum MainMenu {
    private static let file = MenuItem.file([]), edit = MenuItem.edit([]), view = MenuItem.view([]), go = MenuItem(tr("Go"), submenu: Menu([]))
    static func refresh() {
        let window = DictionaryWindow.current, settings = DictionarySettings.store.settings
        let pages = window?.printPages
        file.submenu!.items = [MenuItem(tr("Add Dictionary…")) { add() }, MenuItem(tr("Show Dictionaries in Home")) { try? FileManager.default.createDirectory(atPath: DictionaryFile.folder, withIntermediateDirectories: true); Launcher.openFiles([DictionaryFile.folder]) }, .separator,
                               MenuItem(tr("Export as PDF…"), isEnabled: pages != nil) { if let window, let pages = window.printPages { PrintDialog.saveAsPDF(pages, on: window.window) } },
                               MenuItem(tr("Print…"), shortcut: Shortcut("p"), isEnabled: pages != nil) { if let window, let pages = window.printPages { PrintDialog.show(pages, on: window.window) } }]
        edit.submenu!.items = [MenuItem(tr("Find Word"), shortcut: Shortcut("f")) { DictionaryWindow.show(); DictionaryWindow.current?.edit() }]
        func source(_ title: String, _ i: Int, _ source: DictionaryWindow.Source) -> MenuItem {
            MenuItem(title, shortcut: Shortcut(Character("\(i)")), state: window?.source == source ? .on : .off) { DictionaryWindow.show(); DictionaryWindow.current?.look(up: DictionaryWindow.current?.word ?? "", in: source) }
        }
        view.submenu!.items = [source(tr("All", context: "sources"), 1, .all), source(tr("Dictionary"), 2, .meanings), source(tr("Thesaurus"), 3, .thesaurus)] + (window?.files.prefix(3).enumerated().map { source($1.name, $0 + 4, .file($1.id)) } ?? [])
            + [.separator, MenuItem(tr("Bigger Text"), shortcut: Shortcut("="), isEnabled: settings.size < DictionarySettings.sizes.upperBound) { DictionaryWindow.current?.changeSize(1) },
               MenuItem(tr("Smaller Text"), shortcut: Shortcut("-"), isEnabled: settings.size > DictionarySettings.sizes.lowerBound) { DictionaryWindow.current?.changeSize(-1) },
               MenuItem(tr("Standard Size")) { DictionaryWindow.current?.changeSize(nil) }]
        go.submenu!.items = [MenuItem(tr("Back"), shortcut: Shortcut("["), isEnabled: window?.canGoBack == true) { DictionaryWindow.current?.go(-1) }, MenuItem(tr("Forward"), shortcut: Shortcut("]"), isEnabled: window?.canGoForward == true) { DictionaryWindow.current?.go(1) },
                             .separator, MenuItem(tr("Clear Recent Words"), isEnabled: !settings.recent.isEmpty) { DictionaryWindow.current?.forget(); refresh() }]
    }
    static func make() -> Menu {
        refresh()
        return Menu([file, edit, view, go, .window([MenuItem(tr("Dictionary"), shortcut: Shortcut("0")) { DictionaryWindow.show() }])])
    }
    /// Both files of a dictionary of dictd, whichever of them was chosen.
    private static func add() {
        FileDialog.open(tr("Add Dictionary"), kinds: tr("Dictionaries"), endings: ["index", "dz", "dict"], several: false, on: DictionaryWindow.current?.window) { paths in
            guard let path = paths.first else { return }
            if let problem = install(path) { Alert(tr("The dictionary can’t be added."), message: problem, style: .warning).show(on: DictionaryWindow.current?.window) } else { DictionaryWindow.reopen() }
        }
    }
    static func install(_ path: String, into folder: String = DictionaryFile.folder) -> String? {
        let files = FileManager.default, base = [".index", ".dict.dz", ".dict"].first { path.hasSuffix($0) }.map { String(path.dropLast($0.count)) } ?? path, name = (base as NSString).lastPathComponent
        let text = [".dict.dz", ".dict"].first { files.fileExists(atPath: base + $0) }
        guard let text, files.fileExists(atPath: base + ".index") else { return tr("A dictionary has two files that belong together, “\(name).index” and “\(name).dict.dz”. Put both in one folder first.") }
        do {
            try files.createDirectory(atPath: folder, withIntermediateDirectories: true)
            for ending in [text, ".index"] where base + ending != folder + "/" + name + ending {
                try? files.removeItem(atPath: folder + "/" + name + ending)
                try files.copyItem(atPath: base + ending, toPath: folder + "/" + name + ending)
            }
        } catch { return error.localizedDescription }
        return nil
    }
}

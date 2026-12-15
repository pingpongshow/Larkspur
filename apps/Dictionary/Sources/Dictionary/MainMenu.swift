import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

enum MainMenu {
    private static let file = MenuItem.file([]), edit = MenuItem.edit([]), view = MenuItem.view([]), go = MenuItem("Go", submenu: Menu([]))
    static func refresh() {
        let window = DictionaryWindow.current, settings = DictionarySettings.store.settings
        let pages = window?.printPages
        file.submenu!.items = [MenuItem("Add Dictionary…") { add() }, MenuItem("Show Dictionaries in Files") { try? FileManager.default.createDirectory(atPath: DictionaryFile.folder, withIntermediateDirectories: true); Launcher.openFiles([DictionaryFile.folder]) }, .separator,
                               MenuItem("Export as PDF…", isEnabled: pages != nil) { if let window, let pages = window.printPages { PrintDialog.saveAsPDF(pages, on: window.window) } },
                               MenuItem("Print…", shortcut: Shortcut("p"), isEnabled: pages != nil) { if let window, let pages = window.printPages { PrintDialog.show(pages, on: window.window) } }]
        edit.submenu!.items = [MenuItem("Find Word", shortcut: Shortcut("f")) { DictionaryWindow.show(); DictionaryWindow.current?.edit() }]
        func source(_ title: String, _ i: Int, _ source: DictionaryWindow.Source) -> MenuItem {
            MenuItem(title, shortcut: Shortcut(Character("\(i)")), state: window?.source == source ? .on : .off) { DictionaryWindow.show(); DictionaryWindow.current?.look(up: DictionaryWindow.current?.word ?? "", in: source) }
        }
        view.submenu!.items = [source("Dictionary", 1, .meanings), source("Thesaurus", 2, .thesaurus)] + (window?.files.prefix(3).enumerated().map { source($1.name, $0 + 3, .file($1.id)) } ?? [])
            + [.separator, MenuItem("Bigger Text", shortcut: Shortcut("="), isEnabled: settings.size < DictionarySettings.sizes.upperBound) { DictionaryWindow.current?.changeSize(1) },
               MenuItem("Smaller Text", shortcut: Shortcut("-"), isEnabled: settings.size > DictionarySettings.sizes.lowerBound) { DictionaryWindow.current?.changeSize(-1) },
               MenuItem("Standard Size") { DictionaryWindow.current?.changeSize(nil) }]
        go.submenu!.items = [MenuItem("Back", shortcut: Shortcut("["), isEnabled: window?.canGoBack == true) { DictionaryWindow.current?.go(-1) }, MenuItem("Forward", shortcut: Shortcut("]"), isEnabled: window?.canGoForward == true) { DictionaryWindow.current?.go(1) },
                             .separator, MenuItem("Clear Recent Words", isEnabled: !settings.recent.isEmpty) { DictionaryWindow.current?.forget(); refresh() }]
    }
    static func make() -> Menu {
        refresh()
        return Menu([file, edit, view, go, .window([MenuItem("Dictionary", shortcut: Shortcut("0")) { DictionaryWindow.show() }])])
    }
    /// Both files of a dictionary of dictd, whichever of them was chosen.
    private static func add() {
        FileDialog.open("Add Dictionary", kinds: "Dictionaries", endings: ["index", "dz", "dict"], several: false, on: DictionaryWindow.current?.window) { paths in
            guard let path = paths.first else { return }
            if let problem = install(path) { Alert("The dictionary can’t be added.", message: problem, style: .warning).show(on: DictionaryWindow.current?.window) } else { DictionaryWindow.reopen() }
        }
    }
    static func install(_ path: String, into folder: String = DictionaryFile.folder) -> String? {
        let files = FileManager.default, base = [".index", ".dict.dz", ".dict"].first { path.hasSuffix($0) }.map { String(path.dropLast($0.count)) } ?? path, name = (base as NSString).lastPathComponent
        let text = [".dict.dz", ".dict"].first { files.fileExists(atPath: base + $0) }
        guard let text, files.fileExists(atPath: base + ".index") else { return "A dictionary has two files that belong together, “\(name).index” and “\(name).dict.dz”. Put both in one folder first." }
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

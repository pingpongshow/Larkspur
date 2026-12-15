import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem
import LarkspurWeb

enum MainMenu {
    static func make() -> Menu {
        /// Filled anew whenever it opens, as what can be done changes.
        /// Its items must not keep a closed page, which would go on playing until the next time.
        func menu(_ item: MenuItem, _ fill: @escaping () -> [MenuItem]) -> MenuItem { item.submenu!.willOpen = { $0.items = fill() }; return item }
        func fillFile() -> [MenuItem] {
            weak let w = BrowserWindow.front
            let isPage = w.map { !$0.tab.isEmpty } ?? false
            return [
                MenuItem("New Window", shortcut: Shortcut("n")) { BrowserWindow.open() },
                MenuItem("New Private Window", shortcut: Shortcut("n", [.command, .shift])) { BrowserWindow.open(isPrivate: true) },
                MenuItem("New Tab", shortcut: Shortcut("t")) { if let w { w.showOverview(false); w.add() } else { BrowserWindow.open() } },
                MenuItem("Open Address…", shortcut: Shortcut("l")) { (w ?? BrowserWindow.open()).editAddress() },
                MenuItem("Open File…", shortcut: Shortcut("o")) {
                    FileDialog.open("Open", [.init("Web Pages", ["html", "htm", "xhtml", "mhtml", "svg"]), .init("All Files")], on: w?.window) { if let path = $0?.files.first { (w ?? BrowserWindow.open()).add(address: path) } }
                }, .separator,
                MenuItem("Save As…", shortcut: Shortcut("s"), isEnabled: isPage) { w?.savePage() },
                MenuItem("Export as PDF…", isEnabled: isPage && WebPage.canPrint) { w?.printPage(toPDF: true) }, .separator,
                MenuItem("Print…", shortcut: Shortcut("p"), isEnabled: isPage && WebPage.canPrint) { w?.printPage(toPDF: false) }, .separator,
                MenuItem("Import Bookmarks…") {
                    FileDialog.open("Import", [.init("Bookmarks", ["html", "htm"])], on: w?.window) {
                        guard let path = $0?.files.first, let html = try? String(contentsOfFile: path, encoding: .utf8) else { return }
                        let found = Bookmarks.read(html: html)
                        guard !found.isEmpty else { Alert("There are no bookmarks in this file.", style: .warning).show(on: w?.window); return }
                        Bookmarks.shared.change { $0.other += found }
                    }
                },
                MenuItem("Export Bookmarks…") {
                    FileDialog.save("Export", name: "Bookmarks.html", [.init("Bookmarks", ["html"])], on: w?.window) {
                        guard let path = $0?.files.first else { return }
                        do { try Bookmarks.shared.html.write(toFile: path, atomically: true, encoding: .utf8) } catch { Alert("The bookmarks can’t be saved.", message: error.localizedDescription, style: .warning).show(on: w?.window) }
                    }
                },
            ]
        }
        func fillEdit() -> [MenuItem] {
            weak let w = BrowserWindow.front
            let isPage = w.map { !$0.tab.isEmpty } ?? false
            return [
                MenuItem("Find…", shortcut: Shortcut("f"), isEnabled: isPage) { w?.startFinding() },
                MenuItem("Find Next", shortcut: Shortcut("g"), isEnabled: isPage) { w?.findNext(backwards: false) },
                MenuItem("Find Previous", shortcut: Shortcut("g", [.command, .shift]), isEnabled: isPage) { w?.findNext(backwards: true) },
            ]
        }
        func fillView() -> [MenuItem] {
            weak let w = BrowserWindow.front, tab = w?.tab
            let isPage = tab.map { !$0.isEmpty } ?? false
            return [
                MenuItem(w?.showsSidebar == true ? "Hide Sidebar" : "Show Sidebar", shortcut: Shortcut("l", [.command, .shift]), isEnabled: w != nil) { w?.toggleSidebar() },
                MenuItem("Show Tab Overview", shortcut: Shortcut("\\", [.command, .shift]), isEnabled: w != nil) { w?.showOverview(true) }, .separator,
                MenuItem(tab?.reader != nil ? "Hide Reader" : "Show Reader", shortcut: Shortcut("r", [.command, .shift]), isEnabled: tab?.canRead == true || tab?.reader != nil) { tab?.read() }, .separator,
                MenuItem("Stop", shortcut: Shortcut("."), isEnabled: tab?.page.isLoading ?? false) { tab?.page.stop() },
                MenuItem("Reload Page", shortcut: Shortcut("r"), isEnabled: isPage) { tab?.reload() },
                MenuItem("Reload Page From Its Site", shortcut: Shortcut("r", [.command, .option]), isEnabled: isPage) { tab?.reload(all: true) }, .separator,
                MenuItem("Actual Size", shortcut: Shortcut("0"), isEnabled: isPage) { w?.zoom(nil) },
                MenuItem("Zoom In", shortcut: Shortcut("+"), isEnabled: isPage) { w?.zoom(1.15) },
                MenuItem("Zoom Out", shortcut: Shortcut("-"), isEnabled: isPage) { w?.zoom(1 / 1.15) }, .separator,
                MenuItem("Show Page Source", shortcut: Shortcut("u", [.command, .option]), isEnabled: isPage) { w?.showSource() },
            ]
        }
        func fillHistory() -> [MenuItem] {
            let w = BrowserWindow.front
            let recent = History.shared.recent(limit: 12).map { v in MenuItem(String((v.title.isEmpty ? Address.short(v.address) : v.title).prefix(60))) { if let w { w.tab.load(v.address) } else { BrowserWindow.open(v.address) } } }
            return [
                MenuItem("Show All History", shortcut: Shortcut("y")) { (w ?? BrowserWindow.open()).showSidebar(.history) }, .separator,
                MenuItem("Back", shortcut: Shortcut("["), isEnabled: w?.tab.canMove(-1) ?? false) { w?.move(-1) },
                MenuItem("Forward", shortcut: Shortcut("]"), isEnabled: w?.tab.canMove(1) ?? false) { w?.move(1) },
                MenuItem("Reopen Last Closed Tab", shortcut: Shortcut("t", [.command, .shift]), isEnabled: BrowserWindow.canReopen) { BrowserWindow.reopen() }, .separator,
            ] + recent + (recent.isEmpty ? [] : [.separator]) + [MenuItem("Clear History…") { PrivacyReport.askToForget(w) }]
        }
        func fillMarks() -> [MenuItem] {
            weak let w = BrowserWindow.front
            let isPage = w.map { !$0.tab.isEmpty } ?? false, marks = Bookmarks.shared
            func items(_ all: [Bookmarks.Mark]) -> [MenuItem] {
                all.prefix(40).map { m in
                    if let address = m.address { MenuItem(String(m.title.prefix(60))) { if let w { w.tab.load(address) } else { BrowserWindow.open(address) } } } else { MenuItem(m.title, submenu: Menu(items(m.inside ?? []))) }
                }
            }
            return [
                MenuItem("Show Bookmarks", shortcut: Shortcut("b", [.command, .option])) { (w ?? BrowserWindow.open()).showSidebar(.bookmarks) },
                MenuItem("Show Reading List") { (w ?? BrowserWindow.open()).showSidebar(.later) }, .separator,
                MenuItem("Add Bookmark…", shortcut: Shortcut("d"), isEnabled: isPage) { w?.addBookmark() },
                MenuItem("Add to Reading List", shortcut: Shortcut("d", [.command, .shift]), isEnabled: isPage) { w?.readLater() },
                MenuItem("New Folder…") { BookmarkMenu.newFolder(w?.window) },
            ] + (marks.now.favorites.isEmpty ? [] : [.separator] + items(marks.now.favorites)) + (marks.now.other.isEmpty ? [] : [.separator] + items(marks.now.other))
        }
        let many = [
            MenuItem("Show Next Tab", shortcut: Shortcut("]", [.command, .shift])) { BrowserWindow.front?.step(1) },
            MenuItem("Show Previous Tab", shortcut: Shortcut("[", [.command, .shift])) { BrowserWindow.front?.step(-1) },
        ]
        return Menu([
            menu(.file(fillFile()), fillFile), menu(.edit(fillEdit()), fillEdit), menu(.view(fillView()), fillView), menu(MenuItem("History", submenu: Menu(fillHistory())), fillHistory),
            menu(MenuItem("Bookmarks", submenu: Menu(fillMarks())), fillMarks), .window(many),
        ])
    }
}

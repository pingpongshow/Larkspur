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
                MenuItem(tr("New Window"), shortcut: Shortcut("n")) { BrowserWindow.open() },
                MenuItem(tr("New Private Window"), shortcut: Shortcut("n", [.command, .shift])) { BrowserWindow.open(isPrivate: true) },
                MenuItem(tr("New Tab"), shortcut: Shortcut("t")) { if let w { w.showOverview(false); w.add() } else { BrowserWindow.open() } },
                MenuItem(tr("Open Address…"), shortcut: Shortcut("l")) { (w ?? BrowserWindow.open()).editAddress() },
                MenuItem(tr("Open File…"), shortcut: Shortcut("o")) {
                    FileDialog.open(tr("Open"), [.init(tr("Web Pages"), ["html", "htm", "xhtml", "mhtml", "svg"]), .init(tr("All Files"))], on: w?.window) { if let path = $0?.files.first { (w ?? BrowserWindow.open()).add(address: path) } }
                }, .separator,
                MenuItem(tr("Save As…"), shortcut: Shortcut("s"), isEnabled: isPage) { w?.savePage() },
                MenuItem(tr("Export as PDF…"), isEnabled: isPage && WebPage.canPrint) { w?.printPage(toPDF: true) }, .separator,
                MenuItem(tr("Print…"), shortcut: Shortcut("p"), isEnabled: isPage && WebPage.canPrint) { w?.printPage(toPDF: false) }, .separator,
                MenuItem(tr("Add to Dock…"), isEnabled: isPage && w?.session.isPrivate == false && w?.webApp == nil) { if let w { WebApps.ask(w) } }, .separator,
                MenuItem(tr("Import Bookmarks…")) {
                    FileDialog.open(tr("Import"), [.init(tr("Bookmarks"), ["html", "htm"])], on: w?.window) {
                        guard let path = $0?.files.first, let html = try? String(contentsOfFile: path, encoding: .utf8) else { return }
                        let found = Bookmarks.read(html: html)
                        guard !found.isEmpty else { Alert(tr("There are no bookmarks in this file."), style: .warning).show(on: w?.window); return }
                        Bookmarks.shared.change { $0.other += found }
                    }
                },
                MenuItem(tr("Export Bookmarks…")) {
                    FileDialog.save(tr("Export"), name: "Bookmarks.html", [.init(tr("Bookmarks"), ["html"])], on: w?.window) {
                        guard let path = $0?.files.first else { return }
                        do { try Bookmarks.shared.html.write(toFile: path, atomically: true, encoding: .utf8) } catch { Alert(tr("The bookmarks can’t be saved."), message: error.localizedDescription, style: .warning).show(on: w?.window) }
                    }
                },
            ]
        }
        func fillEdit() -> [MenuItem] {
            weak let w = BrowserWindow.front
            let isPage = w.map { !$0.tab.isEmpty } ?? false
            return [
                MenuItem(tr("Find…"), shortcut: Shortcut("f"), isEnabled: isPage) { w?.startFinding() },
                MenuItem(tr("Find Next"), shortcut: Shortcut("g"), isEnabled: isPage) { w?.findNext(backwards: false) },
                MenuItem(tr("Find Previous"), shortcut: Shortcut("g", [.command, .shift]), isEnabled: isPage) { w?.findNext(backwards: true) },
            ]
        }
        func fillView() -> [MenuItem] {
            weak let w = BrowserWindow.front, tab = w?.tab
            let isPage = tab.map { !$0.isEmpty } ?? false
            return [
                MenuItem(w?.showsSidebar == true ? tr("Hide Sidebar") : tr("Show Sidebar"), shortcut: Shortcut("l", [.command, .shift]), isEnabled: w != nil && w?.webApp == nil) { w?.toggleSidebar() },
                MenuItem(tr("Show Tab Overview"), shortcut: Shortcut("\\", [.command, .shift]), isEnabled: w != nil) { w?.showOverview(true) },
                MenuItem(BrowserSettings.now.tabsInSidebar ? tr("Show Tabs Above the Page") : tr("Show Tabs in Sidebar"), isEnabled: w != nil && w?.webApp == nil) { w?.setTabsInSidebar(!BrowserSettings.now.tabsInSidebar) },
                MenuItem(BrowserSettings.now.showsFavoritesBar ? tr("Hide Favorites Bar") : tr("Show Favorites Bar"), shortcut: Shortcut("b", [.command, .shift]), isEnabled: w?.webApp == nil) { BrowserSettings.store.change { $0.showsFavoritesBar.toggle() } }, .separator,
                MenuItem(tab?.reader != nil ? tr("Hide Reader") : tr("Show Reader"), shortcut: Shortcut("r", [.command, .shift]), isEnabled: tab?.canRead == true || tab?.reader != nil) { tab?.read() }, .separator,
                MenuItem(tr("Stop"), shortcut: Shortcut("."), isEnabled: tab?.page.isLoading ?? false) { tab?.page.stop() },
                MenuItem(tr("Reload Page"), shortcut: Shortcut("r"), isEnabled: isPage) { tab?.reload() },
                MenuItem(tr("Reload Page From Its Site"), shortcut: Shortcut("r", [.command, .option]), isEnabled: isPage) { tab?.reload(all: true) }, .separator,
                MenuItem(tr("Actual Size"), shortcut: Shortcut("0"), isEnabled: isPage) { w?.zoom(nil) },
                MenuItem(tr("Zoom In"), shortcut: Shortcut("+"), isEnabled: isPage) { w?.zoom(1.15) },
                MenuItem(tr("Zoom Out"), shortcut: Shortcut("-"), isEnabled: isPage) { w?.zoom(1 / 1.15) }, .separator,
                MenuItem(tr("Show Page Source"), shortcut: Shortcut("u", [.command, .option]), isEnabled: isPage) { w?.showSource() },
            ]
        }
        func fillHistory() -> [MenuItem] {
            let w = BrowserWindow.front
            let recent = History.shared.recent(limit: 12).map { v in MenuItem(String((v.title.isEmpty ? Address.short(v.address) : v.title).prefix(60))) { if let w { w.tab.load(v.address) } else { BrowserWindow.open(v.address) } } }
            return [
                MenuItem(tr("Show All History"), shortcut: Shortcut("y")) { (w ?? BrowserWindow.open()).showSidebar(.history) }, .separator,
                MenuItem(tr("Back"), shortcut: Shortcut("["), isEnabled: w?.tab.canMove(-1) ?? false) { w?.move(-1) },
                MenuItem(tr("Forward"), shortcut: Shortcut("]"), isEnabled: w?.tab.canMove(1) ?? false) { w?.move(1) },
                MenuItem(tr("Reopen Last Closed Tab"), shortcut: Shortcut("t", [.command, .shift]), isEnabled: BrowserWindow.canReopen) { BrowserWindow.reopen() },
                MenuItem(tr("Recently Closed"), submenu: Menu(BrowserWindow.recentlyClosed.map { one in MenuItem(String(one.title.prefix(60))) { BrowserWindow.reopen(one.index) } })), .separator,
            ] + recent + (recent.isEmpty ? [] : [.separator]) + [MenuItem(tr("Clear History…")) { PrivacyReport.askToForget(w) }]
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
                MenuItem(tr("Show Bookmarks"), shortcut: Shortcut("b", [.command, .option])) { (w ?? BrowserWindow.open()).showSidebar(.bookmarks) },
                MenuItem(tr("Show Reading List")) { (w ?? BrowserWindow.open()).showSidebar(.later) }, .separator,
                MenuItem(tr("Add Bookmark…"), shortcut: Shortcut("d"), isEnabled: isPage) { w?.addBookmark() },
                MenuItem(tr("Add to Reading List"), shortcut: Shortcut("d", [.command, .shift]), isEnabled: isPage) { w?.readLater() },
                MenuItem(tr("New Folder…")) { BookmarkMenu.newFolder(w?.window) },
            ] + (marks.now.favorites.isEmpty ? [] : [.separator] + items(marks.now.favorites)) + (marks.now.other.isEmpty ? [] : [.separator] + items(marks.now.other))
        }
        func fillWindow() -> [MenuItem] {
            weak let w = BrowserWindow.front, tab = w?.tab
            return [
                MenuItem(tr("Show Next Tab"), shortcut: Shortcut("]", [.command, .shift])) { BrowserWindow.front?.step(1) },
                MenuItem(tr("Show Previous Tab"), shortcut: Shortcut("[", [.command, .shift])) { BrowserWindow.front?.step(-1) }, .separator,
                MenuItem(tab?.isPinned == true ? tr("Unpin Tab") : tr("Pin Tab"), isEnabled: w?.webApp == nil && (tab.map { !$0.isEmpty || $0.isPinned } ?? false)) { if let w, let tab { w.pin(tab, !tab.isPinned) } },
            ]
        }
        return Menu([
            menu(.file(fillFile()), fillFile), menu(.edit(fillEdit()), fillEdit), menu(.view(fillView()), fillView), menu(MenuItem(tr("History"), submenu: Menu(fillHistory())), fillHistory),
            menu(MenuItem(tr("Bookmarks"), submenu: Menu(fillMarks())), fillMarks), menu(.window(fillWindow()), fillWindow),
        ])
    }
}

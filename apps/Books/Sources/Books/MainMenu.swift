import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

enum MainMenu {
    static func make() -> Menu {
        func fillFile() -> [MenuItem] {
            let w = BookWindow.current, l = w == nil ? LibraryWindow.current : nil, some = l?.selected ?? []
            return [
                MenuItem(tr("Add Books…"), shortcut: Shortcut("o")) { LibraryWindow.show(); LibraryWindow.current!.askToAdd() },
                MenuItem(tr("New Collection…"), shortcut: Shortcut("n")) { LibraryWindow.show(); LibraryWindow.current!.newCollection([]) }, .separator,
                MenuItem(tr("Open"), shortcut: Shortcut(.down), isEnabled: !some.isEmpty) { some.prefix(5).forEach { BookWindow.open($0) } },
                MenuItem(tr("Show in Home"), shortcut: Shortcut("r", [.command, .shift]), isEnabled: w != nil || !some.isEmpty) { FilesApp.show(w.map { [$0.book.path] } ?? some.map(\.path)) },
                MenuItem(tr("Export Notes…"), isEnabled: w?.hasNotes ?? false) { w?.exportNotes() }, .separator,
                MenuItem(tr("Export as PDF…"), isEnabled: w != nil) { if let w { w.pane.print(on: w.window, saving: true) } },
                MenuItem(tr("Print…"), shortcut: Shortcut("p"), isEnabled: w != nil) { if let w { w.pane.print(on: w.window, saving: false) } }, .separator,
                MenuItem(tr("Move to Trash…"), shortcut: Shortcut(.deleteBackward), isEnabled: !some.isEmpty) { l?.trash(some) },
            ]
        }
        func fillView() -> [MenuItem] {
            let w = BookWindow.current, look = BookSettings.now.look, l = w == nil ? LibraryWindow.current : nil
            let themes = PageTheme.choices.map { t in MenuItem(t.title, state: look.theme == t.name ? .on : .off) { w?.change { $0.theme = t.name } } }
            return [
                MenuItem(tr("Contents"), shortcut: Shortcut("1"), isEnabled: w != nil) { w?.showSide(0) }, MenuItem(tr("Bookmarks"), shortcut: Shortcut("2"), isEnabled: w != nil) { w?.showSide(1) }, MenuItem(tr("Notes"), shortcut: Shortcut("3"), isEnabled: w != nil) { w?.showSide(2) }, .separator,
                MenuItem(w == nil ? tr("Larger Covers") : tr("Larger Letters"), shortcut: Shortcut("+"), isEnabled: w != nil || l != nil) { if let w { w.change { $0.size += 1 } } else { l?.zoom(in: true) } },
                MenuItem(w == nil ? tr("Smaller Covers") : tr("Smaller Letters"), shortcut: Shortcut("-"), isEnabled: w != nil || l != nil) { if let w { w.change { $0.size -= 1 } } else { l?.zoom(in: false) } },
                MenuItem(tr("Paper"), submenu: Menu(themes)), MenuItem(tr("Appearance…"), shortcut: Shortcut("t"), isEnabled: w != nil) { w?.showLook() }, .separator,
                MenuItem(tr("View as Grid"), isEnabled: l != nil, state: l != nil && !BookSettings.now.isList ? .on : .off) { l?.showAsList(false) },
                MenuItem(tr("View as List"), isEnabled: l != nil, state: l != nil && BookSettings.now.isList ? .on : .off) { l?.showAsList(true) },
                MenuItem(tr("Sort By"), submenu: Menu(LibraryWindow.orders.map { o in MenuItem(o.title, state: BookSettings.now.order == o.name ? .on : .off) { l?.sort(o.name) } })),
                MenuItem(tr("Reading Goals…")) { GoalsCard.ask(on: (BookWindow.current?.window ?? LibraryWindow.current?.window)) }, .separator,
                MenuItem(tr("Find"), shortcut: Shortcut("f"), isEnabled: w != nil || l != nil) { if let w { w.editSearch() } else { l?.editSearch() } },
                MenuItem(tr("Find Next"), shortcut: Shortcut("g"), isEnabled: w?.hasHits ?? false) { w?.next(1) }, MenuItem(tr("Find Previous"), shortcut: Shortcut("g", [.command, .shift]), isEnabled: w?.hasHits ?? false) { w?.next(-1) }, .separator,
                MenuItem(tr("Show or Hide Sidebar"), shortcut: Shortcut("s", [.command, .control]), isEnabled: w != nil || l != nil) { if let w { w.toggleSidebar() } else { l?.toggleSidebar() } },
            ]
        }
        func fillGo() -> [MenuItem] {
            let w = BookWindow.current, can = w?.canMark ?? false
            return [
                MenuItem(tr("Next Page"), isEnabled: w != nil) { w?.pane.turn(1) }, MenuItem(tr("Previous Page"), isEnabled: w != nil) { w?.pane.turn(-1) },
                MenuItem(tr("Back to Where You Were"), shortcut: Shortcut("["), isEnabled: w != nil) { w?.goBack() }, .separator,
                MenuItem(w?.isMarked ?? false ? tr("Remove Bookmark") : tr("Add Bookmark"), shortcut: Shortcut("d"), isEnabled: w != nil) { w?.toggleBookmark() },
                MenuItem(tr("Mark Words"), shortcut: Shortcut("h", [.command, .shift]), isEnabled: can) { w?.mark("yellow") },
                MenuItem(tr("Add Note…"), shortcut: Shortcut("k"), isEnabled: can) { w?.addNote() }, .separator,
                MenuItem(w?.isFinished ?? false ? tr("Mark as Still Reading") : tr("Mark as Finished"), isEnabled: w != nil) { w?.toggleFinished() },
            ]
        }
        let file = MenuItem.file(fillFile()), view = MenuItem.view(fillView()), go = MenuItem(tr("Book"), submenu: Menu(fillGo()))
        file.submenu!.willOpen = { $0.items = fillFile() }
        view.submenu!.willOpen = { $0.items = fillView() }
        go.submenu!.willOpen = { $0.items = fillGo() }
        refresh = { file.submenu!.items = fillFile(); view.submenu!.items = fillView(); go.submenu!.items = fillGo() }
        return Menu([file, .edit([]), view, go, .window([MenuItem(tr("Library"), shortcut: Shortcut("l")) { LibraryWindow.show() }])])
    }
    static var refresh: () -> Void = {}
}

enum SettingsWindow {
    private static var window: Window?
    static func show() {
        if window == nil {
            let w = Window(title: tr("Books Settings"), size: Size(480, 200), minimumSize: Size(480, 200), kind: .settings)
            w.onClose = { window = nil }
            window = w
            fill()
        }
        window!.activate()
    }
    private static func fill() {
        guard let window else { return }
        let home = NSHomeDirectory()
        func short(_ path: String) -> String { path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path }
        let rows = Shelf.folders.enumerated().map { i, path -> Row in
            i == 0 ? Row(short(path), note: tr("New books are copied here.")) : Row(short(path), Button(tr("Remove")) { BookSettings.change { $0.folders.removeAll { $0 == path } }; Shelf.shared.look(); fill() })
        }
        let add = Button(tr("Add Folder…")) {
            FileDialog.openFolder(tr("Add Folder"), on: window) { path in
                guard !Shelf.folders.contains(where: { path == $0 || path.hasPrefix($0 + "/") }), path != "/", path != home else { return }
                BookSettings.change { $0.folders.append(path) }; Shelf.shared.look(); fill()
            }
        }
        let stack = Stack(.vertical, spacing: 14, insets: Insets(20), alignment: .fill, [Heading(tr("Book Folders")), Card(rows), Stack(.horizontal, [Spacer(), add])])
        window.content.subviews.forEach { $0.removeFromSuperview() }
        window.content.addSubview(Filling(stack))
        window.resizeContent(to: Size(480, stack.naturalSize(forWidth: 480).height.rounded(.up)))
    }
}

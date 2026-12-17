import Foundation
import LarkspurBooks
@_spi(Shell) import LarkspurKit
import LarkspurSystem

enum MainMenu {
    static func make() -> Menu {
        func with(_ action: @escaping (RemindersWindow) -> Void) -> () -> Void { { RemindersWindow.show(); action(RemindersWindow.current!) } }
        func fillFile() -> [MenuItem] {
            let window = RemindersWindow.current, some = window?.table.selectedTasks ?? [], isDone = !some.isEmpty && some.allSatisfy(\.isDone), can = some.contains { !Todo.shared.isFixed($0.book) }
            return [
                MenuItem(tr("New Reminder"), shortcut: Shortcut("n"), action: with { $0.create() }),
                MenuItem(tr("New List…"), shortcut: Shortcut("n", [.command, .shift]), action: with { $0.newList() }),
                MenuItem(tr("New Section"), shortcut: Shortcut("n", [.command, .option]), isEnabled: window?.canAddSection ?? false) { window?.newSection() },
                MenuItem(tr("New Group…"), action: with { $0.newGroup() }),
                MenuItem(tr("New Smart List…"), action: with { $0.newSmartList() }), .separator,
                MenuItem(isDone ? tr("Mark as Not Completed") : tr("Mark as Completed"), shortcut: Shortcut("c", [.command, .shift]), isEnabled: can) { Todo.shared.toggle(some) },
                MenuItem(tr("Show Details"), shortcut: Shortcut("i"), isEnabled: can) { if let one = some.first { window?.table.openDetails(one.key) } },
                MenuItem(!some.isEmpty && some.allSatisfy(\.isFlagged) ? tr("Remove Flag") : tr("Flag"), shortcut: Shortcut("f", [.command, .shift]), isEnabled: can) { window?.flag(some) }, .separator,
                MenuItem(tr("Indent"), shortcut: Shortcut("]"), isEnabled: can) { window?.table.indent(true) },
                MenuItem(tr("Outdent"), shortcut: Shortcut("["), isEnabled: can) { window?.table.indent(false) }, .separator,
                MenuItem(tr("Show List Info…"), isEnabled: window?.listInfo != nil) { if let info = window?.listInfo { window?.editList(info) } },
                MenuItem(window?.listLook?.isPinned == true ? tr("Unpin List") : tr("Pin List"), isEnabled: window?.listInfo != nil) { if let id = window?.listInfo?.id { ListsData.change(id) { $0.isPinned.toggle() } } },
                MenuItem(tr("Save as Template…"), isEnabled: window?.listInfo != nil) { if let id = window?.listInfo?.id { window?.saveTemplate(of: id) } }, .separator,
                MenuItem(tr("Export as PDF…"), isEnabled: window != nil) { if let window { PrintDialog.saveAsPDF(window.printPages(), on: window.window) } },
                MenuItem(tr("Print…"), shortcut: Shortcut("p"), isEnabled: window != nil) { if let window { PrintDialog.show(window.printPages(), on: window.window) } },
            ]
        }
        func fillView() -> [MenuItem] {
            let window = RemindersWindow.current
            let isList = window?.listInfo != nil && window?.isSearching == false, columns = window?.isColumns == true
            return Place.overviews.enumerated().map { i, place in
                MenuItem(place.title, shortcut: Shortcut(Character("\(i + 1)")), state: window?.place == place && window?.isSearching == false ? .on : .off, action: with { $0.show(place) })
            } + [
                .separator,
                MenuItem(tr("as List"), isEnabled: isList, state: isList && !columns ? .on : .off) { window?.setColumns(false) },
                MenuItem(tr("as Columns"), isEnabled: isList, state: columns ? .on : .off) { window?.setColumns(true) },
                MenuItem(tr("Sort By"), submenu: Menu(window?.sortItems() ?? [])),
                MenuItem(tr("Show Smart Lists"), submenu: Menu(window?.side.tileItems() ?? [])),
                .separator,
                MenuItem(window?.showsDone == true ? tr("Hide Completed") : tr("Show Completed"), shortcut: Shortcut("h", [.command, .shift]), isEnabled: window?.canToggleDone ?? false) { window?.toggleDone() }, .separator,
                MenuItem(tr("Find"), shortcut: Shortcut("f"), action: with { $0.editSearch() }),
                MenuItem(tr("Refresh Lists"), shortcut: Shortcut("r")) { Books.shared.refresh() }, .separator,
                MenuItem(RemindersSettings.now.showsSidebar ? tr("Hide Lists") : tr("Show Lists"), shortcut: Shortcut("s", [.command, .control]), action: with { $0.toggleSidebar() }),
            ]
        }
        let file = MenuItem.file(fillFile()), view = MenuItem.view(fillView())
        file.submenu!.willOpen = { $0.items = fillFile() }
        view.submenu!.willOpen = { $0.items = fillView() }
        refresh = { file.submenu!.items = fillFile(); view.submenu!.items = fillView() }
        return Menu([file, .edit([]), view, .window([MenuItem(tr("Reminders"), shortcut: Shortcut("0")) { RemindersWindow.show() }])])
    }
    /// What can be done follows what is selected.
    static var refresh: () -> Void = {}
}

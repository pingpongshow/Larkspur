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
                MenuItem(tr("New List…"), shortcut: Shortcut("n", [.command, .shift]), action: with { $0.newList() }), .separator,
                MenuItem(isDone ? tr("Mark as Not Completed") : tr("Mark as Completed"), shortcut: Shortcut("c", [.command, .shift]), isEnabled: can) { Todo.shared.toggle(some) },
                MenuItem(tr("Show Details"), shortcut: Shortcut("i"), isEnabled: can) { if let one = some.first { window?.table.openDetails(one.key) } },
                MenuItem(!some.isEmpty && some.allSatisfy(\.isFlagged) ? tr("Remove Flag") : tr("Flag"), shortcut: Shortcut("f", [.command, .shift]), isEnabled: can) { window?.flag(some) }, .separator,
                MenuItem(tr("Indent"), shortcut: Shortcut("]"), isEnabled: can) { window?.table.indent(true) },
                MenuItem(tr("Outdent"), shortcut: Shortcut("["), isEnabled: can) { window?.table.indent(false) }, .separator,
                MenuItem(tr("Export as PDF…"), isEnabled: window != nil) { if let window { PrintDialog.saveAsPDF(window.printPages(), on: window.window) } },
                MenuItem(tr("Print…"), shortcut: Shortcut("p"), isEnabled: window != nil) { if let window { PrintDialog.show(window.printPages(), on: window.window) } },
            ]
        }
        func fillView() -> [MenuItem] {
            let window = RemindersWindow.current
            return Place.smart.enumerated().map { i, place in
                MenuItem(place.title, shortcut: Shortcut(Character("\(i + 1)")), state: window?.place == place && window?.isSearching == false ? .on : .off, action: with { $0.show(place) })
            } + [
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

import Foundation
import LarkspurBooks
@_spi(Shell) import LarkspurKit
import LarkspurSystem

enum MainMenu {
    static func make() -> Menu {
        func with(_ action: @escaping (CalendarWindow) -> Void) -> () -> Void { { CalendarWindow.show(); action(CalendarWindow.current!) } }
        func fillFile() -> [MenuItem] {
            let selected = CalendarWindow.current?.selected, all = Books.shared.books(.events).map(\.info)
            return [
                MenuItem("New Event", shortcut: Shortcut("n"), action: with { $0.createNext() }),
                MenuItem("New Calendar…", action: with { Sheets.newCalendar($0) }),
                MenuItem("New Subscription…", shortcut: Shortcut("s", [.command, .option]), action: with { Sheets.subscribe($0) }), .separator,
                MenuItem("Edit Event", shortcut: Shortcut("e"), isEnabled: selected != nil) { if let selected { CalendarWindow.current?.open(selected) } }, .separator,
                MenuItem("Import…", action: with { Sheets.importFiles($0) }),
                MenuItem("Export", submenu: Menu(all.map { info in MenuItem(info.name + "…", action: with { Sheets.export(info, $0) }) })), .separator,
                MenuItem("Export as PDF…", action: with { PrintDialog.saveAsPDF($0.printPages(), on: $0.window) }),
                MenuItem("Print…", shortcut: Shortcut("p"), action: with { PrintDialog.show($0.printPages(), on: $0.window) }),
            ]
        }
        func fillView() -> [MenuItem] {
            let now = CalendarSettings.now, window = CalendarWindow.current, isOpen = window != nil
            return CalendarSettings.Mode.allCases.enumerated().map { i, mode in
                MenuItem("By " + mode.title, shortcut: Shortcut(Character("\(i + 1)")), state: now.mode == mode ? .on : .off, action: with { $0.show(mode) })
            } + [
                .separator,
                MenuItem("Go to Today", shortcut: Shortcut("t"), action: with { $0.goToday() }),
                MenuItem("Go to Date…", shortcut: Shortcut("t", [.command, .shift]), action: with { Sheets.goToDate($0) }),
                MenuItem("Next", shortcut: Shortcut(.right), isEnabled: isOpen) { window?.page.step(1) },
                MenuItem("Previous", shortcut: Shortcut(.left), isEnabled: isOpen) { window?.page.step(-1) }, .separator,
                MenuItem("Find", shortcut: Shortcut("f"), action: with { $0.editSearch() }),
                MenuItem("Refresh Calendars", shortcut: Shortcut("r")) { Books.shared.refresh() }, .separator,
                MenuItem("Longer Hours", shortcut: Shortcut("+"), isEnabled: window?.canZoom ?? false) { window?.zoom(1.2) },
                MenuItem("Shorter Hours", shortcut: Shortcut("-"), isEnabled: window?.canZoom ?? false) { window?.zoom(1 / 1.2) }, .separator,
                MenuItem("Week Numbers", state: now.showsWeekNumbers ? .on : .off) { CalendarSettings.store.change { $0.showsWeekNumbers.toggle() } },
                MenuItem("Birthdays", state: now.showsBirthdays ? .on : .off) { CalendarSettings.store.change { $0.showsBirthdays.toggle() } },
                MenuItem(now.showsSidebar ? "Hide Calendars" : "Show Calendars", shortcut: Shortcut("s", [.command, .control]), action: with { $0.toggleSidebar() }),
            ]
        }
        let file = MenuItem.file(fillFile()), view = MenuItem.view(fillView())
        file.submenu!.willOpen = { $0.items = fillFile() }
        view.submenu!.willOpen = { $0.items = fillView() }
        refresh = { file.submenu!.items = fillFile(); view.submenu!.items = fillView() }
        return Menu([file, .edit([]), view, .window([MenuItem("Calendar", shortcut: Shortcut("0")) { CalendarWindow.show() }])])
    }
    /// What can be done follows what is selected.
    static var refresh: () -> Void = {}
}

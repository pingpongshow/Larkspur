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
                MenuItem(tr("New Event"), shortcut: Shortcut("n"), action: with { $0.createNext() }),
                MenuItem(tr("New Reminder"), shortcut: Shortcut("n", [.command, .option]), action: with { ReminderEdits.create(on: $0.day, minute: nil, $0) }),
                MenuItem(tr("New Calendar…"), action: with { Sheets.newCalendar($0) }),
                MenuItem(tr("New Subscription…"), shortcut: Shortcut("s", [.command, .option]), action: with { Sheets.subscribe($0) }), .separator,
                MenuItem(tr("Edit Event"), shortcut: Shortcut("e"), isEnabled: selected != nil) { if let selected { CalendarWindow.current?.open(selected) } }, .separator,
                MenuItem(tr("Import…"), action: with { Sheets.importFiles($0) }),
                MenuItem(tr("Export"), submenu: Menu(all.map { info in MenuItem(tr("\(info.name)…"), action: with { Sheets.export(info, $0) }) })), .separator,
                MenuItem(tr("Export as PDF…"), action: with { PrintDialog.saveAsPDF($0.printPages(), on: $0.window) }),
                MenuItem(tr("Print…"), shortcut: Shortcut("p"), action: with { PrintDialog.show($0.printPages(), on: $0.window) }),
            ]
        }
        func fillView() -> [MenuItem] {
            let now = CalendarSettings.now, window = CalendarWindow.current, isOpen = window != nil
            return CalendarSettings.Mode.allCases.enumerated().map { i, mode in
                MenuItem(mode.choice, shortcut: Shortcut(Character("\(i + 1)")), state: now.mode == mode ? .on : .off, action: with { $0.show(mode) })
            } + [
                .separator,
                MenuItem(tr("Go to Today"), shortcut: Shortcut("t"), action: with { $0.goToday() }),
                MenuItem(tr("Go to Date…"), shortcut: Shortcut("t", [.command, .shift]), action: with { Sheets.goToDate($0) }),
                MenuItem(tr("Next"), shortcut: Shortcut(.right), isEnabled: isOpen) { window?.page.step(1) },
                MenuItem(tr("Previous"), shortcut: Shortcut(.left), isEnabled: isOpen) { window?.page.step(-1) }, .separator,
                MenuItem(tr("Find"), shortcut: Shortcut("f"), action: with { $0.editSearch() }),
                MenuItem(tr("Refresh Calendars"), shortcut: Shortcut("r")) { Books.shared.refresh() }, .separator,
                MenuItem(tr("Longer Hours"), shortcut: Shortcut("+"), isEnabled: window?.canZoom ?? false) { window?.zoom(1.2) },
                MenuItem(tr("Shorter Hours"), shortcut: Shortcut("-"), isEnabled: window?.canZoom ?? false) { window?.zoom(1 / 1.2) }, .separator,
                MenuItem(tr("Week Numbers"), state: now.showsWeekNumbers ? .on : .off) { CalendarSettings.store.change { $0.showsWeekNumbers.toggle() } },
                MenuItem(tr("Birthdays"), state: now.showsBirthdays ? .on : .off) { CalendarSettings.store.change { $0.showsBirthdays.toggle() } },
                MenuItem(tr("Scheduled Reminders"), state: now.hidden.contains(Agenda.reminders) ? .off : .on) { CalendarSettings.store.change { if $0.hidden.contains(Agenda.reminders) { $0.hidden.remove(Agenda.reminders) } else { $0.hidden.insert(Agenda.reminders) } } },
                MenuItem(tr("Completed Reminders"), state: now.showsDoneReminders ? .on : .off) { CalendarSettings.store.change { $0.showsDoneReminders.toggle() } },
                MenuItem(now.showsSidebar ? tr("Hide Calendars") : tr("Show Calendars"), shortcut: Shortcut("s", [.command, .control]), action: with { $0.toggleSidebar() }),
            ]
        }
        let file = MenuItem.file(fillFile()), view = MenuItem.view(fillView())
        file.submenu!.willOpen = { $0.items = fillFile() }
        view.submenu!.willOpen = { $0.items = fillView() }
        refresh = { file.submenu!.items = fillFile(); view.submenu!.items = fillView() }
        return Menu([file, .edit([]), view, .window([MenuItem(tr("Calendar"), shortcut: Shortcut("0")) { CalendarWindow.show() }])])
    }
    /// What can be done follows what is selected.
    static var refresh: () -> Void = {}
}

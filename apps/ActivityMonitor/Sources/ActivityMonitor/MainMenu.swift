import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

enum MainMenu {
    private static var window: MonitorWindow? { MonitorWindow.current }
    static func make() -> Menu {
        func fill() -> [MenuItem] {
            let now = MonitorSettings.now, window = window
            let tabs = Tab.allCases.enumerated().map { i, tab in
                MenuItem(tab.title, shortcut: Shortcut(Character("\(i + 1)"), [.command, .control]), state: now.tab == tab ? .on : .off) { MonitorSettings.store.change { $0.tab = tab } }
            }
            let filters = Filter.allCases.map { filter in MenuItem(filter.title, state: now.filter == filter ? .on : .off) { MonitorSettings.store.change { $0.filter = filter } } }
            let often = MonitorSettings.intervals.map { title, seconds in MenuItem(title, state: now.interval == seconds ? .on : .off) { MonitorSettings.store.change { $0.interval = seconds } } }
            return tabs + [.separator] + filters + [.separator, MenuItem(tr("Find Process"), shortcut: Shortcut("f"), isEnabled: window != nil) { window?.beginSearch() }, MenuItem(tr("Update Frequency"), submenu: Menu(often))]
                + [.separator, MenuItem(tr("Show Info"), shortcut: Shortcut("i"), isEnabled: window?.chosen.isEmpty == false) { window?.showInfo() },
                   MenuItem(tr("Quit Process…"), shortcut: Shortcut("q", [.command, .option]), isEnabled: window?.canEnd == true) { window?.end() }]
        }
        let viewItem = MenuItem.view([])
        viewItem.submenu!.willOpen = { $0.items = fill() }
        viewItem.submenu!.items = fill()
        return Menu([.file([]), viewItem, .window([
            MenuItem(tr("Activity Monitor"), shortcut: Shortcut("1")) { MonitorWindow.show() },
            MenuItem(tr("CPU Usage"), shortcut: Shortcut("2")) { ProcessorWindows.showUsage() },
            MenuItem(tr("CPU History"), shortcut: Shortcut("3")) { ProcessorWindows.showHistory() },
            MenuItem(tr("GPU History"), shortcut: Shortcut("4")) { ProcessorWindows.showGraphics() },
        ])])
    }
    /// For the processes that are selected.
    static func processItems(_ window: MonitorWindow) -> [MenuItem] {
        let chosen = window.chosen
        return [MenuItem(tr("Show Info")) { window.showInfo() }, MenuItem(tr("Show in Files"), isEnabled: chosen.contains { !$0.process.program.isEmpty }) { FilesApp.show(chosen.map(\.process.program).filter { !$0.isEmpty }) },
                .separator, MenuItem(tr("Copy")) { Clipboard.shared.copy(chosen.map { "\($0.name)\t\($0.process.pid)\t\($0.process.words.joined(separator: " "))" }.joined(separator: "\n")) },
                .separator, MenuItem(tr("Quit Process…"), isEnabled: window.canEnd) { window.end() }]
    }
}

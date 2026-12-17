import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

enum MainMenu {
    private static var window: MonitorWindow? { MonitorWindow.current }
    static func make() -> Menu {
        func fill() -> [MenuItem] {
            let now = MonitorSettings.now, window = window, chosen = window?.chosen.isEmpty == false
            let tabs = Tab.allCases.enumerated().map { i, tab in
                MenuItem(tab.title, shortcut: Shortcut(Character("\(i + 1)"), [.command, .control]), state: now.tab == tab ? .on : .off) { MonitorSettings.store.change { $0.tab = tab } }
            }
            let filters = Filter.allCases.map { filter in
                MenuItem(filter.title, isEnabled: filter != .selected || chosen, state: now.filter == filter ? .on : .off) {
                    if let window { window.show(filter) } else { MonitorSettings.store.change { $0.filter = filter } }
                }
            }
            let often = MonitorSettings.intervals.map { title, seconds in MenuItem(title, state: now.interval == seconds ? .on : .off) { MonitorSettings.store.change { $0.interval = seconds } } }
            let dock = DockIcon.allCases.map { icon in MenuItem(icon.title, state: now.dockIcon == icon ? .on : .off) { MonitorSettings.store.change { $0.dockIcon = icon } } }
            return [MenuItem(tr("Columns"), submenu: Menu(columnItems(now.tab))), MenuItem(tr("Dock Icon"), submenu: Menu(dock)), MenuItem(tr("Update Frequency"), submenu: Menu(often)), .separator]
                + tabs + [.separator] + filters + [.separator,
                   MenuItem(tr("Filter Processes"), shortcut: Shortcut("f", [.command, .option]), isEnabled: window != nil) { window?.beginSearch() }, .separator,
                   MenuItem(tr("Inspect Process"), shortcut: Shortcut("i"), isEnabled: chosen) { window?.showInfo() },
                   MenuItem(tr("Sample Process"), shortcut: Shortcut("s", [.command, .option]), isEnabled: chosen) { window?.sample() }, .separator,
                   MenuItem(tr("Quit Process…"), shortcut: Shortcut("q", [.command, .option]), isEnabled: window?.canEnd == true) { window?.end() },
                   MenuItem(tr("Send Signal to Process…"), isEnabled: window?.canEnd == true) { window?.sendSignal() }, .separator,
                   MenuItem(tr("Show Deltas for Process"), shortcut: Shortcut("j"), state: Monitor.shared.showsDeltas ? .on : .off) { Monitor.shared.toggleDeltas() }, .separator,
                   MenuItem(tr("Clear CPU History"), shortcut: Shortcut("k")) { Monitor.shared.clearHistory() }]
        }
        let viewItem = MenuItem.view([])
        viewItem.submenu!.willOpen = { $0.items = fill() }
        viewItem.submenu!.items = fill()
        let windowItem = MenuItem.window([])
        func windows() -> [MenuItem] {
            [MenuItem(tr("Activity Monitor"), shortcut: Shortcut("1")) { MonitorWindow.show() },
             MenuItem(tr("CPU Usage"), shortcut: Shortcut("2")) { ProcessorWindows.showUsage() },
             MenuItem(tr("CPU History"), shortcut: Shortcut("3")) { ProcessorWindows.showHistory() },
             MenuItem(tr("GPU History"), shortcut: Shortcut("4")) { ProcessorWindows.showGraphics() }, .separator,
             MenuItem(tr("Keep CPU Windows on Top"), state: MonitorSettings.now.keepsOnTop ? .on : .off) { MonitorSettings.store.change { $0.keepsOnTop.toggle() } }]
        }
        windowItem.submenu!.willOpen = { $0.items = windows() }
        windowItem.submenu!.items = windows()
        return Menu([.file([]), .edit([.separator, MenuItem(tr("Find"), shortcut: Shortcut("f")) { MonitorWindow.show(); window?.beginSearch() }]), viewItem, windowItem])
    }
    /// Which columns a tab shows; the name always.
    static func columnItems(_ tab: Tab) -> [MenuItem] {
        let shown = MonitorSettings.now.shown(tab)
        return Field.available(tab).filter { $0 != .name }.map { field in
            MenuItem(field.title, state: shown.contains(field) ? .on : .off) {
                MonitorSettings.store.change { settings in
                    var now = settings.shown(tab).filter { $0 != .name }
                    if let i = now.firstIndex(of: field) { now.remove(at: i) } else { now.append(field) }
                    settings.columns[tab.rawValue] = now
                }
            }
        }
    }
    /// For the processes that are selected.
    static func processItems(_ window: MonitorWindow) -> [MenuItem] {
        let chosen = window.chosen
        return [MenuItem(tr("Show Info")) { window.showInfo() }, MenuItem(tr("Sample Process")) { window.sample() },
                MenuItem(tr("Show in Home"), isEnabled: chosen.contains { !$0.process.program.isEmpty }) { FilesApp.show(chosen.map(\.process.program).filter { !$0.isEmpty }) },
                .separator, MenuItem(tr("Copy")) { Clipboard.shared.copy(chosen.map { "\($0.name)\t\($0.process.pid)\t\($0.process.words.joined(separator: " "))" }.joined(separator: "\n")) },
                .separator, MenuItem(tr("Quit Process…"), isEnabled: window.canEnd) { window.end() },
                MenuItem(tr("Send Signal to Process…"), isEnabled: window.canEnd) { window.sendSignal() }]
    }
    /// The toolbar's menu of what can be done with the selected process.
    static func actionItems(_ window: MonitorWindow) -> [MenuItem] {
        let chosen = !window.chosen.isEmpty
        return [MenuItem(tr("Sample Process"), isEnabled: chosen) { window.sample() },
                MenuItem(tr("Send Signal to Process…"), isEnabled: window.canEnd) { window.sendSignal() }, .separator,
                MenuItem(tr("Show Deltas for Process"), state: Monitor.shared.showsDeltas ? .on : .off) { Monitor.shared.toggleDeltas() }]
    }
}

import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

enum MainMenu {
    static func make() -> Menu {
        let view = MenuItem.view([])
        func fillNew() -> [MenuItem] {
            let tab = ClockSettings.now.tab, open = ClockWindow.current != nil
            func item(_ title: String, _ to: Tab) -> MenuItem {
                MenuItem(title, shortcut: tab == to || tab == .stopwatch && to == .alarms ? Shortcut("n") : nil) {
                    ClockWindow.show(to)
                    ClockWindow.current?.page.add()
                }
            }
            _ = open
            return [item(tr("New Alarm…"), .alarms), item(tr("Add City…"), .world), item(tr("New Timer"), .timers)]
        }
        func fillView() -> [MenuItem] {
            let now = ClockSettings.now, watch = now.stopwatch, runs = watch.started != nil
            return Tab.allCases.enumerated().map { i, tab in
                MenuItem(tab.title, shortcut: Shortcut(Character("\(i + 1)")), state: now.tab == tab ? .on : .off) { ClockWindow.show(tab) }
            } + [.separator, MenuItem(runs ? tr("Stop Stopwatch") : tr("Start Stopwatch"), shortcut: Shortcut("s")) { ClockWindow.show(.stopwatch); StopwatchPage.toggle() },
                 MenuItem(runs ? tr("Lap") : tr("Reset Stopwatch"), shortcut: Shortcut(runs ? "l" : "r"), isEnabled: watch != Stopwatch()) { StopwatchPage.lapOrReset() },
                 MenuItem(now.analogStopwatch ? tr("View Digital Stopwatch") : tr("View Analog Stopwatch")) {
                     ClockWindow.show(.stopwatch)
                     ClockSettings.store.change { $0.analogStopwatch.toggle() }
                 }]
        }
        view.submenu!.willOpen = { $0.items = fillView() }
        view.submenu!.items = fillView()
        let file = MenuItem.file(fillNew())
        file.submenu!.willOpen = { $0.items = fillNew() }
        refreshers = { file.submenu!.items = fillNew(); view.submenu!.items = fillView() }
        return Menu([file, view, .window([MenuItem(tr("Clock"), shortcut: Shortcut("0")) { ClockWindow.show() }])])
    }
    /// The shortcuts follow what is showing.
    static var refreshers: () -> Void = {}
}

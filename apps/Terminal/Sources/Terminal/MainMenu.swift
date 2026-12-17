import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

enum MainMenu {
    private static var window: TerminalWindow? { TerminalWindow.front }
    private static var updates: [() -> Void] = []

    private static func item(_ title: String, _ shortcut: Shortcut? = nil, if enabled: @escaping () -> Bool = { window != nil }, _ action: @escaping () -> Void) -> MenuItem {
        let item = MenuItem(title, shortcut: shortcut, action: action)
        updates.append { item.isEnabled = enabled() }
        return item
    }
    private static func menu(_ make: ([MenuItem]) -> MenuItem, _ items: () -> [MenuItem]) -> MenuItem {
        updates = []
        let out = make(items()), all = updates
        out.submenu!.willOpen = { _ in all.forEach { $0() } }
        return out
    }
    private static let shift: Modifiers = [.command, .shift]

    static func make() -> Menu {
        let always = { true }, tabs = { (window?.tabs.count ?? 0) > 1 }
        func resize(_ new: @escaping (Double) -> Double) -> () -> Void { { TerminalSettings.change { $0.size = max(TerminalSettings.sizes.lowerBound, min(TerminalSettings.sizes.upperBound, new($0.size))) } } }
        let shell = menu(MenuItem.file) { [
            item(tr("New Window"), Shortcut("n"), if: always) { TerminalWindow.open(Job(folder: TerminalWindow.nextFolder)) },
            item(tr("New Tab"), Shortcut("t"), if: always) { if let window { window.add(Job(folder: TerminalWindow.nextFolder)) } else { TerminalWindow.open() } },
            .separator,
            item(tr("New Command…"), Shortcut("n", shift), if: always) { TerminalWindow.askForCommand() },
            .separator,
            item(tr("Export Text…"), Shortcut("s")) { window?.export() },
            item(tr("Show Folder in Home"), Shortcut("r", shift), if: { window?.session.folder != nil }) { if let folder = window?.session.folder { FilesApp.open([folder]) } },
            .separator,
            item(tr("Export as PDF…")) { if let window { PrintDialog.saveAsPDF(window.printPages, on: window.window) } },
            item(tr("Print…"), Shortcut("p")) { if let window { PrintDialog.show(window.printPages, on: window.window) } },
        ] }
        let edit = menu(MenuItem.edit) { [
            item(tr("Clear to Start"), Shortcut("k")) { window?.clear() },
            .separator,
            item(tr("Jump to Previous Mark"), Shortcut(.up, .command), if: { window?.session.view.hasMarks ?? false }) { window?.session.activeView.jump(up: true) },
            item(tr("Jump to Next Mark"), Shortcut(.down, .command), if: { window?.session.view.hasMarks ?? false }) { window?.session.activeView.jump(up: false) },
            item(tr("Select Between Marks"), Shortcut("a", shift), if: { window?.session.view.hasMarks ?? false }) { window?.session.activeView.selectBetweenMarks() },
            .separator,
            item(tr("Find…"), Shortcut("f")) { window?.beginFinding() },
            item(tr("Find Next"), Shortcut("g")) { window?.findNext(up: false) },
            item(tr("Find Previous"), Shortcut("g", shift)) { window?.findNext(up: true) },
            item(tr("Find Selection"), Shortcut("e"), if: { window?.session.engine.hasSelection ?? false }) { window?.findSelection() },
        ] }
        let view = menu(MenuItem.view) { [
            item(tr("Bigger"), Shortcut("="), if: { TerminalSettings.now.size < TerminalSettings.sizes.upperBound }, resize { $0 + 1 }),
            item(tr("Smaller"), Shortcut("-"), if: { TerminalSettings.now.size > TerminalSettings.sizes.lowerBound }, resize { $0 - 1 }),
            item(tr("Default Font Size"), Shortcut("0"), if: { TerminalSettings.now.size != TerminalSettings().size }, resize { _ in TerminalSettings().size }),
        ] }
        let windows = menu(MenuItem.window) { [
            item(tr("Split Pane"), Shortcut("d"), if: { window?.session.split == nil }) { window?.splitPane() },
            item(tr("Close Split Pane"), Shortcut("d", shift), if: { window?.session.split != nil }) { window?.closeSplit() },
            .separator,
            item(tr("Show Next Tab"), Shortcut(.tab, .control), if: tabs) { window?.step(1) },
            item(tr("Show Previous Tab"), Shortcut(.tab, [.control, .shift]), if: tabs) { window?.step(-1) },
        ] + (1...9).map { i in
            // The last number is for the last tab.
            let at = { i == 9 ? (window?.tabs.count ?? 0) - 1 : i - 1 }
            return item(i == 9 ? tr("Last Tab") : tr("Tab \(i)"), Shortcut(Character("\(i)")), if: { tabs() && at() < (window?.tabs.count ?? 0) }) { window?.select(at()) }
        } }
        return Menu([shell, edit, view, windows])
    }
}

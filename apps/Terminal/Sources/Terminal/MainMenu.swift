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
            item("New Window", Shortcut("n"), if: always) { TerminalWindow.open(Job(folder: TerminalWindow.nextFolder)) },
            item("New Tab", Shortcut("t"), if: always) { if let window { window.add(Job(folder: TerminalWindow.nextFolder)) } else { TerminalWindow.open() } },
            .separator,
            item("Export Text…", Shortcut("s")) { window?.export() },
            item("Show Folder in Files", Shortcut("r", shift), if: { window?.session.folder != nil }) { if let folder = window?.session.folder { FilesApp.open([folder]) } },
            .separator,
            item("Export as PDF…") { if let window { PrintDialog.saveAsPDF(window.printPages, on: window.window) } },
            item("Print…", Shortcut("p")) { if let window { PrintDialog.show(window.printPages, on: window.window) } },
        ] }
        let edit = menu(MenuItem.edit) { [
            item("Clear to Start", Shortcut("k")) { window?.clear() },
            .separator,
            item("Find…", Shortcut("f")) { window?.beginFinding() },
            item("Find Next", Shortcut("g")) { window?.findNext(up: false) },
            item("Find Previous", Shortcut("g", shift)) { window?.findNext(up: true) },
            item("Find Selection", Shortcut("e"), if: { window?.session.engine.hasSelection ?? false }) { window?.findSelection() },
        ] }
        let view = menu(MenuItem.view) { [
            item("Bigger", Shortcut("="), if: { TerminalSettings.now.size < TerminalSettings.sizes.upperBound }, resize { $0 + 1 }),
            item("Smaller", Shortcut("-"), if: { TerminalSettings.now.size > TerminalSettings.sizes.lowerBound }, resize { $0 - 1 }),
            item("Default Font Size", Shortcut("0"), if: { TerminalSettings.now.size != TerminalSettings().size }, resize { _ in TerminalSettings().size }),
        ] }
        let windows = menu(MenuItem.window) { [
            item("Show Next Tab", Shortcut(.tab, .control), if: tabs) { window?.step(1) },
            item("Show Previous Tab", Shortcut(.tab, [.control, .shift]), if: tabs) { window?.step(-1) },
        ] + (1...9).map { i in
            // The last number is for the last tab.
            let at = { i == 9 ? (window?.tabs.count ?? 0) - 1 : i - 1 }
            return item(i == 9 ? "Last Tab" : "Tab \(i)", Shortcut(Character("\(i)")), if: { tabs() && at() < (window?.tabs.count ?? 0) }) { window?.select(at()) }
        } }
        return Menu([shell, edit, view, windows])
    }
}

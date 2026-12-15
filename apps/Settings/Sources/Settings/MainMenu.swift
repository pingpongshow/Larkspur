import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

enum MainMenu {
    static func make() -> Menu {
        let window = { SettingsWindow.current }
        let pages = SettingsApp.Page.allCases.map { page in MenuItem(page.title) { SettingsWindow.open(page) } }
        let back = MenuItem(tr("Back"), shortcut: Shortcut("[")) { window()?.goBack() }, forward = MenuItem(tr("Forward"), shortcut: Shortcut("]")) { window()?.goForward() }
        let view = MenuItem.view([back, forward, .separator, MenuItem(tr("Search"), shortcut: Shortcut("f")) { window()?.search() }, .separator] + pages)
        view.submenu!.willOpen = { _ in
            back.isEnabled = window()?.canGoBack ?? false
            forward.isEnabled = window()?.canGoForward ?? false
            for (item, page) in zip(pages, SettingsApp.Page.allCases) {
                item.state = window()?.shown == page ? .on : .off
                item.isEnabled = page.exists
            }
        }
        return Menu([view])
    }
}

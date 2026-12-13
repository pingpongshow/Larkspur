import Foundation
import LarkspurKit

/// An app with menus of its own in the menu bar.
func showMenus() {
    let app = Application.shared
    (app.version, app.copyright) = ("1.0", "A test of what LarkspurKit offers.")
    let window = Window(title: "Menus", size: Size(420, 240))
    let field = TextField(placeholder: "Type here")
    field.onChange = { print("field: \($0)") }
    let counter = Label("The menus above belong to this window.", isSecondary: true)
    window.content.addSubview(Filling(Stack(.vertical, spacing: 12, insets: Insets(20), alignment: .fill, [field, counter, Spacer()])))
    window.focus(field)
    window.onClose = { print("closed") }

    let sidebar = MenuItem("Show Sidebar", shortcut: Shortcut("s", [.command, .control])) {}
    sidebar.action = { [unowned sidebar] in
        sidebar.state = sidebar.state == .on ? .off : .on
        print("sidebar: \(sidebar.state)")
    }
    let recent = Menu([])
    var times = 0
    recent.willOpen = {
        times += 1
        $0.items = (1...3).map { i in MenuItem("Document \(i)", symbol: .document) { print("recent: \(i)") } }
    }
    let count = MenuItem("Opened") { print("count: \(times)") }
    app.onSettings = { print("settings") }
    app.onReopen = { print("reopen"); showMenus() }
    app.shouldQuit = { print("quit"); return true }
    app.staysWithoutWindows = true
    app.mainMenu = Menu([
        .file([
            MenuItem("New", shortcut: Shortcut("n")) { print("new") },
            MenuItem("Open Recent", submenu: recent),
            MenuItem("Busy for 6 Seconds") { print("busy"); sleep(6); print("free") },
        ]),
        MenuItem("Format", submenu: {
            let menu = Menu([
                .heading("Style"),
                MenuItem("Bold", shortcut: Shortcut("b"), state: .on) { print("bold") },
                MenuItem("Not Available", isEnabled: false) { print("impossible") },
                .separator,
                count,
            ])
            menu.willOpen = { _ in count.title = "Opened \(times) Times" }
            return menu
        }()),
        .view([sidebar]),
        .help([MenuItem("Gallery Help") { print("help") }]),
    ])
}

import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

// The same program draws small pictures of files, locked in.
if Thumbnail.runIfAsked() { exit(0) }

let app = Application.shared
app.name = tr("Logs")
app.version = "0.1"
let view = MenuItem.view([]), edit = MenuItem.edit([MenuItem(tr("Find Message"), shortcut: Shortcut("f")) { LogsWindow.show(); LogsWindow.current?.find() }])
view.submenu!.willOpen = { $0.items = viewItems() }
func viewItems() -> [MenuItem] {
    let window = LogsWindow.current
    return [MenuItem(window?.isLive == false ? tr("Go On") : tr("Pause"), shortcut: Shortcut("p", [.command, .shift]), isEnabled: window != nil) { window?.toggle() }, MenuItem(tr("Clear"), shortcut: Shortcut("k"), isEnabled: window != nil) { window?.empty() },
            MenuItem(tr("Read Again"), shortcut: Shortcut("r"), isEnabled: window != nil) { window?.reload() }, .separator, MenuItem(tr("Show All Programs"), isEnabled: window?.question.name != nil) { window?.only(nil) }]
}
app.mainMenu = Menu([.file([MenuItem(tr("Save Messages…"), shortcut: Shortcut("s")) { LogsWindow.show(); LogsWindow.current?.keep() }, .separator,
                             MenuItem(tr("Export as PDF…")) { LogsWindow.show(); if let w = LogsWindow.current { PrintDialog.saveAsPDF(w.printPages, on: w.window) } },
                             MenuItem(tr("Print…"), shortcut: Shortcut("p")) { LogsWindow.show(); if let w = LogsWindow.current { PrintDialog.show(w.printPages, on: w.window) } }]), edit, view, .window([MenuItem(tr("Logs"), shortcut: Shortcut("0")) { LogsWindow.show() }])])
app.onReopen = { LogsWindow.show() }
AppService.start("org.larkspur.Logs", .activate) { _, token in LogsWindow.show(token: token); view.submenu!.items = viewItems() }
app.run()

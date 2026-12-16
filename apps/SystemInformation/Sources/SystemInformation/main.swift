import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

// The same program draws small pictures of files, locked in.
if Thumbnail.runIfAsked() { exit(0) }

let app = Application.shared
app.name = tr("System Information")
app.version = "0.1"
app.mainMenu = Menu([.file([MenuItem(tr("Save Report…"), shortcut: Shortcut("s")) { InformationWindow.show(); InformationWindow.current?.saveReport() }, .separator,
                             MenuItem(tr("Export as PDF…")) { InformationWindow.show(); InformationWindow.current?.printReport(saving: true) },
                             MenuItem(tr("Print…"), shortcut: Shortcut("p")) { InformationWindow.show(); InformationWindow.current?.printReport(saving: false) }]),
                     .edit([MenuItem(tr("Copy Chapter"), shortcut: Shortcut("c", [.command, .shift])) { InformationWindow.current?.copy() }]),
                     .window([MenuItem(tr("System Information"), shortcut: Shortcut("0")) { InformationWindow.show() }])])
app.onReopen = { InformationWindow.show() }
AppService.start("org.larkspur.SystemInformation", .activate) { _, token in InformationWindow.show(token: token) }
app.run()

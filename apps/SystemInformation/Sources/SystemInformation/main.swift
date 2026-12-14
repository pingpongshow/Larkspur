import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

// The same program draws small pictures of files, locked in.
if Thumbnail.runIfAsked() { exit(0) }

let app = Application.shared
app.name = "System Information"
app.version = "0.1"
app.mainMenu = Menu([.file([MenuItem("Save Report…", shortcut: Shortcut("s")) { InformationWindow.show(); InformationWindow.current?.saveReport() }]),
                     .edit([MenuItem("Copy Chapter", shortcut: Shortcut("c", [.command, .shift])) { InformationWindow.current?.copy() }]),
                     .window([MenuItem("System Information", shortcut: Shortcut("0")) { InformationWindow.show() }])])
app.onReopen = { InformationWindow.show() }
AppService.start("org.larkspur.SystemInformation", .activate) { _, token in InformationWindow.show(token: token) }
app.run()

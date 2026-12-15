import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

// The same program draws small pictures of files, locked in.
if Thumbnail.runIfAsked() { exit(0) }

let app = Application.shared
app.name = tr("Print Center")
app.version = "0.1"
app.mainMenu = MainMenu.make()
app.onReopen = { PrintWindow.show() }
AppService.start("org.larkspur.PrintCenter", .activate) { _, token in PrintWindow.show(token: token) }
app.run()

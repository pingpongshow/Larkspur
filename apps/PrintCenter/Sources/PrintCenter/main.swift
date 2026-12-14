import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

let app = Application.shared
app.name = "Print Center"
app.version = "0.1"
app.mainMenu = MainMenu.make()
app.onReopen = { PrintWindow.show() }
AppService.start("org.larkspur.PrintCenter", .activate) { _, token in PrintWindow.show(token: token) }
app.run()

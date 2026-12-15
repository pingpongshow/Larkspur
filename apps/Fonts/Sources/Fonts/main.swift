import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

// The same program draws small pictures of files, locked in.
if Thumbnail.runIfAsked() { exit(0) }

let app = Application.shared
app.name = tr("Fonts")
app.version = "0.1"
app.mainMenu = MainMenu.make()
app.onReopen = { FontsWindow.show() }
let files = AppService.files(CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-") })
AppService.start("org.larkspur.Fonts", files.isEmpty ? .activate : .open(files)) { request, token in
    if case .open(let files) = request, !files.isEmpty { files.prefix(12).forEach { FileWindow.show($0, token: token) } } else { FontsWindow.show(token: token) }
}
app.run()

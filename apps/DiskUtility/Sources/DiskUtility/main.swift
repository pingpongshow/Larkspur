import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

// The same program draws small pictures of files, locked in.
if Thumbnail.runIfAsked() { exit(0) }

let app = Application.shared
app.name = tr("Disk Utility")
app.version = "0.1"
app.mainMenu = MainMenu.make()
app.onReopen = { DiskWindow.show() }
let files = AppService.files(CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-") })
AppService.start("org.larkspur.DiskUtility", files.isEmpty ? .activate : .open(files)) { request, token in
    DiskWindow.show(token: token)
    if case .open(let files) = request, let window = DiskWindow.current { files.forEach { Actions.openImage($0, window) } }
}
app.run()

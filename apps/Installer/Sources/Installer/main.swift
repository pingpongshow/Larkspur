import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

// The same program draws small pictures of files, locked in.
if Thumbnail.runIfAsked() { exit(0) }

// Brings Larkspur from the USB stick to a disk of this computer.
//   --welcome   is what the stick starts with: to try Larkspur, or to install it.
//               Ends when the user wants to try it, and the desktop follows.
let app = Application.shared
app.name = tr("Install Larkspur")
app.version = "0.1"
app.mainMenu = Menu([.file([]), .window([])])
let isWelcome = CommandLine.arguments.contains("--welcome")
if isWelcome {
    app.staysOpen = true
    Welcome.shared.show()
} else {
    app.onReopen = { InstallerWindow.show() }
    AppService.start("org.larkspur.Installer", .activate) { _, token in InstallerWindow.show(token: token) }
}
app.run()

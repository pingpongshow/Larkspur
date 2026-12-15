import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

// Pictures are read by a process of their own, which is this program again.
if Thumbnail.runIfAsked() { exit(0) }

let app = Application.shared
app.name = tr("Settings")
app.version = "0.1"
app.mainMenu = MainMenu.make()
app.onReopen = { SettingsWindow.open(nil) }
let displays = Displays()
Service.start(CommandLine.arguments.dropFirst().first { !$0.hasPrefix("-") }, inBackground: CommandLine.arguments.contains("--background"))
app.run()

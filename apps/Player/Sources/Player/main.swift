import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurMedia
import LarkspurSystem

// The same program draws small pictures of files, locked in.
if Thumbnail.runIfAsked() { exit(0) }

signal(SIGPIPE, SIG_IGN)
let app = Application.shared
app.name = tr("Player")
app.version = "0.1"
app.staysWithoutWindows = true
app.loop.acceptPosts()
app.mainMenu = MainMenu.make()
app.onReopen = { if PlayerWindow.all.isEmpty { Welcome.show() } }
app.onSettings = { SettingsWindow.show() }
app.shouldQuit = { PlayerWindow.all.forEach { $0.remember() }; return true }

let words = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("--") }
let addresses = words.filter { PlayerWindow.address($0) != nil }
let files = AppService.files(words.filter { PlayerWindow.address($0) == nil })
AppService.start("org.larkspur.Player", !addresses.isEmpty ? .action("address", addresses) : files.isEmpty ? .activate : .open(files)) { request, token in
    switch request {
    case .open(let files): PlayerWindow.open(files, token: token)
    case .action("address", let addresses): PlayerWindow.open(addresses.filter { PlayerWindow.address($0) != nil }, token: token)
    default: if let window = PlayerWindow.front ?? PlayerWindow.all.last { window.window.activate(token: token) } else { Welcome.show(token: token) }
    }
}
app.run()

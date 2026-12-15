import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

// The same program draws small pictures of files, locked in.
if Thumbnail.runIfAsked() { exit(0) }

signal(SIGPIPE, SIG_IGN)
let app = Application.shared
app.name = tr("Books")
app.version = "0.1"
app.loop.acceptPosts()
app.mainMenu = MainMenu.make()
app.onReopen = { if BookWindow.all.isEmpty { LibraryWindow.show() } }
app.onSettings = { SettingsWindow.show() }
app.shouldQuit = { BookWindow.saveAll(); Shelf.shared.saveNow(); return true }

/// Books are opened once the shelf knows where one was in them.
var waiting: [() -> Void] = []
func loaded(_ action: @escaping () -> Void) { if Shelf.shared.hasLoaded { action() } else { waiting.append(action) } }
let starting = Shelf.shared.observe { if Shelf.shared.hasLoaded, !waiting.isEmpty { let w = waiting; waiting = []; w.forEach { $0() } } }
Shelf.shared.start()
let files = AppService.files(CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("--") })
AppService.start("org.larkspur.Books", files.isEmpty ? .activate : .open(files)) { request, token in
    if case .open(let files) = request { loaded { files.compactMap(Shelf.shared.remember).forEach { BookWindow.open($0, token: token) } } } else { LibraryWindow.show(token: token) }
}
app.run()

import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

signal(SIGPIPE, SIG_IGN)
// Pictures are read by a process of its own, which is this program too.
if Thumbnail.runIfAsked() { exit(0) }
let app = Application.shared
app.name = tr("Photos")
app.version = "0.1"
app.loop.acceptPosts()
app.mainMenu = MainMenu.make()
app.onReopen = { PhotoWindow.show() }
app.onSettings = { SettingsWindow.show() }
app.shouldQuit = { Library.shared.saveNow(); return true }

/// Files that are opened with Photos join the library.
var starting: Observation? = Library.shared.observe {
    guard Library.shared.hasLoaded else { return }
    app.loop.schedule(after: 0) { if starting != nil { starting = nil; waiting.forEach { $0() }; waiting = []; Library.shared.tidy() } }
}
var waiting: [() -> Void] = []
func loaded(_ action: @escaping () -> Void) { if starting == nil { action() } else { waiting.append(action) } }
Library.shared.start()
let files = AppService.files(CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("--") })
AppService.start("org.larkspur.Photos", files.isEmpty ? .activate : .open(files)) { request, token in
    PhotoWindow.show(token: token)
    if case .open(let files) = request { loaded { PhotoWindow.current?.add(files) } }
}
app.run()

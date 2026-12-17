import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

// Its own yellow, as on the Mac, while the user keeps the usual blue.
Theme.ownAccent = .yellow
let app = Application.shared
app.name = tr("Notes")
app.version = "0.1"
app.staysWithoutWindows = true
app.loop.acceptPosts()
app.mainMenu = MainMenu.make()
app.onReopen = { NotesWindow.show() }
app.onSettings = { SettingsWindow.show() }
app.atEnd { NotesWindow.current?.editor.saveNow(); Lock.close() }
NotesSettings.store.onChange = { NotesWindow.current?.refresh(); MainMenu.refresh() }

func handle(_ request: AppService.Request, _ token: String?) {
    NotesWindow.show(token: token)
    guard let window = NotesWindow.current else { return }
    switch request {
    case .action("new", _): window.newNote()
    case .action("show", let words) where !words.isEmpty: window.reveal(words[0])
    case .open(let files): window.importNow(files)
    default: break
    }
}
// The bus starts it when somebody asks for something in it, which comes next.
if CommandLine.arguments.contains("--background") { AppService.serve("org.larkspur.Notes", handle) } else {
    let files = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-") }
    AppService.start("org.larkspur.Notes", CommandLine.arguments.contains("--new") ? .action("new", []) : files.isEmpty ? .activate : .open(Array(files)), handle)
}
Sync.shared.start()
app.run()

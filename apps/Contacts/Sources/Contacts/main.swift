import Foundation
import LarkspurBooks
@_spi(Shell) import LarkspurKit
import LarkspurSystem

// The same program draws small pictures of files, locked in.
if Thumbnail.runIfAsked() { exit(0) }

let app = Application.shared
app.name = tr("Contacts")
app.version = "0.1"
app.staysWithoutWindows = true
app.loop.acceptPosts()
app.mainMenu = MainMenu.make()
app.onReopen = { ContactsWindow.show() }
app.onSettings = { SettingsWindow.show() }
ContactsSettings.store.onChange = { ContactsWindow.current?.reload(); MainMenu.refresh() }
RegionSettings.store.onChange = { ContactsWindow.current?.refresh() }

/// What was asked for may need the address books, which are read first.
var waiting: Observation?
func loaded(_ action: @escaping () -> Void) {
    if Books.shared.hasLoaded { return action() }
    waiting = Books.shared.observe {
        guard Books.shared.hasLoaded else { return }
        // The window hears of it first.
        app.loop.schedule(after: 0) { waiting = nil; action() }
    }
}
let files = AppService.files(CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("--") })
func handle(_ request: AppService.Request, _ token: String?) {
    ContactsWindow.show(token: token)
    guard let window = ContactsWindow.current else { return }
    switch request {
    case .open(let files): loaded { Sheets.add(files, window) }
    case .action("show", let words) where words.count >= 2: loaded { window.reveal(book: words[0], item: words[1]) }
    case .action("new", _): loaded { window.create() }
    default: break
    }
}
// The bus starts it when somebody asks for something in it, which comes next.
if CommandLine.arguments.contains("--background") { AppService.serve("org.larkspur.Contacts", handle) } else {
    AppService.start("org.larkspur.Contacts", CommandLine.arguments.contains("--new") ? .action("new", []) : files.isEmpty ? .activate : .open(files), handle)
}
app.run()

import Foundation
import LarkspurBooks
@_spi(Shell) import LarkspurKit
import LarkspurSystem

// The same program draws small pictures of files, locked in.
if Thumbnail.runIfAsked() { exit(0) }

let app = Application.shared
app.name = tr("Reminders")
app.version = "0.1"
app.staysWithoutWindows = true
app.loop.acceptPosts()
Task.region = { RegionSettings.store.settings.calendar }
app.mainMenu = MainMenu.make()
app.onReopen = { RemindersWindow.show() }
app.onSettings = { SettingsWindow.show() }
RegionSettings.store.onChange = { RemindersWindow.current?.refresh() }

/// What was asked for may need the lists, which are read first.
var waiting: Observation?
func loaded(_ action: @escaping () -> Void) {
    if Books.shared.hasLoaded { return action() }
    waiting = Books.shared.observe {
        guard Books.shared.hasLoaded else { return }
        // The window hears of it first.
        app.loop.schedule(after: 0) { waiting = nil; action() }
    }
}
func handle(_ request: AppService.Request, _ token: String?) {
    RemindersWindow.show(token: token)
    guard let window = RemindersWindow.current else { return }
    switch request {
    case .action("show", let words) where words.count >= 2: loaded { window.reveal(book: words[0], item: words[1]) }
    case .action("new", _): loaded { window.create() }
    default: break
    }
}
// The bus starts it when somebody asks for something in it, which comes next.
if CommandLine.arguments.contains("--background") { AppService.serve("org.larkspur.Reminders", handle) } else {
    AppService.start("org.larkspur.Reminders", CommandLine.arguments.contains("--new") ? .action("new", []) : .activate, handle)
}
app.run()

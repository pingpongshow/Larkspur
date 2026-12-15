import Foundation
import LarkspurBooks
@_spi(Shell) import LarkspurKit
import LarkspurSystem

// The same program draws small pictures of files, locked in.
if Thumbnail.runIfAsked() { exit(0) }

let app = Application.shared
app.name = tr("Calendar")
app.version = "0.1"
app.staysWithoutWindows = true
app.loop.acceptPosts()
app.mainMenu = MainMenu.make()
app.onReopen = { CalendarWindow.show() }
app.onSettings = { SettingsWindow.show() }
CalendarSettings.store.onChange = { CalendarWindow.current?.reload(); MainMenu.refresh() }
RegionSettings.store.onChange = { CalendarWindow.current?.regionChanged() }

/// What was asked for may need the calendars, which are read first.
var waiting: Observation?
func loaded(_ action: @escaping () -> Void) {
    if Books.shared.hasLoaded { return action() }
    waiting = Books.shared.observe {
        guard Books.shared.hasLoaded else { return }
        // The window hears of it first.
        app.loop.schedule(after: 0) { waiting = nil; action() }
    }
}

let words = Array(CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("--") })
let isAddress = words.first.map { $0.lowercased().hasPrefix("webcal") } ?? false
let files = isAddress ? [] : AppService.files(words)
func handle(_ request: AppService.Request, _ token: String?) {
    CalendarWindow.show(token: token)
    guard let window = CalendarWindow.current else { return }
    switch request {
    case .open(let files): loaded { Sheets.add(files, window) }
    case .action("subscribe", let words): loaded { Sheets.subscribe(window, words.first ?? "") }
    case .action("show", let words) where words.count >= 3: loaded { window.reveal(book: words[0], item: words[1], id: words[2]) }
    case .action("new", _): loaded { window.createNext() }
    default: break
    }
}
// The bus starts it when somebody asks for something in it, which comes next.
if CommandLine.arguments.contains("--background") { AppService.serve("org.larkspur.Calendar", handle) } else {
    AppService.start("org.larkspur.Calendar", isAddress ? .action("subscribe", words) : CommandLine.arguments.contains("--new") ? .action("new", []) : files.isEmpty ? .activate : .open(files), handle)
}
app.run()

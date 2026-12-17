import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

// The same program draws small pictures of files, locked in.
if Thumbnail.runIfAsked() { exit(0) }

// Its own orange, as on the Mac, while the user keeps the usual blue.
Theme.ownAccent = .orange
let app = Application.shared
app.name = tr("Clock")
app.version = "0.1"
app.mainMenu = MainMenu.make()
app.onReopen = { ClockWindow.show() }

/// Without a window it goes on only while something is to ring.
func updateStay() { app.staysWithoutWindows = Ringer.shared.isBusy }
var starting = true
Ringer.shared.onChange = { if !starting { updateStay() } }
app.shouldQuit = {
    ClockWindow.current?.window.close()
    updateStay()
    return !app.staysWithoutWindows
}
func changed() {
    ClockWindow.current?.refresh()
    MainMenu.refreshers()
    Ringer.shared.check()
    MenuBarTimer.shared.update()
}
ClockSettings.store.onChange = changed
MenuBarTimer.shared.update()
RegionSettings.store.onChange = changed

func handle(_ request: AppService.Request, _ token: String?) {
    if case .action(let name, _) = request, let tab = Tab(rawValue: name) { ClockWindow.show(tab, token: token) } else { ClockWindow.show(token: token) }
}
app.staysWithoutWindows = true
if CommandLine.arguments.contains("--background") {
    AppService.serve(Ringer.id, handle)
    // Started by the bus, the call that it is for comes next.
    app.loop.schedule(after: 5) { starting = false; updateStay() }
    Ringer.shared.check()
} else {
    let words = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-") }
    AppService.start(Ringer.id, words.first.map { .action($0, []) } ?? .activate, starts: true) { request, token in
        handle(request, token)
        // It runs on its own, as there is no service.
        if starting { Ringer.shared.check(); app.loop.schedule(after: 0) { starting = false; updateStay() } }
    }
}
app.run()

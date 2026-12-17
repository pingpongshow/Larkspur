import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

// The same program draws small pictures of files, locked in.
if Thumbnail.runIfAsked() { exit(0) }

let app = Application.shared
app.name = tr("Terminal")
app.version = "0.1"
app.mainMenu = MainMenu.make()
app.dockMenu = Menu([MenuItem(tr("New Window")) { TerminalWindow.open(Job(folder: TerminalWindow.nextFolder)) }])
app.onSettings = { SettingsWindow.show() }
app.onReopen = { if TerminalWindow.all.isEmpty { TerminalWindow.open() } }
app.onModifiersChange = { TerminalWindow.front.map { w in [w.session.view] + (w.session.follower.map { [$0] } ?? []) }?.forEach { $0.updateLink(app.modifiers) } }
app.shouldQuit = {
    let work = TerminalWindow.all.flatMap(\.tabs).flatMap(\.work)
    if work.isEmpty { return true }
    TerminalWindow.ask(tr("Do you want to quit Terminal?"), work, tr("Quit"), on: nil) { app.quit() }
    return false
}
TerminalSettings.store.onChange = { TerminalWindow.settingsChanged(); SettingsWindow.refresh() }
Service.start(Request(Array(CommandLine.arguments.dropFirst())))
app.run()

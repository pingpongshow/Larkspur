import Foundation
@_spi(Shell) import LarkspurKit
@_spi(Shell) import LarkspurSystem

// The menu bar and the Dock: what the system itself shows. It is a
// program of its own, so that a mistake in it cannot take the windows down; the
// window server starts it again.

if Thumbnail.runIfAsked() { exit(0) }
ProcessInfo.processInfo.processName = "Larkspur"
let app = Application.shared
app.staysOpen = true
app.shouldQuit = { false }
app.mainMenu = Menu([])
let server = WindowServer()
server.connect()
let menuBar = MenuBar(server)
let dock = Dock(server)
let switcher = Switcher(server)
let search = SearchPanel(server)
Launcher.special["org.larkspur.Screenshot"] = { server.showCapturePanel() }
let overviewScreen = OverviewScreen(server)
overviewScreen.measure = { menuBar.measure($0) }
overviewScreen.announce = { menuBar.announce($0) }
Notifications.shared.openApp = { id in
    guard !id.isEmpty else { return }
    if let app = server.apps.first(where: { $0.id == id }) ?? server.apps.first(where: { $0.id.lowercased() == id.lowercased() }) { return app.perform(.activate) }
    if let entry = DesktopEntry.find(id) { Launcher.open(entry) }
}
Notifications.shared.start()
let updateNotices = UpdateNotices()
updateNotices.start()
SharePortal.shared.start(server)
if let session = ProcessInfo.processInfo.environment["LARKSPUR_SESSION"] { app.loop.schedule(after: 1.5) { LoginItems.open(session: session) } }
Authorization.shared.start()
KeyringQuestions.shared.start()
ScreenReader.shared.start()
Levels.shared.screen = { app.screens.first { $0.name == server.screen } ?? app.screens.first }
server.onMediaKey = { Levels.shared.key($0, pressed: $1, fine: $2) }
ScreenKeyboard.shared.screen = Levels.shared.screen
ScreenKeyboard.shared.measure = { menuBar.measure($0) }
ScreenKeyboard.shared.onShown = { dock.givesWayToKeyboard = $0 }
ScreenKeyboard.shared.start(server)
let autoRotation = AutoRotation()
autoRotation.start(server)
search.measure = { menuBar.measure($0) }
search.announce = { menuBar.announce($0) }
search.actions = { menuBar.systemActions }
switcher.measure = { menuBar.measure($0) }
switcher.badge = { dock.badge(of: $0) }
switcher.announce = { menuBar.announce($0) }
LaunchService.shared.onChange = { dock.refresh() }
LaunchService.shared.start()
server.onChange = {
    menuBar.refresh()
    dock.refresh()
    overviewScreen.refresh()
}
app.onScreensChange = {
    menuBar.updateScreens()
    dock.updateScreens()
    search.updateScreens()
    overviewScreen.refresh()
    ScreenKeyboard.shared.update()
}
Theme.onChange = {
    menuBar.themeChanged()
    LinuxSettings.followTheme()
}
LinuxSettings.followTheme()
let linuxSounds = { LinuxSettings.set("org.gnome.desktop.sound", [("event-sounds", SoundSettings.store.settings.effects ? "true" : "false")]) }
SoundSettings.store.onChange = linuxSounds
linuxSounds()
greetOnce()
app.run()

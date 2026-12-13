import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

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
let missionControl = MissionControl(server)
missionControl.measure = { menuBar.measure($0) }
missionControl.announce = { menuBar.announce($0) }
search.measure = { menuBar.measure($0) }
search.announce = { menuBar.announce($0) }
search.actions = { menuBar.systemActions }
switcher.measure = { menuBar.measure($0) }
switcher.badge = { dock.badge(of: $0) }
switcher.announce = { menuBar.announce($0) }
server.onChange = {
    menuBar.refresh()
    dock.refresh()
    missionControl.refresh()
}
app.onScreensChange = {
    menuBar.updateScreens()
    dock.updateScreens()
    search.updateScreens()
    missionControl.refresh()
}
greetOnce()
app.run()

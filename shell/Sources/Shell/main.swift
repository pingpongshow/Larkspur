import Foundation
@_spi(Shell) import LarkspurKit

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
server.onChange = {
    menuBar.refresh()
    dock.refresh()
}
app.onScreensChange = {
    menuBar.updateScreens()
    dock.updateScreens()
}
app.run()

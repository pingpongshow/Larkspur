import Foundation
@_spi(Shell) import LarkspurKit

// The menu bar, and in time the Dock: what the system itself shows. It is a
// program of its own, so that a mistake in it cannot take the windows down; the
// window server starts it again.

ProcessInfo.processInfo.processName = "Larkspur"
let app = Application.shared
app.staysOpen = true
app.shouldQuit = { false }
app.mainMenu = Menu([])
let server = WindowServer()
server.connect()
let menuBar = MenuBar(server)
app.run()

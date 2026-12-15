import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

// The same program draws small pictures of files, locked in.
if Thumbnail.runIfAsked() { exit(0) }

// Pictures and films of the screen. The window server starts this when the user
// asks for one, with a connection that no other program gets.
let app = Application.shared
app.name = tr("Screenshot")
app.staysOpen = true
app.loop.acceptPosts()
let connection = Connection()
guard connection.connect() else {
    FileHandle.standardError.write(Data("Only the window server starts this program. Press Command, Shift and 5.\n".utf8))
    exit(1)
}
let studio = Studio(connection)
app.run()

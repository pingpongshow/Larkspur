import CPam
import Foundation
@_spi(Shell) import LarkspurKit

// The lock screen of a session, and the login screen before there is one. The
// window server starts it and says which.
// A password is typed here. No other app of the same user may look into this program, and
// nothing of it is kept if it fails.
cp_keep_private()
Theme.fixedAppearance = .dark
let app = Application.shared
app.staysOpen = true
let connection = Connection()
guard connection.connect() else {
    FileHandle.standardError.write(Data("Only the window server starts the lock screen.\n".utf8))
    exit(1)
}
let screen = LockScreen(connection)
app.run()

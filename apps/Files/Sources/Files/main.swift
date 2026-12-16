import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

// Pictures are read by a process of their own, which is this program again.
if Thumbnail.runIfAsked() { exit(0) }

let app = Application.shared
// The same name in every language, as Finder has.
app.name = "Home"
app.version = "0.1"
// It stays, as the one that shows files for all other apps.
app.staysWithoutWindows = true
app.mainMenu = MainMenu.make()
app.onReopen = { if Browser.all.isEmpty { Browser.open(.folder(Place.home)) } }
app.shouldQuit = {
    guard Operations.shared.isWorking else { return true }
    Alert(tr("Files are still being copied or moved."), message: tr("If you quit now, what is not finished yet stays where it was."), style: .warning)
        .button(tr("Continue"), role: .cancel).button(tr("Quit"), role: .destructive) { app.quit() }.show()
    return false
}
FilesSettings.store.onChange = Browser.settingsChanged
Operations.shared.onArrival = Browser.arrived
Disks.shared.onChange = { gone in for browser in Browser.all { browser.disksChanged(gone) }; Desktop.shared?.update() }
Trash.shared.onChange = { for browser in Browser.all { browser.reloadSidebar() } }
Disks.shared.start()
// With it, the files on the desktop are shown, and the app is always there.
let showsDesktop = CommandLine.arguments.contains("--desktop")
if showsDesktop { app.staysOpen = true; Desktop.start() }
Service.start(CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-") }, inBackground: CommandLine.arguments.contains("--background"),
              inNewWindow: CommandLine.arguments.contains("--new-window"), withDesktop: showsDesktop)
app.run()
// The window server starts the one with the desktop again at once when it ends
// so, and the desktop is back with no windows open, as after a restart.
exit(showsDesktop ? 75 : 0)

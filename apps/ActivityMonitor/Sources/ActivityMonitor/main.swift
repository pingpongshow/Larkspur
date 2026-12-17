import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

// The same program draws small pictures of files, locked in.
if Thumbnail.runIfAsked() { exit(0) }

let app = Application.shared
app.name = tr("Activity Monitor")
app.version = "0.1"
app.mainMenu = MainMenu.make()
app.onReopen = { MonitorWindow.show() }
MonitorSettings.store.onChange = { MonitorWindow.current?.refresh(); Monitor.shared.settingsChanged(); ProcessorWindows.settingsChanged(); DockPicture.update() }
AppService.start("org.larkspur.ActivityMonitor", .activate) { _, token in
    Monitor.shared.start()
    DockPicture.start()
    MonitorWindow.show(token: token)
}
app.run()

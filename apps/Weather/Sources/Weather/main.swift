import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

// The same program draws small pictures of files, locked in.
if Thumbnail.runIfAsked() { exit(0) }

let app = Application.shared
app.name = tr("Weather")
app.version = "0.1"
app.mainMenu = MainMenu.make()
app.onReopen = { WeatherWindow.show() }
RegionSettings.store.onChange = { WeatherWindow.current?.refresh() }
AppService.start("org.larkspur.Weather", .activate) { _, token in WeatherWindow.show(token: token) }
app.run()

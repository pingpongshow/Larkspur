import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

let app = Application.shared
app.name = "Weather"
app.version = "0.1"
app.mainMenu = MainMenu.make()
app.onReopen = { WeatherWindow.show() }
RegionSettings.store.onChange = { WeatherWindow.current?.refresh() }
AppService.start("org.larkspur.Weather", .activate) { _, token in WeatherWindow.show(token: token) }
app.run()

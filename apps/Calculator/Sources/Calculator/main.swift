import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

// The same program draws small pictures of files, locked in.
if Thumbnail.runIfAsked() { exit(0) }

let app = Application.shared
app.name = tr("Calculator")
app.version = "0.1"
app.mainMenu = MainMenu.make()
app.onReopen = { CalculatorWindow.show() }
func settingsChanged() {
    (Writing.locale, Writing.groups) = (RegionSettings.store.settings.locale, CalculatorSettings.now.groupsDigits)
    CalculatorWindow.current?.settingsChanged()
}
CalculatorSettings.store.onChange = settingsChanged
RegionSettings.store.onChange = settingsChanged
settingsChanged()
AppService.start("org.larkspur.Calculator", .activate) { _, token in CalculatorWindow.show(token: token) }
app.run()

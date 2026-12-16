import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

enum MainMenu {
    private static let file = MenuItem.file([]), view = MenuItem.view([])
    static func refresh() {
        let settings = WeatherSettings.store.settings, chosen = WeatherWindow.current?.chosen
        file.submenu!.items = [MenuItem(tr("Add City…"), shortcut: Shortcut("n")) { WeatherWindow.show(); WeatherWindow.current?.startSearching() },
                               MenuItem(chosen.map { tr("Remove “\($0.name)”") } ?? tr("Remove"), isEnabled: chosen != nil) { if let chosen { WeatherSettings.store.change { $0.places.removeAll { $0 == chosen } } } }]
        func unit(_ title: String, _ unit: WeatherSettings.Unit) -> MenuItem { MenuItem(title, state: settings.usesFahrenheit == (unit == .fahrenheit) ? .on : .off) { WeatherSettings.store.change { $0.unit = unit } } }
        view.submenu!.items = [unit(tr("Celsius"), .celsius), unit(tr("Fahrenheit"), .fahrenheit), .separator] + settings.places.prefix(9).enumerated().map { i, place in
            MenuItem(place.name, shortcut: Shortcut(Character("\(i + 1)")), state: place == chosen ? .on : .off) { WeatherWindow.show(); WeatherWindow.current?.choose(place) }
        }
    }
    static func make() -> Menu {
        refresh()
        return Menu([file, view, .window([MenuItem(tr("Weather"), shortcut: Shortcut("0")) { WeatherWindow.show() }])])
    }
}

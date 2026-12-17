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
        var m = Measures.now
        m.choice = WeatherSettings()
        // The rest as on the Mac: each unit by itself, or as the region has it.
        func units<T: Equatable>(_ title: String, _ all: [T], _ regional: T, _ chosen: T?, _ name: (T) -> String, _ set: @escaping (inout WeatherSettings, T?) -> Void) -> MenuItem {
            MenuItem(title, submenu: Menu([MenuItem(tr("As in the Region (\(name(regional)))"), state: chosen == nil ? .on : .off) { WeatherSettings.store.change { set(&$0, nil) } }, .separator]
                + all.map { unit in MenuItem(name(unit), state: chosen == unit ? .on : .off) { WeatherSettings.store.change { set(&$0, unit) } } }))
        }
        let measures = [
            units(tr("Wind Speed"), WeatherSettings.Speed.allCases, m.speedIn, settings.speed, Measures.symbol) { $0.speed = $1 },
            units(tr("Rain and Snow"), WeatherSettings.Depth.allCases, m.depthIn, settings.depth, Measures.symbol) { $0.depth = $1 },
            units(tr("Pressure"), WeatherSettings.Pressure.allCases, m.pressureIn, settings.pressure, Measures.symbol) { $0.pressure = $1 },
            units(tr("Distance"), WeatherSettings.Distance.allCases, m.distanceIn, settings.distance, Measures.symbol) { $0.distance = $1 }]
        view.submenu!.items = [unit(tr("Celsius"), .celsius), unit(tr("Fahrenheit"), .fahrenheit)] + measures + [.separator] + settings.places.prefix(9).enumerated().map { i, place in
            MenuItem(place.name, shortcut: Shortcut(Character("\(i + 1)")), state: place == chosen ? .on : .off) { WeatherWindow.show(); WeatherWindow.current?.choose(place) }
        }
    }
    static func make() -> Menu {
        refresh()
        return Menu([file, view, .window([MenuItem(tr("Weather"), shortcut: Shortcut("0")) { WeatherWindow.show() }])])
    }
}

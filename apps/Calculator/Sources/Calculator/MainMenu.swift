import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

enum MainMenu {
    static func modes() -> [MenuItem] {
        Mode.allCases.enumerated().map { i, mode in
            MenuItem(mode.title, shortcut: Shortcut(Character("\(i + 1)")), state: CalculatorSettings.now.mode == mode ? .on : .off) { CalculatorSettings.store.change { $0.mode = mode } }
        }
    }
    static func make() -> Menu {
        func fill() -> [MenuItem] {
            let now = CalculatorSettings.now
            var out = modes() + [.separator, MenuItem(tr("Show History"), shortcut: Shortcut("y"), state: now.showsHistory ? .on : .off) { CalculatorSettings.store.change { $0.showsHistory.toggle() } },
                MenuItem(tr("Clear History"), isEnabled: !now.history.isEmpty) { CalculatorSettings.store.change { $0.history = [] } }, .separator,
                MenuItem(tr("Separators Between Thousands"), state: now.groupsDigits ? .on : .off) { CalculatorSettings.store.change { $0.groupsDigits.toggle() } },
                MenuItem(tr("Decimal Places"), submenu: Menu([MenuItem(tr("Automatic", context: "decimal places"), state: now.places < 0 ? .on : .off) { CalculatorSettings.store.change { $0.places = -1 } }, .separator]
                    + (0...15).map { n in MenuItem("\(n)", state: now.places == n ? .on : .off) { CalculatorSettings.store.change { $0.places = n } } }))]
            if now.mode == .scientific {
                out += [MenuItem(tr("Degrees"), state: now.usesDegrees ? .on : .off) { CalculatorSettings.store.change { $0.usesDegrees = true } },
                        MenuItem(tr("Radians"), state: now.usesDegrees ? .off : .on) { CalculatorSettings.store.change { $0.usesDegrees = false } }]
            }
            return out
        }
        let view = MenuItem.view([])
        view.submenu!.willOpen = { $0.items = fill() }
        view.submenu!.items = fill()
        return Menu([.file([]), .edit([]), view, .window([MenuItem(tr("Calculator"), shortcut: Shortcut("0")) { CalculatorWindow.show() }])])
    }
}

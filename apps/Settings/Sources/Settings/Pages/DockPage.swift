import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

final class DockPage: Page {
    private let store = DockSettings.store
    private static let edges: [DockSettings.Edge] = [.left, .bottom, .right]
    private var size: Slider!, zoom: Slider!, zooms: Switch!, hides: Switch!, bounces: Switch!, dots: Switch!, reveals: Switch!, place: SegmentedControl!, effect: SegmentedControl!

    override func build() {
        let now = store.settings
        size = Slider(now.size, in: 24...96) { [unowned self] v in store.change { $0.size = v.rounded() } }
        zoom = Slider(now.magnifiedSize, in: 32...128) { [unowned self] v in store.change { $0.magnifiedSize = v.rounded() } }
        zooms = Switch { [unowned self] on in store.change { $0.magnifies = on } }
        place = SegmentedControl([tr("Left"), tr("Bottom"), tr("Right")], selected: Self.edges.firstIndex(of: now.edge) ?? 1) { [unowned self] i in store.change { $0.edge = Self.edges[i] } }
        effect = SegmentedControl([tr("Magic Lamp"), tr("Scale")], selected: DockSettings.Effect.allCases.firstIndex(of: now.minimizeEffect) ?? 0) { [unowned self] i in
            store.change { $0.minimizeEffect = DockSettings.Effect.allCases[i] }
        }
        hides = Switch { [unowned self] on in store.change { $0.hides = on } }
        bounces = Switch { [unowned self] on in store.change { $0.bounces = on } }
        dots = Switch { [unowned self] on in store.change { $0.showsIndicators = on } }
        reveals = Switch { on in DesktopSettings.store.change { $0.clickShowsDesktop = on } }
        add(tr("Dock"), [
            Row(tr("Size"), share: 0.6, ends(size, tr("Small"), tr("Large"))),
            Row(tr("Magnification"), zooms),
            Row(tr("Magnified size"), share: 0.6, ends(zoom, tr("Small"), tr("Large"))),
            Row(tr("Position on screen"), place),
        ])
        add(nil, [
            Row(tr("Minimize windows with"), effect),
            Row(tr("Automatically hide and show the Dock"), hides),
            Row(tr("Animate opening apps"), bounces),
            Row(tr("Show indicators for open apps"), dots),
        ])
        add(tr("Desktops"), [
            Row(tr("Click the wallpaper to show the desktop"), reveals),
            LinkRow(tr("Shortcuts for Overview and desktops")) { [unowned self] in owner.go(to: .keyboard) },
        ], note: tr("Windows move aside, and another click on the wallpaper brings them back."))
    }
    override func refresh() {
        let now = store.settings
        size.set(now.size)
        zoom.set(now.magnifiedSize)
        (zooms.isEnabled, effect.isEnabled, zoom.isEnabled) = (!Theme.reducesMotion, !Theme.reducesMotion, now.magnifies && !Theme.reducesMotion)
        (zooms.isOn, hides.isOn, bounces.isOn, dots.isOn) = (now.magnifies, now.hides, now.bounces, now.showsIndicators)
        reveals.isOn = DesktopSettings.store.settings.clickShowsDesktop
        effect.select(DockSettings.Effect.allCases.firstIndex(of: now.minimizeEffect) ?? 0)
        place.select(Self.edges.firstIndex(of: now.edge) ?? 1)
    }
}

final class MenuBarPage: Page {
    private let store = StatusSettings.store
    private var switches: [(StatusPage, Switch)] = []
    private lazy var percent = Switch { [unowned self] on in store.change { $0.showsPercent = on } }
    override func build() {
        // Those that this computer has.
        let pages = StatusPage.allCases.filter {
            switch $0 {
            case .control: false
            case .sound, .weather: true
            case .wiFi: Network.shared.hasWiFi
            case .bluetooth: Bluetooth.shared.exists
            case .battery: Battery.shared.exists
            case .tailscale: Tailscale.shared.isTurnedOn
            }
        }
        switches = pages.map { page in (page, Switch { [unowned self] on in store.change { $0.shown[page.rawValue] = on == StatusSettings.isUsual(page) ? nil : on } }) }
        var rows: [View] = switches.map { Row($0.0.title, $0.1) }
        if Battery.shared.exists { rows.append(Row(tr("Show the battery percentage"), percent)) }
        add(tr("Show in the Menu Bar"), rows, note: tr("All but the weather are always in Control Center. The clock and Control Center stay at the end of the menu bar."))
    }
    override func refresh() {
        for (page, control) in switches { control.isOn = store.settings.shows(page) }
        percent.isOn = store.settings.showsPercent
    }
}

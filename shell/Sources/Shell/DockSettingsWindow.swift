import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// The choices for the Dock, until Larkspur has an app for all settings.
final class DockSettingsWindow {
    private let store: DockStore
    private weak var window: Window?
    private var size: Slider?, zoom: Slider?, zooms: Switch?, hides: Switch?, bounces: Switch?, dots: Switch?, place: SegmentedControl?, effect: SegmentedControl?
    private static let edges: [DockSettings.Edge] = [.left, .bottom, .right]

    init(_ store: DockStore) { self.store = store }

    func show() {
        if let window { return window.activate() }
        let now = store.settings
        let size = Slider(now.size, in: 24...96) { [unowned self] v in store.change { $0.size = v.rounded() } }
        let zoom = Slider(now.magnifiedSize, in: 32...128) { [unowned self] v in store.change { $0.magnifiedSize = v.rounded() } }
        let zooms = Switch(isOn: now.magnifies) { [unowned self] on in store.change { $0.magnifies = on } }
        let place = SegmentedControl(["Left", "Bottom", "Right"], selected: Self.edges.firstIndex(of: now.edge) ?? 1) { [unowned self] i in
            store.change { $0.edge = Self.edges[i] }
        }
        let effect = SegmentedControl(["Genie", "Scale"], selected: DockSettings.Effect.allCases.firstIndex(of: now.minimizeEffect) ?? 0) { [unowned self] i in
            store.change { $0.minimizeEffect = DockSettings.Effect.allCases[i] }
        }
        let hides = Switch(isOn: now.hides) { [unowned self] on in store.change { $0.hides = on } }
        let bounces = Switch(isOn: now.bounces) { [unowned self] on in store.change { $0.bounces = on } }
        let dots = Switch(isOn: now.showsIndicators) { [unowned self] on in store.change { $0.showsIndicators = on } }
        self.effect = effect
        (self.size, self.zoom, self.zooms, self.place, self.hides, self.bounces, self.dots) = (size, zoom, zooms, place, hides, bounces, dots)

        func row(_ title: String, _ control: View, stretches: Bool = false) -> Stack {
            control.accessibilityLabel = title
            let label = Label(title, font: Font(size: 13))
            let row = Stack(.horizontal, spacing: 16, stretches ? [label, control] : [label, Spacer(), control])
            return stretches ? row.stretching(control) : row
        }
        func ends(_ control: View, _ low: String, _ high: String) -> Stack {
            Stack(.horizontal, spacing: 8, [Label(low, font: Font(size: 11), isSecondary: true), control, Label(high, font: Font(size: 11), isSecondary: true)]).stretching(control)
        }
        size.accessibilityLabel = "Size"
        zoom.accessibilityLabel = "Magnified size"
        func wide(_ title: String, _ control: Stack) -> Stack { Stack(.horizontal, spacing: 24, [Label(title, font: Font(size: 13)), control]).stretching(control) }
        let stack = Stack(.vertical, spacing: 16, insets: Insets(20), alignment: .fill, [
            wide("Size", ends(size, "Small", "Large")),
            row("Magnification", zooms),
            wide("Magnified size", ends(zoom, "Small", "Large")),
            row("Position on screen", place),
            row("Minimize windows with", effect),
            row("Automatically hide and show the Dock", hides),
            row("Animate opening apps", bounces),
            row("Show indicators for open apps", dots),
        ])
        let width = 440.0, wanted = Size(width, stack.naturalSize(forWidth: width).height.rounded(.up))
        let window = Window(title: "Dock", size: wanted, minimumSize: wanted)
        stack.frame = Rect(size: wanted)
        window.content.addSubview(stack)
        self.window = window
        update()
    }

    /// Something else changed the settings, such as a menu.
    func update() {
        guard window != nil else { return }
        let now = store.settings
        size?.set(now.size)
        zoom?.set(now.magnifiedSize)
        zoom?.isEnabled = now.magnifies && !Theme.reducesMotion
        zooms?.isEnabled = !Theme.reducesMotion
        zooms?.isOn = now.magnifies
        hides?.isOn = now.hides
        bounces?.isOn = now.bounces
        dots?.isOn = now.showsIndicators
        effect?.select(DockSettings.Effect.allCases.firstIndex(of: now.minimizeEffect) ?? 0)
        effect?.isEnabled = !Theme.reducesMotion
        place?.select(Self.edges.firstIndex(of: now.edge) ?? 1)
    }
}

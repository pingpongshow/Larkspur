import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

final class BatteryPage: Page {
    private let battery = Battery.shared, modes = PowerModes.shared, status = StatusSettings.store
    private let level = Label("", font: Font(size: 13), isSecondary: true)
    private lazy var levelRow = Row(tr("Battery"), icon: Mark(.bolt), level)
    private lazy var percent = Switch { [unowned self] on in status.change { $0.showsPercent = on } }
    private lazy var mode = PopUpButton([]) { [unowned self] i in if modes.all.indices.contains(i) { modes.use(modes.all[i]) } }
    private lazy var modeRow = Row(tr("Energy"), note: tr("Low Power makes the battery last longer. High Power is for demanding work."), mode)
    private var card: Card!
    override func build() {
        card = add(nil, [levelRow])
        if battery.exists { add(nil, [Row(tr("Show the percentage in the menu bar"), percent)]) }
        watch(battery.observe { [unowned self] in refresh() })
        watch(modes.observe { [unowned self] in refresh() })
    }
    override func refresh() {
        card.show((battery.exists ? [levelRow] : []) + (modes.all.isEmpty ? [] : [modeRow]))
        level.text = battery.percent
        levelRow.setNote(battery.summary)
        levelRow.setNeedsLayout()
        percent.isOn = status.settings.showsPercent
        let titles = modes.all.map(\.title)
        if mode.choices != titles { mode.choices = titles }
        mode.selected = modes.all.firstIndex { $0 == modes.current } ?? 0
    }
}

final class AboutPage: Page {
    private final class Flower: View {
        override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 84, 84) }
        override func draw(_ canvas: Canvas) { canvas.draw(.larkspur, in: bounds, size: 84, weight: 1.1, theme.accent) }
    }
    override func build() {
        let computer = Computer(), name = Label("Larkspur", font: Font(size: 24, weight: 700), alignment: .center)
        name.isHeading = true
        add(Flower(), name, Label(computer.system, font: Font(size: 12), isSecondary: true, alignment: .center), View(frame: Rect(0, 0, 1, 6)))
        let rename = Button(tr("Rename…")) { [unowned self] in askForName() }
        nameRow = Row(tr("Name"), title, rename)
        watch(ComputerName.shared.observe { [unowned self] in refresh() })
        add(tr("This Computer"), [nameRow] + computer.parts.map { fact($0.0, $0.1) })
    }
    private let title = Label("", font: Font(size: 13), isSecondary: true, alignment: .trailing)
    private var nameRow: Row!
    override func refresh() {
        title.text = ComputerName.shared.name
        nameRow.setNeedsLayout()
    }
    private func askForName() {
        let field = TextField(ComputerName.shared.name, placeholder: tr("Name"))
        field.accessibilityLabel = tr("Name")
        let alert = Alert(tr("What should this computer be called?"), message: tr("Other computers in the network see this name."))
        alert.extra = field
        alert.button(tr("Rename")) { [unowned self] in
            let name = field.text.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, name != ComputerName.shared.name else { return }
            ComputerName.shared.rename(String(name.prefix(60))) { [weak self] in self?.report(tr("The name cannot be changed."), $0) }
        }
        alert.button(tr("Cancel"), role: .cancel)
        alert.show(on: owner.window).focus(field)
    }
    private func fact(_ title: String, _ value: String) -> Row { Row(title, Label(value, font: Font(size: 13), isSecondary: true, alignment: .trailing, maxLines: 2)) }
}

import Foundation
@_spi(Shell) import LarkspurKit

/// Adds a printer as on the Mac: one that was found nearby, or one by its address, with the
/// driver chosen by itself (Auto Select) or by the user. Settings and Print Center show it.
public final class AddPrinter {
    /// `added` gets the address of the printer, once it is set up.
    public static func show(on parent: Window, _ added: @escaping (String) -> Void = { _ in }) {
        let sheet = AddPrinter(parent, added)
        sheet.window.onClose = { [sheet] in sheet.stop() }
    }

    private struct Entry: Equatable { var uri: String, title: String, kind: String, place: String }
    private let printers = Printers.shared, added: (String) -> Void
    let window: Window
    private var entries: [Entry] = []
    private var watching: Observation?, timer: EventLoop.Timer?
    /// The name was typed, and stays when another printer is chosen.
    private var isNamed = false
    private var chosenDriver: Printers.Driver?, drivers: [Printers.Driver]?
    private var isAdding = false { didSet { refreshButtons() } }

    private let ways = SegmentedControl([tr("Nearby"), tr("Address")])
    private lazy var table = TableView([TableColumn(tr("Name"), width: 260, isFlexible: true) { [unowned self] in entries[$0].title },
                                        TableColumn(tr("Kind"), width: 130) { [unowned self] in entries[$0].kind }], style: .plain)
    private let address = TextField("", placeholder: tr("192.168.1.20 or printer.local"))
    private let way = PopUpButton([tr("IPP – Internet Printing Protocol"), tr("HP Jetdirect – Socket")])
    private let name = TextField("", placeholder: tr("Name")), place = TextField("", placeholder: tr("Optional"))
    private let use = PopUpButton([])
    private let problem = Label("", font: Font(size: 12), isSecondary: true, maxLines: 3)
    private lazy var addButton = Button(tr("Add"), style: .prominent) { [unowned self] in add() }
    private let nearby = View()
    private let byAddress = View()

    private init(_ parent: Window, _ added: @escaping (String) -> Void) {
        self.added = added
        let size = Size(560, 520)
        window = Window(title: tr("Add Printer"), size: size, minimumSize: size, kind: .sheet(on: parent))
        table.accessibilityLabel = tr("Printers")
        table.emptyMessage = tr("Looking for printers…")
        (address.accessibilityLabel, name.accessibilityLabel, place.accessibilityLabel, way.accessibilityLabel, use.accessibilityLabel) =
            (tr("Address"), tr("Name"), tr("Location", context: "printer"), tr("Protocol"), tr("Use", context: "printer"))
        let cancel = Button(tr("Cancel")) { [unowned window] in window.close() }
        (addButton.isDefault, cancel.isCancel) = (true, true)

        nearby.addSubview(table)
        let addressCard = Card([Row(tr("Address"), share: 0.62, address), Row(tr("Protocol"), share: 0.62, way)])
        let addressNote = Note(tr("Most modern printers can be added with their address, which is usually shown in the printer’s own settings. Older ones often need HP Jetdirect – Socket and a driver."))
        byAddress.addSubview(Stack(.vertical, spacing: 10, alignment: .fill, [addressCard, addressNote, Spacer()]))
        let pages = Pages([nearby, byAddress])
        let common = Card([Row(tr("Name"), share: 0.62, name), Row(tr("Location", context: "printer"), share: 0.62, place), Row(tr("Use", context: "printer"), share: 0.62, use)])
        let stack = Stack(.vertical, spacing: 14, insets: Insets(20), alignment: .fill, [
            Stack(.horizontal, [Spacer(), ways, Spacer()]), pages, common, problem, Stack(.horizontal, spacing: 8, [Spacer(), cancel, addButton]),
        ]).stretching(pages)
        window.content.addSubview(Filling(stack))
        byAddress.isHidden = true

        ways.onChange = { [unowned self] i in
            (nearby.isHidden, byAddress.isHidden) = (i != 0, i == 0)
            if i == 1 { window.focus(address) } else { table.focus() }
            say("")
            refreshButtons()
        }
        table.onSelect = { [unowned self] rows in
            guard let i = rows.first, entries.indices.contains(i) else { return refreshButtons() }
            if !isNamed { name.text = entries[i].title }
            if place.text.isEmpty { place.text = entries[i].place }
            say("")
            refreshButtons()
        }
        table.onOpen = { [unowned self] _ in add() }
        address.onChange = { [unowned self] text in
            if !isNamed { name.text = Printers.uri(for: text).flatMap { URL(string: $0)?.host } ?? "" }
            say("")
            refreshButtons()
        }
        address.onSubmit = { [unowned self] _ in add(); return true }
        name.onChange = { [unowned self] text in isNamed = !text.isEmpty; refreshButtons() }
        use.onChange = { [unowned self] i in
            if i == use.choices.count - 1 { chooseSoftware() } else { useChanged() }
        }
        showUse()
        watching = printers.observe { [weak self] in self?.refreshEntries() }
        printers.read()
        printers.lookForDevices()
        timer = Application.shared.loop.schedule(after: 5, every: 5) { [weak self] in
            self?.printers.read()
            self?.printers.lookForDevices()
        }
        refreshEntries()
        refreshButtons()
        table.focus()
    }
    private func stop() { timer?.cancel(); watching = nil }

    private func refreshEntries() {
        // Those that speak IPP need no driver; those found by CUPS's own programs may.
        let found = printers.all.filter { !$0.isAdded && !$0.uri.isEmpty }
        var new = found.map { Entry(uri: $0.uri, title: $0.title, kind: tr("Network"), place: $0.place) }
        for device in printers.devices where !found.contains(where: { !$0.model.isEmpty && $0.model == device.model }) {
            new.append(Entry(uri: device.uri, title: device.title, kind: device.isUSB ? tr("USB") : tr("Network"), place: device.place))
        }
        if printers.hasLooked { table.emptyMessage = tr("No printers were found. Add one by its address.") }
        guard new != entries else { return }
        let chosen = table.selectedRows.first.flatMap { entries.indices.contains($0) ? entries[$0].uri : nil }
        entries = new
        table.rowCount = entries.count
        table.reload()
        if let chosen, let i = entries.firstIndex(where: { $0.uri == chosen }) { table.selectedRows = [i] }
        refreshButtons()
    }

    // MARK: The driver

    /// Auto Select, the generic drivers, the one chosen, and Select Software… last.
    private var useChoices: [Printers.Use] {
        [.auto, .driver(.postScript), .driver(.pcl)] + (chosenDriver.map { [.driver($0)] } ?? [])
    }
    private func showUse(_ selected: Printers.Use = .auto) {
        use.choices = useChoices.map { if case .driver(let driver) = $0 { driver.title } else { tr("Auto Select") } } + [tr("Select Software…")]
        use.selected = useChoices.firstIndex(of: selected) ?? 0
    }
    private var chosenUse: Printers.Use { useChoices.indices.contains(use.selected) ? useChoices[use.selected] : .auto }
    private func useChanged() { say("") }
    private func chooseSoftware() {
        let before = chosenUse
        showUse(before)
        guard let drivers else {
            use.isEnabled = false
            Application.shared.loop.inBackground({ Printers.allDrivers() }) { [weak self] all in
                guard let self else { return }
                use.isEnabled = true
                guard !all.isEmpty else { return say(tr("No drivers can be found on this computer.")) }
                drivers = all
                chooseSoftware()
            }
            return
        }
        var chosen: Int?
        if case .driver(let driver) = before { chosen = drivers.firstIndex(of: driver) }
        Chooser(tr("Select Software"), list: tr("Drivers"), choices: drivers.map { ($0.title, $0.name) }, chosen: chosen, confirm: tr("Choose")) { [weak self] i in
            guard let self else { return }
            let driver = drivers[i]
            if ![Printers.Driver.postScript, .pcl].contains(driver) { chosenDriver = driver }
            showUse(.driver(driver))
            say("")
        }.show(on: window)
    }

    // MARK: Adding

    private var target: (uri: String, title: String)? {
        if ways.selected == 0 {
            guard let i = table.selectedRows.first, entries.indices.contains(i) else { return nil }
            return (entries[i].uri, entries[i].title)
        }
        let text = address.text.trimmingCharacters(in: .whitespaces)
        guard let uri = Printers.uri(for: text), let host = URL(string: uri)?.host else { return nil }
        // HP Jetdirect: the printer takes what it prints on port 9100, and needs a driver.
        return (way.selected == 1 && !text.contains("://") ? "socket://\(host)" : uri, host)
    }
    private func refreshButtons() {
        addButton.isEnabled = !isAdding && target != nil
        addButton.title = isAdding ? tr("Adding…") : tr("Add")
        for control in [ways, table, address, way, name, place, use] as [View] { (control as? Control)?.isEnabled = !isAdding }
    }
    private func say(_ text: String) {
        problem.text = text
        problem.color = text.isEmpty ? nil : Theme.current.destructive
        problem.superview?.setNeedsLayout()
    }
    private func add() {
        guard !isAdding else { return }
        guard let target else {
            if ways.selected == 1, !address.text.isEmpty { say(tr("This is not the address of a printer.")) }
            return
        }
        let title = name.text.trimmingCharacters(in: .whitespaces).isEmpty ? target.title : name.text.trimmingCharacters(in: .whitespaces)
        isAdding = true
        say("")
        printers.add(uri: target.uri, title: title, place: place.text.trimmingCharacters(in: .whitespaces), use: chosenUse) { [weak self] problem in
            guard let self else { return }
            isAdding = false
            // Nothing is said when the user changed their mind about the password.
            if problem == "" { return }
            if let problem { return say(problem) }
            added(target.uri)
            window.close()
        }
    }
}

/// Shows one of its views at a time, filling it.
private final class Pages: View {
    init(_ pages: [View]) { super.init(); pages.forEach(addSubview) }
    override func layout() { for page in subviews { page.frame = bounds; page.subviews.first?.frame = page.bounds } }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 400, 200) }
}

import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

final class PrintWindow {
    typealias Printer = Printers.Printer
    typealias Job = Printers.Job
    private(set) static var current: PrintWindow?
    static func show(token: String? = nil) {
        if current == nil { current = PrintWindow() }
        current!.window.activate(token: token)
    }
    enum Place: Hashable { case all, past, printer(String) }
    let window: Window
    private let side = SourceList<Place>(selected: .all), table: TableView, strip = PrinterStrip(), holder: PrintHolder, printers = Printers.shared
    private let add = ToolbarButton(.plus, tr("Add Printer")) {}, hold = ToolbarButton(.pause, tr("Wait")) {}, cancel = ToolbarButton(.cross, tr("Cancel")) {}, levels = ToolbarButton(.drop, tr("Supply Levels")) {}
    /// Printers being added, by address, and the one to show once it is there.
    private var adding: Set<String> = [], added: String?
    private var observation: Observation?, timer: EventLoop.Timer?, jobs: [Job] = [], chosen: Set<Int> = [], place = Place.all

    private init() {
        var job: (Int) -> Job? = { _ in nil }, printer: (String) -> String = { $0 }
        table = TableView([TableColumn(tr("Document"), width: 240, isFlexible: true, symbol: { _ in .document }, text: { job($0).map(Self.title) ?? "" }), TableColumn(tr("State"), width: 110, text: { job($0).map(Self.state) ?? "" }),
                           TableColumn(tr("Printer"), width: 150, text: { job($0).map { printer($0.printer) } ?? "" }), TableColumn(tr("Size"), width: 76, alignment: .trailing, text: { job($0).map { FileSize.text($0.size) } ?? "" }),
                           TableColumn(tr("From", context: "sender"), width: 90, text: { job($0)?.user ?? "" }), TableColumn(tr("Time"), width: 120, text: { job($0).map { Self.time($0.made) } ?? "" })])
        table.accessibilityLabel = tr("Documents")
        table.allowsMultipleSelection = true
        holder = PrintHolder(strip, table)
        window = Window(title: tr("Print Center"), size: Size(860, 480), minimumSize: Size(560, 320), toolbar: Toolbar(leading: [add], trailing: [levels, hold, cancel]), isFullHeight: true)
        window.content.addSubview(Filling(SplitView(side: SidebarBackground(side), main: BelowToolbar(holder), length: 200, limits: 160...320)))
        job = { [unowned self] in jobs.indices.contains($0) ? jobs[$0] : nil }
        printer = { [unowned self] id in printers.all.first { $0.id == id }?.title ?? id.replacingOccurrences(of: "_", with: " ") }
        side.accessibilityLabel = tr("Printers")
        side.onSelect = { [unowned self] in place = $0; chosen = []; refresh() }
        side.menuOf = { [unowned self] place in if case .printer(let id) = place, let one = printers.all.first(where: { $0.id == id }) { return Menu(items(of: one)) }; return nil }
        table.onSelect = { [unowned self] rows in chosen = Set(rows.compactMap { jobs.indices.contains($0) ? jobs[$0].id : nil }); tell() }
        table.rowMenu = { [unowned self] _ in Menu(jobItems()) }
        add.menuOnPress = { [unowned self] in Menu(addItems()) }
        hold.action = { [unowned self] in holdOrGo() }
        cancel.action = { [unowned self] in end() }
        levels.action = { [unowned self] in if let one = self.printer { showSupplies(of: one) } }
        strip.onPress = { [unowned self] printer in printer.isStopped ? resume(printer) : pause(printer) }
        observation = printers.observe { [unowned self] in refresh() }
        timer = Application.shared.loop.schedule(after: 0, every: 2) { [unowned self] in printers.read() }
        window.onClose = { [unowned self] in timer?.cancel(); observation = nil; Self.current = nil }
        refresh()
        side.focus()
    }
    static func title(_ job: Job) -> String { job.title.isEmpty ? tr("Document") : job.title }
    static func state(_ job: Job) -> String {
        switch job.end { case .printed: tr("Printed"); case .cancelled: tr("Canceled"); case .failed: tr("Failed"); case nil: job.isHeld ? tr("Held") : job.isPrinting ? tr("Printing") : tr("Waiting") }
    }
    static func time(_ date: Date) -> String { Calendar.current.isDateInToday(date) ? date.formatted(date: .omitted, time: .shortened) : date.formatted(.dateTime.month(.abbreviated).day().hour().minute()) }
    private var chosenJobs: [Job] { jobs.filter { chosen.contains($0.id) } }
    private var printer: Printer? { if case .printer(let id) = place { printers.all.first { $0.id == id } } else { nil } }

    private func refresh() {
        // Added printers show, to be managed. Those that are only somewhere in the network are no concern here, until something is printed on them.
        let mine = printers.all.filter { one in one.isAdded || one.isPrinting || printers.jobs.contains { $0.printer == one.id } }
        let count = printers.jobs.count
        side.groups = [("", [.init(.all, tr("Waiting"), .list, note: count == 0 ? "" : "\(count)"), .init(.past, tr("Printed"), .check)]),
                       (tr("Printers"), mine.map { one in let n = printers.jobs.filter { $0.printer == one.id }.count; return .init(.printer(one.id), one.title, one.isStopped || one.problem != nil ? .warning : .printer, note: n == 0 ? "" : "\(n)") })]
        if case .printer(let id) = place, !mine.contains(where: { $0.id == id }) { (place, side.selected) = (.all, .all) }
        if let uri = added, let new = mine.first(where: { $0.uri == uri }) { (added, place, chosen) = (nil, .printer(new.id), []); side.selected = place }
        jobs = switch place { case .all: printers.jobs; case .past: printers.past; case .printer(let id): printers.jobs.filter { $0.printer == id } }
        chosen.formIntersection(jobs.map(\.id))
        table.emptyMessage = !printers.hasLooked ? "" : !printers.exists ? tr("The service for printing does not run.") : place == .past ? tr("Nothing was printed yet.") : !printers.all.contains(where: \.isAdded) ? tr("No printer has been added. Add one with the + button.") : tr("Nothing is waiting to be printed.")
        table.refresh(count: jobs.count, selected: IndexSet(jobs.indices.filter { chosen.contains(jobs[$0].id) }))
        strip.show(printer)
        holder.setNeedsLayout()
        window.title = printer?.title ?? (place == .past ? tr("Printed") : tr("Print Center"))
        tell()
    }
    private func tell() {
        let chosen = chosenJobs, waiting = chosen.filter { $0.end == nil }
        (hold.isEnabled, cancel.isEnabled) = (!waiting.isEmpty, !waiting.isEmpty)
        hold.symbol = !waiting.isEmpty && waiting.allSatisfy(\.isHeld) ? .play : .pause
        hold.accessibilityLabel = !waiting.isEmpty && waiting.allSatisfy(\.isHeld) ? tr("Go On") : tr("Hold")
        cancel.accessibilityLabel = tr("Cancel Printing")
        levels.isEnabled = printer != nil
        MainMenu.refresh()
    }

    // MARK: What can be done

    func jobItems() -> [MenuItem] {
        let waiting = chosenJobs.filter { $0.end == nil }, isHeld = !waiting.isEmpty && waiting.allSatisfy(\.isHeld)
        return [MenuItem(isHeld ? tr("Go On") : tr("Hold"), isEnabled: !waiting.isEmpty) { [weak self] in self?.holdOrGo() }, MenuItem(tr("Print Next"), isEnabled: waiting.count == 1 && !waiting[0].isPrinting && !isHeld) { [weak self] in self?.change { $0.hurry($1, $2) } },
                .separator, MenuItem(tr("Cancel Printing"), shortcut: Shortcut(.deleteBackward), isEnabled: !waiting.isEmpty) { [weak self] in self?.end() }]
    }
    func printerItems() -> [MenuItem] {
        let chosen = printer.map(items) ?? [MenuItem(tr("No Printer Is Selected"), isEnabled: false) {}]
        return [MenuItem(tr("Add Printer"), submenu: Menu(addItems())), .separator] + chosen
    }
    private func items(of printer: Printer) -> [MenuItem] {
        var items = [MenuItem(printer.isStopped ? tr("Go On Printing") : tr("Pause Printer"), isEnabled: printer.isAdded) { [weak self] in printer.isStopped ? self?.resume(printer) : self?.pause(printer) },
                     MenuItem(tr("Supply Levels…")) { [weak self] in self?.showSupplies(of: printer) },
                     MenuItem(tr("Print Test Page")) { [weak self] in self?.printers.printTestPage(printer) { self?.done(tr("The page can’t be printed."), $0) } },
                     MenuItem(tr("Use as Default"), isEnabled: !printer.isUsual) { [weak self] in self?.printers.makeUsual(printer) { self?.done(tr("The default printer can’t be changed."), $0) } }]
        if printer.isAdded {
            items += [.separator, MenuItem(tr("Rename…")) { [weak self] in self?.askForName(printer) }, MenuItem(tr("Remove Printer…")) { [weak self] in self?.askToRemove(printer) }]
        }
        return items + [.separator, MenuItem(tr("Printer Settings…")) { SettingsApp.open(.printers) }]
    }

    /// How much ink or toner is left, as the printer says.
    private func showSupplies(of printer: Printer) {
        Application.shared.loop.inBackground({ Printers.supplies(of: printer) }) { [weak self] supplies in
            guard let self else { return }
            let alert = Alert(tr("Supply Levels of “\(printer.title)”"), message: supplies.isEmpty ? tr("The printer does not tell how much is left.") : "", style: .message)
            if !supplies.isEmpty { alert.extra = SupplyList(supplies) }
            alert.button(tr("OK"), role: .normal).show(on: window)
        }
    }

    // MARK: Adding and removing printers

    /// The printers in the network that are not added yet, and a way to add one by its address.
    func addItems() -> [MenuItem] {
        let found = printers.all.filter { !$0.isAdded && !$0.uri.isEmpty }
        var items = found.map { one in
            MenuItem(adding.contains(one.uri) ? tr("Adding “\(one.title)”…") : one.title, isEnabled: !adding.contains(one.uri)) { [weak self] in self?.add(one.uri, one.title) }
        }
        if items.isEmpty { items = [MenuItem(printers.hasLooked ? tr("No Printer Found in This Network") : tr("Looking for Printers…"), isEnabled: false) {}] }
        return items + [.separator, MenuItem(tr("Add by Address…")) { [weak self] in self?.askForAddress() }]
    }
    private func add(_ uri: String, _ title: String) {
        adding.insert(uri)
        MainMenu.refresh()
        printers.add(uri: uri, title: title) { [weak self] problem in
            guard let self else { return }
            adding.remove(uri)
            // The new printer is chosen when the list has it, so what it does can be seen at once.
            if problem == nil { added = uri }
            done(tr("“\(title)” can’t be added."), problem)
        }
    }
    private func askForAddress(_ text: String = "", _ name: String = "", _ problem: String = tr("Most modern printers can be added with their address. It is usually shown in the printer’s own settings.")) {
        let address = TextField(text, placeholder: tr("192.168.1.20 or printer.local")), title = TextField(name, placeholder: tr("Name"))
        (address.accessibilityLabel, title.accessibilityLabel) = (tr("Address"), tr("Name"))
        let alert = Alert(tr("Add a printer."), message: problem)
        alert.extra = Stack(.vertical, spacing: 8, alignment: .fill, [address, title])
        alert.button(tr("Add")) { [unowned self] in
            guard let uri = Printers.uri(for: address.text) else { return askForAddress(address.text, title.text, tr("This is not the address of a printer.")) }
            let name = title.text.trimmingCharacters(in: .whitespaces)
            add(uri, name.isEmpty ? URL(string: uri)?.host ?? tr("Printer") : name)
        }
        alert.button(tr("Cancel"), role: .cancel)
        alert.show(on: window).focus(address)
    }
    private func askForName(_ printer: Printer) {
        let field = TextField(printer.title, placeholder: tr("Name"))
        field.accessibilityLabel = tr("Name")
        let alert = Alert(tr("What should the printer be called?"))
        alert.extra = field
        alert.button(tr("Rename")) { [unowned self] in
            let name = field.text.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, name != printer.title else { return }
            printers.rename(printer, name) { [weak self] in self?.done(tr("The name can’t be changed."), $0) }
        }
        alert.button(tr("Cancel"), role: .cancel)
        alert.show(on: window).focus(field)
    }
    private func askToRemove(_ printer: Printer) {
        Alert(tr("Remove “\(printer.title)”?"), message: tr("What still waits to be printed there is canceled."))
            .button(tr("Remove")) { [unowned self] in printers.remove(printer) { [weak self] in self?.done(tr("The printer can’t be removed."), $0) } }
            .button(tr("Cancel"), role: .cancel).show(on: window)
    }
    private func done(_ title: String, _ problem: String?) {
        printers.read()
        // Nothing is said about what the user stopped.
        if let problem, !problem.isEmpty { Alert(title, message: problem, style: .warning).show(on: window) }
    }
    private func change(_ action: (Printers, Job, @escaping (String?) -> Void) -> Void) {
        for job in chosenJobs where job.end == nil { action(printers, job) { [weak self] in self?.done(tr("“\(Self.title(job))” can’t be changed."), $0) } }
    }
    private func holdOrGo() { let isHeld = chosenJobs.filter { $0.end == nil }.allSatisfy(\.isHeld); change { $0.hold($1, !isHeld, $2) } }
    private func end() { change { $0.cancel($1, $2) } }
    private func pause(_ printer: Printer) { printers.pause(printer) { [weak self] in self?.done(tr("The printer can’t be paused."), $0) } }
    private func resume(_ printer: Printer) { printers.resume(printer) { [weak self] in self?.done(tr("The printer can’t go on."), $0) } }
}

/// Above the list: the printer that was chosen, and how it is.
private final class PrinterStrip: View {
    var onPress: (Printers.Printer) -> Void = { _ in }
    private var printer: Printers.Printer?
    private let title = Label("", font: Font(size: 13, weight: 600)), note = Label("", font: Font(size: 11.5), isSecondary: true)
    private lazy var button = Button(tr("Pause")) { [unowned self] in if let printer { onPress(printer) } }
    init() { super.init(); for view in [title, note, button] as [View] { addSubview(view) } }
    var height: Double { isHidden ? 0 : 52 }
    func show(_ new: Printers.Printer?) {
        (printer, isHidden) = (new, new == nil)
        guard let new else { return }
        title.text = new.model.isEmpty ? new.title : new.model
        note.text = [new.problem, new.isStopped ? tr("Paused") : new.isPrinting ? tr("Printing") : tr("Ready"), new.place.isEmpty ? nil : new.place].compactMap { $0 }.joined(separator: " · ")
        (button.title, button.isHidden) = (new.isStopped ? tr("Go On Printing") : tr("Pause"), !new.isAdded)
        setNeedsLayout()
    }
    override func draw(_ canvas: Canvas) { canvas.fill(bounds, theme.windowBackground); canvas.fill(Rect(0, bounds.height - 1, bounds.width, 1), theme.separator) }
    override func layout() {
        let rtl = Theme.isRightToLeft, size = button.naturalSize(), w = bounds.width - size.width - 46
        title.frame = Rect(rtl ? size.width + 32 : 14, 9, w, 18)
        note.frame = Rect(rtl ? size.width + 32 : 14, 28, w, 16)
        button.frame = Rect(rtl ? 14 : bounds.width - 14 - size.width, (bounds.height - size.height) / 2, size.width, size.height)
    }
}
private final class PrintHolder: View {
    private let strip: PrinterStrip, table: View
    init(_ strip: PrinterStrip, _ table: View) { (self.strip, self.table) = (strip, table); super.init(); addSubview(table); addSubview(strip) }
    override func layout() {
        strip.frame = Rect(0, 0, bounds.width, strip.height)
        table.frame = Rect(0, strip.height, bounds.width, max(0, bounds.height - strip.height))
    }
}

enum MainMenu {
    private static let job = MenuItem(tr("Document"), submenu: Menu([])), printer = MenuItem(tr("Printer"), submenu: Menu([]))
    static func refresh() {
        let window = PrintWindow.current
        job.submenu!.items = window?.jobItems() ?? [MenuItem(tr("No Document Is Selected"), isEnabled: false) {}]
        printer.submenu!.items = window?.printerItems() ?? [MenuItem(tr("No Printer Is Selected"), isEnabled: false) {}]
    }
    static func make() -> Menu { refresh(); return Menu([.file([]), .edit([]), job, printer, .window([MenuItem(tr("Print Center"), shortcut: Shortcut("0")) { PrintWindow.show() }])]) }
}

/// A bar for each supply, as on the Mac.
private final class SupplyList: View {
    private let supplies: [Printers.Supply]
    private var names: [CachedText], values: [CachedText]
    init(_ supplies: [Printers.Supply]) {
        self.supplies = supplies
        names = supplies.map { _ in CachedText() }
        values = supplies.map { _ in CachedText() }
        super.init()
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 300, Double(supplies.count) * 44) }
    private static func value(_ supply: Printers.Supply) -> String { supply.level.map { tr("\(Int(($0 * 100).rounded()))%") } ?? tr("Unknown", context: "level") }
    override func draw(_ canvas: Canvas) {
        let rtl = Theme.isRightToLeft, w = bounds.width
        for (i, supply) in supplies.enumerated() {
            let y = Double(i) * 44
            names[i].draw(supply.name, in: Rect(0, y + 2, w - 60, 18), font: Font(size: 12.5, weight: 600), color: theme.text, alignment: rtl ? .trailing : .leading, on: canvas)
            values[i].draw(Self.value(supply), in: Rect(rtl ? 0 : w - 60, y + 2, 60, 18), font: Font(size: 12), color: theme.secondaryText, alignment: rtl ? .leading : .trailing, on: canvas)
            let bar = Rect(0, y + 24, w, 8)
            canvas.fill(bar, radius: 4, theme.text.opacity(0.1))
            guard let level = supply.level else { continue }
            let low = !supply.isWaste && level < 0.15, full = supply.isWaste && level > 0.85
            let color = low || full ? Color(hex: 0xE5493A) : supply.color.flatMap { Color(hex: UInt32($0.dropFirst(), radix: 16) ?? 0) } ?? theme.secondaryText
            let width = max(level > 0 ? 8 : 0, w * level)
            canvas.fill(Rect(rtl ? w - width : 0, bar.y, width, 8), radius: 4, color)
            if color.r + color.g + color.b < 0.3, Theme.appearance == .dark { canvas.stroke(Shape("M \(rtl ? w - width : 0) \(bar.y + 0.5) H \((rtl ? w - width : 0) + width)"), width: 1, theme.text.opacity(0.25)) }
        }
    }
    override var accessibility: Accessibility? {
        var out = Accessibility(.list, label: tr("Supply Levels"))
        out.description = supplies.map { "\($0.name): \(Self.value($0))" }.joined(separator: "; ")
        return out
    }
}

extension Symbol {
    static let drop = Symbol(path: "M10 3 C10 3 4.6 9.2 4.6 12.4 A5.4 5.4 0 0 0 15.4 12.4 C15.4 9.2 10 3 10 3 Z")
}

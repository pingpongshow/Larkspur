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
    private let hold = ToolbarButton(.pause, tr("Wait")) {}, cancel = ToolbarButton(.cross, tr("Cancel")) {}
    private var observation: Observation?, timer: EventLoop.Timer?, jobs: [Job] = [], chosen: Set<Int> = [], place = Place.all

    private init() {
        var job: (Int) -> Job? = { _ in nil }, printer: (String) -> String = { $0 }
        table = TableView([TableColumn(tr("Document"), width: 240, isFlexible: true, symbol: { _ in .document }, text: { job($0).map(Self.title) ?? "" }), TableColumn(tr("State"), width: 110, text: { job($0).map(Self.state) ?? "" }),
                           TableColumn(tr("Printer"), width: 150, text: { job($0).map { printer($0.printer) } ?? "" }), TableColumn(tr("Size"), width: 76, alignment: .trailing, text: { job($0).map { FileSize.text($0.size) } ?? "" }),
                           TableColumn(tr("From", context: "sender"), width: 90, text: { job($0)?.user ?? "" }), TableColumn(tr("Time"), width: 120, text: { job($0).map { Self.time($0.made) } ?? "" })])
        table.accessibilityLabel = tr("Documents")
        table.allowsMultipleSelection = true
        holder = PrintHolder(strip, table)
        window = Window(title: tr("Print Center"), size: Size(860, 480), minimumSize: Size(560, 320), toolbar: Toolbar(trailing: [hold, cancel]), isFullHeight: true)
        window.content.addSubview(Filling(SplitView(side: SidebarBackground(side), main: BelowToolbar(holder), length: 200, limits: 160...320)))
        job = { [unowned self] in jobs.indices.contains($0) ? jobs[$0] : nil }
        printer = { [unowned self] id in printers.all.first { $0.id == id }?.title ?? id.replacingOccurrences(of: "_", with: " ") }
        side.accessibilityLabel = tr("Printers")
        side.onSelect = { [unowned self] in place = $0; chosen = []; refresh() }
        side.menuOf = { [unowned self] place in if case .printer(let id) = place, let one = printers.all.first(where: { $0.id == id }) { return Menu(items(of: one)) }; return nil }
        table.onSelect = { [unowned self] rows in chosen = Set(rows.compactMap { jobs.indices.contains($0) ? jobs[$0].id : nil }); tell() }
        table.rowMenu = { [unowned self] _ in Menu(jobItems()) }
        hold.action = { [unowned self] in holdOrGo() }
        cancel.action = { [unowned self] in end() }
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
        // Those that are only somewhere in the network are no concern here, until something is printed on them.
        let mine = printers.all.filter { one in one.isAdded || one.isPrinting || printers.jobs.contains { $0.printer == one.id } }
        let count = printers.jobs.count
        side.groups = [("", [.init(.all, tr("Waiting"), .list, note: count == 0 ? "" : "\(count)"), .init(.past, tr("Printed"), .check)]),
                       (tr("Printers"), mine.map { one in let n = printers.jobs.filter { $0.printer == one.id }.count; return .init(.printer(one.id), one.title, one.isStopped || one.problem != nil ? .warning : .printer, note: n == 0 ? "" : "\(n)") })]
        if case .printer(let id) = place, !mine.contains(where: { $0.id == id }) { (place, side.selected) = (.all, .all) }
        jobs = switch place { case .all: printers.jobs; case .past: printers.past; case .printer(let id): printers.jobs.filter { $0.printer == id } }
        chosen.formIntersection(jobs.map(\.id))
        table.emptyMessage = !printers.hasLooked ? "" : !printers.exists ? tr("The service for printing does not run.") : place == .past ? tr("Nothing was printed yet.") : tr("Nothing is waiting to be printed.")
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
        MainMenu.refresh()
    }

    // MARK: What can be done

    func jobItems() -> [MenuItem] {
        let waiting = chosenJobs.filter { $0.end == nil }, isHeld = !waiting.isEmpty && waiting.allSatisfy(\.isHeld)
        return [MenuItem(isHeld ? tr("Go On") : tr("Hold"), isEnabled: !waiting.isEmpty) { [weak self] in self?.holdOrGo() }, MenuItem(tr("Print Next"), isEnabled: waiting.count == 1 && !waiting[0].isPrinting && !isHeld) { [weak self] in self?.change { $0.hurry($1, $2) } },
                .separator, MenuItem(tr("Cancel Printing"), shortcut: Shortcut(.deleteBackward), isEnabled: !waiting.isEmpty) { [weak self] in self?.end() }]
    }
    func printerItems() -> [MenuItem] { printer.map(items) ?? [MenuItem(tr("No Printer Is Selected"), isEnabled: false) {}] }
    private func items(of printer: Printer) -> [MenuItem] {
        [MenuItem(printer.isStopped ? tr("Go On Printing") : tr("Pause Printer"), isEnabled: printer.isAdded) { [weak self] in printer.isStopped ? self?.resume(printer) : self?.pause(printer) },
         MenuItem(tr("Print Test Page")) { [weak self] in self?.printers.printTestPage(printer) { self?.done(tr("The page can’t be printed."), $0) } }, .separator, MenuItem(tr("Printer Settings…")) { SettingsApp.open(.printers) }]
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

import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

final class LogsWindow {
    private(set) static var current: LogsWindow?
    static func show(token: String? = nil) {
        if current == nil { current = LogsWindow() }
        current!.window.activate(token: token)
    }
    typealias Source = Question.Source
    let window: Window
    private let live = ToolbarButton(.pause, tr("Pause")) {}, clear = ToolbarButton(.trash, tr("Clear")) {}, save = ToolbarButton(.export, tr("Save Messages")) {}, search = SearchField(tr("Search Messages"))
    private let side = SourceList<Source>(), table: TableView, foot: ReportView, strip = FilterStrip(), holder: LogsHolder, journal = Journal()
    private(set) var question = Question()
    private(set) var isLive = true
    private var reports: [Report] = [], chosen: Set<String> = []
    private var isWhole = false, isReading = false, hasEarlier = true, typing: EventLoop.Timer?, starts: [(id: String, from: Date)] = []
    /// More than anyone reads; what is older can be fetched again.
    private static let most = 60_000

    private init() {
        var row: (Int) -> Report? = { _ in nil }
        let kind = TableColumn(tr("Type"), width: 94, text: { row($0).flatMap { $0.kind == .note ? nil : $0.kind.title } ?? "" })
        kind.mark = { row($0)?.kind.color($1) }
        table = TableView([kind, TableColumn(tr("Time"), width: 128, text: { row($0).map { Report.stamp($0.time) } ?? "" }), TableColumn(tr("From", context: "source"), width: 150, text: { row($0)?.name ?? "" }),
                           TableColumn(tr("Message", context: "log"), width: 400, isFlexible: true, text: { row($0).map { $0.message.split(separator: "\n").first.map(String.init) ?? "" } ?? "" })], rowHeight: 22)
        table.accessibilityLabel = tr("Messages", context: "log")
        table.allowsMultipleSelection = true
        foot = ReportView()
        holder = LogsHolder(strip, SplitView(side: foot, main: table, edge: .bottom, length: 170, limits: 90...500))
        window = Window(title: tr("Logs"), size: Size(1000, 640), minimumSize: Size(640, 400), toolbar: Toolbar(trailing: [live, clear, save], search: search), isFullHeight: true)
        window.content.addSubview(Filling(SplitView(side: SidebarBackground(side), main: BelowToolbar(holder), length: 190, limits: 150...300)))
        row = { [unowned self] in reports.indices.contains($0) ? reports[$0] : nil }
        side.accessibilityLabel = tr("Sources")
        side.selected = .all
        side.onSelect = { [unowned self] source in question.source = source; ask() }
        table.onSelect = { [unowned self] rows in
            chosen = Set(rows.compactMap { reports.indices.contains($0) ? reports[$0].cursor : nil })
            foot.show(rows.count == 1 ? reports[rows.first!] : nil)
        }
        table.onScroll = { [unowned self] in if table.isAtStart { earlier() } }
        table.onCopy = { [unowned self] rows in Clipboard.shared.copy(rows.map { reports[$0].line }.joined(separator: "\n")) }
        table.rowMenu = { [unowned self] rows in
            guard let first = rows.first, reports.indices.contains(first) else { return nil }
            let name = reports[first].name, program = reports[first].facts["COREDUMP_EXE"] ?? reports[first].facts["_EXE"]
            return Menu([MenuItem(tr("Copy")) { [unowned self] in table.onCopy?(rows) }, .separator, MenuItem(tr("Show Only “\(name)”")) { [unowned self] in only(name) },
                         MenuItem(tr("Show Program in Home"), isEnabled: program != nil) { FilesApp.show([program!]) }])
        }
        search.onChange = { [unowned self] text in
            typing?.cancel()
            typing = Application.shared.loop.schedule(after: 0.35) { [unowned self] in look(for: text) }
        }
        search.onEnter = { [unowned self] in typing?.cancel(); look(for: search.text); table.focus() }
        search.onLeave = { [unowned self] in table.focus() }
        live.action = { [unowned self] in toggle() }
        clear.action = { [unowned self] in empty() }
        save.action = { [unowned self] in keep() }
        strip.onClear = { [unowned self] in only(nil) }
        window.onClose = { [unowned self] in typing?.cancel(); journal.stop(); Self.current = nil }
        build()
        Application.shared.loop.inBackground({ Journal.starts() }) { [weak self] in self?.starts = $0; self?.build() }
        ask()
        table.focus()
    }
    private func build() {
        side.groups = [(tr("Messages", context: "log"), [.init(.all, tr("All Messages", context: "log"), .list), .init(.errors, tr("Warnings and Errors"), .warning), .init(.crashes, tr("Crashes"), .bolt)]),
                       (tr("Sources"), [.init(.apps, tr("Apps"), .grid), .init(.system, tr("System"), .computer), .init(.kernel, tr("Kernel"), .chip)]),
                       (tr("Since the Computer Started"), starts.prefix(12).enumerated().map { i, start in .init(.start(start.id), i == 0 ? tr("This Time") : start.from.formatted(.dateTime.month(.abbreviated).day().hour().minute()), .power) })]
    }

    // MARK: Reading

    private func look(for words: String) { if question.words != words { question.words = words; ask() } }
    private func ask() {
        journal.stop()
        (reports, hasEarlier, isWhole, isReading) = ([], true, false, true)
        table.emptyMessage = question.words.isEmpty ? "" : tr("Searching…")
        table.refresh(count: 0, selected: [])
        tell()
        journal.read(question) { [unowned self] all in
            (reports, isReading, isWhole, hasEarlier) = (all, false, true, all.count >= Journal.page)
            // What was selected stays so if it is still there.
            chosen.formIntersection(all.map(\.cursor))
            if chosen.isEmpty { foot.show(nil) }
            table.emptyMessage = question.words.isEmpty ? question.source == .crashes ? tr("No program has crashed.") : tr("No Messages", context: "log") : (Question.Terms(question.words).words.joined(separator: " ") == question.words.trimmingCharacters(in: .whitespaces) ? tr("No message has “\(question.words)” in it.") : tr("No message fits the search."))
            refresh(above: 0)
            table.scrollToEnd()
            if isLive { follow() }
        }
    }
    private func follow() {
        journal.follow(question, after: reports.last?.cursor) { [unowned self] new in
            let wasAtEnd = table.isAtEnd
            reports += new
            var gone = 0
            if reports.count > Self.most { gone = reports.count - Self.most; reports.removeFirst(gone); hasEarlier = true }
            refresh(above: -gone)
            if wasAtEnd { table.scrollToEnd() }
        }
    }
    /// Those before the first, once it can be seen.
    private func earlier() {
        guard isWhole, hasEarlier, !isReading, let first = reports.first else { return }
        isReading = true
        journal.read(question, before: first.cursor) { [unowned self] all in
            (isReading, hasEarlier) = (false, all.count >= Journal.page)
            guard !all.isEmpty, reports.first?.cursor == first.cursor else { return }
            reports = all + reports
            refresh(above: all.count)
        }
    }
    private func refresh(above: Int) {
        let rows = chosen.isEmpty ? IndexSet() : IndexSet(reports.indices.filter { chosen.contains(reports[$0].cursor) })
        table.refresh(count: reports.count, selected: rows, above: above)
        tell()
    }
    private func tell() {
        strip.show(only: question.name, isPartial: !Journal.readsAll && [.all, .errors, .system, .kernel, .crashes].contains(question.source))
        holder.setNeedsLayout()
        (clear.isEnabled, save.isEnabled) = (!reports.isEmpty, !reports.isEmpty)
        (live.symbol, live.isOn) = (isLive ? .pause : .play, false)
        live.accessibilityLabel = isLive ? tr("Pause") : tr("Go On")
    }

    // MARK: What can be done

    func toggle() {
        isLive.toggle()
        if isLive { if isWhole { follow(); table.scrollToEnd() } } else { journal.stopFollowing() }
        tell()
    }
    /// The view only; the journal keeps all.
    func empty() {
        guard isWhole else { return }
        let last = reports.last?.cursor
        (reports, chosen, hasEarlier) = ([], [], false)
        table.emptyMessage = tr("New messages are shown here.")
        refresh(above: 0)
        foot.show(nil)
        if isLive, let last { journal.follow(question, after: last) { [unowned self] new in reports += new; refresh(above: 0); table.scrollToEnd() } }
    }
    func only(_ name: String?) { question.name = name; ask() }
    func find() { search.edit() }
    func reload() { ask() }
    /// The chosen messages, or all that are shown, on paper.
    var printPages: PrintPages {
        let rows = chosen.count > 1 ? reports.filter { chosen.contains($0.cursor) } : reports
        let pages = PrintPages(title: tr("Messages", context: "log"))
        pages.text(rows.suffix(20_000).map(\.line).joined(separator: "\n"), font: Font(size: 8, family: "JetBrains Mono"))
        return pages
    }
    func keep() {
        let rows = chosen.count > 1 ? reports.filter { chosen.contains($0.cursor) } : reports
        FileDialog.save(tr("Save Messages"), name: tr("Messages", context: "log") + ".txt", on: window) { [weak self] answer in
            guard let path = answer?.files.first else { return }
            Application.shared.loop.inBackground({ () -> String? in
                do { try (rows.map(\.line).joined(separator: "\n") + "\n").write(toFile: path, atomically: true, encoding: .utf8); return nil } catch { return error.localizedDescription }
            }) { problem in if let problem { Alert(tr("The messages can’t be saved."), message: problem, style: .warning).show(on: self?.window) } }
        }
    }
}

extension Symbol {
    static let chip = Symbol(path: "M6 6 H14 V14 H6 Z M8.4 8.4 H11.6 V11.6 H8.4 Z M8 3.4 V6 M12 3.4 V6 M8 14 V16.6 M12 14 V16.6 M3.4 8 H6 M3.4 12 H6 M14 8 H16.6 M14 12 H16.6")
}
extension Report.Kind {
    func color(_ theme: Theme) -> Color { switch self { case .note: theme.text.opacity(0.22); case .warning: Color(hex: 0xF5A623); case .error: Color(hex: 0xE5484D) } }
}
/// Above the messages: that not all are shown, and why.
private final class FilterStrip: View {
    var onClear: () -> Void = {}
    private let label = Label("", font: Font(size: 12), isSecondary: true, maxLines: 2)
    private lazy var button = Button(tr("Show All")) { [unowned self] in onClear() }
    private(set) var height = 0.0
    init() { super.init(); addSubview(label); addSubview(button) }
    func show(only name: String?, isPartial: Bool) {
        label.text = name.map { tr("Only what “\($0)” reported") } ?? (isPartial ? tr("You see your own messages. Administrators see those of the system too.") : "")
        button.isHidden = name == nil
        height = name == nil && !isPartial ? 0 : 38
        isHidden = height == 0
        setNeedsLayout()
    }
    override func layout() {
        let size = button.naturalSize(), rtl = Theme.isRightToLeft, w = bounds.width, high = label.naturalSize(forWidth: w - size.width - 40).height
        button.frame = Rect(rtl ? 12 : w - 12 - size.width, (bounds.height - size.height) / 2, size.width, size.height)
        label.frame = Rect(rtl ? size.width + 26 : 14, (bounds.height - high) / 2, w - size.width - 40, high)
    }
    override func draw(_ canvas: Canvas) { canvas.fill(bounds, theme.windowBackground); canvas.fill(Rect(0, bounds.height - 1, bounds.width, 1), theme.separator) }
}
private final class LogsHolder: View {
    private let strip: FilterStrip, rest: View
    init(_ strip: FilterStrip, _ rest: View) { (self.strip, self.rest) = (strip, rest); super.init(); addSubview(rest); addSubview(strip) }
    override func layout() {
        strip.frame = Rect(0, 0, bounds.width, strip.height)
        rest.frame = Rect(0, strip.height, bounds.width, max(0, bounds.height - strip.height))
    }
}

/// All of one message, which can be selected, and where it came from.
private final class ReportView: View {
    private let title = Label("", font: Font(size: 13, weight: 600)), time = Label("", font: Font(size: 12), isSecondary: true, alignment: .trailing), facts = Label("", font: Font(size: 11.5), isSecondary: true)
    private let text: TextView, scroller: ScrollView, nothing = Label(tr("Select a message to read all of it."), font: Font(size: 13), isSecondary: true, alignment: .center)
    init() {
        (scroller, text) = TextView.scrolling()
        text.allowsEditing = false
        text.font = Font(size: 12, family: "JetBrains Mono")
        text.textInset = Size(14, 8)
        text.accessibilityLabel = tr("Message", context: "log")
        super.init()
        for view in [title, time, facts, scroller, nothing] as [View] { addSubview(view) }
        show(nil)
    }
    func show(_ report: Report?) {
        for view in [title, time, facts, scroller] as [View] { view.isHidden = report == nil }
        nothing.isHidden = report != nil
        if let report {
            title.text = report.name
            time.text = report.time.formatted(date: .abbreviated, time: .standard)
            func fact(_ name: String, _ key: String) -> String? { report.facts[key].map { "\(name) \($0)" } }
            facts.text = [report.kind.title, fact("process", "_PID"), report.facts["COREDUMP_EXE"] ?? report.facts["_EXE"], report.facts["_SYSTEMD_USER_UNIT"] ?? report.facts["_SYSTEMD_UNIT"],
                          report.facts["CODE_FILE"].map { $0 + (report.facts["CODE_LINE"].map { ":\($0)" } ?? "") }].compactMap { $0 }.joined(separator: " · ")
            text.text = report.message.isEmpty ? tr("(No text)") : report.message
            scroller.scroll(to: Point(0, 0), animated: false)
        }
        setNeedsLayout()
        setNeedsDisplay()
        window?.accessibilityNeedsUpdate()
    }
    override func draw(_ canvas: Canvas) { canvas.fill(bounds, theme.fieldBackground) }
    override func layout() {
        let w = bounds.width, side = min(200, w * 0.4), rtl = Theme.isRightToLeft
        title.frame = Rect(rtl ? side + 20 : 14, 9, w - side - 34, 18)
        time.frame = Rect(rtl ? 14 : w - side - 14, 10, side, 17)
        facts.frame = Rect(14, 28, w - 28, 16)
        scroller.frame = Rect(0, 48, w, max(0, bounds.height - 48))
        nothing.frame = Rect(20, (bounds.height - 18) / 2, w - 40, 18)
    }
}

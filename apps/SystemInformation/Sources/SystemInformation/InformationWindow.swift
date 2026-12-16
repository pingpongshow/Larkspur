import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

final class InformationWindow {
    private(set) static var current: InformationWindow?
    static func show(token: String? = nil) {
        if current == nil { current = InformationWindow() }
        current!.window.activate(token: token)
    }
    let window: Window
    private let holder = PageHolder(), list: SourceList<Chapter>, again = ToolbarButton(.redo, tr("Read Again")) {}, save = ToolbarButton(.export, tr("Save Report")) {}
    private var known: [Chapter: Content] = [:], turn = 0
    private(set) var chapter = Chapter.overview

    private init() {
        list = SourceList(Chapter.groups.map { ($0.0, $0.1.map { .init($0, $0.title, $0.symbol) }) }, selected: .overview)
        list.accessibilityLabel = tr("Chapters")
        window = Window(title: tr("System Information"), size: Size(860, 600), minimumSize: Size(580, 380), toolbar: Toolbar(trailing: [again, save]), isFullHeight: true)
        window.content.addSubview(Filling(SplitView(side: SidebarBackground(list), main: BelowToolbar(holder), length: 210, limits: 180...300)))
        list.onSelect = { [unowned self] in choose($0) }
        again.action = { [unowned self] in known = [:]; choose(chapter) }
        save.action = { [unowned self] in saveReport() }
        window.onClose = { Self.current = nil }
        choose(.overview)
        list.focus()
    }
    private var inspector: Inspector {
        var out = Inspector()
        out.renderer = Application.shared.rendererName
        return out
    }
    func choose(_ new: Chapter) {
        chapter = new
        list.selected = new
        window.title = new.title
        if let content = known[new] { return holder.show(new, content) }
        holder.show(new, nil)
        turn += 1
        let turn = turn, inspector = inspector
        Application.shared.loop.inBackground({ inspector.read(new) }) { [weak self] content in
            guard let self else { return }
            known[new] = content
            if turn == self.turn { holder.show(new, content) }
        }
    }
    /// Everything about the computer on paper, chapter by chapter.
    func printReport(saving: Bool) {
        let inspector = inspector
        Application.shared.loop.inBackground({ Chapter.groups.flatMap(\.1).map { ($0, inspector.read($0)) } }) { [weak self] all in
            guard let self else { return }
            let name = ProcessInfo.processInfo.hostName.split(separator: ".").first.map(String.init) ?? tr("Computer")
            let pages = PrintPages(title: name)
            pages.heading(name, size: 20)
            for (chapter, content) in all {
                pages.space(10)
                pages.text(chapter.title, font: Font(size: 13.5, weight: 700))
                pages.space(3)
                switch content {
                case _ where content.isEmpty: pages.text(chapter.nothing, font: Font(size: 10), color: Color(hex: 0x555A62))
                case .items(let items):
                    for item in items {
                        if !item.title.isEmpty { pages.space(3); pages.text(item.title, font: Font(size: 10.5, weight: 600)) }
                        for (key, value) in item.facts { pages.field(key, value, font: Font(size: 9.5), nameWidth: 150) }
                    }
                case .table(let table):
                    for row in table.rows { pages.text(row.filter { !$0.isEmpty }.joined(separator: "  ·  "), font: Font(size: 9.5)) }
                }
            }
            if saving { PrintDialog.saveAsPDF(pages, on: window) } else { PrintDialog.show(pages, on: window) }
        }
    }
    func saveReport() {
        let name = ProcessInfo.processInfo.hostName.split(separator: ".").first.map(String.init) ?? tr("Computer")
        FileDialog.save(tr("Save Report"), name: "\(name).txt", on: window) { [weak self] answer in
            guard let self, let path = answer?.files.first else { return }
            let inspector = inspector
            Application.shared.loop.inBackground({ () -> String? in
                do { try report(inspector.read).write(toFile: path, atomically: true, encoding: .utf8); return nil } catch { return error.localizedDescription }
            }) { [weak self] problem in if let problem { Alert(tr("The report can’t be saved."), message: problem, style: .warning).show(on: self?.window) } }
        }
    }
    /// The chapter that is shown, as text.
    func copy() { if let content = known[chapter] { Clipboard.shared.copy("\(chapter.title)\n\n" + content.text) } }
}

extension Chapter {
    var symbol: Symbol {
        switch self {
        case .overview: .computer
        case .processor: Symbol(path: "M6 6 H14 V14 H6 Z M8.4 8.4 H11.6 V11.6 H8.4 Z M8 3.4 V6 M12 3.4 V6 M8 14 V16.6 M12 14 V16.6 M3.4 8 H6 M3.4 12 H6 M14 8 H16.6 M14 12 H16.6")
        case .memory: Symbol(path: "M2.8 6.4 H17.2 V12.8 H2.8 Z M5.6 8.6 V10.6 M8.6 8.6 V10.6 M11.6 8.6 V10.6 M14.4 8.6 V10.6 M5 12.8 V14.8 M8.4 12.8 V14.8 M11.6 12.8 V14.8 M15 12.8 V14.8")
        case .graphics: .display
        case .storage: Symbol(path: "M4.6 4.4 H15.4 L17 11.4 V15.6 H3 V11.4 Z M3 11.4 H17 M13.6 13.5 H14.4")
        case .usb: Symbol(path: "M10 17 V3.4 M7.8 5.6 L10 3.2 L12.2 5.6 M10 13.6 L5.8 11.2 V8.6 M10 11.6 L14.2 9.4 V7 M11.4 16 A1.4 1.4 0 1 1 8.6 16 A1.4 1.4 0 1 1 11.4 16")
        case .cards: Symbol(path: "M3 4.4 V16 M3 6 H17 V13 H3 M6 13 V15 H12 V13 M11.6 9.5 A1.9 1.9 0 1 1 7.8 9.5 A1.9 1.9 0 1 1 11.6 9.5 M14.2 8 V11")
        case .sound: .speaker
        case .power: .bolt
        case .sensors: Symbol(path: "M8 11.6 V5 A2 2 0 0 1 12 5 V11.6 A3.4 3.4 0 1 1 8 11.6 M10 8 V14")
        case .network: .globe
        case .system: .larkspur
        case .apps: .grid
        case .drivers: .gear
        }
    }
}

/// What is known, or that it is being read.
private final class PageHolder: View {
    private var page: View?
    func show(_ chapter: Chapter, _ content: Content?) {
        page?.removeFromSuperview()
        let new: View
        switch content {
        case nil: new = Words("")
        case let content? where content.isEmpty: new = Words(chapter.nothing)
        case .items(let items)?:
            let scroller = ScrollView(Stack(.vertical, spacing: 14, insets: Insets(top: 18, left: 20, bottom: 22, right: 20), alignment: .fill, items.map(ItemCard.init)))
            scroller.background = { $0.windowBackground }
            new = scroller
        case .table(let table)?:
            var rows = table.rows
            let widths = table.columns.count == 3 && table.columns[1] == "Size" ? [190.0, 90, 280] : [190.0, 320, 120]
            let columns = table.columns.enumerated().map { i, title in TableColumn(title, width: widths[min(i, 2)], isFlexible: i == (widths[1] > 100 ? 1 : 2), canSort: true, text: { rows.indices.contains($0) ? rows[$0][i] : "" }) }
            let view = TableView(columns, rowCount: rows.count)
            view.accessibilityLabel = chapter.title
            view.onSort = { [unowned view] column, isUp in
                rows = table.rows.enumerated().sorted { a, b in
                    let order = a.element[column].localizedStandardCompare(b.element[column])
                    return order == .orderedSame ? a.offset < b.offset : (order == .orderedAscending) == isUp
                }.map(\.element)
                view.reload()
            }
            new = view
        }
        page = new
        addSubview(new)
        new.frame = bounds
        setNeedsLayout()
        window?.accessibilityNeedsUpdate()
    }
    override func layout() { page?.frame = bounds }
}
private final class Words: View {
    private let label: Label
    init(_ text: String) { label = Label(text, font: Font(size: 14), isSecondary: true, alignment: .center, maxLines: 3); super.init(); addSubview(label) }
    override func layout() { label.frame = Rect(30, bounds.height * 0.42, bounds.width - 60, 60) }
}

/// One thing under its name.
private final class ItemCard: View {
    private let item: Item, title: Label, names: [Label], values: [Label]
    private static let column = 190.0
    init(_ item: Item) {
        self.item = item
        title = Label(item.title, font: Font(size: 15, weight: 600), maxLines: 2)
        title.isHeading = true
        names = item.facts.map { Label($0.0, font: Font(size: 13), isSecondary: true, alignment: .trailing, maxLines: 2) }
        values = item.facts.map { Label($0.1, font: Font(size: 13), maxLines: 8) }
        super.init()
        addSubview(title)
        for (name, value) in zip(names, values) { addSubview(name); addSubview(value) }
    }
    @discardableResult private func arrange(_ width: Double, _ places: Bool) -> Double {
        let rtl = Theme.isRightToLeft, column = min(Self.column, width * 0.36), room = width - column - 44
        func put(_ view: View, _ x: Double, _ y: Double, _ w: Double, _ h: Double) { if places { view.frame = Rect(rtl ? width - x - w : x, y, w, h) } }
        var y = 12.0
        let high = title.naturalSize(forWidth: width - 32).height
        put(title, 16, y, width - 32, high)
        y += high + 10
        for (name, value) in zip(names, values) {
            let a = name.naturalSize(forWidth: column).height, b = value.naturalSize(forWidth: room).height
            put(name, 16, y, column, a)
            put(value, 16 + column + 12, y, room, b)
            y += max(a, b) + 7
        }
        return y + 7
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 500, arrange(width ?? 500, false)) }
    override func layout() { arrange(bounds.width, true) }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, radius: 10, theme.fieldBackground)
        canvas.stroke(bounds, radius: 10, width: 1, theme.separator)
    }
    override func menu(for event: MouseEvent) -> Menu? { let text = Content.items([item]).text; return Menu([MenuItem(tr("Copy")) { Clipboard.shared.copy(text) }]) }
}

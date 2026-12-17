import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// The list of what runs, with the tabs above and the summary below.
final class MonitorWindow {
    private(set) static var current: MonitorWindow?
    static func show(token: String? = nil) {
        if current == nil { current = MonitorWindow() }
        current!.window.activate(token: token)
    }

    let window: Window
    private let monitor = Monitor.shared, page = Page(), tabs: SegmentedControl, search = SearchField(tr("Search"))
    private let quit = ToolbarButton(.stopProcess, tr("Quit Process")) {}, info = ToolbarButton(.inspect, tr("Show Info")) {}, more = ToolbarButton(.more, tr("More")) {}
    private var table: TableView!, fields: [Field] = [], rows: [Entry] = [], tab: Tab
    private var selection: Set<RunningProcess.Key> = [], lead: RunningProcess.Key?
    private var folded: Set<RunningProcess.Key> = [], unfolded: Set<RunningProcess.Key> = []
    private var watching: [Observation] = []
    /// For `Filter.selected`.
    private var pinned: Set<RunningProcess.Key> = []

    private init() {
        tab = MonitorSettings.now.tab
        tabs = SegmentedControl(Tab.allCases.map(\.title), selected: Tab.allCases.firstIndex(of: MonitorSettings.now.tab)!)
        let toolbar = Toolbar(leading: [ToolbarCapsule([quit, info, more])], trailing: [tabs], search: search)
        window = Window(title: tr("Activity Monitor"), size: Size(960, 580), minimumSize: Size(720, 340), toolbar: toolbar)
        window.subtitle = MonitorSettings.now.filter.title
        page.summary = Summary(tab)
        page.addSubview(page.summary)
        window.content.addSubview(Filling(page))
        tabs.accessibilityLabel = tr("What to show")
        tabs.onChange = { i in MonitorSettings.store.change { $0.tab = Tab.allCases[i] } }
        search.onChange = { [unowned self] _ in update() }
        search.onEnter = { [unowned self] in table.focus(); if selection.isEmpty, let first = rows.first { select([first.process.key]) } }
        quit.action = { [unowned self] in end() }
        info.action = { [unowned self] in showInfo() }
        more.menuOnPress = { [unowned self] in Menu(MainMenu.actionItems(self)) }
        more.hasMenuIndicator = true
        window.onClose = { Self.current = nil }
        build()
        window.focus(nil)
        table.focus()
        watching = [monitor.observe { [unowned self] in update() }, Battery.shared.observe { [unowned self] in page.summary.update() }]
    }

    private final class Page: View {
        var summary: Summary!, table: TableView?
        override func layout() {
            table?.frame = Rect(0, 0, bounds.width, bounds.height - Summary.height)
            summary.frame = Rect(0, bounds.height - Summary.height, bounds.width, Summary.height)
        }
    }

    // MARK: The list

    private var sorting: MonitorSettings.Sorting {
        let now = MonitorSettings.now.sorting[tab.rawValue]
        return now.flatMap { fields.contains($0.column) ? $0 : nil } ?? .init(column: .first(tab), ascending: false)
    }
    private func build() {
        let hadKeyboard = window.focusedView != nil && !search.isEditing
        table?.removeFromSuperview()
        fields = MonitorSettings.now.shown(tab)
        let columns = fields.map { field in
            let column = TableColumn(field == .name && tab == .energy ? tr("App Name") : field.title, width: field.width, minimumWidth: field == .name ? 180 : 56, alignment: field.isText ? .leading : .trailing, isFlexible: field == .name, canSort: true) { [unowned self] i in
                rows.indices.contains(i) ? field.text(rows[i]) : ""
            }
            if field == .name { column.picture = { [unowned self] i, pixels in rows.indices.contains(i) ? picture(rows[i], pixels) : nil } }
            return column
        }
        table = TableView(columns)
        table.allowsMultipleSelection = true
        table.accessibilityLabel = tr("Processes")
        table.onSelect = { [unowned self] chosen in selection = Set(chosen.compactMap { rows.indices.contains($0) ? rows[$0].process.key : nil }); lead = chosen.last.flatMap { rows.indices.contains($0) ? rows[$0].process.key : nil }; selected() }
        table.onOpen = { [unowned self] i in if rows.indices.contains(i) { InfoWindow.show(rows[i].process.key) } }
        table.onSort = { [unowned self] i, ascending in
            // Of numbers the largest are of interest.
            let isSame = sorting.column == fields[i]
            MonitorSettings.store.change { $0.sorting[self.tab.rawValue] = .init(column: self.fields[i], ascending: isSame ? !self.sorting.ascending : self.fields[i].isText) }
        }
        table.rowMenu = { [unowned self] chosen in chosen.isEmpty ? nil : Menu(MainMenu.processItems(self)) }
        table.headerMenu = { [unowned self] in Menu(MainMenu.columnItems(tab)) }
        page.table = table
        page.addSubview(table)
        page.setNeedsLayout()
        update()
        if hadKeyboard { table.focus() }
    }
    /// The settings changed.
    func refresh() {
        let now = MonitorSettings.now
        window.subtitle = now.filter.title
        if now.tab != tab {
            tab = now.tab
            tabs.select(Tab.allCases.firstIndex(of: tab)!)
            page.summary.tab = tab
            build()
        } else if now.shown(tab) != fields { build() } else { update() }
    }
    private func update() {
        var listing = Listing(tab: tab, filter: MonitorSettings.now.filter, search: search.text, field: sorting.column, ascending: sorting.ascending, pinned: pinned)
        (listing.folded, listing.unfolded) = (folded, unfolded)
        let was = rows.count
        rows = listing.rows(monitor.entries)
        table.showSorting(fields.firstIndex(of: sorting.column)!, ascending: sorting.ascending)
        if listing.isOutline != (table.outline != nil) {
            table.outline = !listing.isOutline ? nil : TableOutline(level: { [unowned self] in rows.indices.contains($0) ? rows[$0].level : 0 }, isExpanded: { [unowned self] in rows.indices.contains($0) ? rows[$0].isExpanded : nil }) { [unowned self] i, opens in fold(rows[i].process.key, !opens) }
        }
        // One that has ended, or that a search or a folded group hides, is selected no longer: what is done goes only to what can be seen.
        let shown = Set(rows.map(\.process.key))
        selection.formIntersection(shown)
        if let l = lead, !shown.contains(l) { lead = selection.first }
        table.emptyMessage = search.text.isEmpty ? (monitor.entries.isEmpty ? "" : tr("No processes")) : tr("Nothing found")
        table.refresh(count: rows.count, selected: IndexSet(rows.indices.filter { selection.contains(rows[$0].process.key) }), lead: rows.firstIndex { $0.process.key == lead })
        if was == 0, !rows.isEmpty { table.reload() }
        page.summary.update()
        selected()
    }
    private func fold(_ key: RunningProcess.Key, _ closed: Bool) {
        if MonitorSettings.now.filter == .tree { if closed { folded.insert(key) } else { folded.remove(key) } }
        else if closed { unfolded.remove(key) } else { unfolded.insert(key) }
        update()
    }
    private func select(_ keys: Set<RunningProcess.Key>) {
        (selection, lead) = (keys, keys.first)
        update()
        if let i = rows.firstIndex(where: { keys.contains($0.process.key) }) { table.scrollToRow(i) }
    }
    private func picture(_ entry: Entry, _ pixels: Int) -> Image? {
        guard let app = entry.app else { return nil }
        return Icons.shared.image(.app(id: app.id, icon: app.icon, name: app.name), pixels: pixels) { [weak self] _ in self?.table.refreshPictures() }
    }

    // MARK: What can be done

    var chosen: [Entry] { monitor.entries.filter { selection.contains($0.process.key) } }
    private func selected() { (quit.isEnabled, info.isEnabled) = (canEnd, !selection.isEmpty) }
    func beginSearch() { search.edit() }
    /// Lists only some processes. Selected Processes keeps those chosen now.
    func show(_ filter: Filter) {
        if filter == .selected { pinned = selection }
        MonitorSettings.store.change { $0.filter = filter }
    }
    func sample() { if let first = chosen.first { SampleWindow.show(first) } }
    func sendSignal() { if let first = chosen.first { SignalSheet.ask(first, on: window) } }
    func showInfo() { for entry in chosen.prefix(8) { InfoWindow.show(entry.process.key) } }
    /// Nobody can end the kernel, and without the first process nothing goes on.
    var canEnd: Bool { !chosen.isEmpty && chosen.allSatisfy { Ending.isPossible($0.process) } }
    func end() { if canEnd { Ending.ask(chosen, on: window) } }
}

extension TableView {
    func refreshPictures() { refresh(count: rowCount, selected: selectedRows) }
}
extension Symbol {
    static let stopProcess = Symbol(path: "M17 10 A7 7 0 1 1 3 10 A7 7 0 1 1 17 10 M7.6 7.6 L12.4 12.4 M12.4 7.6 L7.6 12.4")
    static let inspect = Symbol(path: "M17 10 A7 7 0 1 1 3 10 A7 7 0 1 1 17 10 M10 9.2 V13.6 M10 6.4 V6.5")
}

/// Asks before anything ends, as what is not saved is lost.
enum Ending {
    static func isPossible(_ process: RunningProcess) -> Bool { !process.isKernel && process.pid > 1 }

    static func ask(_ entries: [Entry], on window: Window?) {
        guard let first = entries.first else { return }
        let title = entries.count == 1 ? tr("Do you want to quit “\(first.name)”?") : tr("Do you want to quit these \(entries.count) processes?", one: "Do you want to quit these \(entries.count) processes?", count: entries.count)
        let ends = entries.contains { ["larkspur-server", "larkspur-shell", "systemd", "greetd"].contains($0.process.name) }
        let message = ends ? tr("Your session may end with it. What is not saved in any app is lost.") : tr("What is not saved may be lost. Force Quit ends it at once, also if it does not respond.")
        Alert(title, message: message, style: .warning)
            .button(tr("Quit")) { end(entries, force: false, on: window) }
            .button(tr("Cancel"), role: .cancel)
            .button(tr("Force Quit"), role: .destructive) { end(entries, force: true, on: window) }
            .show(on: window)
    }
    static func end(_ entries: [Entry], force: Bool, on window: Window?) {
        var forbidden: [Entry] = [], problems: [String] = []
        for entry in entries {
            switch Monitor.shared.end(entry.process, force: force) {
            case .done, .gone: break
            case .forbidden: forbidden.append(entry)
            case .failed(let reason): problems.append("\(entry.name): \(reason)")
            }
        }
        if !problems.isEmpty { Alert(tr("Not everything could be ended."), message: problems.joined(separator: "\n"), style: .warning).show(on: window) }
        guard !forbidden.isEmpty else { return }
        // Those of others need the password of an administrator. The system
        // asks for it, not we.
        let result = Launcher.run(["pkexec", "kill", force ? "-KILL" : "-TERM"] + forbidden.map { String($0.process.pid) })
        if case .failure = result { Alert(tr("“\(forbidden[0].name)” belongs to another user."), message: tr("It can’t be ended from here."), style: .warning).show(on: window) }
    }
}

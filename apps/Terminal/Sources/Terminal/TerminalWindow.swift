import CTerminal
import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// A window with one terminal, or several in tabs.
final class TerminalWindow {
    private(set) static var all: [TerminalWindow] = []
    static var front: TerminalWindow? { all.first { $0.window.isMain } ?? (all.count == 1 ? all[0] : nil) }

    let window: Window
    private(set) var tabs: [Session] = [], current = 0
    private let bar = TabBar(), find = FindBar(), holder = Holder()
    var session: Session { tabs[current] }

    // MARK: Windows and tabs

    @discardableResult
    static func open(_ job: Job = Job()) -> TerminalWindow {
        let new = TerminalWindow(job)
        all.append(new)
        return new
    }
    /// Shell › New Command on the Mac: one command in a window of its own, in the shell, so that pipes and names work.
    static func askForCommand() {
        let field = TextField(TerminalSettings.now.lastCommand), alert = Alert(tr("New Command"), message: tr("It runs in a new window, in the folder of the one in front."))
        field.placeholder = tr("Command")
        field.accessibilityLabel = tr("Command")
        alert.extra = field
        alert.button(tr("Run")) {
            let text = field.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return }
            TerminalSettings.change { $0.lastCommand = text }
            _ = open(Job(command: [Session.shell, "-c", text], folder: nextFolder))
        }.button(tr("Cancel"), role: .cancel)
        field.onChange = { [weak alert] in alert?.setReady(!$0.allSatisfy(\.isWhitespace)) }
        alert.setReady(!field.text.isEmpty)
        alert.show(on: front?.window)
        Application.shared.loop.schedule(after: 0) { field.select(0..<field.text.utf16.count) }
    }
    /// Where a new one starts: beside the one in front, or at home.
    static var nextFolder: String {
        guard TerminalSettings.now.keepsFolder, let folder = front?.session.folder, access(folder, X_OK) == 0 else { return NSHomeDirectory() }
        return folder
    }

    private init(_ job: Job) {
        let now = TerminalSettings.now
        window = Window(title: tr("Terminal"), size: TerminalView.size(columns: now.columns, lines: now.lines, scale: 1), minimumSize: Size(240, 120))
        window.firstSize = { TerminalView.size(columns: now.columns, lines: now.lines, scale: $0) }
        holder.owner = self
        (bar.isHidden, find.isHidden) = (true, true)
        for view in [bar, find] as [View] { holder.addSubview(view) }
        window.content.addSubview(Filling(holder))
        bar.onSelect = { [unowned self] in select($0) }
        bar.onClose = { [unowned self] in askToClose($0) }
        bar.onNew = { [unowned self] in add(Job(folder: Self.nextFolder)) }
        bar.onMove = { [unowned self] from, to in
            tabs.insert(tabs.remove(at: from), at: to)
            current = bar.selected
        }
        bar.menu = { [unowned self] i in
            let session = tabs[i]
            return Menu([
                MenuItem(tr("New Tab")) { [unowned self] in add(Job(folder: Self.nextFolder)) }, .separator,
                MenuItem(tr("Close Tab")) { [unowned self, unowned session] in if let i = index(of: session) { askToClose(i) } },
                MenuItem(tr("Close Other Tabs"), isEnabled: tabs.count > 1) { [unowned self, unowned session] in closeOthers(session) },
            ])
        }
        find.onChange = { [unowned self] in find.show(found: $0.isEmpty || session.activeView.find($0)); if $0.isEmpty { _ = session.activeView.find("") } }
        find.onNext = { [unowned self] in findNext(up: $0) }
        find.onDone = { [unowned self] in endFinding() }
        window.shouldClose = { [unowned self] in
            let work = tabs.flatMap(\.work)
            if work.isEmpty { return true }
            Self.ask(tabs.count > 1 ? tr("Do you want to close this window with \(tabs.count) tabs?", one: "Do you want to close this window with \(tabs.count) tabs?", count: tabs.count) : tr("Do you want to close this window?"), work, tr("Close"), on: window) { [unowned self] in window.close() }
            return false
        }
        window.onClose = { [unowned self] in
            tabs.forEach { $0.stop() }
            Self.all.removeAll { $0 === self }
        }
        add(job)
    }
    static func ask(_ title: String, _ work: [String], _ button: String, on window: Window?, _ action: @escaping () -> Void) {
        var names: [String] = []
        for name in work where !names.contains(name) { names.append(name) }
        let first = names.prefix(5).joined(separator: ", "), list = names.count > 5 ? tr("\(first) and \(names.count - 5) more") : first
        Alert(title, message: tr("This ends what still runs in it: \(list)."), style: .warning).button(button, action: action).button(tr("Cancel"), role: .cancel).show(on: window)
    }

    func add(_ job: Job) {
        let session = Session(job)
        session.onChange = { [unowned self] in titlesChanged() }
        session.onEnd = { [unowned self, unowned session] in if let i = index(of: session) { close(i) } }
        session.onBell = { [unowned self, unowned session] in
            guard TerminalSettings.now.rings else { return }
            Sound.alert()
            if !window.isActive || self.session !== session { Application.shared.requestAttention() }
        }
        session.view.onMenu = { [unowned self] in contextMenu() }
        // Beside the one it was opened from.
        let at = tabs.isEmpty ? 0 : current + 1
        tabs.insert(session, at: at)
        show(at)
    }
    private func index(of session: Session) -> Int? { tabs.firstIndex { $0 === session } }
    func select(_ i: Int) { if tabs.indices.contains(i), i != current { show(i) } else { window.focus(session.view) } }
    func step(_ by: Int) { select((current + by + tabs.count) % tabs.count) }
    private func show(_ i: Int) {
        current = i
        for (j, tab) in tabs.enumerated() {
            tab.isShown = j == i
            if j != i, tab.content.superview != nil { tab.content.removeFromSuperview() }
        }
        if session.content.superview == nil { holder.addSubview(session.content) }
        if !find.isHidden { find.show(found: find.text.isEmpty || session.activeView.find(find.text)) }
        window.onCloseTab = tabs.count > 1 ? { [unowned self] in askToClose(current) } : nil
        bar.isHidden = tabs.count < 2
        holder.setNeedsLayout()
        titlesChanged()
        window.focus(session.view)
    }
    func askToClose(_ i: Int) {
        let session = tabs[i], work = session.work
        guard !work.isEmpty else { return close(i) }
        select(i)
        Self.ask(tr("Do you want to close this tab?"), work, tr("Close"), on: window) { [unowned self, unowned session] in if let i = index(of: session) { close(i) } }
    }
    private func close(_ i: Int) {
        guard tabs.count > 1 else { return window.close() }
        let old = tabs.remove(at: i)
        old.stop()
        old.content.removeFromSuperview()
        show(i < current ? current - 1 : min(current, tabs.count - 1))
    }
    private func closeOthers(_ session: Session) {
        let others = tabs.filter { $0 !== session }, work = others.flatMap(\.work)
        let close = { [unowned self] in for other in others { if let i = index(of: other) { self.close(i) } } }
        if work.isEmpty { close() } else { Self.ask(tr("Do you want to close the other tabs?"), work, tr("Close"), on: window, close) }
    }
    private func titlesChanged() {
        let engine = session.engine
        window.title = [session.title, "\(engine.columns)×\(engine.lines)"].filter { !$0.isEmpty }.joined(separator: " — ")
        if tabs.count > 1 { bar.show(tabs.map { .init(ObjectIdentifier($0), $0.tabTitle, hasNews: $0.hasNews) }, selected: current) }
    }
    static func settingsChanged() { for window in all { for tab in window.tabs { tab.settingsChanged() }; window.titlesChanged() } }

    // MARK: Searching

    func beginFinding() {
        find.isHidden = false
        holder.setNeedsLayout()
        find.edit()
        if !find.text.isEmpty { find.show(found: session.activeView.find(find.text)) }
    }
    func findNext(up: Bool) {
        if find.isHidden || find.text.isEmpty { return beginFinding() }
        if !session.activeView.findNext(up: up) { Sound.alert() }
    }
    func findSelection() {
        guard let text = session.engine.selectedText?.split(separator: "\n").first else { return }
        find.isHidden = false
        find.set(String(text))
        find.show(found: session.activeView.find(String(text)))
        holder.setNeedsLayout()
    }
    private func endFinding() {
        find.isHidden = true
        _ = session.activeView.find("")
        holder.setNeedsLayout()
        window.focus(session.view)
    }

    // MARK: Other commands

    private func contextMenu() -> Menu {
        func edit(_ title: String, _ shortcut: Shortcut, _ command: EditCommand) -> MenuItem {
            MenuItem(title, shortcut: shortcut, isEnabled: session.activeView.canPerform(command)) { [unowned self] in session.activeView.perform(command) }
        }
        return Menu((session.engine.selectedText.flatMap(LookUp.item).map { [$0, .separator] } ?? []) + [
            edit(tr("Copy"), Shortcut("c"), .copy), edit(tr("Paste"), Shortcut("v"), .paste), .separator,
            edit(tr("Select All"), Shortcut("a"), .selectAll),
            MenuItem(tr("Clear to Start"), shortcut: Shortcut("k")) { [unowned self] in clear() }, .separator,
            MenuItem(tr("New Tab"), shortcut: Shortcut("t")) { [unowned self] in add(Job(folder: Self.nextFolder)) },
            MenuItem(tr("Show Folder in Home"), isEnabled: session.folder != nil) { [unowned self] in if let folder = session.folder { FilesApp.open([folder]) } },
        ])
    }
    // MARK: Split panes

    /// What was at the end stays there while the panes change size.
    private var keepsEnd = false
    func splitPane() {
        keepsEnd = session.view.isAtEnd
        session.splitPane(height: session.content.bounds.height)
        holder.setNeedsLayout()
        session.follower?.setNeedsDisplay()
    }
    func closeSplit() { keepsEnd = session.view.isAtEnd; session.closeSplit(); holder.setNeedsLayout() }

    /// The line one is typing on goes to the top, and what was above is gone.
    func clear() {
        // Shells draw their line anew for this. Others would only show it.
        if session.isShellInFront { session.engine.write("\u{c}") } else if !session.engine.isFullScreen { session.engine.feed("\u{1b}[2J\u{1b}[H") }
        Application.shared.loop.schedule(after: 0.05) { [weak session] in session?.engine.clearHistory(); session?.view.update(); session?.follower?.update() }
    }
    /// Puts all that can be scrolled to into a file.
    /// All the text of the tab, in a typeface of fixed width.
    var printPages: PrintPages {
        let pages = PrintPages(title: window.title.isEmpty ? tr("Terminal") : window.title)
        let text = session.engine.allText.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
        pages.text(text, font: Font(size: 9, family: TerminalSettings.now.font))
        return pages
    }
    func export() {
        let folder = UserFolder.documents.path ?? NSHomeDirectory(), date = DateFormatter()
        date.dateFormat = "yyyy-MM-dd HH.mm.ss" // never shown
        let file = folder + "/" + tr("Terminal \(date.string(from: Date()))") + ".txt"
        do {
            try session.engine.allText.write(toFile: file, atomically: true, encoding: .utf8)
            Alert(tr("The text was saved."), message: tr("It is in “\((file as NSString).lastPathComponent)” in \((folder as NSString).lastPathComponent)."))
                .button(tr("OK")).button(tr("Show in Home")) { FilesApp.show([file]) }.show(on: window)
        } catch { Alert(tr("The text can’t be saved."), message: error.localizedDescription, style: .warning).show(on: window) }
    }

    /// Places the bars, and the terminal below them.
    private final class Holder: View {
        unowned var owner: TerminalWindow!
        override func layout() {
            var y = 0.0
            if !owner.bar.isHidden { owner.bar.frame = Rect(0, 0, bounds.width, TabBar.height); y = TabBar.height }
            if !owner.find.isHidden { owner.find.frame = Rect(0, y, bounds.width, FindBar.height); y += FindBar.height }
            let session = owner.session, size = (session.engine.columns, session.engine.lines)
            session.content.frame = Rect(0, y, bounds.width, max(0, bounds.height - y))
            if let split = session.split {
                // The panes are placed now, so that their sizes count at once.
                split.layout()
                split.side.layout()
                split.main.layout()
            }
            session.view.fit()
            session.follower?.fit()
            if owner.keepsEnd {
                owner.keepsEnd = false
                session.view.scrollToEnd()
                session.follower?.scrollToEnd()
            }
            session.start()
            if size != (session.engine.columns, session.engine.lines) { Application.shared.loop.post { [weak owner] in owner?.titlesChanged() } }
        }
    }
}

/// Looks for text in what a terminal shows and showed.
final class FindBar: View {
    static let height = 40.0
    var onChange: (String) -> Void = { _ in }, onNext: (_ up: Bool) -> Void = { _ in }, onDone: () -> Void = {}
    private let field = SearchField(tr("Find")), status = Label("", font: Font(size: 12), isSecondary: true)
    private let up: ToolbarButton, down: ToolbarButton, done: Button
    private let row: Stack
    override init(frame: Rect = Rect(0, 0, 0, 0)) {
        up = ToolbarButton(.chevronUp, tr("Find Previous")) {}
        down = ToolbarButton(.chevronDown, tr("Find Next")) {}
        done = Button(tr("Done")) {}
        row = Stack(.horizontal, spacing: 6, insets: Insets(top: 6, left: 10, bottom: 6, right: 10), [field, up, down, status, Spacer(), done])
        super.init(frame: frame)
        addSubview(row)
        field.onChange = { [unowned self] in onChange($0) }
        // What one looks for in a terminal is mostly further up.
        field.onEnter = { [unowned self] in onNext(true) }
        field.onLeave = { [unowned self] in onDone() }
        field.onClear = { [unowned self] in onChange("") }
        up.action = { [unowned self] in onNext(true) }
        down.action = { [unowned self] in onNext(false) }
        done.action = { [unowned self] in onDone() }
        show(found: true)
    }
    var text: String { field.text }
    func set(_ text: String) { field.text = text }
    func edit() { field.edit() }
    func show(found: Bool) {
        status.text = found ? "" : tr("Not found")
        (up.isEnabled, down.isEnabled) = (found && !text.isEmpty, found && !text.isEmpty)
        row.setNeedsLayout()
    }
    override func layout() { row.frame = bounds }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, theme.titleBar)
        canvas.fill(Rect(0, bounds.height - 1, bounds.width, 1), theme.separator)
    }
    override func windowActivityChanged() { setNeedsDisplay() }
}

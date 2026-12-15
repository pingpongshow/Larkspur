import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Where a path that is being typed may lead.
struct PathMatches: Equatable {
    struct Match: Equatable {
        var path: String, isFolder: Bool
        /// From the top down, without the top itself unless it is all there is.
        var parts: [String] {
            let parts = path.split(separator: "/").map(String.init)
            return parts.isEmpty ? [tr("Computer")] : parts
        }
        /// As it is written in the field.
        var text: String { PathMatches.short(path) + (isFolder && path != "/" ? "/" : "") }
    }
    /// The first is the one that is meant, if it exists.
    var all: [Match] = []
    /// What the names of all that begin so have in common.
    var common = ""

    static func full(_ text: String, home: String = Place.home) -> String {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("file://"), let path = URL(string: text)?.path { text = path }
        if text == "~" || text.hasPrefix("~/") { text = home + text.dropFirst() } else if !text.hasPrefix("/") && !text.hasPrefix("~") { text = home + "/" + text }
        return (text as NSString).standardizingPath
    }
    static func short(_ path: String, home: String = Place.home) -> String {
        path == home ? "~" : path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    static let most = 40
    /// Reads folders, so not for the main thread.
    static func find(_ text: String, home: String = Place.home) -> PathMatches {
        let typed = text.trimmingCharacters(in: .whitespaces)
        guard !typed.isEmpty else { return PathMatches() }
        let path = full(typed, home: home), whole = FileEntry(path)
        // With a slash at the end it goes on inside.
        let isInside = typed.hasSuffix("/") || typed == "~"
        let folder = isInside ? path : (path as NSString).deletingLastPathComponent, start = isInside ? "" : (path as NSString).lastPathComponent
        func begins(_ name: String) -> Bool { name.range(of: start, options: [.caseInsensitive, .diacriticInsensitive, .anchored]) != nil }
        let inner = FolderListing.read(folder).files.filter { file in
            file.path != path && (start.isEmpty || begins(file.name)) && (start.hasPrefix(".") || !file.name.hasPrefix("."))
        }.sorted { a, b in a.isFolder != b.isFolder ? a.isFolder : a.name.localizedStandardCompare(b.name) == .orderedAscending }
        var out = PathMatches()
        if let whole { out.all.append(Match(path: path, isFolder: whole.isFolder)) }
        out.all += inner.prefix(most).map { Match(path: $0.path, isFolder: $0.isFolder) }
        if !start.isEmpty {
            let names = inner.filter { $0.isFolder || !inner.contains(where: \.isFolder) }.map(\.name) + (whole == nil ? [] : [start])
            if let first = names.first { out.common = names.dropFirst().reduce(first) { $0.commonPrefix(with: $1, options: .caseInsensitive) } }
        }
        return out
    }
}

/// The folders that were gone to like this, the last one first.
struct VisitedFolders: Codable, Equatable {
    var folders: [String] = []
    static let store = SettingsStore("go-to-folder", initial: VisitedFolders())
}

/// A large field for a path, with what it may mean below.
enum GoToFolder {
    private static weak var shown: Window?

    static func show(for browser: Browser? = Browser.front, start: String? = nil) {
        if let shown { return shown.activate() }
        let visited = VisitedFolders.store.settings.folders.filter { FileManager.default.fileExists(atPath: $0) }
        let first = start ?? visited.first.map { PathMatches.short($0) } ?? (browser?.folder).map { PathMatches.short($0) } ?? "~"
        let page = GoToPage(first, visited: visited)
        let window = Window(title: tr("Go to Folder"), size: GoToPage.size, minimumSize: GoToPage.size, kind: browser.map { .sheet(on: $0.window) } ?? .alert)
        page.onClose = { [unowned window] in window.close() }
        page.onGo = { [unowned window] path in
            guard let file = FileEntry(path) else { return Sound.alert() }
            let folder = file.isFolder ? path : (path as NSString).deletingLastPathComponent, files: Set<String> = file.isFolder ? [] : [path]
            // A server may be gone by then, and asking for it takes long.
            if !folder.hasPrefix("/run/user/") { VisitedFolders.store.change { $0.folders = Array(([folder] + $0.folders.filter { $0 != folder }).prefix(10)) } }
            window.close()
            if let browser { browser.go(to: .folder(folder), selecting: files) } else { Browser.open(.folder(folder), selecting: files) }
        }
        window.content.addSubview(Filling(page))
        window.focus(page.field)
        // What was typed already goes on.
        let end = page.field.text.utf16.count
        page.field.select(start == nil ? 0..<end : end..<end)
        shown = window
    }
}

final class GoToPage: View {
    static let size = Size(466, 190)
    private static let fieldHeight = 36.0, rowHeight = 22.0
    let field: TextField
    var onGo: (String) -> Void = { _ in }, onClose: () -> Void = {}
    private let clear = ClearButton(), heading = Label("", font: Font(size: 12, weight: 600), isSecondary: true), list = PathList(), scroller: ScrollView
    private let visited: [String]
    private var found = PathMatches(), foundFor: String?, attempt = 0

    init(_ text: String, visited: [String]) {
        field = TextField(text, placeholder: tr("Go to Folder"), font: Font(size: 15), isPlain: true)
        self.visited = visited
        scroller = ScrollView(list)
        super.init()
        field.accessibilityLabel = tr("Folder Path")
        for view in [field, clear, heading, scroller] as [View] { addSubview(view) }
        field.onChange = { [unowned self] _ in look() }
        field.onKey = { [unowned self] in key($0) }
        field.onSubmit = { [unowned self] _ in go(); return true }
        clear.action = { [unowned self] in
            if field.text.isEmpty { return onClose() }
            field.text = ""
            window?.focus(field)
            look()
        }
        list.onGo = { [unowned self] in onGo($0.path) }
        list.onChoose = { [unowned self] row in scroller.scrollToVisible(Rect(0, Double(row) * Self.rowHeight, 1, Self.rowHeight)) }
        look()
    }

    private func look() {
        let text = field.text
        attempt += 1
        let mine = attempt
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else {
            (found, foundFor) = (PathMatches(all: visited.map { .init(path: $0, isFolder: true) }), text)
            return showFound(visited.isEmpty ? "" : tr("Recent Folders:"))
        }
        // Folders of other computers may take their time.
        Application.shared.loop.inBackground({ PathMatches.find(text) }) { [weak self] new in
            guard let self, mine == attempt else { return }
            (found, foundFor) = (new, text)
            showFound(new.all.isEmpty ? tr("There is no such folder.") : tr("Go to:"))
        }
    }
    private func showFound(_ title: String) {
        heading.text = title
        list.show(found.all)
        scroller.setNeedsLayout()
        scroller.scrollToVisible(Rect(0, 0, 1, 1))
        base?.accessibilityNeedsUpdate()
    }
    private func go() {
        // Whoever types fast is ahead of the list.
        if foundFor == field.text, let chosen = list.chosenMatch { return onGo(chosen.path) }
        let path = PathMatches.full(field.text)
        if field.text.isEmpty || FileEntry(path) == nil { Sound.alert() } else { onGo(path) }
    }
    private func key(_ event: KeyEvent) -> Bool {
        switch event.key {
        case .down where event.modifiers.isEmpty: list.choose(by: 1)
        case .up where event.modifiers.isEmpty: list.choose(by: -1)
        case .tab where event.modifiers.isEmpty: complete()
        case .escape, .character(".") where event.modifiers == .command, .character("w") where event.modifiers == .command: onClose()
        default: return false
        }
        return true
    }
    /// Writes out as much as is certain, and then what is chosen.
    private func complete() {
        let now = foundFor == field.text ? found : PathMatches.find(field.text), typed = field.text
        let start = typed.split(separator: "/", omittingEmptySubsequences: false).last.map(String.init) ?? ""
        var new = typed
        if list.chosen == 0, !typed.hasSuffix("/"), typed != "~", now.common.count > start.count, now.all.count > 1 { new = String(typed.dropLast(start.count)) + now.common }
        else if let match = now.all.indices.contains(list.chosen) ? now.all[list.chosen] : now.all.first { new = match.text }
        guard new != typed else { return Sound.alert() }
        field.text = new
        field.select(new.utf16.count..<new.utf16.count)
        look()
    }

    override func layout() {
        let w = bounds.width, h = Self.fieldHeight, rtl = Theme.isRightToLeft
        field.frame = Rect(rtl ? 40 : 14, 0, w - 54, h)
        clear.frame = Rect(rtl ? 10 : w - 34, h / 2 - 12, 24, 24)
        heading.frame = Rect(21, h + 13, w - 42, 18)
        scroller.frame = Rect(0, h + 34, w, bounds.height - h - 34)
    }
    override func draw(_ canvas: Canvas) { canvas.fill(Rect(0, Self.fieldHeight, bounds.width, 1), theme.separator) }

    /// Empties the field, and then leaves.
    private final class ClearButton: PressControl {
        var action: () -> Void = {}
        override var acceptsFocus: Bool { false }
        override func press() { action() }
        override func draw(_ canvas: Canvas) {
            let r = bounds.insetBy(5)
            canvas.fill(r, radius: r.width / 2, pressed(theme.secondaryText))
            canvas.draw(.cross, in: r, size: 9, weight: 2.6, theme.windowBackground)
        }
        override var accessibility: Accessibility? {
            var out = Accessibility(.button, label: tr("Clear"))
            out.actions = [.press]
            return out
        }
    }

    /// Paths with their last part in bold, of which one is chosen.
    private final class PathList: View {
        private(set) var chosen = 0
        private var rows: [PathRow] = []
        var onGo: (PathMatches.Match) -> Void = { _ in }, onChoose: (Int) -> Void = { _ in }
        var chosenMatch: PathMatches.Match? { rows.indices.contains(chosen) ? rows[chosen].match : nil }

        func show(_ new: [PathMatches.Match]) {
            rows.forEach { $0.removeFromSuperview() }
            chosen = 0
            rows = new.enumerated().map { i, match in
                let row = PathRow(match)
                row.isChosen = i == 0
                row.action = { [unowned self] in onGo(match) }
                addSubview(row)
                return row
            }
            setNeedsLayout()
            setNeedsDisplay()
        }
        func choose(by step: Int) {
            guard !rows.isEmpty else { return Sound.alert() }
            let new = max(0, min(rows.count - 1, chosen + step))
            guard new != chosen else { return }
            rows[chosen].isChosen = false
            rows[new].isChosen = true
            chosen = new
            onChoose(new)
            base?.accessibilityNeedsUpdate()
        }
        override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? GoToPage.size.width, Double(rows.count) * GoToPage.rowHeight + 8) }
        override func layout() { for (i, row) in rows.enumerated() { row.frame = Rect(10, Double(i) * GoToPage.rowHeight, bounds.width - 20, GoToPage.rowHeight) } }
        override var accessibility: Accessibility? { Accessibility(.list, label: tr("Folders")) }
    }

    private final class PathRow: PressControl {
        let match: PathMatches.Match
        var action: () -> Void = {}
        var isChosen = false { didSet { setNeedsDisplay() } }
        init(_ match: PathMatches.Match) { self.match = match; super.init() }
        override var acceptsFocus: Bool { false }
        override func press() { action() }
        override func draw(_ canvas: Canvas) {
            let isLit = isChosen || isPressed, color = isLit ? theme.onAccent : theme.text
            if isLit { canvas.fill(bounds, radius: 6, pressed(theme.accent)) }
            let names = match.parts, inset = 8.0, arrow = 14.0, room = bounds.width - 2 * inset
            let last = TextLayout(names.last!, font: Font(size: 13, weight: 700), color: color, maxWidth: room)
            var texts = [last], width = last.width
            // Of a long way the beginning goes first.
            for name in names.dropLast().reversed() {
                let text = TextLayout(name, font: Font(size: 13), color: color, maxWidth: room)
                if width + text.width + arrow + 24 > room, texts.count < names.count {
                    texts.insert(TextLayout("…", font: Font(size: 13), color: color, maxWidth: 24), at: 0)
                    break
                }
                texts.insert(text, at: 0)
                width += text.width + arrow
            }
            let rtl = Theme.isRightToLeft
            var x = inset
            for (i, text) in texts.enumerated() {
                canvas.draw(text, at: Point(rtl ? bounds.width - x - text.width : x, (bounds.height - text.height) / 2))
                x += text.width
                if i < texts.count - 1 {
                    canvas.draw(rtl ? .chevronLeft : .chevronRight, in: Rect(rtl ? bounds.width - x - arrow : x, 0.5, arrow, bounds.height), size: 10, weight: 2.2, color.opacity(isLit ? 1 : 0.7))
                    x += arrow
                }
            }
        }
        override var accessibility: Accessibility? {
            var out = Accessibility(.listItem, label: match.parts.joined(separator: ", "))
            out.isSelected = isChosen
            out.actions = [.press]
            return out
        }
    }
}

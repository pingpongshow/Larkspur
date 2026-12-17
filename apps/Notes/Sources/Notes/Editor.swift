import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// The note that is open: what it says, the date it was changed, and what is in it.
final class Editor: View {
    let text = RichTextView()
    private let scroller: ScrollView
    private let date = Label("", font: Font(size: 11.5), isSecondary: true, alignment: .center)
    private let empty = Label("", font: Font(size: 15, weight: 600), isSecondary: true, alignment: .center)
    private let locked = LockedPanel()
    private(set) var note: Note?
    private(set) var body = NoteBody()
    /// Everything seen in notes since the app started, for what is pasted from one into another.
    private static var pool: [String: Attachment] = [:]
    private var saving: EventLoop.Timer?
    private var isLoading = false
    var onChange: () -> Void = {}
    /// Words looked for, shown in the text.
    var searchWords: [String] = [] { didSet { if searchWords != oldValue { markWords() } } }
    var isOpen: Bool { note != nil && locked.isHidden }

    init() {
        scroller = ScrollView(text)
        super.init()
        for v in [scroller, empty, locked] as [View] { addSubview(v) }
        text.addSubview(date)
        text.textInset = Size(28, 44)
        text.placeholder = ""
        text.accessibilityLabel = tr("Note")
        text.onRichChange = { [unowned self] in changed() }
        text.attachmentSize = { [unowned self] id, width in size(of: id, width) }
        text.attachmentView = { [unowned self] id in view(of: id) }
        text.decorate = { [unowned self] paragraph in Tags.ranges(paragraph).map { ($0, theme.accent) } }
        text.suggest = { [unowned self] paragraph, caret in suggestion(paragraph, caret) }
        text.onLink = { [unowned self] in follow($0) }
        text.onDropFiles = { [unowned self] files, at in add(files, at: at) }
        text.html = { [unowned self] rich in Formats.html(NoteBody(text: rich, attachments: body.attachments)) { id, a in a.kind == .picture ? Lock.data(id, in: body).map { "data:image;base64," + $0.base64EncodedString() } : nil } }
        text.fromHTML = { html in
            let b = Formats.read(html: html)
            for (id, a) in b.attachments { Self.pool[id] = a }
            return b.text
        }
        text.moreMenu = { [unowned self] in contextItems() }
        text.drawBehind = { [unowned self] canvas, r in drawPaper(canvas, r) }
        locked.onOpen = { [unowned self] in reload() }
        show(nil)
    }

    override func layout() {
        scroller.frame = bounds
        empty.frame = Rect(20, bounds.height / 2 - 14, bounds.width - 40, 28)
        locked.frame = bounds
        date.frame = Rect(0, 14, max(0, text.bounds.width), 18)
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { frame.size }
    /// White, as paper; the window's grey is for its edges.
    override func draw(_ canvas: Canvas) { canvas.fill(bounds, theme.fieldBackground) }

    // MARK: Opening

    /// Opens a note, or nothing; what was open is kept first.
    func show(_ n: Note?, emptyText: String = "") {
        saveNow()
        note = n
        empty.text = n == nil ? emptyText : ""
        empty.isHidden = n != nil
        reload()
    }
    /// Reads the note again, as after it was unlocked.
    func reload() {
        guard let n = note else {
            body = NoteBody()
            setText(RichText())
            (scroller.isHidden, locked.isHidden) = (true, true)
            return
        }
        if n.isLocked && !Lock.canRead(n.id) {
            (scroller.isHidden, locked.isHidden) = (true, false)
            locked.show(n)
            return
        }
        let read = n.isLocked ? Lock.body(n.id) : Library.shared.body(n.id)
        body = read ?? NoteBody()
        for (id, a) in body.attachments { Self.pool[id] = a }
        (scroller.isHidden, locked.isHidden) = (false, true)
        text.allowsEditing = n.deleted == nil
        text.textSize = NotesSettings.now.textSize
        setText(body.text)
        updateDate()
        markWords()
    }
    private func setText(_ t: RichText) {
        isLoading = true
        text.richText = t
        isLoading = false
        text.setNeedsLayout()
        scroller.scroll(to: Point(0, 0), animated: false)
    }
    /// The note changed elsewhere, as by syncing; it is shown again if nobody is writing in it.
    func refreshFromLibrary() {
        guard let n = note, let now = Library.shared.notes[n.id] else { if note != nil { show(nil) }; return }
        let wasLocked = n.isLocked
        note = now
        if saving == nil, now.modified != n.modified || now.isLocked != wasLocked || now.deleted != n.deleted { reload() } else { updateDate() }
    }
    private func updateDate() {
        guard let n = note else { return }
        date.text = DateWords.text(n.modified, "yMMMMdjmm")
    }
    func focusText() { if isOpen { window?.focus(text) } }
    func focusStart() {
        guard isOpen else { return }
        window?.focus(text)
        text.select(0..<0)
    }

    // MARK: Changes

    private func changed() {
        guard !isLoading, note != nil else { return }
        adopt()
        body.text = text.richText
        if NotesSettings.now.sortsChecked { sortChecked() }
        isDirty = true
        saving?.cancel()
        saving = Application.shared.loop.schedule(after: 0.6) { [weak self] in self?.saveNow() }
        onChange()
    }
    /// Pasted pictures, files and tables become this note's own, each once: the first use of one the note
    /// has stays, and every other is a copy.
    private func adopt() {
        var seen = Set<String>(), renames: [(Range<Int>, String)] = []
        for run in text.richText.runs {
            guard let id = run.style.attachment else { continue }
            for k in run.range {
                if body.attachments[id] != nil, seen.insert(id).inserted { continue }
                guard var a = body.attachments[id] ?? Self.pool[id] else { continue }
                let new = a.kind == .table ? UUID().uuidString : (Lock.data(id, in: NoteBody(attachments: [id: a])).map { Library.shared.keep($0) } ?? UUID().uuidString)
                a.data = nil
                body.attachments[new] = a
                Self.pool[new] = a
                renames.append((k..<k + 1, new))
                seen.insert(new)
            }
        }
        guard !renames.isEmpty else { return }
        let caret = text.selectedRange
        isLoading = true
        text.change { t in for (r, id) in renames { t.setStyle(r) { $0.attachment = id } } }
        isLoading = false
        text.select(caret)
    }
    private func sortChecked() {
        let t = text.richText
        // Only when a checked item stands above one that is not, in the same list.
        var needs = false
        for i in t.paragraphs.indices.dropLast() where t.paragraphs[i].kind == .checklist && t.paragraphs[i].isChecked && t.paragraphs[i + 1].kind == .checklist && !t.paragraphs[i + 1].isChecked && t.paragraphs[i + 1].indent == t.paragraphs[i].indent { needs = true }
        if needs { isLoading = true; text.moveCheckedToBottom(); isLoading = false; body.text = text.richText }
    }
    /// Keeps what was written, at once.
    func saveNow() {
        saving?.cancel()
        saving = nil
        guard isDirty, let n = note, let current = Library.shared.notes[n.id] else { return }
        isDirty = false
        // What is no longer in the text is not kept with it.
        let used = Set(body.text.runs.compactMap(\.style.attachment))
        body.attachments = body.attachments.filter { used.contains($0.key) }
        if current.isLocked { Lock.save(current, body) } else { Library.shared.save(current, body: body) }
        note = Library.shared.notes[n.id]
        updateDate()
    }
    /// Something was written that is not kept yet.
    private var isDirty = false

    // MARK: Pictures, files, tables

    private func size(of id: String, _ width: Double) -> Size {
        guard let a = body.attachments[id] ?? Self.pool[id] else { return Size(0, 0) }
        switch a.kind {
        case .picture:
            // As wide as the line at most, and never wider than the picture is.
            let w = a.width ?? 400, h = a.height ?? 300, most = min(width, w)
            return Size(most.rounded(), (most * h / max(1, w)).rounded())
        case .file: return Size(min(width, 340), 58)
        case .table: return TableAttachment.size(a.cells ?? [[""]], width)
        }
    }
    private func view(of id: String) -> View? {
        guard let a = body.attachments[id] ?? Self.pool[id] else { return nil }
        switch a.kind {
        case .picture: return PictureAttachment(id, data: { [weak self] in self.flatMap { Lock.data(id, in: $0.body) } }) { [weak self] in self?.openFile(id) }
        case .file: return FileAttachment(a, size: Lock.data(id, in: body)?.count ?? 0) { [weak self] in self?.openFile(id) }
        case .table:
            let t = TableAttachment(a.cells ?? [[""]], editable: text.allowsEditing)
            t.onChange = { [weak self, weak t] cells in
                guard let self, let t else { return }
                body.attachments[id]?.cells = cells
                Self.pool[id]?.cells = cells
                isDirty = true
                text.attachmentChanged(id)
                _ = t
                saving?.cancel()
                saving = Application.shared.loop.schedule(after: 0.6) { [weak self] in self?.saveNow() }
            }
            t.onConvert = { [weak self] in self?.tableToText(id) }
            t.onRemove = { [weak self] in self?.remove(id) }
            return t
        }
    }
    /// Puts a table where the caret is.
    func insertTable() {
        guard isOpen, text.allowsEditing else { return }
        let id = UUID().uuidString
        body.attachments[id] = Attachment(kind: .table, cells: Array(repeating: Array(repeating: "", count: 3), count: 3))
        Self.pool[id] = body.attachments[id]
        insertAttachment(id)
        Application.shared.loop.schedule(after: 0) { [weak self] in (self?.text.viewOf(id) as? TableAttachment)?.focusFirst() }
    }
    private func insertAttachment(_ id: String) {
        var s = RichText.Style(); s.attachment = id
        let p = text.currentParagraph
        // Each on a line of its own, as in Notes.
        var piece = RichText("\u{FFFC}", style: s)
        let caret = text.selectedRange.lowerBound, units = Array(text.richText.string.utf16)
        if caret > 0, units[caret - 1] != 10 { piece = RichText.joined([RichText(), piece]) }
        if caret >= units.count || units[caret] != 10 { piece = RichText.joined([piece, RichText(paragraph: p.kind.isList ? RichText.Paragraph() : p)]) }
        text.insert(piece)
    }
    /// Pictures and other files from disk.
    func add(_ files: [String], at offset: Int? = nil) {
        guard isOpen, text.allowsEditing else { return }
        if let offset { text.select(offset..<offset) }
        for path in files {
            guard let data = FileManager.default.contents(atPath: path), data.count < 200_000_000 else { continue }
            let name = (path as NSString).lastPathComponent, ending = (name as NSString).pathExtension.lowercased()
            let id = Library.shared.keep(data)
            if ["png", "jpg", "jpeg", "webp", "gif", "bmp", "svg", "heic", "avif"].contains(ending), let image = Image(data: data, fitting: 8192, 8192) {
                body.attachments[id] = Attachment(kind: .picture, name: name, type: "image/" + ending, width: Double(image.width), height: Double(image.height))
            } else {
                body.attachments[id] = Attachment(kind: .file, name: name, type: ending)
            }
            Self.pool[id] = body.attachments[id]
            insertAttachment(id)
        }
    }
    func chooseFiles() {
        guard isOpen else { return }
        FileDialog.open(tr("Attach Files"), [.init(tr("All Files"))], several: true, in: NSHomeDirectory(), on: window) { [weak self] answer in
            if let files = answer?.files { self?.add(files) }
        }
    }
    private func openFile(_ id: String) {
        guard let a = body.attachments[id], let data = Lock.data(id, in: body) else { return }
        // Opened from a copy, so that the note keeps its own.
        let folder = NSTemporaryDirectory() + "larkspur-notes-" + id
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let name = a.name.isEmpty ? (a.kind == .picture ? tr("Picture", context: "file name") + ".png" : tr("File", context: "file name")) : a.name.replacingOccurrences(of: "/", with: "-")
        let path = folder + "/" + name
        _ = FileManager.default.createFile(atPath: path, contents: data, attributes: [.posixPermissions: 0o600])
        Launcher.openFiles([path])
    }
    private func remove(_ id: String) {
        guard let at = text.offset(of: id) else { return }
        text.select(at..<at + 1)
        text.insert(RichText())
    }
    private func tableToText(_ id: String) {
        guard let at = text.offset(of: id), let cells = body.attachments[id]?.cells else { return }
        text.select(at..<at + 1)
        text.insert(RichText(cells.map { $0.joined(separator: "\t") }.joined(separator: "\n")))
    }
    /// Text that is selected becomes a table, a line a row and tabs between cells.
    func textToTable() {
        let r = text.selectedRange
        guard isOpen, !r.isEmpty else { return insertTable() }
        let units = Array(text.richText.string.utf16)[r], words = String(utf16CodeUnits: Array(units), count: units.count)
        var rows = words.split(separator: "\n", omittingEmptySubsequences: true).map { $0.components(separatedBy: "\t") }
        let width = rows.map(\.count).max() ?? 1
        rows = rows.map { $0 + Array(repeating: "", count: width - $0.count) }
        let id = UUID().uuidString
        body.attachments[id] = Attachment(kind: .table, cells: rows)
        Self.pool[id] = body.attachments[id]
        var s = RichText.Style(); s.attachment = id
        text.insert(RichText("\u{FFFC}", style: s))
    }

    // MARK: Math, links, paper

    private func suggestion(_ paragraph: String, _ caret: Int) -> String? {
        guard NotesSettings.now.math != .off, caret == paragraph.utf16.count, paragraph.hasSuffix("=") else { return nil }
        let t = text.richText, i = t.paragraphIndex(at: text.selectedRange.lowerBound), units = Array(t.string.utf16)
        let earlier = t.paragraphRanges.prefix(i).map { String(utf16CodeUnits: Array(units[$0]), count: $0.count) }
        guard let result = MathNotes.result(paragraph, variables: MathNotes.variables(earlier)) else { return nil }
        if NotesSettings.now.math == .insert {
            Application.shared.loop.schedule(after: 0) { [weak self] in
                guard let self, text.selectedRange.lowerBound == text.richText.paragraphRanges[safe: i]?.upperBound else { return }
                text.insert(RichText(" " + result, style: text.currentStyle))
            }
            return nil
        }
        return " " + result
    }
    private func follow(_ url: String) {
        let low = url.lowercased()
        if low.hasPrefix("http://") || low.hasPrefix("https://") || low.hasPrefix("mailto:") { _ = Launcher.run(["xdg-open", url]) }
        else if low.hasPrefix("larkspur-note:") { NotesWindow.current?.reveal(String(url.dropFirst("larkspur-note:".count))) }
    }
    var paper: Paper { body.paper ?? .none }
    func setPaper(_ p: Paper) {
        guard isOpen else { return }
        body.paper = p
        isDirty = true
        saveNow()
        text.setNeedsDisplay()
    }
    private func drawPaper(_ canvas: Canvas, _ r: Rect) {
        guard let p = body.paper, p != .none else { return }
        let step = p.step, color = theme.text.opacity(Theme.appearance == .dark ? 0.12 : 0.09), top = 40.0
        var y = top + (max(0, r.y - top) / step).rounded(.down) * step
        while y < r.y + r.height { canvas.fill(Rect(r.x, y, r.width, 1), color); y += step }
        if p.isGrid {
            var x = (r.x / step).rounded(.down) * step
            while x < r.x + r.width { canvas.fill(Rect(x, max(top, r.y), 1, r.y + r.height - max(top, r.y)), color); x += step }
        }
    }
    private func markWords() {
        let words = searchWords.filter { !$0.isEmpty }
        guard !words.isEmpty, isOpen else { text.marks = []; return }
        let s = text.richText.string as NSString
        var out: [Range<Int>] = []
        for w in words {
            var at = NSRange(location: 0, length: s.length)
            while true {
                let found = s.range(of: w, options: [.caseInsensitive, .diacriticInsensitive], range: at)
                guard found.location != NSNotFound, found.length > 0 else { break }
                out.append(found.location..<found.location + found.length)
                at = NSRange(location: found.location + found.length, length: s.length - found.location - found.length)
            }
        }
        text.marks = out.sorted { $0.lowerBound < $1.lowerBound }
        text.currentMark = out.isEmpty ? nil : 0
        if let first = text.marks.first { text.reveal(first) }
    }
    /// The next place a searched word is.
    func nextMark(_ by: Int) {
        guard !text.marks.isEmpty else { return }
        let n = text.marks.count, now = ((text.currentMark ?? -by) + by + n) % n
        text.currentMark = now
        text.reveal(text.marks[now])
    }

    private func contextItems() -> [MenuItem] {
        guard isOpen, text.allowsEditing else { return [] }
        return [MenuItem(tr("Add Table"), symbol: .table) { [weak self] in self?.textToTable() }, MenuItem(tr("Attach Files…"), symbol: .clip) { [weak self] in self?.chooseFiles() }]
    }

    // MARK: Out

    /// The note on paper.
    func printPages() -> PrintPages? {
        guard isOpen, let n = note else { return nil }
        saveNow()
        let pages = PrintPages(title: n.title.isEmpty ? tr("New Note") : n.title)
        let copy = body
        pages.view(forWidth: { width in
            let v = RichTextView(copy.text)
            v.textInset = Size(0, 0)
            v.allowsEditing = false
            v.textSize = 11.5
            v.attachmentSize = { id, w in Editor.printSize(copy, id, w) }
            v.attachmentView = { id in Editor.printView(copy, id) }
            v.decorate = { Tags.ranges($0).map { ($0, Color(hex: 0x1F6FD6)) } }
            v.frame = Rect(0, 0, width, 10)
            return v
        })
        return pages
    }
    private static func printSize(_ b: NoteBody, _ id: String, _ width: Double) -> Size {
        guard let a = b.attachments[id] else { return Size(0, 0) }
        switch a.kind {
        case .picture: let w = min(width, (a.width ?? 400) / 2); return Size(w, w * (a.height ?? 300) / max(1, a.width ?? 400))
        case .file: return Size(min(width, 340), 58)
        case .table: return TableAttachment.size(a.cells ?? [[""]], width)
        }
    }
    private static func printView(_ b: NoteBody, _ id: String) -> View? {
        guard let a = b.attachments[id] else { return nil }
        switch a.kind {
        case .picture: return PictureAttachment(id, data: { Lock.data(id, in: b) }) {}
        case .file: return FileAttachment(a, size: Lock.data(id, in: b)?.count ?? 0) {}
        case .table: return TableAttachment(a.cells ?? [[""]], editable: false)
        }
    }
}

extension NoteBody {
    /// Lines or squares behind the text.
    var paper: Paper? {
        get { paperName.flatMap(Paper.init(rawValue:)) }
        set { paperName = newValue?.rawValue }
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

extension Symbol {
    static let compose = Symbol(path: "M10.5 4 H5.5 A1.5 1.5 0 0 0 4 5.5 V14.5 A1.5 1.5 0 0 0 5.5 16 H14.5 A1.5 1.5 0 0 0 16 14.5 V9.5 M8 12 L8.6 9.4 L14.8 3.2 A1.2 1.2 0 0 1 16.8 5.2 L10.6 11.4 Z")
    static let table = Symbol(path: "M3.5 4.5 H16.5 V15.5 H3.5 Z M3.5 8.2 H16.5 M3.5 11.9 H16.5 M7.8 4.5 V15.5 M12.2 4.5 V15.5")
    static let checklist = Symbol(path: "M3.5 5.8 L4.8 7 L7 4.6 M3.5 12.8 L4.8 14 L7 11.6 M9.5 6 H16.5 M9.5 13 H16.5")
    static let clip = Symbol(path: "M14.5 9.5 L9.3 14.7 A3.2 3.2 0 0 1 4.8 10.2 L10.8 4.2 A2.1 2.1 0 0 1 13.8 7.2 L8.1 12.9 A1 1 0 0 1 6.7 11.5 L11.6 6.6")
    static let textFormat = Symbol(path: "M3 15.5 L6.6 5 L10.2 15.5 M4.3 12 H8.9 M13.8 9.6 A2.3 2.3 0 1 1 13.8 14.2 A2.3 2.3 0 1 1 13.8 9.6 M16.1 9 V15.5")
    static let pin = Symbol(path: "M12.3 3.5 L16.5 7.7 L14.6 8.4 L11.9 11.1 L12 14 L10.6 15.4 L4.6 9.4 L6 8 L8.9 8.1 L11.6 5.4 Z M7.6 12.4 L3.5 16.5")
    static let smartFolder = Symbol(path: "M3 6 A1.5 1.5 0 0 1 4.5 4.5 H8 L9.8 6.5 H15.5 A1.5 1.5 0 0 1 17 8 V14 A1.5 1.5 0 0 1 15.5 15.5 H4.5 A1.5 1.5 0 0 1 3 14 Z M7.5 10.2 L9.2 11.8 M10.8 11.8 L12.5 10.2 M10 9 V9.1")
    static let unlocked = Symbol(path: "M6 9 V6.5 A4 4 0 0 1 13.6 4.8 M4.5 9 H15.5 V16.5 H4.5 Z M10 12 V13.5")
}

import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// A picture in a note, as wide as fits.
final class PictureAttachment: View, RichTextAttachmentView {
    private let id: String, data: () -> Data?, open: () -> Void
    private var image: Image?, loadedFor = 0.0, isSelected = false
    init(_ id: String, data: @escaping () -> Data?, open: @escaping () -> Void) { (self.id, self.data, self.open) = (id, data, open); super.init() }
    func setSelected(_ s: Bool) { if s != isSelected { isSelected = s; setNeedsDisplay() } }
    override var acceptsMouse: Bool { true }
    override func mouseDown(_ e: MouseEvent) { if e.clickCount == 2 { open() } else { superview?.mouseDown(e.moved(to: Point(e.location.x + frame.x, e.location.y + frame.y))) } }
    override func draw(_ canvas: Canvas) {
        // Read again at a size that suits, only when it grows much.
        let wanted = bounds.width * 2
        if image == nil || wanted > loadedFor * 1.3, let d = data() {
            image = Image(data: d, fitting: Int(wanted), Int(wanted * 4))
            loadedFor = wanted
        }
        if let image { canvas.draw(image, in: bounds, radius: 8) } else { canvas.fill(bounds, radius: 8, theme.text.opacity(0.06)); canvas.draw(.picture, in: Rect(bounds.midX - 12, bounds.midY - 12, 24, 24), size: 20, theme.secondaryText) }
        if isSelected { canvas.stroke(bounds.insetBy(1, 1), radius: 8, width: 3, theme.accent) }
    }
    override var accessibility: Accessibility? { Accessibility(.image, label: tr("Picture")) }
}

/// A file in a note, as a card with its kind and size.
final class FileAttachment: View, RichTextAttachmentView {
    private let a: Attachment, size: Int, open: () -> Void
    private var isSelected = false
    private var name = CachedText(), note = CachedText(), ending = CachedText()
    init(_ a: Attachment, size: Int, open: @escaping () -> Void) { (self.a, self.size, self.open) = (a, size, open); super.init() }
    func setSelected(_ s: Bool) { if s != isSelected { isSelected = s; setNeedsDisplay() } }
    override var acceptsMouse: Bool { true }
    override func mouseDown(_ e: MouseEvent) { if e.clickCount == 2 { open() } else { superview?.mouseDown(e.moved(to: Point(e.location.x + frame.x, e.location.y + frame.y))) } }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, radius: 10, theme.text.opacity(0.05))
        canvas.stroke(bounds.insetBy(0.5, 0.5), radius: 10, width: 1, isSelected ? theme.accent : theme.separator)
        // A sheet with its ending on it.
        let sheet = Rect(12, 9, 32, 40)
        canvas.fill(sheet, radius: 4, theme.windowBackground)
        canvas.stroke(sheet.insetBy(0.5, 0.5), radius: 4, width: 1, theme.separator)
        let end = (a.name as NSString).pathExtension.uppercased()
        ending.draw(String(end.prefix(4)), in: Rect(sheet.x, sheet.y + 22, sheet.width, 12), font: Font(size: 8.5, weight: 700), color: theme.accent, alignment: .center, on: canvas)
        name.draw(a.name, in: Rect(54, 11, bounds.width - 64, 18), font: Font(size: 13, weight: 600), color: theme.text, on: canvas)
        note.draw(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file), in: Rect(54, 30, bounds.width - 64, 16), font: Font(size: 11.5), color: theme.secondaryText, on: canvas)
        if isSelected { canvas.stroke(bounds.insetBy(1, 1), radius: 10, width: 3, theme.accent) }
    }
    override var accessibility: Accessibility? { Accessibility(.button, label: a.name) }
    override func accessibilityPress() { open() }
}

/// A table in a note: cells to write in, rows and columns that can be added and removed.
final class TableAttachment: View, RichTextAttachmentView {
    static let rowHeight = 30.0, minimumColumn = 72.0
    static func size(_ cells: [[String]], _ width: Double) -> Size {
        let columns = max(1, cells.first?.count ?? 1)
        return Size(min(width, max(Double(columns) * minimumColumn, min(width, Double(columns) * 150))), Double(max(1, cells.count)) * rowHeight + 1)
    }
    private(set) var cells: [[String]]
    private var fields: [[TextField]] = []
    private let editable: Bool
    private var isSelected = false
    var onChange: ([[String]]) -> Void = { _ in }
    var onConvert: () -> Void = {}
    var onRemove: () -> Void = {}

    init(_ cells: [[String]], editable: Bool) {
        self.cells = cells.isEmpty ? [[""]] : cells
        self.editable = editable
        super.init()
        build()
    }
    func setSelected(_ s: Bool) { if s != isSelected { isSelected = s; setNeedsDisplay() } }
    private func build() {
        fields.joined().forEach { $0.removeFromSuperview() }
        fields = cells.enumerated().map { r, row in
            row.enumerated().map { c, value in
                let f = TextField(value, isPlain: true)
                f.isEnabled = editable
                f.accessibilityLabel = tr("Row \(r + 1), column \(c + 1)")
                f.onChange = { [unowned self, unowned f] _ in
                    guard let (r, c) = place(of: f) else { return }
                    cells[r][c] = f.text
                    onChange(cells)
                }
                f.onKey = { [unowned self, unowned f] e in key(e, f) }
                f.onSubmit = { [unowned self, unowned f] _ in move(from: f, rows: 1, columns: 0, grows: true); return true }
                addSubview(f)
                return f
            }
        }
        setNeedsLayout()
        setNeedsDisplay()
    }
    private func place(of f: TextField) -> (Int, Int)? {
        for (r, row) in fields.enumerated() { if let c = row.firstIndex(where: { $0 === f }) { return (r, c) } }
        return nil
    }
    private var columnWidth: Double { bounds.width / Double(max(1, cells.first?.count ?? 1)) }
    override func layout() {
        let w = columnWidth
        for (r, row) in fields.enumerated() { for (c, f) in row.enumerated() { f.frame = Rect(Double(c) * w + 8, Double(r) * Self.rowHeight + 6, w - 16, Self.rowHeight - 12) } }
    }
    override func draw(_ canvas: Canvas) {
        let w = columnWidth, h = Double(cells.count) * Self.rowHeight
        canvas.stroke(Rect(0.5, 0.5, bounds.width - 1, h), radius: 6, width: 1, isSelected ? theme.accent : theme.separator)
        for r in 1..<max(1, cells.count) { canvas.fill(Rect(1, Double(r) * Self.rowHeight, bounds.width - 2, 1), theme.separator) }
        for c in 1..<max(1, cells.first?.count ?? 1) { canvas.fill(Rect(Double(c) * w, 1, 1, h - 1), theme.separator) }
    }
    func focusFirst() { if let f = fields.first?.first { window?.focus(f) } }
    private func key(_ e: KeyEvent, _ f: TextField) -> Bool {
        switch (e.key, e.modifiers) {
        case (.tab, []): move(from: f, rows: 0, columns: 1, grows: true); return true
        case (.tab, .shift): move(from: f, rows: 0, columns: -1, grows: false); return true
        case (.up, []): move(from: f, rows: -1, columns: 0, grows: false); return true
        case (.down, []): move(from: f, rows: 1, columns: 0, grows: false); return true
        case (.returnKey, .command): move(from: f, rows: 1, columns: 0, grows: true); return true
        default: return false
        }
    }
    /// To the next cell; past the last one a row is added.
    private func move(from f: TextField, rows: Int, columns: Int, grows: Bool) {
        guard let (r, c) = place(of: f) else { return }
        let width = cells[0].count
        var nr = r + rows, nc = c + columns
        if nc >= width { nc = 0; nr += 1 }
        if nc < 0 { nc = width - 1; nr -= 1 }
        if nr >= cells.count {
            guard grows, editable else { return }
            addRow(at: cells.count)
        }
        guard nr >= 0, nr < fields.count else { return }
        let target = fields[nr][nc]
        window?.focus(target)
        target.selectAll()
    }
    private var focused: (Int, Int)? { fields.enumerated().lazy.compactMap { r, row in row.firstIndex { $0.isFocused }.map { (r, $0) } }.first }
    func addRow(at i: Int) { cells.insert(Array(repeating: "", count: cells[0].count), at: max(0, min(cells.count, i))); changed() }
    func addColumn(at i: Int) { cells = cells.map { var row = $0; row.insert("", at: max(0, min(row.count, i))); return row }; changed() }
    func removeRow(_ i: Int) { guard cells.count > 1 else { return onRemove() }; cells.remove(at: i); changed() }
    func removeColumn(_ i: Int) { guard cells[0].count > 1 else { return onRemove() }; cells = cells.map { var row = $0; row.remove(at: i); return row }; changed() }
    private func changed() {
        build()
        onChange(cells)
    }
    override var acceptsMouse: Bool { true }
    override func menu(for event: MouseEvent) -> Menu? {
        guard editable else { return nil }
        let w = columnWidth, c = min(cells[0].count - 1, max(0, Int(event.location.x / w))), r = min(cells.count - 1, max(0, Int(event.location.y / Self.rowHeight)))
        return Menu([
            MenuItem(tr("Add Row Above")) { [weak self] in self?.addRow(at: r) },
            MenuItem(tr("Add Row Below")) { [weak self] in self?.addRow(at: r + 1) },
            MenuItem(tr("Add Column Before")) { [weak self] in self?.addColumn(at: c) },
            MenuItem(tr("Add Column After")) { [weak self] in self?.addColumn(at: c + 1) }, .separator,
            MenuItem(tr("Delete Row")) { [weak self] in self?.removeRow(r) },
            MenuItem(tr("Delete Column")) { [weak self] in self?.removeColumn(c) }, .separator,
            MenuItem(tr("Convert to Text")) { [weak self] in self?.onConvert() },
            MenuItem(tr("Delete Table")) { [weak self] in self?.onRemove() },
        ])
    }
    /// What the Format menu can do with the cell that has the keyboard.
    var currentCell: (row: Int, column: Int)? { focused.map { ($0.0, $0.1) } }
    override var accessibility: Accessibility? { Accessibility(.group, label: tr("Table")) }
}

/// A symbol by itself, such as a large lock.
final class SymbolView: View {
    var symbol: Symbol { didSet { setNeedsDisplay() } }
    let size: Double
    var color: Color?
    init(_ symbol: Symbol, size: Double) { (self.symbol, self.size) = (symbol, size); super.init() }
    override func draw(_ canvas: Canvas) { canvas.draw(symbol, in: bounds, size: size, color ?? theme.secondaryText) }
}

/// What a locked note shows until the password is given.
final class LockedPanel: View {
    private let symbol = SymbolView(.lock, size: 34)
    private let title = Label(tr("This note is locked."), font: Font(size: 17, weight: 700), alignment: .center)
    private let note = Label(tr("Enter the password for locked notes to view this note."), font: Font(size: 12), isSecondary: true, alignment: .center, maxLines: 2)
    private let field = TextField("", placeholder: tr("Password"), isSecure: true)
    private let hint = Button(tr("Show Hint")) {}
    private let problem = Label("", font: Font(size: 11.5), isSecondary: true, alignment: .center, maxLines: 2)
    var onOpen: () -> Void = {}
    init() {
        super.init()
        for v in [symbol, title, note, field, hint, problem] as [View] { addSubview(v) }
        field.accessibilityLabel = tr("Password")
        field.onSubmit = { [unowned self] _ in tryOpen(); return true }
        hint.action = { [unowned self] in problem.text = Lock.hint.isEmpty ? tr("There is no hint.") : tr("Hint: \(Lock.hint)") }
    }
    private var id = ""
    func show(_ n: Note) {
        id = n.id
        field.text = ""
        problem.text = ""
        let isOld = Lock.needsOld(n.id)
        hint.isHidden = Lock.hint.isEmpty || isOld
        note.text = isOld ? tr("This note was locked with an older password. Enter that password to view it.") : tr("Enter the password for locked notes to view this note.")
        Application.shared.loop.schedule(after: 0) { [weak self] in if let self, !isHidden { window?.focus(field) } }
    }
    private func tryOpen() {
        if Lock.needsOld(id) ? Lock.open(field.text, note: id) : Lock.open(field.text) { field.text = ""; onOpen(); NotesWindow.current?.editor.focusStart() }
        else { problem.text = tr("The password is wrong."); field.selectAll(); Sound.alert() }
    }
    override func layout() {
        let w = min(320, bounds.width - 40), x = (bounds.width - w) / 2, y = bounds.height / 2 - 110
        symbol.frame = Rect(bounds.width / 2 - 22, y, 44, 44)
        title.frame = Rect(x, y + 56, w, 24)
        note.frame = Rect(x, y + 84, w, 36)
        field.frame = Rect(x + 30, y + 128, w - 60, 26)
        problem.frame = Rect(x, y + 162, w, 34)
        hint.frame = Rect(bounds.width / 2 - 60, y + 200, 120, 26)
    }
}

/// Setting, giving and changing the password for locked notes.
enum LockSheets {
    /// Asks for a password the first time a note is locked; `done` follows when it is set.
    static func setPassword(on window: Window?, _ done: @escaping () -> Void) {
        let first = TextField("", placeholder: tr("Password"), isSecure: true), again = TextField("", placeholder: tr("Verify"), isSecure: true), hint = TextField("", placeholder: tr("Hint (recommended)"))
        (first.accessibilityLabel, again.accessibilityLabel, hint.accessibilityLabel) = (tr("Password"), tr("Verify"), tr("Hint"))
        let alert = Alert(tr("Create a password for locked notes."), message: tr("Locked notes are hidden from the list and can only be read with this password. If you forget it, they can’t be read."), style: .locked)
        alert.extra = Stack(.vertical, spacing: 8, alignment: .fill, [first, again, hint])
        var sheet: Window?
        alert.button(tr("Set Password"), staysOpen: true) {
            guard !first.text.isEmpty else { return alert.setMessage(tr("Enter a password.")) }
            guard first.text == again.text else { return alert.setMessage(tr("The passwords don’t match.")) }
            guard hint.text.isEmpty || !hint.text.localizedCaseInsensitiveContains(first.text) else { return alert.setMessage(tr("The hint can’t contain the password.")) }
            Lock.setPassword(first.text, hint: hint.text)
            sheet?.close()
            done()
        }.button(tr("Cancel"), role: .cancel)
        sheet = alert.show(on: window)
        Application.shared.loop.schedule(after: 0) { sheet?.focus(first) }
    }
    /// Asks for the password when locked notes are closed; `done` follows when they are open.
    static func ask(on window: Window?, _ done: @escaping () -> Void) {
        guard Lock.hasPassword else { return setPassword(on: window, done) }
        if Lock.isOpen { return done() }
        let field = TextField("", placeholder: tr("Password"), isSecure: true)
        field.accessibilityLabel = tr("Password")
        let alert = Alert(tr("Enter the password for locked notes."), style: .locked)
        alert.extra = field
        var sheet: Window?
        alert.button(tr("OK"), staysOpen: true) {
            guard Lock.open(field.text) else { field.selectAll(); return alert.setMessage(Lock.hint.isEmpty ? tr("The password is wrong.") : tr("The password is wrong. Hint: \(Lock.hint)")) }
            sheet?.close()
            done()
        }.button(tr("Cancel"), role: .cancel)
        sheet = alert.show(on: window)
        Application.shared.loop.schedule(after: 0) { sheet?.focus(field) }
    }
    static func changePassword(on window: Window?) {
        guard Lock.hasPassword else { return setPassword(on: window) { SettingsWindow.fill() } }
        let old = TextField("", placeholder: tr("Old Password"), isSecure: true), new = TextField("", placeholder: tr("New Password"), isSecure: true), again = TextField("", placeholder: tr("Verify"), isSecure: true), hint = TextField("", placeholder: tr("Hint (recommended)"))
        (old.accessibilityLabel, new.accessibilityLabel, again.accessibilityLabel, hint.accessibilityLabel) = (tr("Old Password"), tr("New Password"), tr("Verify"), tr("Hint"))
        let alert = Alert(tr("Change the password for locked notes."), style: .locked)
        alert.extra = Stack(.vertical, spacing: 8, alignment: .fill, [old, new, again, hint])
        var sheet: Window?
        alert.button(tr("Change Password"), staysOpen: true) {
            guard !new.text.isEmpty else { return alert.setMessage(tr("Enter a password.")) }
            guard new.text == again.text else { return alert.setMessage(tr("The passwords don’t match.")) }
            guard Lock.change(from: old.text, to: new.text, hint: hint.text) else { return alert.setMessage(tr("The old password is wrong.")) }
            sheet?.close()
            SettingsWindow.fill()
        }.button(tr("Cancel"), role: .cancel)
        sheet = alert.show(on: window)
        Application.shared.loop.schedule(after: 0) { sheet?.focus(old) }
    }
    static func reset(on window: Window?) {
        let count = Library.shared.notes.values.filter(\.isLocked).count
        let alert = Alert(tr("Reset the password for locked notes?"), message: count == 0 ? tr("A new password can be set the next time a note is locked.") : tr("Notes locked with the old password stay locked and can only be opened with it. New notes can be locked with a new password."), style: .warning)
        alert.button(tr("Reset Password"), role: .destructive) {
            Lock.forget()
            SettingsWindow.fill()
        }.button(tr("Cancel"), role: .cancel).show(on: window)
    }
}

extension Rect {
    var midX: Double { x + width / 2 }
    var midY: Double { y + height / 2 }
}

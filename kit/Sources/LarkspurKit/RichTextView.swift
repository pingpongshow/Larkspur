import Foundation

/// Something that stands in rich text in place of a character, such as a picture or a table,
/// and wants to know when it is selected.
public protocol RichTextAttachmentView: View {
    func setSelected(_ isSelected: Bool)
}

/// Editable rich text, as in a note: styles of characters and of paragraphs, lists, checklists,
/// headings whose parts fold away, and things such as pictures in the text. Put it in a scroll view.
///
/// Changes can be undone with their styles, and formatting is a step of its own.
public final class RichTextView: EditableText {
    public var richText: RichText {
        get { rich }
        set { restore(Snapshot(rich: newValue, anchor: 0, caret: 0), keepsSteps: false); undoStack.removeAll(); redoStack.removeAll() }
    }
    /// After every change of the text or its styles.
    public var onRichChange: () -> Void = {}
    public var textInset = Size(28, 18) { didSet { relayout() } }
    /// The size of ordinary text; the rest grows with it.
    public var textSize = 13.0 { didSet { if textSize != oldValue { cache.removeAll(); relayout() } } }
    /// The family of ordinary text, or nil for that of the desktop.
    public var textFamily: String? { didSet { if textFamily != oldValue { cache.removeAll(); relayout() } } }
    public var placeholder = "" { didSet { setNeedsDisplay() } }
    private var placeholderText = CachedText()
    /// Off for text that can only be read.
    public var allowsEditing = true { didSet { setNeedsDisplay() } }

    /// How large something in the text is, at most this wide.
    public var attachmentSize: (_ id: String, _ width: Double) -> Size = { _, _ in Size(0, 0) }
    /// What shows something in the text; asked once for each.
    public var attachmentView: (_ id: String) -> View? = { _ in nil }
    /// Colours for words of a paragraph, such as tags.
    public var decorate: (_ paragraph: String) -> [(range: Range<Int>, color: Color)] = { _ in [] }
    /// What could follow the caret, shown faintly; Tab or Return takes it.
    public var suggest: (_ paragraph: String, _ caret: Int) -> String? = { _, _ in nil }
    /// A link was clicked.
    public var onLink: (String) -> Void = { _ in }
    /// Files were dropped at a place.
    public var onDropFiles: (_ files: [String], _ at: Int) -> Void = { _, _ in }
    /// More for the context menu.
    public var moreMenu: () -> [MenuItem] = { [] }
    /// For the clipboard: the text in forms that other apps read, and back again from HTML.
    public var html: (RichText) -> String? = { _ in nil }
    public var fromHTML: (String) -> RichText? = { _ in nil }
    /// Marks that stand out, such as words searched for.
    /// Draws under the text, such as lines on paper, in the part that is in view.
    public var drawBehind: ((Canvas, Rect) -> Void)? { didSet { setNeedsDisplay() } }
    public var marks: [Range<Int>] = [] { didSet { if marks != oldValue { setNeedsDisplay() } } }
    public var currentMark: Int? { didSet { if currentMark != oldValue { setNeedsDisplay() } } }

    private var rich = RichText()
    /// What typing gets, when it was chosen without anything selected.
    private var pending: RichText.Style?, pendingAt = 0
    private struct Snapshot { var rich: RichText, anchor: Int, caret: Int }
    private var undoStack: [Snapshot] = [], redoStack: [Snapshot] = []
    private var lastSteps = 0, restoring = false
    /// How things were after the last change, for its undo.
    private var settled = Snapshot(rich: RichText(), anchor: 0, caret: 0)
    private var suggestion: String? { didSet { if suggestion != oldValue { setNeedsDisplay() } } }

    public init(_ text: RichText = RichText()) {
        super.init()
        restore(Snapshot(rich: text, anchor: 0, caret: 0), keepsSteps: false)
    }
    public static func scrolling(_ text: RichText = RichText()) -> (view: ScrollView, text: RichTextView) {
        let view = RichTextView(text), scroller = ScrollView(view)
        scroller.background = { $0.fieldBackground }
        return (scroller, view)
    }

    override var isEditable: Bool { isEnabled && allowsEditing }
    private var scroller: ScrollView? { superview?.superview as? ScrollView }
    private var visible: Rect { scroller?.visibleRect ?? bounds }
    override func clean(_ string: String) -> String { RichText.clean(string) }

    // MARK: Changes and undo

    override func contentChanged(notify: Bool = true) {
        if let changed = editor.takeChanged(), !restoring {
            if changed.oldEnd == .max || changed.oldEnd > rich.length {
                rich = RichText(editor.text)
            } else {
                let style = pending ?? rich.typingStyle(at: changed.start)
                rich.follow(editor.text, start: changed.start, oldEnd: changed.oldEnd, newEnd: changed.newEnd, style: style)
            }
        }
        if editor.stepCount != lastSteps, !restoring {
            lastSteps = editor.stepCount
            push(settled)
        }
        relayout()
        super.contentChanged(notify: notify)
        settle()
        if notify { onRichChange() }
    }
    private func settle() { settled = Snapshot(rich: rich, anchor: editor.anchor, caret: editor.caret) }
    private func push(_ s: Snapshot) {
        undoStack.append(s)
        if undoStack.count > 300 { undoStack.removeFirst() }
        redoStack.removeAll()
    }
    override var canUndo: Bool { !undoStack.isEmpty }
    override var canRedo: Bool { !redoStack.isEmpty }
    override func undo() {
        guard let s = undoStack.popLast() else { return }
        redoStack.append(Snapshot(rich: rich, anchor: editor.anchor, caret: editor.caret))
        restore(s)
    }
    override func redo() {
        guard let s = redoStack.popLast() else { return }
        undoStack.append(Snapshot(rich: rich, anchor: editor.anchor, caret: editor.caret))
        restore(s)
    }
    private func restore(_ s: Snapshot, keepsSteps: Bool = true) {
        restoring = true
        editor.replaceAll(with: s.rich.string)
        editor.select(anchor: min(s.anchor, s.rich.length), caret: min(s.caret, s.rich.length))
        rich = s.rich
        lastSteps = editor.stepCount
        pending = nil
        contentChanged(notify: keepsSteps)
        restoring = false
        settle()
        if !keepsSteps { cache.removeAll(); relayout() }
    }
    /// Changes styles as one step to undo.
    public func change(_ body: (inout RichText) -> Void) {
        guard isEditable else { return }
        commitComposition()
        var new = rich
        body(&new)
        guard new != rich else { return }
        push(Snapshot(rich: rich, anchor: editor.anchor, caret: editor.caret))
        rich = new
        // Typing afterwards is a step of its own.
        editor.select(anchor: editor.anchor, caret: editor.caret)
        relayout()
        settle()
        onRichChange()
        onChange(editor.text)
        setNeedsDisplay()
    }
    /// Puts rich text in place of the selection, as one step.
    public func insert(_ other: RichText) {
        guard isEditable else { return }
        commitComposition()
        let range = editor.selection
        var new = rich
        new.replace(range, with: other)
        push(Snapshot(rich: rich, anchor: editor.anchor, caret: editor.caret))
        restoring = true
        editor.replaceAll(with: new.string)
        editor.moveCaret(to: range.lowerBound + other.length)
        rich = new
        lastSteps = editor.stepCount
        contentChanged()
        restoring = false
        settle()
    }

    // MARK: Styles

    /// The style that typing gets now, or that the selection starts with.
    public var currentStyle: RichText.Style {
        if editor.hasSelection { return rich.style(at: editor.selection.lowerBound) }
        return pending ?? rich.typingStyle(at: editor.caret)
    }
    public var currentParagraph: RichText.Paragraph { rich.paragraphs[rich.paragraphIndex(at: editor.caret)] }
    /// Whether all that is selected, or what typing gets, has something.
    public func has(_ test: (RichText.Style) -> Bool) -> Bool { editor.hasSelection ? rich.all(editor.selection, test) : test(currentStyle) }
    /// Turns something on for the selection, or off if all of it has it already. Without a selection, for typing.
    public func toggle(_ key: WritableKeyPath<RichText.Style, Bool>) {
        let on = !has { $0[keyPath: key] }
        restyle { $0[keyPath: key] = on }
    }
    public func setHighlight(_ h: RichText.Highlight?) { restyle { $0.highlight = h } }
    public func setLink(_ url: String?) {
        if !editor.hasSelection, let url, !url.isEmpty {
            // Without a selection the address itself is put in.
            var link = RichText(url, style: currentStyle)
            link.setStyle(0..<link.length) { $0.link = url }
            return insert(link)
        }
        restyle { $0.link = url?.isEmpty == true ? nil : url }
    }
    /// Sets a family for the selection, or for typing; nil for that of the paragraph.
    public func setFont(_ family: String?) { restyle { $0.font = family } }
    /// Sets a size in points for the selection, or for typing.
    public func setSize(_ size: Double?) { restyle { $0.size = size.map { max(1, min(512, $0)) } } }
    /// Makes the letters of the selection larger or smaller, each from the size it has.
    public func resize(by delta: Double) {
        if editor.hasSelection {
            let range = editor.selection, ranges = rich.paragraphRanges
            change { r in
                for (i, pr) in ranges.enumerated() {
                    let part = max(range.lowerBound, pr.lowerBound)..<min(range.upperBound, pr.upperBound)
                    guard !part.isEmpty else { continue }
                    let p = r.paragraphs[i]
                    for run in r.runs(in: part) {
                        let now = pointSize(p, run.style)
                        r.setStyle(run.range) { $0.size = max(1, min(512, now + delta)) }
                    }
                }
            }
        } else {
            let now = pointSize(currentParagraph, currentStyle)
            restyle { $0.size = max(1, min(512, now + delta)) }
        }
    }
    /// The size of letters with a style, in a paragraph.
    public func pointSize(_ p: RichText.Paragraph, _ s: RichText.Style) -> Double { font(p, s).size }
    /// The family of letters with a style, in a paragraph.
    public func family(_ p: RichText.Paragraph, _ s: RichText.Style) -> String { font(p, s).family }
    public func setColor(_ color: UInt32?) { restyle { $0.color = color } }
    public func setBackground(_ color: UInt32?) { restyle { $0.background = color } }
    /// Changes the style of the selection, or what typing gets, in any way.
    public func setStyle(_ body: @escaping (inout RichText.Style) -> Void) { restyle(body) }
    /// The style of the selection or of typing, taken over: Paste Style.
    public func apply(_ style: RichText.Style) {
        restyle { s in
            let (link, attachment) = (s.link, s.attachment)
            s = style
            (s.link, s.attachment) = (link, attachment)
        }
    }
    public func setSpacing(_ spacing: Double) { let ps = selectedParagraphs; change { $0.setParagraphs(ps) { $0.spacing = max(0.5, min(4, spacing)) } } }
    /// Sets the style of the selected paragraphs: Paste Ruler.
    public func apply(_ paragraph: RichText.Paragraph) {
        let ps = selectedParagraphs
        change { $0.setParagraphs(ps) { p in (p.alignment, p.spacing, p.indent) = (paragraph.alignment, paragraph.spacing, paragraph.indent) } }
    }
    /// Puts other text in several places, keeping the style of each, as one step.
    public func replace(_ places: [(range: Range<Int>, text: String)], selecting selection: Range<Int>? = nil) {
        guard !places.isEmpty else { return }
        var new = rich
        for place in places.sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) {
            let style = new.style(at: place.range.isEmpty ? max(0, place.range.lowerBound - 1) : place.range.lowerBound).continued
            new.replace(place.range, with: RichText(RichText.clean(place.text), style: style))
        }
        let end = places.map { $0.range.lowerBound + $0.text.utf16.count }.max() ?? 0
        let s = selection ?? end..<end
        replaceWhole(new, caret: min(new.length, s.upperBound), anchor: min(new.length, s.lowerBound))
        revealCaret()
    }
    /// Which paragraph an offset is in, and how far into it, both from 1.
    public func position(of offset: Int) -> (line: Int, column: Int) {
        let i = rich.paragraphIndex(at: offset)
        return (i + 1, offset - rich.paragraphRanges[i].lowerBound + 1)
    }
    public var lineCount: Int { rich.paragraphs.count }
    public func range(ofLine line: Int) -> Range<Int>? { let r = rich.paragraphRanges; return r.indices.contains(line - 1) ? r[line - 1] : nil }
    private func restyle(_ body: @escaping (inout RichText.Style) -> Void) {
        if editor.hasSelection {
            let range = editor.selection
            change { $0.setStyle(range) { s in body(&s) } }
        } else {
            var s = currentStyle
            body(&s)
            (pending, pendingAt) = (s, editor.caret)
            onSelect()
        }
    }
    /// The paragraphs that the selection touches.
    private var selectedParagraphs: ClosedRange<Int> {
        let r = editor.selection
        // A selection that ends at the start of a paragraph does not mean it.
        let end = r.upperBound > r.lowerBound && r.upperBound > 0 && Array(editor.text.utf16)[r.upperBound - 1] == 10 ? r.upperBound - 1 : r.upperBound
        return rich.paragraphIndexes(r.lowerBound..<max(r.lowerBound, end))
    }
    /// Makes the selected paragraphs a kind, or body text if they all are already and it is a list.
    public func setKind(_ kind: RichText.Paragraph.Kind) {
        let ps = selectedParagraphs, all = ps.allSatisfy { rich.paragraphs[$0].kind == kind }
        change { $0.setParagraphs(ps) { p in p.kind = all && kind.isList ? .body : kind; if p.kind != .checklist { p.isChecked = false }; if p.kind.level == nil { p.isCollapsed = false } } }
    }
    public func toggleQuote() {
        let ps = selectedParagraphs, all = ps.allSatisfy { rich.paragraphs[$0].isQuote }
        change { $0.setParagraphs(ps) { $0.isQuote = !all } }
    }
    public func setAlignment(_ a: RichText.Paragraph.Alignment) { let ps = selectedParagraphs; change { $0.setParagraphs(ps) { $0.alignment = a } } }
    public func indent(_ by: Int) { let ps = selectedParagraphs; change { $0.setParagraphs(ps) { $0.indent += by } } }
    /// Ticks the checklist items selected, or unticks them if all are ticked.
    public func toggleChecked() {
        let ps = selectedParagraphs.filter { rich.paragraphs[$0].kind == .checklist }
        guard let first = ps.first, let last = ps.last else { return }
        let all = ps.allSatisfy { rich.paragraphs[$0].isChecked }
        change { $0.setParagraphs(first...last) { p in if p.kind == .checklist { p.isChecked = !all } } }
    }
    public func setAllChecked(_ on: Bool) { let n = rich.paragraphs.count; change { $0.setParagraphs(0...(n - 1)) { p in if p.kind == .checklist { p.isChecked = on } } } }
    /// Moves ticked items to the end of each checklist.
    public func moveCheckedToBottom() {
        let t = rich, parts = (0..<t.paragraphs.count).map { t.paragraph($0) }
        var order: [Int] = [], i = 0
        while i < parts.count {
            guard t.paragraphs[i].kind == .checklist else { order.append(i); i += 1; continue }
            var j = i
            while j < parts.count, t.paragraphs[j].kind == .checklist { j += 1 }
            order += (i..<j).filter { !t.paragraphs[$0].isChecked } + (i..<j).filter { t.paragraphs[$0].isChecked }
            i = j
        }
        guard order != Array(parts.indices) else { return }
        replaceWhole(RichText.joined(order.map { parts[$0] }), caret: 0)
    }
    /// Folds or unfolds every heading.
    public func setAllCollapsed(_ on: Bool) { let n = rich.paragraphs.count; change { $0.setParagraphs(0...(n - 1)) { p in if p.kind.level != nil { p.isCollapsed = on } } } }
    public var hasHeadings: Bool { rich.paragraphs.contains { $0.kind.level != nil } }
    /// Moves the selected paragraphs past the one above or below.
    public func moveParagraphs(up: Bool) {
        let ps = selectedParagraphs, ranges = rich.paragraphRanges
        guard up ? ps.lowerBound > 0 : ps.upperBound < ranges.count - 1 else { return }
        let other = up ? ps.lowerBound - 1 : ps.upperBound + 1
        var order = Array(ranges.indices)
        order.remove(at: other)
        order.insert(other, at: up ? ps.upperBound : ps.lowerBound)
        let shift = up ? -(ranges[other].count + 1) : ranges[other].count + 1
        let (anchor, caret) = (editor.anchor, editor.caret)
        replaceWhole(RichText.joined(order.map { rich.paragraph($0) }), caret: caret + shift, anchor: anchor + shift)
    }
    /// All of the text anew, as one step to undo.
    private func replaceWhole(_ new: RichText, caret: Int, anchor: Int? = nil) {
        guard isEditable else { return }
        commitComposition()
        push(Snapshot(rich: rich, anchor: editor.anchor, caret: editor.caret))
        restoring = true
        editor.replaceAll(with: new.string)
        editor.select(anchor: max(0, min(new.length, anchor ?? caret)), caret: max(0, min(new.length, caret)))
        rich = new
        lastSteps = editor.stepCount
        contentChanged()
        restoring = false
        settle()
    }
    /// The link at the caret, or across the selection.
    public var currentLink: String? { rich.style(at: editor.hasSelection ? editor.selection.lowerBound : max(0, editor.caret - 1)).link }

    // MARK: Keys

    public override func keyDown(_ event: KeyEvent) -> Bool {
        let m = event.modifiers, others = m.subtracting(.shift), extending = m.contains(.shift)
        let pi = rich.paragraphIndex(at: editor.caret), p = rich.paragraphs[pi], range = rich.paragraphRanges[pi]
        switch event.key {
        case .tab where others.isEmpty && isEditable:
            if let s = suggestion, !extending { suggestion = nil; insertText(s); return true }
            if p.kind.isList || editor.hasSelection && selectedParagraphs.count > 1 { indent(extending ? -1 : 1); return true }
            if extending { if p.indent > 0 { indent(-1) }; return true }
            insertText("\t")
        case .returnKey where others.isEmpty && isEditable:
            if let s = suggestion, !extending { suggestion = nil; insertText(s); return true }
            if extending { insertText("\n"); return true }
            commitComposition()
            // An empty item of a list, or of a quote, ends it.
            if range.isEmpty, p.kind.isList || p.isQuote || p.indent > 0 {
                change { $0.setParagraphs(pi...pi) { q in if q.kind.isList { q.kind = .body; q.isChecked = false } else if q.indent > 0 { q.indent -= 1 } else { q.isQuote = false } } }
                return true
            }
            let atStart = editor.caret == range.lowerBound && !range.isEmpty && !editor.hasSelection
            insertText("\n")
            if atStart {
                // What was here moves down as it was; the new line above is like it.
                var empty = p; (empty.isChecked, empty.isCollapsed) = (false, false)
                rich.setParagraph(pi, empty)
                rich.setParagraph(pi + 1, p)
                relayout(); settle(); onRichChange()
            }
        case .deleteBackward where others.isEmpty && isEditable && !editor.hasSelection && editor.caret == range.lowerBound && (p.kind.isList || p.isQuote || p.indent > 0 || (p.kind != .body && range.isEmpty)):
            // At the start of an item, Delete first takes away what it is.
            change { $0.setParagraphs(pi...pi) { q in if q.kind.isList { q.kind = .body; q.isChecked = false } else if q.indent > 0 { q.indent -= 1 } else if q.isQuote { q.isQuote = false } else { q.kind = .body } } }
        case .up where m == [.control, .command], .down where m == [.control, .command]:
            moveParagraphs(up: event.key == .up)
        case .escape where suggestion != nil:
            suggestion = nil
        default:
            if event.key == .up || event.key == .down { return verticalMove(event) }
            return super.keyDown(event)
        }
        return true
    }
    private func verticalMove(_ event: KeyEvent) -> Bool {
        let m = event.modifiers, extending = m.contains(.shift), others = m.subtracting(.shift)
        let down = event.key == .down
        if others == .command { move(.all, down ? .forward : .backward, extending: extending); return true }
        guard others.isEmpty else { return super.keyDown(event) }
        commitComposition()
        if editor.hasSelection, !extending { editor.moveCaret(to: down ? editor.selection.upperBound : editor.selection.lowerBound) }
        let r = caretRect, x = goal ?? r.x + 1
        let y = down ? r.y + r.height + 2 : r.y - 2
        let target = y < 0 ? 0 : y > height ? editor.length : offset(at: Point(x, y))
        editor.moveCaret(to: target, extending: extending)
        selectionChanged()
        goal = x
        return true
    }
    private var goal: Double?
    override func move(_ unit: TextEditor.Unit, _ direction: TextEditor.Direction, extending: Bool = false) { goal = nil; super.move(unit, direction, extending: extending) }

    /// Lists begin as they are written: “- ”, “* ”, “1. ” or “[] ” at the start of a paragraph.
    public override func insertText(_ string: String) {
        super.insertText(string)
        guard string == " ", isEditable, editor.marked == nil else { return }
        let pi = rich.paragraphIndex(at: editor.caret), range = rich.paragraphRanges[pi], p = rich.paragraphs[pi]
        guard p.kind == .body || p.kind.isList, editor.caret - range.lowerBound <= 4 else { return }
        let start = String(editor.text.utf16.dropFirst(range.lowerBound).prefix(editor.caret - range.lowerBound)) ?? ""
        let kind: RichText.Paragraph.Kind? = switch start { case "- ", "– ": .dash; case "* ", "• ": .bullet; case "1. ", "1) ": .number; case "[] ", "[ ] ": .checklist; default: nil }
        guard let kind, p.kind != kind else { return }
        let caret = editor.caret
        change { t in t.setParagraphs(pi...pi) { $0.kind = kind } }
        // The marks that were typed go, as one more step.
        editor.select(anchor: range.lowerBound, caret: caret)
        delete(.character, .backward)
    }

    override func selectionChanged() {
        if !restoring, editor.hasSelection || editor.caret != pendingAt { pending = nil }
        // A folded part opens when the caret goes into it.
        let pi = rich.paragraphIndex(at: editor.caret)
        if lines.indices.contains(pi), lines[pi].isHidden, let h = owner(of: pi) {
            rich.setParagraphs(h...h) { $0.isCollapsed = false }
            relayout()
        }
        super.selectionChanged()
        updateSuggestion()
        updateAttachmentSelection()
        setNeedsDisplay()
    }
    /// The folded heading that hides a paragraph.
    private func owner(of i: Int) -> Int? {
        var k = i - 1
        while k >= 0 { if rich.paragraphs[k].kind.level != nil, rich.paragraphs[k].isCollapsed, !lines[k].isHidden { return k }; k -= 1 }
        return nil
    }
    private func updateSuggestion() {
        guard isFocused, !editor.hasSelection, editor.marked == nil else { suggestion = nil; return }
        let pi = rich.paragraphIndex(at: editor.caret), range = rich.paragraphRanges[pi]
        guard editor.caret == range.upperBound, !range.isEmpty else { suggestion = nil; return }
        let text = String(editor.text.utf16.dropFirst(range.lowerBound).prefix(range.count)) ?? ""
        suggestion = suggest(text, editor.caret - range.lowerBound)
    }
    public override func focusChanged() { super.focusChanged(); updateSuggestion() }

    // MARK: Clipboard

    @discardableResult
    public override func copy() -> Bool {
        guard editor.hasSelection else { return false }
        let part = rich.slice(editor.selection)
        Self.copied = (editor.selectedText, part)
        var content: [(type: String, data: Data)] = [("text/plain;charset=utf-8", Data(editor.selectedText.utf8)), ("UTF8_STRING", Data(editor.selectedText.utf8))]
        if let h = html(part) { content.insert(("text/html", Data(h.utf8)), at: 0) }
        // Word processors and TextEdit read this one best.
        content.insert(("text/rtf", part.rtf(family: textFamily ?? Font().family, size: textSize)), at: 0)
        Clipboard.shared.copy(content)
        return true
    }
    /// What this app copied last, so that pasting it keeps everything.
    nonisolated(unsafe) private static var copied: (plain: String, rich: RichText)?
    public override func paste() {
        guard isEditable else { return }
        let types = Clipboard.shared.contentTypes, foreign = !Clipboard.shared.isOwn || Self.copied == nil
        if foreign, let type = ["text/rtf", "application/rtf", "text/richtext"].first(where: types.contains), let data = Clipboard.shared.wait(for: type), let made = RichText(rtf: data), !made.isEmpty {
            return insert(made)
        }
        if Clipboard.shared.contentTypes.contains("text/html"), !Clipboard.shared.isOwn || Self.copied == nil, let data = Clipboard.shared.wait(for: "text/html"), let made = fromHTML(String(decoding: data, as: UTF8.self)), !made.isEmpty {
            return insert(made)
        }
        Clipboard.shared.readText { [weak self] text in
            guard let self, isEditable, let text else { return }
            if let c = Self.copied, c.plain == text { return insert(c.rich) }
            let clean = clean(text)
            guard !clean.isEmpty else { return }
            // Plain text takes the style of where it goes.
            insert(RichText(clean, style: currentStyle.withoutLink, paragraph: currentParagraph.kind.level == nil ? currentParagraph : RichText.Paragraph()))
        }
    }
    /// Plain text, without its styles.
    public func pasteAndMatchStyle() {
        Clipboard.shared.readText { [weak self] text in
            guard let self, let text, isEditable else { return }
            insert(RichText(clean(text), style: currentStyle.withoutLink, paragraph: currentParagraph))
        }
    }

    // MARK: Laying out

    private final class Line {
        var range: Range<Int>, p: RichText.Paragraph, number = 0
        var x = 0.0, y = 0.0, width = 0.0, height = 0.0, before = 0.0
        var layout: TextLayout!
        var isHidden = false, isEmpty = false
        var key: Key!
        var lines: [Accessibility.Text.Line]?
        init(_ range: Range<Int>, _ p: RichText.Paragraph) { (self.range, self.p) = (range, p) }
    }
    private struct Key: Hashable {
        var text: String, runs: [RichText.Style], lengths: [Int], p: RichText.Paragraph, width: Double, marked: Range<Int>?, colors: [String], dark: Bool, size: Double, boxes: [Double]
    }
    private var lines: [Line] = []
    private var cache: [Key: TextLayout] = [:]
    private var width = 0.0, height = 0.0
    private var views: [String: View] = [:]
    private static let step = 24.0, marker = 24.0

    private func font(_ p: RichText.Paragraph, _ s: RichText.Style) -> Font {
        let base = textSize
        var f: Font = switch p.kind {
        case .title: Font(size: (base * 1.85).rounded(), weight: 700)
        case .heading: Font(size: (base * 1.4).rounded(), weight: 700)
        case .subheading: Font(size: (base * 1.15).rounded(), weight: 650)
        case .mono: Font(size: base - 0.5, family: "JetBrains Mono")
        default: textFamily.map { Font(size: base, family: $0) } ?? Font(size: base)
        }
        if let family = s.font { f = Font(size: f.size, weight: f.weight, family: family) }
        if let size = s.size { f.size = size }
        if s.isBold { f.weight = max(700, f.weight + 250) }
        return f
    }
    /// How far the text of a paragraph starts from the edge.
    private func inset(_ p: RichText.Paragraph) -> Double {
        var x = textInset.width + Double(p.indent) * Self.step
        if p.kind.isList { x += Self.marker }
        if p.isQuote { x += 16 }
        if p.kind == .mono { x += 10 }
        return x
    }
    private func spaceBefore(_ p: RichText.Paragraph, _ i: Int) -> Double {
        guard i > 0 else { return 0 }
        switch p.kind {
        case .title: return textSize * 0.6
        case .heading: return textSize * 0.9
        case .subheading: return textSize * 0.6
        case .mono: return rich.paragraphs[i - 1].kind == .mono ? 0 : 8
        default: return rich.paragraphs[i - 1].kind == .mono ? 8 : 0
        }
    }

    private func relayout() {
        guard width > 0 else { lines = rich.paragraphRanges.enumerated().map { Line($1, rich.paragraphs[$0]) }; return }
        let ranges = rich.paragraphRanges, units = Array(editor.text.utf16)
        var new: [Line] = [], counters = [Int](repeating: 0, count: RichText.Paragraph.deepest + 1)
        var hiddenBelow: Int? = nil
        var kept: [Key: TextLayout] = [:]
        let dark = Theme.appearance == .dark
        var y = textInset.height
        for (i, range) in ranges.enumerated() {
            let p = rich.paragraphs[i], line = Line(range, p)
            new.append(line)
            // Numbers count on in a list, each depth by itself.
            if p.kind == .number {
                counters[p.indent] += 1
                for d in (p.indent + 1)..<counters.count { counters[d] = 0 }
                line.number = counters[p.indent]
            } else if p.kind.isList {
                for d in p.indent..<counters.count { counters[d] = 0 }
            } else { for d in counters.indices { counters[d] = 0 } }
            // Under a folded heading, until one as high or higher.
            if let below = hiddenBelow {
                if let l = p.kind.level, l <= below { hiddenBelow = nil } else { line.isHidden = true }
            }
            if !line.isHidden, let l = p.kind.level, p.isCollapsed { hiddenBelow = l }
            line.x = inset(p)
            line.width = max(40, width - line.x - textInset.width)
            line.before = line.isHidden ? 0 : spaceBefore(p, i)
            // The text and its styles.
            let text = Array(units[range])
            line.isEmpty = text.isEmpty
            let runs = rich.runs(in: range)
            let marked = editor.marked.flatMap { m in m.overlaps(range) || m.lowerBound == range.lowerBound ? max(0, m.lowerBound - range.lowerBound)..<min(range.count, m.upperBound - range.lowerBound) : nil }
            let words = decorate(String(utf16CodeUnits: text, count: text.count))
            var boxes: [Double] = []
            for r in runs { if let id = r.style.attachment { boxes.append(attachmentSize(id, line.width).width) } }
            let key = Key(text: String(utf16CodeUnits: text, count: text.count), runs: runs.map(\.style), lengths: runs.map(\.range.count), p: p, width: line.width, marked: marked,
                          colors: words.map { "\($0.range)\($0.color)" }, dark: dark, size: textSize, boxes: boxes)
            line.key = key
            if let old = cache[key] ?? kept[key] { line.layout = old } else { line.layout = make(text, runs, range, p, line.width, marked, words) }
            kept[key] = line.layout
            line.height = line.isHidden ? 0 : max(line.layout.height, p.kind == .checklist ? 22 : 0)
            line.y = y + line.before
            y = line.y + line.height
        }
        cache = kept
        lines = new
        height = y + textInset.height + 40
        placeAttachments()
        scroller?.documentChanged(height: height, shift: 0)
        setNeedsDisplay()
    }
    private func make(_ text: [UInt16], _ runs: [(range: Range<Int>, style: RichText.Style)], _ range: Range<Int>, _ p: RichText.Paragraph, _ width: Double, _ marked: Range<Int>?, _ words: [(range: Range<Int>, color: Color)]) -> TextLayout {
        let color = isEnabled ? theme.text : theme.disabledText
        guard !text.isEmpty else {
            // An empty paragraph is as tall as its font.
            var run = TextLayout.Run(0..<1, font(p, rich.typingStyle(at: range.lowerBound)), color)
            run.lineHeight = (p.kind.level == nil ? 1.32 : 1.18) * p.spacing
            return TextLayout([0x200B], [run], alignment: align(p.alignment), maxWidth: width)
        }
        var out: [TextLayout.Run] = []
        for r in runs {
            let local = r.range.lowerBound - range.lowerBound..<r.range.upperBound - range.lowerBound
            // Words that are told apart, such as tags, take their colour.
            var cuts = Set([local.lowerBound, local.upperBound])
            for w in words where w.range.overlaps(local) { cuts.insert(max(local.lowerBound, w.range.lowerBound)); cuts.insert(min(local.upperBound, w.range.upperBound)) }
            if let m = marked, m.overlaps(local) { cuts.insert(max(local.lowerBound, m.lowerBound)); cuts.insert(min(local.upperBound, m.upperBound)) }
            let points = cuts.sorted()
            for (a, b) in zip(points, points.dropFirst()) where a < b {
                let s = r.style
                var run = TextLayout.Run(a..<b, font(p, s), s.link != nil ? theme.accent : s.highlight?.color ?? s.color.map { Color(hex: $0) } ?? color)
                if let w = words.first(where: { $0.range.contains(a) }), s.link == nil { run.color = w.color }
                if p.kind == .checklist, p.isChecked { run.color = theme.secondaryText }
                run.isItalic = s.isItalic
                run.isUnderlined = s.isUnderlined || s.link != nil || marked.map { $0.contains(a) } == true
                run.isStruck = s.isStruck
                run.background = s.highlight?.background ?? s.background.map { Color(hex: $0) }
                run.lineHeight = (p.kind.level == nil ? 1.32 : 1.18) * p.spacing
                if let id = s.attachment, b - a == 1 {
                    let size = attachmentSize(id, width)
                    run.box = (size, 4)
                }
                out.append(run)
            }
        }
        return TextLayout(text, out, alignment: align(p.alignment), isJustified: p.alignment == .justified, maxWidth: width)
    }
    private func align(_ a: RichText.Paragraph.Alignment) -> TextAlignment { switch a { case .leading, .justified: .leading; case .center: .center; case .trailing: .trailing } }
    /// Something in the text changed its size.
    public func attachmentChanged(_ id: String) {
        cache = cache.filter { k, _ in !k.runs.contains { $0.attachment == id } }
        relayout()
    }
    private func placeAttachments() {
        var seen = Set<String>()
        for line in lines {
            for r in rich.runs(in: line.range) {
                guard let id = r.style.attachment, r.range.count == 1 else { continue }
                guard seen.insert(id).inserted else { continue }
                let view: View
                if let v = views[id] { view = v } else if let v = attachmentView(id) { views[id] = v; addSubview(v); view = v } else { continue }
                let local = r.range.lowerBound - line.range.lowerBound
                if line.isHidden { view.isHidden = true; continue }
                view.isHidden = false
                let box = line.layout.rects(for: local..<local + 1).first ?? Rect(0, 0, 0, 0), size = attachmentSize(id, line.width)
                view.frame = Rect(line.x + box.x, line.y + box.y + box.height - size.height - (box.height > size.height ? 4 : 0), size.width, size.height)
            }
        }
        for (id, v) in views where !seen.contains(id) { v.removeFromSuperview(); views[id] = nil }
        updateAttachmentSelection()
    }
    private func updateAttachmentSelection() {
        let sel = editor.selection
        for line in lines {
            for r in rich.runs(in: line.range) {
                guard let id = r.style.attachment, let v = views[id] as? RichTextAttachmentView else { continue }
                v.setSelected(sel.contains(r.range.lowerBound) && isFocused)
            }
        }
    }
    /// The view that shows something in the text, if it is there.
    public func viewOf(_ id: String) -> View? { views[id] }
    /// Where something in the text is.
    public func offset(of id: String) -> Int? { rich.runs.first { $0.style.attachment == id }?.range.lowerBound }

    public override func naturalSize(forWidth w: Double? = nil) -> Size {
        let wanted = w ?? bounds.width
        if wanted != width { width = wanted; relayout() }
        return Size(wanted, height)
    }
    public override func layout() { if bounds.width != width { width = bounds.width; relayout() } }
    public override func themeChanged() { cache.removeAll(); relayout() }
    /// On paper, pages break between lines.
    public override var printBreaks: [Double] {
        lines.filter { !$0.isHidden }.flatMap { l in l.layout.lines.map { l.y + $0.top + $0.height } }
    }

    // MARK: Places

    private func lineIndex(atY y: Double) -> Int {
        // Hidden paragraphs are passed over.
        var best = 0
        for (i, l) in lines.enumerated() where !l.isHidden { if l.y - l.before <= y { best = i } else { break } }
        return best
    }
    private func lineIndex(atOffset o: Int) -> Int {
        var (low, high) = (0, lines.count - 1)
        while low < high { let mid = (low + high + 1) / 2; if lines[mid].range.lowerBound <= o { low = mid } else { high = mid - 1 } }
        return max(0, low)
    }
    override func offset(at point: Point) -> Int {
        guard !lines.isEmpty, lines[0].layout != nil else { return 0 }
        let i = lineIndex(atY: point.y), l = lines[i]
        if point.y < l.y, i == 0 { return 0 }
        let y = max(0.5, min(point.y - l.y, l.height - 0.5))
        let hit = l.layout.offset(at: Point(point.x - l.x, y))
        return l.range.lowerBound + min(l.isEmpty ? 0 : hit, l.range.count)
    }
    public override var caretRect: Rect {
        guard !lines.isEmpty, lines[0].layout != nil else { return Rect(textInset.width, textInset.height, 2, 16) }
        let i = lineIndex(atOffset: editor.caret), l = lines[i]
        let r = l.layout.caret(at: l.isEmpty ? 0 : editor.caret - l.range.lowerBound)
        return Rect(l.x + min(r.x, l.width) - 1, l.y + r.y, 2, r.height)
    }
    override func revealCaret() { if width > 0 { scrollToVisible(caretRect.insetBy(-4, -textInset.height)) } }
    override func isRightToLeft(at offset: Int) -> Bool {
        guard !lines.isEmpty, lines[0].layout != nil else { return false }
        let l = lines[lineIndex(atOffset: offset)]
        return !l.isEmpty && l.layout.isRightToLeft(at: offset - l.range.lowerBound)
    }
    override func isOutside(_ p: Point) -> Bool { p.y < visible.y || p.y > visible.y + visible.height }
    override func lineEdge(_ direction: TextEditor.Direction) -> Int {
        let r = caretRect
        let l = lines[lineIndex(atOffset: editor.caret)]
        let rtl = !l.isEmpty && l.layout.isRightToLeft(at: 0)
        return offset(at: Point((direction == .forward) != rtl ? 1e5 : -1e5, r.y + r.height / 2))
    }
    private var dragInWindow: Point?
    override func dragLocation() -> Point { dragInWindow.map(convertFromWindow) ?? super.dragLocation() }

    // MARK: Mouse

    private enum Press { case none, check(Int), fold(Int), link(String, Int) }
    private var press = Press.none
    private var hovered: Int? { didSet { if hovered != oldValue { setNeedsDisplay() } } }
    public override var acceptsMouse: Bool { true }
    public override var cursor: CursorShape { overLink ? .pointingHand : isEnabled ? .text : .arrow }
    private var overLink = false { didSet { if overLink != oldValue { cursorChanged() } } }

    /// What is under the mouse: a box to tick, the arrow of a heading, or a link.
    private func target(at point: Point) -> Press {
        for (i, l) in lines.enumerated() where !l.isHidden && point.y >= l.y - l.before && point.y < l.y + l.height {
            if l.p.kind == .checklist, point.x >= l.x - Self.marker - 2, point.x < l.x - 2 { return .check(i) }
            if l.p.kind.level != nil, point.x < textInset.width - 2, point.x > 2 { return .fold(i) }
            let o = offset(at: point)
            if o < rich.length, let link = rich.style(at: o).link, let rect = l.layout.rects(for: max(0, o - l.range.lowerBound)..<min(l.range.count, o - l.range.lowerBound + 1)).first, rect.offsetBy(l.x, l.y).insetBy(-1, -2).contains(point) { return .link(link, o) }
            return .none
        }
        return .none
    }
    public override func mouseMoved(_ event: MouseEvent) {
        let p = event.location
        hovered = lines.firstIndex { !$0.isHidden && $0.p.kind.level != nil && p.y >= $0.y && p.y < $0.y + $0.height }
        if case .link = target(at: p) { overLink = true } else { overLink = false }
    }
    public override func mouseExited() { hovered = nil; overLink = false }
    public override func mouseDown(_ event: MouseEvent) {
        (goal, dragInWindow) = (nil, nil)
        press = event.clickCount == 1 && event.modifiers.isEmpty ? target(at: event.location) : .none
        switch press {
        case .check, .fold: return
        default: super.mouseDown(event)
        }
    }
    public override func mouseDragged(_ event: MouseEvent) {
        if case .link = press { press = .none }
        guard case .none = press else { return }
        dragInWindow = convertToWindow(event.location)
        super.mouseDragged(event)
    }
    public override func mouseUp(_ event: MouseEvent) {
        super.mouseUp(event)
        switch press {
        case .check(let i):
            guard isEditable else { break }
            change { $0.setParagraphs(i...i) { $0.isChecked.toggle() } }
        case .fold(let i):
            let on = !rich.paragraphs[i].isCollapsed
            change { $0.setParagraphs(i...i) { $0.isCollapsed = on } }
        case .link(let url, _): if !editor.hasSelection { onLink(url) }
        case .none: break
        }
        press = .none
    }
    public override func menu(for event: MouseEvent) -> Menu? {
        guard let base = super.menu(for: event) else { return nil }
        let more = moreMenu()
        return more.isEmpty ? base : Menu(base.items + [.separator] + more)
    }
    public override func dropMoved(_ drop: Drop) -> Drop.Operation {
        guard isEditable, drop.hasFiles else { return .none }
        editor.moveCaret(to: offset(at: drop.location))
        selectionChanged()
        return .copy
    }
    public override func dropped(_ files: [String], _ drop: Drop) {
        guard isEditable else { return }
        let at = offset(at: drop.location)
        editor.moveCaret(to: at)
        onDropFiles(files, at)
    }

    // MARK: Drawing

    public override func draw(_ canvas: Canvas) {
        let r = visible, selection = editor.selection
        let active = base?.isKey == true && isFocused
        let tint = active ? theme.selection : theme.inactiveSelection
        drawBehind?(canvas, r)
        if !placeholder.isEmpty, rich.length == 0, let l = lines.first, l.layout != nil {
            placeholderText.draw(placeholder, in: Rect(l.x, l.y, bounds.width - l.x - textInset.width, l.layout.height), font: font(l.p, .plain), color: theme.placeholder, on: canvas)
        }
        drawBlocks(canvas, r)
        drawMarks(canvas)
        for (i, l) in lines.enumerated() where !l.isHidden && l.y + l.height >= r.y && l.y - l.before <= r.y + r.height {
            guard let layout = l.layout else { continue }
            // The selection, up to the edge where it goes on in the next line.
            let from = max(selection.lowerBound, l.range.lowerBound), to = min(selection.upperBound, l.range.upperBound)
            let takesBreak = !selection.isEmpty && selection.lowerBound <= l.range.upperBound && selection.upperBound > l.range.upperBound
            if from < to || takesBreak, from <= to {
                var rects = l.isEmpty ? [] : layout.rects(for: from - l.range.lowerBound..<to - l.range.lowerBound)
                if rects.isEmpty { let c = layout.caret(at: l.isEmpty ? 0 : from - l.range.lowerBound); rects = [Rect(c.x, c.y, 0, c.height)] }
                if takesBreak, let last = rects.max(by: { $0.y < $1.y }) { rects.append(Rect(last.x + last.width, last.y, max(6, l.width - last.x - last.width), last.height)) }
                for s in rects { canvas.fill(snapped(s.offsetBy(l.x, l.y)), tint) }
            }
            canvas.draw(layout, at: Point(l.x, l.y))
            drawMarker(canvas, i, l)
        }
        if let s = suggestion, editor.selection.isEmpty, active {
            let c = caretRect, l = lines[lineIndex(atOffset: editor.caret)]
            let ghost = TextLayout(s, font: font(l.p, .plain), color: theme.accent.opacity(0.75))
            canvas.draw(ghost, at: Point(c.x + 3, c.y + (c.height - ghost.height) / 2))
        }
        if caretVisible, selection.isEmpty, active, isEditable { canvas.fill(caretRect, radius: 1, theme.accent) }
    }
    /// Backgrounds of code and the bars of quotes.
    private func drawBlocks(_ canvas: Canvas, _ r: Rect) {
        var i = 0
        while i < lines.count {
            let l = lines[i]
            if l.p.kind == .mono, !l.isHidden {
                var j = i
                while j + 1 < lines.count, lines[j + 1].p.kind == .mono || lines[j + 1].isHidden { j += 1 }
                let top = l.y - 6, bottom = lines[i...j].filter { !$0.isHidden }.map { $0.y + $0.height }.max() ?? l.y
                let x = textInset.width + Double(l.p.indent) * Self.step + (l.p.isQuote ? 16 : 0)
                canvas.fill(Rect(x, top, width - x - textInset.width, bottom - top + 6), radius: 7, theme.text.opacity(0.06))
                i = j + 1
                continue
            }
            i += 1
        }
        for l in lines where l.p.isQuote && !l.isHidden && l.layout != nil {
            let x = textInset.width + Double(l.p.indent) * Self.step + 2
            canvas.fill(Rect(x, l.y - l.before, 3, l.height + l.before + (lines.last === l ? 0 : 0)), radius: 1.5, theme.separator.opacity(1))
        }
    }
    private func drawMarker(_ canvas: Canvas, _ i: Int, _ l: Line) {
        let p = l.p, baseline = l.layout.baseline
        let left = l.x - Self.marker, color = theme.secondaryText
        switch p.kind {
        case .bullet, .dash, .number:
            let glyph = p.kind == .number ? "\(l.number)." : p.kind == .dash ? "–" : ["•", "◦", "▪︎"][p.indent % 3]
            let mark = TextLayout(glyph, font: font(p, .plain), color: p.kind == .number ? theme.text : color)
            canvas.draw(mark, at: Point(l.x - 6 - mark.width, l.y + baseline - mark.baseline))
        case .checklist:
            let size = 17.0, rect = Rect(left + 2, l.y + max(0, min(baseline, l.height) - size + 3.5), size, size)
            if p.isChecked {
                canvas.fill(rect, radius: size / 2, theme.accent)
                canvas.draw(Symbol.check, in: rect.insetBy(1.5, 1.5), size: size - 3, weight: 2, theme.onAccent)
            } else {
                canvas.stroke(rect.insetBy(0.75, 0.75), radius: size / 2, width: 1.5, theme.secondaryText.opacity(0.7))
            }
        default: break
        }
        // The arrow of a heading that folds, while it is folded or the mouse is on it.
        if p.kind.level != nil, p.isCollapsed || hovered == i {
            let h = min(l.height, l.layout.lines.first?.height ?? l.height)
            canvas.draw(p.isCollapsed ? (Theme.isRightToLeft ? Symbol.chevronLeft : Symbol.chevronRight) : Symbol.chevronDown, in: Rect(4, l.y + (h - 16) / 2, 16, 16), size: 13, weight: 1.8, p.isCollapsed ? theme.accent : theme.secondaryText)
        }
    }
    private func drawMarks(_ canvas: Canvas) {
        for (k, mark) in marks.enumerated() {
            let color = k == currentMark ? Color(hex: Theme.appearance == .dark ? 0xB06A00 : 0xFFB300) : Color(hex: 0xFFD54A, Theme.appearance == .dark ? 0.35 : 0.45)
            for l in lines where !l.isHidden && !l.isEmpty && l.range.overlaps(mark) {
                let from = max(mark.lowerBound, l.range.lowerBound) - l.range.lowerBound, to = min(mark.upperBound, l.range.upperBound) - l.range.lowerBound
                if from < to { for r in l.layout.rects(for: from..<to) { canvas.fill(snapped(r.offsetBy(l.x, l.y)), radius: 2, color) } }
            }
        }
    }
    /// Shows a mark, opening what is folded over it.
    public func reveal(_ range: Range<Int>) {
        commitComposition()
        select(range)
        guard let scroller else { return }
        scroller.scroll(to: Point(scroller.offset.x, max(0, caretRect.y - visible.height / 2)), animated: false)
    }

    // MARK: Accessibility

    override var accessibilityRole: Accessibility.Role { .textArea }
    override func accessibilityText() -> Accessibility.Text {
        var out: [Accessibility.Text.Line] = []
        let text = editor.text
        for (i, l) in lines.enumerated() {
            guard let layout = l.layout else { continue }
            let s = String(text.utf16.dropFirst(l.range.lowerBound).prefix(l.range.count)) ?? ""
            var own = l.lines ?? accessibilityLines(s, layout, x: l.x, y: 0)
            l.lines = own
            if own.isEmpty { own = [.init(characters: [], isRightToLeft: false, y: 0, height: l.height)] }
            if i < lines.count - 1 {
                let end = own[own.count - 1].characters.last
                own[own.count - 1].characters.append(.init(string: "\n", x: end.map { $0.x + $0.width } ?? l.x, width: 0, startsWord: false))
            }
            out += own.map { var line = $0; line.y += l.y; return line }
        }
        return .init(lines: out, anchor: characterIndex(editor.anchor), caret: characterIndex(editor.caret))
    }
}

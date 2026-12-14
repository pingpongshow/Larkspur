import Foundation

/// Editable text with many lines. Put it in a scroll view; `TextView.scrolling`
/// makes both.
///
/// Each paragraph is laid out by itself, and only once it comes into view, so
/// that long documents open and change quickly.
public final class TextView: EditableText {
    public var font = Font(size: 13) { didSet { if font != oldValue { layoutAll() } } }
    /// Off for text to read and copy only.
    public var allowsEditing = true { didSet { setNeedsDisplay() } }
    public var textInset = Size(10, 10) { didSet { setNeedsLayout() } }
    /// Long lines go on in the next one. Without it the scroll view must not
    /// fit the width.
    public var wraps = true { didSet { if wraps != oldValue { width = 0; widest = 0; layoutAll(); scroller?.setNeedsLayout() } } }
    public var showsLineNumbers = false { didSet { if showsLineNumbers != oldValue { width = 0; layoutAll(); scroller?.setNeedsLayout() } } }
    /// How far a tab reaches, in widths of a digit. Without it, a usual distance.
    public var tabColumns: Int? { didSet { if tabColumns != oldValue { layoutAll() } } }
    /// Tab puts in this many spaces instead.
    public var tabSpaces: Int?
    /// In a form, Tab goes on to the next field.
    public var tabMovesOn = false
    /// Sees keys first, and returns whether it used one.
    public var onKey: (KeyEvent) -> Bool = { _ in false }
    /// What is said while there is no text.
    public var placeholder = "" { didSet { if placeholder != oldValue { setNeedsDisplay() } } }
    private var placeholderText = CachedText()
    /// A new line starts below the one before, and Tab moves selected lines.
    public var indentsLines = false
    /// Keeps characters that cannot be seen, as belongs to a file.
    public var keepsControlCharacters = false
    /// Marks that stand out, in order, such as words that were searched for.
    public var marks: [Range<Int>] = [] { didSet { if marks != oldValue { setNeedsDisplay() } } }
    public var currentMark: Int? { didSet { if currentMark != oldValue { setNeedsDisplay() } } }

    private final class Paragraph {
        let text: String
        /// In UTF-16 units, without the line break.
        let length: Int
        var start = 0
        var y = 0.0, height = 0.0
        var layout: TextLayout?
        var isMeasured = false
        var marked: Range<Int>?
        var lines: [Accessibility.Text.Line]?
        init(_ text: String) { self.text = text; length = text.utf16.count }
    }
    private var paragraphs: [Paragraph] = [Paragraph("")]
    private var width = 0.0
    private var height = 0.0
    /// Of all lines measured so far, where they do not wrap.
    private var widest = 0.0
    private var layoutCount = 0
    private var layoutColor: Color?
    private var lineHeight = 0.0
    /// Where moving up and down aims for.
    private var goal: Double?
    /// The caret is at the end of a wrapped line, not at the start of the next.
    private var atLineEnd = false

    public init(_ text: String = "", frame: Rect = Rect(0, 0, 0, 0)) {
        super.init(frame: frame)
        editor.replaceAll(with: clean(text))
        editor.moveCaret(to: 0)
        split()
    }

    /// A text view in a scroll view with a background.
    public static func scrolling(_ text: String = "") -> (view: ScrollView, text: TextView) {
        let view = TextView(text), scroller = ScrollView(view)
        scroller.background = { $0.fieldBackground }
        return (scroller, view)
    }

    override var isEditable: Bool { isEnabled && allowsEditing }
    private var scroller: ScrollView? { superview?.superview as? ScrollView }
    private var visible: Rect { scroller?.visibleRect ?? bounds }
    public override var drawingOutset: Double { 0 }

    override func clean(_ string: String) -> String {
        if keepsControlCharacters {
            return string.utf8.contains(13) ? string.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n") : string
        }
        guard string.unicodeScalars.contains(where: { $0 == "\r" || $0.value < 32 && $0 != "\n" && $0 != "\t" || $0.value == 127 }) else { return string }
        return String(String.UnicodeScalarView(string.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .unicodeScalars.filter { $0.value >= 32 && $0.value != 127 || $0 == "\n" || $0 == "\t" }))
    }

    // MARK: Paragraphs

    /// Cuts the text into paragraphs, keeping those that did not change. Only
    /// what did is looked at, so that typing in a long text stays quick.
    private func split() {
        if let changed = editor.takeChanged() {
            let text = editor.text
            if changed.oldEnd == .max {
                paragraphs = text.split(separator: "\n", omittingEmptySubsequences: false).map { Paragraph(String($0)) }
                widest = 0
            } else {
                var first = index(atOffset: changed.start), last = index(atOffset: changed.oldEnd)
                let moved = changed.newEnd - changed.oldEnd, from = paragraphs[first].start, to = paragraphs[last].start + paragraphs[last].length + moved
                var new = text[String.Index(utf16Offset: from, in: text)..<String.Index(utf16Offset: to, in: text)].split(separator: "\n", omittingEmptySubsequences: false)[...]
                // Those at the edges may be as before.
                while first < last, new.count > 1, new.first! == paragraphs[first].text { first += 1; new.removeFirst() }
                while first < last, new.count > 1, new.last! == paragraphs[last].text { last -= 1; new.removeLast() }
                paragraphs.replaceSubrange(first...last, with: new.map { Paragraph(String($0)) })
            }
            var start = 0
            for p in paragraphs { p.start = start; start += p.length + 1 }
        }
        guard editor.marked != nil || hadMarked else { return }
        hadMarked = editor.marked != nil
        for p in paragraphs {
            let marked = editor.marked.flatMap { m in
                m.lowerBound <= p.start + p.length && m.upperBound >= p.start ? max(0, m.lowerBound - p.start)..<min(p.length, m.upperBound - p.start) : nil
            }
            if marked != p.marked { (p.marked, p.layout, p.isMeasured) = (marked, nil, false) }
        }
    }
    private var hadMarked = false

    private func layoutAll() {
        for p in paragraphs { (p.layout, p.lines, p.isMeasured) = (nil, nil, false) }
        (lineHeight, digit, widest) = (0, 0, 0)
        if width > 0 { stack(); measureVisible() }
        setNeedsLayout()
        setNeedsDisplay()
    }

    /// The measures stay, as only the colours are others.
    public override func themeChanged() { for p in paragraphs { p.layout = nil } }

    private func layout(_ p: Paragraph) -> TextLayout {
        if let layout = p.layout { return layout }
        let new = TextLayout(p.text, font: font, color: isEnabled ? theme.text : theme.disabledText, alignment: wraps ? .leading : .left, maxLines: 0,
                             maxWidth: wraps ? max(20, width) : 1e6, underline: p.marked, tabWidth: tabColumns.map { Double($0) * digitWidth } ?? 28)
        (p.layout, p.lines) = (new, nil)
        layoutCount += 1
        if !wraps, new.width > widest { widest = new.width.rounded(.up); scroller?.setNeedsLayout() }
        return new
    }

    /// The size of a digit, for tabs and line numbers.
    private var digitWidth: Double {
        if digit == 0 { digit = TextLayout("0000000000", font: font, color: theme.text).width / 10 }
        return digit
    }
    private var digit = 0.0
    private var numberFont: Font { Font(size: max(8, (font.size * 0.85).rounded()), family: font.family) }
    /// The room for line numbers. It grows by whole digits.
    private var gutter: Double { showsLineNumbers ? (Double(max(3, "\(paragraphs.count)".count)) * digitWidth * 0.85 + 16).rounded(.up) : 0 }
    private var left: Double { gutter + textInset.width }

    private func estimate(_ p: Paragraph) -> Double {
        if lineHeight == 0 { lineHeight = TextLayout("X", font: font, color: theme.text).height }
        guard wraps else { return lineHeight }
        return lineHeight * max(1, (Double(p.length) * font.size * 0.5 / max(20, width)).rounded(.up))
    }

    /// Gives every paragraph its place. Returns how far the one at `anchor` moved.
    @discardableResult
    private func stack(keeping anchor: Paragraph? = nil) -> Double {
        let before = anchor?.y ?? 0
        var y = textInset.height
        for p in paragraphs {
            if !p.isMeasured { p.height = p.layout?.height ?? estimate(p) }
            p.y = y
            y += p.height
        }
        height = y + textInset.height
        return anchor.map { $0.y - before } ?? 0
    }

    private func index(atY y: Double) -> Int {
        var (low, high) = (0, paragraphs.count - 1)
        while low < high {
            let middle = (low + high + 1) / 2
            if paragraphs[middle].y <= y { low = middle } else { high = middle - 1 }
        }
        return low
    }
    private func index(atOffset offset: Int) -> Int {
        var (low, high) = (0, paragraphs.count - 1)
        while low < high {
            let middle = (low + high + 1) / 2
            if paragraphs[middle].start <= offset { low = middle } else { high = middle - 1 }
        }
        return low
    }

    /// Replaces guessed heights in a range by real ones, without moving what
    /// can be seen.
    private func measure(_ range: Range<Int>) {
        guard width > 0, range.contains(where: { !paragraphs[$0].isMeasured }) else { return }
        let top = paragraphs[index(atY: visible.y)]
        for p in paragraphs[range] where !p.isMeasured { (p.height, p.isMeasured) = (layout(p).height, true) }
        let moved = stack(keeping: top)
        scroller?.documentChanged(height: height, shift: moved)
    }
    private func measureVisible() {
        for _ in 0..<20 {
            let r = visible, from = index(atY: r.y), to = index(atY: r.y + r.height)
            guard paragraphs[from...to].contains(where: { !$0.isMeasured }) else { break }
            measure(from..<to + 1)
        }
        // Layouts cost memory; keep those near what is seen.
        let r = visible, near = index(atY: r.y - 2000)...index(atY: r.y + r.height + 2000)
        guard layoutCount > 600 else { return }
        layoutCount = near.count
        if paragraphs.count > 400 { for (i, p) in paragraphs.enumerated() where p.layout != nil && !near.contains(i) { p.layout = nil } }
    }

    public override func naturalSize(forWidth width: Double? = nil) -> Size {
        let wanted = max(20, (width ?? bounds.width) - left - textInset.width)
        if wanted != self.width, wraps || self.width == 0 {
            let top = paragraphs[index(atY: visible.y)], first = self.width == 0
            self.width = wanted
            for p in paragraphs { (p.layout, p.isMeasured) = (nil, false) }
            // Short texts are measured at once, so that the scroll bar is right.
            for p in paragraphs.prefix(300) { (p.height, p.isMeasured) = (layout(p).height, true) }
            let moved = stack(keeping: top)
            if !first { scroller?.shiftAfterLayout(moved) }
        } else if height == 0 { stack() }
        return Size(wraps ? width ?? bounds.width : left + widest + textInset.width + 2, height)
    }
    public override func visibleAreaChanged() { measureVisible() }

    override func textChanged() {
        let before = gutter
        split()
        if gutter != before { scroller?.setNeedsLayout() }
        goal = nil
        if width > 0 {
            for p in paragraphs where !p.isMeasured && p.marked != nil { (p.height, p.isMeasured) = (layout(p).height, true) }
            let around = index(atOffset: editor.caret)
            for p in paragraphs[max(0, around - 50)..<min(paragraphs.count, around + 50)] where !p.isMeasured {
                (p.height, p.isMeasured) = (layout(p).height, true)
            }
            stack()
            scroller?.documentChanged(height: height, shift: 0)
        }
        setNeedsDisplay()
    }
    override func selectionChanged() {
        super.selectionChanged()
        setNeedsDisplay()
    }

    // MARK: Places

    private func paragraph(withOffset offset: Int) -> Paragraph {
        let i = index(atOffset: offset)
        measure(i..<i + 1)
        return paragraphs[i]
    }

    override func offset(at p: Point) -> Int {
        var i = index(atY: p.y)
        measure(i..<i + 1)
        i = index(atY: p.y)
        let paragraph = paragraphs[i]
        if p.y < paragraph.y, i == 0 { return 0 }
        if p.y > paragraph.y + paragraph.height, i == paragraphs.count - 1 { return editor.length }
        let y = max(0.5, min(p.y - paragraph.y, paragraph.height - 0.5))
        let hit = layout(paragraph).offset(at: Point(p.x - left, y))
        return paragraph.start + min(hit, paragraph.length)
    }

    private func caretRect(at offset: Int, atLineEnd: Bool) -> Rect {
        let p = paragraph(withOffset: offset), layout = layout(p)
        var r = layout.caret(at: offset - p.start)
        if atLineEnd, offset > p.start, let last = layout.rects(for: editor.offset(from: offset, by: .character, .backward) - p.start..<offset - p.start).last {
            r = Rect(layout.isRightToLeft(at: offset - p.start - 1) ? last.x : last.x + last.width, last.y, 0, last.height)
        }
        return Rect(left + (wraps ? min(r.x, width) : r.x), p.y + r.y, 2, r.height)
    }
    public override var caretRect: Rect {
        let r = caretRect(at: editor.caret, atLineEnd: atLineEnd)
        return Rect(r.x - 1, r.y, 2, r.height)
    }
    override func displayCaret() { setNeedsDisplay() }

    override func revealCaret() {
        guard width > 0 else { return }
        let r = caretRect.insetBy(-4, -textInset.height)
        // Not below the line numbers, and back to the start of the line where possible.
        scrollToVisible(wraps ? r : Rect(r.x - gutter - 30 < left ? 0 : r.x - gutter - 30, r.y, r.width + gutter + 60, r.height))
    }
    override func isRightToLeft(at offset: Int) -> Bool {
        let p = paragraph(withOffset: offset)
        return p.length > 0 && layout(p).isRightToLeft(at: offset - p.start)
    }
    override func isOutside(_ p: Point) -> Bool { p.y < visible.y || p.y > visible.y + visible.height }

    /// Where the mouse is now, as the text may have scrolled beneath it.
    private var dragInWindow: Point?
    public override func mouseDragged(_ event: MouseEvent) {
        dragInWindow = convertToWindow(event.location)
        (goal, atLineEnd) = (nil, false)
        super.mouseDragged(event)
    }
    override func dragLocation() -> Point { dragInWindow.map(convertFromWindow) ?? super.dragLocation() }
    public override func mouseDown(_ event: MouseEvent) {
        (goal, atLineEnd) = (nil, false)
        super.mouseDown(event)
        // A click after the end of a wrapped line leaves the caret there.
        if event.clickCount == 1 {
            let here = caretRect
            if here.y > event.location.y, editor.caret > 0, !editor.hasSelection { atLineEnd = true; setNeedsDisplay() }
        }
    }

    // MARK: Moving

    override func lineEdge(_ direction: TextEditor.Direction) -> Int {
        let r = caretRect, y = r.y + r.height / 2
        let p = paragraph(withOffset: editor.caret)
        let forward = direction == .forward, rtl = p.length > 0 && layout(p).isRightToLeft(at: 0)
        return offset(at: Point(forward != rtl ? 1e5 : -1e5, y))
    }

    override func move(_ unit: TextEditor.Unit, _ direction: TextEditor.Direction, extending: Bool = false) {
        (goal, atLineEnd) = (nil, false)
        super.move(unit, direction, extending: extending)
    }
    override func moveToLineEdge(_ direction: TextEditor.Direction, extending: Bool = false) {
        let y = caretRect.y
        super.moveToLineEdge(direction, extending: extending)
        goal = nil
        atLineEnd = false
        if direction == .forward, caretRect.y > y { atLineEnd = true; selectionChanged() }
    }

    private func moveVertically(by distance: Double, extending: Bool) {
        commitComposition()
        // Without Shift, the arrows leave a selection from its near end.
        if editor.hasSelection, !extending { editor.moveCaret(to: distance > 0 ? editor.selection.upperBound : editor.selection.lowerBound) }
        let r = caretRect, x = goal ?? r.x + 1
        let y = distance > 0 ? r.y + r.height + distance : r.y - 1 + distance
        let wasAtEnd = atLineEnd
        atLineEnd = false
        let target: Int = y < textInset.height ? 0 : y > height - textInset.height ? editor.length : offset(at: Point(x, y))
        editor.moveCaret(to: target, extending: extending)
        // Aiming past the end of a wrapped line must not land on the one after.
        if target > 0, target < editor.length || wasAtEnd, caretRect.y > y { atLineEnd = true }
        selectionChanged()
        goal = x
    }

    public override func keyDown(_ event: KeyEvent) -> Bool {
        if onKey(event) { return true }
        let m = event.modifiers, extending = m.contains(.shift), others = m.subtracting(.shift)
        switch event.key {
        case .up, .down:
            let down = event.key == .down
            if others == .command { move(.all, down ? .forward : .backward, extending: extending) }
            else if others == .option {
                let p = editor.paragraph(at: editor.caret)
                commitComposition()
                let to = down ? (editor.caret == p.upperBound ? editor.paragraph(at: min(editor.length, p.upperBound + 1)).upperBound : p.upperBound)
                    : (editor.caret == p.lowerBound ? editor.paragraph(at: max(0, p.lowerBound - 1)).lowerBound : p.lowerBound)
                (goal, atLineEnd) = (nil, false)
                editor.moveCaret(to: to, extending: extending)
                selectionChanged()
            } else if others.isEmpty { moveVertically(by: down ? 1 : -1, extending: extending) } else { return false }
        case .pageUp, .pageDown, .home, .end:
            // These only look elsewhere, unless told to take the caret along.
            guard others == .option || extending else { return false }
            let down = event.key == .pageDown || event.key == .end
            if event.key == .home || event.key == .end { move(.all, down ? .forward : .backward, extending: extending) }
            else { moveVertically(by: (down ? 1 : -1) * max(lineHeight, visible.height - 40), extending: extending) }
        case .returnKey where !m.contains(.command) && isEditable: insertText("\n" + (indentsLines && !extending ? indent(at: editor.selection.lowerBound) : ""))
        case .tab where tabMovesOn: return super.keyDown(event)
        case .tab where others.isEmpty && isEditable && indentsLines && (extending || selectsLines): shiftLines(right: !extending)
        case .tab where others.isEmpty && !extending && isEditable:
            guard let tabSpaces else { insertText("\t"); break }
            let column = editor.selection.lowerBound - editor.paragraph(at: editor.selection.lowerBound).lowerBound
            insertText(String(repeating: " ", count: tabSpaces - column % tabSpaces))
        default: return super.keyDown(event)
        }
        return true
    }
    // MARK: Lines

    public var lineCount: Int { paragraphs.count }
    /// The line and the character in it, both counted from 1.
    public func position(of offset: Int) -> (line: Int, column: Int) {
        let i = index(atOffset: offset), p = paragraphs[i]
        return (i + 1, p.text.utf16.prefix(offset - p.start).count == 0 ? 1 : String(p.text[..<String.Index(utf16Offset: min(p.length, offset - p.start), in: p.text)]).count + 1)
    }
    /// Without its line break. Nil if there is no such line.
    public func range(ofLine line: Int) -> Range<Int>? {
        guard paragraphs.indices.contains(line - 1) else { return nil }
        let p = paragraphs[line - 1]
        return p.start..<p.start + p.length
    }
    /// Selects something and shows it, in the middle if it was out of sight.
    public func reveal(_ range: Range<Int>) {
        commitComposition()
        let wasSeen = width > 0 && caretRect(at: range.lowerBound, atLineEnd: false).intersects(visible.insetBy(0, 20))
        (goal, atLineEnd) = (nil, false)
        select(range)
        guard !wasSeen, let scroller else { return }
        scroller.scroll(to: Point(scroller.offset.x, caretRect.y - visible.height / 2), animated: false)
    }
    /// One step to undo, however many places there are.
    public func replace(_ places: [(range: Range<Int>, text: String)], selecting selection: Range<Int>? = nil) {
        guard isEditable, !places.isEmpty else { return }
        editor.replace(places.map { ($0.range, clean($0.text)) }, selecting: selection)
        contentChanged()
    }

    private func indent(at offset: Int) -> String {
        let p = paragraphs[index(atOffset: offset)]
        return String(p.text.utf16.prefix(offset - p.start).prefix { $0 == 32 || $0 == 9 }.map { Character(Unicode.Scalar(UInt8($0))) })
    }
    private var selectsLines: Bool { editor.hasSelection && index(atOffset: editor.selection.lowerBound) != index(atOffset: editor.selection.upperBound) }
    /// Moves the selected lines to the side by one tab.
    public func shiftLines(right: Bool) {
        guard isEditable else { return }
        let selection = editor.selection, first = index(atOffset: selection.lowerBound)
        var last = index(atOffset: selection.upperBound)
        // The line after the selection is not meant.
        if last > first, paragraphs[last].start == selection.upperBound { last -= 1 }
        let step = tabSpaces.map { String(repeating: " ", count: $0) } ?? "\t"
        var places: [(range: Range<Int>, text: String)] = [], moved = 0, movedFirst = 0
        for i in first...last {
            let p = paragraphs[i]
            var change = 0
            if right {
                guard p.length > 0 || first == last else { continue }
                places.append((p.start..<p.start, step))
                change = step.utf16.count
            } else {
                let units = Array(p.text.utf16.prefix(tabSpaces ?? tabColumns ?? 4)), count = units.first == 9 ? 1 : units.prefix { $0 == 32 }.count
                guard count > 0 else { continue }
                places.append((p.start..<p.start + count, ""))
                change = -count
            }
            if i == first { movedFirst = change }
            moved += change
        }
        guard !places.isEmpty else { return }
        let start = max(paragraphs[first].start, selection.lowerBound + (selection.isEmpty || selection.lowerBound > paragraphs[first].start ? movedFirst : 0))
        editor.replace(places, selecting: start..<max(start, selection.upperBound + moved))
        contentChanged()
    }

    override func emacs(_ c: Character) -> Bool {
        (goal, atLineEnd) = c == "n" || c == "p" ? (goal, atLineEnd) : (nil, false)
        switch c {
        case "n": moveVertically(by: 1, extending: false)
        case "p": moveVertically(by: -1, extending: false)
        default: return super.emacs(c)
        }
        return true
    }
    override func contentChanged(notify: Bool = true) {
        atLineEnd = false
        super.contentChanged(notify: notify)
    }

    // MARK: Drawing

    public override func draw(_ canvas: Canvas) {
        let color = isEnabled ? theme.text : theme.disabledText
        if color != layoutColor {
            if layoutColor != nil { for p in paragraphs { p.layout = nil } }
            layoutColor = color
        }
        let r = visible, selection = editor.selection
        let active = base?.isKey == true && isFocused
        let tint = active ? theme.selection : theme.inactiveSelection
        let shown = index(atY: r.y)...index(atY: r.y + r.height)
        // While one searches, the mark stands out better without the selection on it.
        let isMarked = !active && currentMark.map { marks.indices.contains($0) && marks[$0] == selection } ?? false
        drawMarks(canvas, shown)
        if !placeholder.isEmpty, paragraphs.count == 1, paragraphs[0].length == 0 {
            placeholderText.draw(placeholder, in: Rect(textInset.width, textInset.height, bounds.width - 2 * textInset.width, self.layout(paragraphs[0]).height), font: font, color: theme.placeholder, on: canvas)
        }
        for i in shown {
            let p = paragraphs[i], layout = layout(p)
            let from = max(selection.lowerBound, p.start), to = min(selection.upperBound, p.start + p.length)
            let takesBreak = !selection.isEmpty && selection.lowerBound <= p.start + p.length && selection.upperBound > p.start + p.length
            if !isMarked, from < to || takesBreak, from <= to {
                var rects = layout.rects(for: from - p.start..<to - p.start)
                if rects.isEmpty {
                    let caret = layout.caret(at: from - p.start)
                    rects = [Rect(caret.x, caret.y, 0, caret.height)]
                }
                // Up to the edge where the selection goes on in the next line.
                let bottom = rects.map(\.y).max()!, rtl = p.length > 0 ? layout.isRightToLeft(at: 0) : Theme.isRightToLeft
                for y in Set(rects.map(\.y)) where takesBreak || y < bottom {
                    let line = rects.indices.filter { rects[$0].y == y }
                    if rtl {
                        let k = line.min { rects[$0].x < rects[$1].x }!
                        rects[k] = Rect(0, y, rects[k].x + rects[k].width, rects[k].height)
                    } else {
                        let k = line.max { rects[$0].x + rects[$0].width < rects[$1].x + rects[$1].width }!
                        rects[k].width = max(rects[k].width, (wraps ? width : bounds.width - left) - rects[k].x)
                    }
                }
                for s in rects { canvas.fill(snapped(s.offsetBy(left, p.y)), tint) }
            }
            canvas.draw(layout, at: Point(left, p.y))
        }
        if caretVisible, selection.isEmpty, active, isEditable { canvas.fill(caretRect, radius: 1, theme.accent) }
        if showsLineNumbers { drawNumbers(canvas, shown) }
    }
    private func drawMarks(_ canvas: Canvas, _ shown: ClosedRange<Int>) {
        guard !marks.isEmpty else { return }
        let start = paragraphs[shown.lowerBound].start, end = paragraphs[shown.upperBound].start + paragraphs[shown.upperBound].length
        var (low, high) = (0, marks.count)
        while low < high { let middle = (low + high) / 2; if marks[middle].upperBound <= start { low = middle + 1 } else { high = middle } }
        for k in low..<marks.count {
            let mark = marks[k]
            guard mark.lowerBound < end || mark.lowerBound == start else { break }
            let color = k == currentMark ? Color(hex: Theme.appearance == .dark ? 0xB06A00 : 0xFFB300) : Color(hex: 0xFFD54A, Theme.appearance == .dark ? 0.35 : 0.45)
            for i in index(atOffset: mark.lowerBound)...index(atOffset: max(mark.lowerBound, mark.upperBound - 1)) where shown.contains(i) {
                let p = paragraphs[i], from = max(mark.lowerBound, p.start) - p.start, to = min(mark.upperBound - p.start, p.length)
                if from < to { for r in layout(p).rects(for: from..<to) { canvas.fill(snapped(r.offsetBy(left, p.y)), radius: 2, color) } }
            }
        }
    }
    /// They stay at the edge when long lines are scrolled.
    private func drawNumbers(_ canvas: Canvas, _ shown: ClosedRange<Int>) {
        let x = visible.x, font = numberFont, here = index(atOffset: editor.caret)
        canvas.fill(Rect(x, visible.y, gutter, visible.height), theme.fieldBackground)
        canvas.fill(Rect(x + gutter - 1, visible.y, 1, visible.height), theme.separator)
        for i in shown {
            let p = paragraphs[i], number = TextLayout("\(i + 1)", font: font, color: i == here && isFocused ? theme.text : theme.secondaryText)
            canvas.draw(number, at: Point(x + gutter - 8 - number.width, p.y + layout(p).baseline - number.baseline))
        }
    }

    // MARK: Accessibility

    /// Very long texts are reported in part: what is around the caret.
    private var reported: Range<Int> {
        guard editor.length > 60_000 else { return 0..<paragraphs.count }
        let i = index(atOffset: editor.caret)
        return index(atOffset: max(0, editor.caret - 20_000))..<max(i, index(atOffset: editor.caret + 20_000)) + 1
    }
    override var accessibilityStart: Int { paragraphs[reported.lowerBound].start }
    override var accessibilityRole: Accessibility.Role { .textArea }
    override func accessibilityText() -> Accessibility.Text {
        var lines: [Accessibility.Text.Line] = []
        let range = reported
        for i in range {
            let p = paragraphs[i], layout = layout(p)
            var own = p.lines ?? accessibilityLines(p.text, layout, x: left, y: 0)
            p.lines = own
            if i < paragraphs.count - 1 {
                let end = own[own.count - 1].characters.last
                own[own.count - 1].characters.append(.init(string: "\n", x: end.map { $0.x + $0.width } ?? left, width: 0, startsWord: false))
            }
            lines += own.map { line in var line = line; line.y += p.y; return line }
        }
        return .init(lines: lines, anchor: characterIndex(editor.anchor), caret: characterIndex(editor.caret))
    }
}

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
        guard string.unicodeScalars.contains(where: { $0 == "\r" || $0.value < 32 && $0 != "\n" && $0 != "\t" || $0.value == 127 }) else { return string }
        return String(String.UnicodeScalarView(string.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .unicodeScalars.filter { $0.value >= 32 && $0.value != 127 || $0 == "\n" || $0 == "\t" }))
    }

    // MARK: Paragraphs

    /// Cuts the text into paragraphs, keeping those that did not change.
    private func split() {
        let new = editor.text.split(separator: "\n", omittingEmptySubsequences: false)
        var first = 0, last = 0
        while first < min(new.count, paragraphs.count), new[first] == paragraphs[first].text { first += 1 }
        while last < min(new.count, paragraphs.count) - first, new[new.count - 1 - last] == paragraphs[paragraphs.count - 1 - last].text { last += 1 }
        paragraphs.replaceSubrange(first..<paragraphs.count - last, with: new[first..<new.count - last].map { Paragraph(String($0)) })
        var start = 0
        for p in paragraphs {
            p.start = start
            start += p.length + 1
            let marked = editor.marked.flatMap { m in
                m.lowerBound <= p.start + p.length && m.upperBound >= p.start ? max(0, m.lowerBound - p.start)..<min(p.length, m.upperBound - p.start) : nil
            }
            if marked != p.marked { (p.marked, p.layout, p.isMeasured) = (marked, nil, false) }
        }
    }

    private func layoutAll() {
        for p in paragraphs { (p.layout, p.lines, p.isMeasured) = (nil, nil, false) }
        lineHeight = 0
        setNeedsLayout()
        setNeedsDisplay()
    }

    /// The measures stay, as only the colours are others.
    public override func themeChanged() { for p in paragraphs { p.layout = nil } }

    private func layout(_ p: Paragraph) -> TextLayout {
        if let layout = p.layout { return layout }
        let new = TextLayout(p.text, font: font, color: isEnabled ? theme.text : theme.disabledText, maxLines: 0,
                             maxWidth: max(20, width), underline: p.marked)
        (p.layout, p.lines) = (new, nil)
        return new
    }

    private func estimate(_ p: Paragraph) -> Double {
        if lineHeight == 0 { lineHeight = TextLayout("X", font: font, color: theme.text).height }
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
        if paragraphs.count > 400 { for (i, p) in paragraphs.enumerated() where p.layout != nil && !near.contains(i) { p.layout = nil } }
    }

    public override func naturalSize(forWidth width: Double? = nil) -> Size {
        let wanted = max(20, (width ?? bounds.width) - 2 * textInset.width)
        if wanted != self.width {
            let top = paragraphs[index(atY: visible.y)], first = self.width == 0
            self.width = wanted
            for p in paragraphs { (p.layout, p.isMeasured) = (nil, false) }
            // Short texts are measured at once, so that the scroll bar is right.
            for p in paragraphs.prefix(300) { (p.height, p.isMeasured) = (layout(p).height, true) }
            let moved = stack(keeping: top)
            if !first { scroller?.shiftAfterLayout(moved) }
        } else if height == 0 { stack() }
        return Size(width ?? bounds.width, height)
    }
    public override func visibleAreaChanged() { measureVisible() }

    override func textChanged() {
        split()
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
        let hit = layout(paragraph).offset(at: Point(p.x - textInset.width, y))
        return paragraph.start + min(hit, paragraph.length)
    }

    private func caretRect(at offset: Int, atLineEnd: Bool) -> Rect {
        let p = paragraph(withOffset: offset), layout = layout(p)
        var r = layout.caret(at: offset - p.start)
        if atLineEnd, offset > p.start, let last = layout.rects(for: editor.offset(from: offset, by: .character, .backward) - p.start..<offset - p.start).last {
            r = Rect(layout.isRightToLeft(at: offset - p.start - 1) ? last.x : last.x + last.width, last.y, 0, last.height)
        }
        return Rect(textInset.width + min(r.x, width), p.y + r.y, 2, r.height)
    }
    public override var caretRect: Rect {
        let r = caretRect(at: editor.caret, atLineEnd: atLineEnd)
        return Rect(r.x - 1, r.y, 2, r.height)
    }
    override func displayCaret() { setNeedsDisplay() }

    override func revealCaret() {
        guard width > 0 else { return }
        scrollToVisible(caretRect.insetBy(-4, -textInset.height))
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
        case .returnKey where !m.contains(.command) && isEditable: insertText("\n")
        case .tab where others.isEmpty && !extending && isEditable: insertText("\t")
        default: return super.keyDown(event)
        }
        return true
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
        for i in index(atY: r.y)...index(atY: r.y + r.height) {
            let p = paragraphs[i], layout = layout(p)
            let from = max(selection.lowerBound, p.start), to = min(selection.upperBound, p.start + p.length)
            let takesBreak = !selection.isEmpty && selection.lowerBound <= p.start + p.length && selection.upperBound > p.start + p.length
            if from < to || takesBreak, from <= to {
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
                        rects[k].width = max(rects[k].width, width - rects[k].x)
                    }
                }
                for s in rects { canvas.fill(snapped(s.offsetBy(textInset.width, p.y)), tint) }
            }
            canvas.draw(layout, at: Point(textInset.width, p.y))
        }
        if caretVisible, selection.isEmpty, active, isEditable { canvas.fill(caretRect, radius: 1, theme.accent) }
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
            var own = p.lines ?? accessibilityLines(p.text, layout, x: textInset.width, y: 0)
            p.lines = own
            if i < paragraphs.count - 1 {
                let end = own[own.count - 1].characters.last
                own[own.count - 1].characters.append(.init(string: "\n", x: end.map { $0.x + $0.width } ?? textInset.width, width: 0, startsWord: false))
            }
            lines += own.map { line in var line = line; line.y += p.y; return line }
        }
        return .init(lines: lines, anchor: characterIndex(editor.anchor), caret: characterIndex(editor.caret))
    }
}

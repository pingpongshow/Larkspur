import CGraphics

/// Editable text with a selection, undo and input-method composition. It knows
/// nothing about drawing. Offsets are in UTF-16 units and always stay on
/// character boundaries, so an emoji or accented letter is never cut in half.
public struct TextEditor: Sendable {
    public enum Unit: Sendable { case character, word, all }
    public enum Direction: Sendable { case forward, backward }

    /// Puts `new` where `old` was.
    private struct Change: Sendable { var start: Int, old: String, new: String }
    /// What one undo takes back. Keeps what changed, not whole copies, so that
    /// long documents stay cheap to edit.
    private struct Step: Sendable {
        var before: (anchor: Int, caret: Int)
        var changes: [Change] = []
        var after = (anchor: 0, caret: 0)
    }
    private enum Run: Sendable { case typing, deleting }

    public private(set) var text: String
    /// The fixed end of the selection; equal to `caret` when nothing is selected.
    public private(set) var anchor: Int
    /// The moving end, where typing goes.
    public private(set) var caret: Int
    /// Text an input method is still composing.
    public private(set) var marked: Range<Int>?

    private var undoStack: [Step] = [], redoStack: [Step] = []
    /// Whether composing replaced selected text.
    private var markedReplaced = false
    private var run: Run?
    private static let undoLimit = 500

    /// The part that changed since somebody looked: from `start` to `oldEnd`
    /// then is from `start` to `newEnd` now.
    struct Changed: Equatable, Sendable { var start: Int, oldEnd: Int, newEnd: Int }
    private var changed: Changed?

    public init(_ text: String = "") {
        self.text = text
        anchor = text.utf16.count
        caret = anchor
        changed = Changed(start: 0, oldEnd: .max, newEnd: anchor)
    }
    /// What changed since this was asked last. All of it at first.
    mutating func takeChanged() -> Changed? { defer { changed = nil }; return changed }
    private mutating func note(_ start: Int, _ old: Int, _ new: Int) {
        guard var all = changed else { changed = Changed(start: start, oldEnd: start + old, newEnd: start + new); return }
        let end = start + old
        if end > all.newEnd {
            if all.oldEnd != .max { all.oldEnd += end - all.newEnd }
            all.newEnd = end
        }
        all.start = min(all.start, start)
        all.newEnd += new - old
        changed = all
    }

    public var length: Int { text.utf16.count }
    public var selection: Range<Int> { min(anchor, caret)..<max(anchor, caret) }
    public var hasSelection: Bool { anchor != caret }
    public var selectedText: String { string(in: selection) }
    public var canUndo: Bool { !undoStack.isEmpty }
    /// Goes up by one with each new step to undo, so that a view that keeps more than text can keep its own steps alongside.
    public private(set) var stepCount = 0
    public var canRedo: Bool { !redoStack.isEmpty }

    // MARK: Boundaries

    private func index(_ offset: Int) -> String.Index { String.Index(utf16Offset: offset, in: text) }
    private func string(in range: Range<Int>) -> String { String(text[index(range.lowerBound)..<index(range.upperBound)]) }

    /// The paragraph around an offset, without its line break. Looking only
    /// this far keeps typing quick in long documents.
    public func paragraph(at offset: Int) -> Range<Int> {
        var at = index(max(0, min(offset, length)))
        if at < text.endIndex, UTF16.isTrailSurrogate(text.utf16[at]) { at = text.utf16.index(before: at) }
        let bytes = text.utf8
        let start = bytes[..<at].lastIndex(of: 10).map { bytes.index(after: $0) } ?? text.startIndex
        let end = bytes[at...].firstIndex(of: 10) ?? text.endIndex
        return start.utf16Offset(in: text)..<end.utf16Offset(in: text)
    }

    /// The nearest character boundary at or before an offset.
    public func aligned(_ offset: Int) -> Int {
        let offset = max(0, min(offset, length))
        guard offset > 0, offset < length else { return offset }
        let around = paragraph(at: offset)
        let target = index(offset)
        var start = index(around.lowerBound)
        while start < target {
            let next = text.index(after: start)
            if next > target { return start.utf16Offset(in: text) }
            start = next
        }
        return offset
    }

    public func offset(from start: Int, by unit: Unit, _ direction: Direction) -> Int {
        switch (unit, direction) {
        case (.all, .forward): return length
        case (.all, .backward): return 0
        case (.word, _): return aligned(wordMove(from: start, forward: direction == .forward))
        case (.character, .forward):
            return start >= length ? length : text.index(after: index(start)).utf16Offset(in: text)
        case (.character, .backward):
            return start <= 0 ? 0 : text.index(before: index(start)).utf16Offset(in: text)
        }
    }

    private func wordMove(from start: Int, forward: Bool) -> Int {
        var at = start
        while true {
            let p = paragraph(at: at)
            let rest = string(in: forward ? at..<p.upperBound : p.lowerBound..<at)
            if rest.unicodeScalars.contains(where: { $0.properties.isAlphabetic || $0.properties.numericType != nil }) {
                let units = Array(string(in: p).utf16)
                return p.lowerBound + mg_word_move(units, units.count, at - p.lowerBound, forward)
            }
            // Nothing left here; look in the next paragraph.
            if forward ? p.upperBound >= length : p.lowerBound <= 0 { return forward ? length : 0 }
            at = forward ? p.upperBound + 1 : p.lowerBound - 1
        }
    }

    public func word(at offset: Int) -> Range<Int> {
        let p = paragraph(at: offset)
        return Self.word(at: offset, of: p, in: Array(string(in: p).utf16))
    }
    /// The word at a place in a paragraph, whose letters are `units`.
    public static func word(at offset: Int, of p: Range<Int>, in units: [UInt16]) -> Range<Int> {
        guard !units.isEmpty else { return p }
        var (start, end) = (0, 0)
        mg_word_at(units, units.count, offset - p.lowerBound, &start, &end)
        return p.lowerBound + start..<p.lowerBound + end
    }

    // MARK: Selection

    public mutating func select(anchor: Int, caret: Int) {
        commitMarked()
        self.anchor = aligned(anchor)
        self.caret = aligned(caret)
        run = nil
    }
    public mutating func moveCaret(to offset: Int, extending: Bool = false) {
        select(anchor: extending ? anchor : offset, caret: offset)
    }
    public mutating func move(_ unit: Unit, _ direction: Direction, extending: Bool = false) {
        if !extending, hasSelection, unit == .character {
            // An arrow key first collapses the selection to that side.
            return moveCaret(to: direction == .forward ? selection.upperBound : selection.lowerBound)
        }
        moveCaret(to: offset(from: caret, by: unit, direction), extending: extending)
    }
    public mutating func selectAll() { select(anchor: 0, caret: length) }

    // MARK: Editing

    public mutating func insert(_ string: String) {
        if let marked {
            // Composition already saved the state from before it began.
            replace(marked, with: string)
            self.marked = nil
            run = nil
            return
        }
        guard !string.isEmpty || hasSelection else { return }
        // One undo step per stretch of typing, ending after each word.
        let continues = run == .typing && !hasSelection
        if !continues { save() }
        replace(selection, with: string)
        run = string.count == 1 && string.allSatisfy({ !$0.isWhitespace }) ? .typing : nil
    }

    public mutating func delete(_ unit: Unit, _ direction: Direction) {
        if marked != nil { return }
        if hasSelection {
            save()
            replace(selection, with: "")
            run = nil
            return
        }
        let other = offset(from: caret, by: unit, direction)
        guard other != caret else { return }
        if run != .deleting || unit != .character { save() }
        replace(min(caret, other)..<max(caret, other), with: "")
        run = unit == .character ? .deleting : nil
    }

    /// Puts new text in several places at once, as one step to undo. The places
    /// are in order and do not overlap. `selection` is for the text afterwards.
    public mutating func replace(_ places: [(range: Range<Int>, text: String)], selecting selection: Range<Int>? = nil) {
        commitMarked()
        guard let first = places.first, let last = places.last else { return }
        save()
        // All in one piece, as each change would move the rest of the text.
        var new = "", at = first.range.lowerBound
        for place in places {
            new += string(in: at..<place.range.lowerBound) + place.text
            at = place.range.upperBound
        }
        replace(first.range.lowerBound..<last.range.upperBound, with: new)
        if let selection { (anchor, caret) = (aligned(selection.lowerBound), aligned(selection.upperBound)) }
        run = nil
    }

    /// Deletes around the caret at the request of an input method.
    public mutating func deleteSurrounding(bytesBefore: Int, bytesAfter: Int) {
        guard bytesBefore > 0 || bytesAfter > 0 else { return }
        let bytes = text.utf8
        let (from, to) = (index(selection.lowerBound), index(selection.upperBound))
        let start = bytes.index(from, offsetBy: -max(0, bytesBefore), limitedBy: bytes.startIndex) ?? bytes.startIndex
        let end = bytes.index(to, offsetBy: max(0, bytesAfter), limitedBy: bytes.endIndex) ?? bytes.endIndex
        let lower = aligned(start.utf16Offset(in: text))
        var upper = end.utf16Offset(in: text)
        if aligned(upper) != upper { upper = offset(from: aligned(upper), by: .character, .forward) }
        save()
        replace(lower..<upper, with: "")
        run = nil
    }

    /// Shows text being composed in place of the last composition or selection.
    /// `caret` is a UTF-16 offset within `string`. An empty string cancels.
    public mutating func setMarked(_ string: String, caret position: Int? = nil) {
        if marked == nil {
            guard !string.isEmpty else { return }
            save()
            markedReplaced = hasSelection
        }
        let range = marked ?? selection
        replace(range, with: string)
        if string.isEmpty {
            marked = nil
            // Nothing came of the composition, so it should not need an undo.
            if !markedReplaced { undoStack.removeLast(); stepCount -= 1 }
        } else {
            let end = range.lowerBound + string.utf16.count
            marked = range.lowerBound..<end
            caret = aligned(min(end, range.lowerBound + (position ?? string.utf16.count)))
            anchor = caret
        }
        run = nil
    }

    /// Keeps composed text as it stands, for example when focus moves away.
    public mutating func commitMarked() {
        guard let range = marked else { return }
        marked = nil
        caret = range.upperBound
        anchor = caret
    }

    public mutating func replaceAll(with string: String) {
        self = TextEditor(string)
    }

    // MARK: Undo

    private mutating func save() {
        stepCount += 1
        undoStack.append(Step(before: (anchor, caret)))
        if undoStack.count > Self.undoLimit { undoStack.removeFirst() }
        redoStack.removeAll()
    }
    /// Adds to the step that is under way, joining typing and deleting in a row.
    private mutating func record(_ start: Int, _ old: String, _ new: String) {
        guard !undoStack.isEmpty else { return }
        let step = undoStack.count - 1
        if let last = undoStack[step].changes.last {
            let i = undoStack[step].changes.count - 1
            if old.isEmpty, last.start + last.new.utf16.count == start { undoStack[step].changes[i].new += new; return }
            if new.isEmpty, last.new.isEmpty, start + old.utf16.count == last.start {
                undoStack[step].changes[i] = Change(start: start, old: old + last.old, new: "")
                return
            }
        }
        undoStack[step].changes.append(Change(start: start, old: old, new: new))
    }
    private mutating func put(_ new: String, over old: String, at start: Int) {
        note(start, old.utf16.count, new.utf16.count)
        text.replaceSubrange(index(start)..<index(start + old.utf16.count), with: new)
    }
    public mutating func undo() {
        commitMarked()
        guard var step = undoStack.popLast() else { return }
        step.after = (anchor, caret)
        for change in step.changes.reversed() { put(change.old, over: change.new, at: change.start) }
        (anchor, caret, run) = (step.before.anchor, step.before.caret, nil)
        redoStack.append(step)
    }
    public mutating func redo() {
        commitMarked()
        guard let step = redoStack.popLast() else { return }
        for change in step.changes { put(change.new, over: change.old, at: change.start) }
        (anchor, caret, run) = (step.after.anchor, step.after.caret, nil)
        undoStack.append(step)
    }

    private mutating func replace(_ range: Range<Int>, with string: String) {
        record(range.lowerBound, self.string(in: range), string)
        note(range.lowerBound, range.count, string.utf16.count)
        text.replaceSubrange(index(range.lowerBound)..<index(range.upperBound), with: string)
        // Inserted text can join its neighbour, as an accent does, so realign.
        let end = range.lowerBound + string.utf16.count
        caret = end >= length ? length : (aligned(end) == end ? end : offset(from: aligned(end), by: .character, .forward))
        anchor = caret
    }
}

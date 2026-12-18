import Foundation

/// What single-line and multi-line text have in common: typing, selecting, the
/// clipboard, undo, input methods and accessibility. Subclasses lay out and draw.
public class EditableText: Control, TextInputClient {
    public var onChange: (String) -> Void = { _ in }
    /// The caret or the selection moved.
    public var onSelect: () -> Void = {}
    /// The keyboard came here or went away.
    public var onFocus: (Bool) -> Void = { _ in }
    public internal(set) var editor = TextEditor()
    /// In UTF-16 units.
    public var selectedRange: Range<Int> { editor.selection }

    var caretVisible = true
    private var blink: EventLoop.Timer?
    enum Drag { case none, characters, words(Range<Int>), paragraphs(Range<Int>) }
    private var drag = Drag.none
    private var autoscroll: EventLoop.Timer?
    private var dragPoint = Point(0, 0)
    /// Text removed by Control-K, returned by Control-Y.
    private static var killed = ""

    public var text: String {
        get { editor.text }
        set {
            let new = clean(newValue)
            guard new != editor.text else { return }
            editor.replaceAll(with: new)
            contentChanged(notify: false)
        }
    }

    public override var cursor: CursorShape { isEnabled ? .text : .arrow }
    public override var takesFocusOnClick: Bool { true }

    // MARK: For subclasses

    public var isSecureEntry: Bool { false }
    var isEditable: Bool { isEnabled }
    /// Removes what this kind of text cannot hold.
    func clean(_ string: String) -> String { string }
    /// The text changed, so what was laid out is out of date.
    func textChanged() {}
    /// The closest place between two characters to a point.
    func offset(at p: Point) -> Int { 0 }
    public var caretRect: Rect { bounds }
    func revealCaret() {}
    /// Whether the character at an offset runs right to left.
    func isRightToLeft(at offset: Int) -> Bool { false }
    /// The start or end of the line with the caret.
    func lineEdge(_ direction: TextEditor.Direction) -> Int { direction == .forward ? editor.length : 0 }
    /// Whether dragging here should scroll.
    func isOutside(_ p: Point) -> Bool { false }
    func accessibilityText() -> Accessibility.Text { fatalError("not implemented") }
    /// Where the reported text starts, in UTF-16 units.
    var accessibilityStart: Int { 0 }

    // MARK: Changes

    /// The caret stays solid while typing and blinks at rest.
    private func restartBlink() {
        blink?.cancel()
        blink = nil
        caretVisible = true
        guard isFocused, base?.isKey == true, isEditable else { return setNeedsDisplay() }
        blink = Application.shared.loop.schedule(after: 0.53, every: 0.53) { [weak self] in
            guard let self else { return }
            caretVisible.toggle()
            if !editor.hasSelection { displayCaret() }
        }
        setNeedsDisplay()
    }
    func displayCaret() { setNeedsDisplay() }

    public override func focusChanged() {
        super.focusChanged()
        if !isFocused, editor.marked != nil {
            editor.commitMarked()
            contentChanged()
        }
        restartBlink()
        onFocus(isFocused)
    }
    public override func windowActivityChanged() {
        super.windowActivityChanged()
        restartBlink()
    }

    func contentChanged(notify: Bool = true) {
        textChanged()
        selectionChanged()
        // Composition is not content yet; report it once it is accepted.
        if notify, editor.marked == nil { onChange(editor.text) }
    }
    func selectionChanged() {
        revealCaret()
        restartBlink()
        if isFocused { base?.textInputChanged() }
        onSelect()
    }
    func commitComposition() {
        guard editor.marked != nil else { return }
        editor.commitMarked()
        textChanged() // Removes its underline.
    }

    public func selectAll() { editor.selectAll(); selectionChanged() }
    public var selectedText: String { editor.selectedText }
    /// Selects the word at the caret, if there is one.
    public func selectWord() {
        commitComposition()
        let word = editor.word(at: editor.caret)
        select(word)
    }
    public func select(_ range: Range<Int>) {
        editor.select(anchor: range.lowerBound, caret: range.upperBound)
        selectionChanged()
    }

    // MARK: Mouse

    public override func mouseDown(_ event: MouseEvent) {
        // A finger in the text asks for the keyboard on the screen again, if it was put away.
        if event.isTouch { Application.shared.inputMethod?.kindChanged(self) }
        commitComposition()
        let hit = offset(at: event.location)
        switch event.clickCount {
        case 1:
            editor.moveCaret(to: hit, extending: event.modifiers.contains(.shift))
            drag = .characters
        case 2:
            let word = isSecureEntry ? 0..<editor.length : editor.word(at: hit)
            editor.select(anchor: word.lowerBound, caret: word.upperBound)
            drag = .words(word)
        case 3:
            let p = paragraph(at: hit)
            editor.select(anchor: p.lowerBound, caret: p.upperBound)
            drag = .paragraphs(p)
        default:
            editor.selectAll()
            drag = .none
        }
        selectionChanged()
    }
    /// With its line break, as a triple click selects it.
    private func paragraph(at offset: Int) -> Range<Int> {
        let p = editor.paragraph(at: offset)
        return p.lowerBound..<min(editor.length, p.upperBound + 1)
    }

    public override func mouseDragged(_ event: MouseEvent) {
        dragPoint = event.location
        extendDrag()
        // Keep scrolling while the mouse is held outside.
        let outside = isOutside(dragPoint)
        if outside, autoscroll == nil {
            autoscroll = Application.shared.loop.schedule(after: 0.05, every: 0.05) { [weak self] in self?.extendDrag() }
        } else if !outside {
            autoscroll?.cancel()
            autoscroll = nil
        }
    }

    func dragLocation() -> Point { dragPoint }
    private func extendDrag() {
        let hit = offset(at: dragLocation())
        func extend(_ first: Range<Int>, _ now: Range<Int>) {
            if now.lowerBound < first.lowerBound {
                editor.select(anchor: first.upperBound, caret: now.lowerBound)
            } else {
                editor.select(anchor: first.lowerBound, caret: max(first.upperBound, now.upperBound))
            }
        }
        switch drag {
        case .none: return
        case .characters: editor.moveCaret(to: hit, extending: true)
        case .words(let first): extend(first, editor.word(at: hit))
        case .paragraphs(let first): extend(first, paragraph(at: hit))
        }
        selectionChanged()
    }

    public override func mouseUp(_ event: MouseEvent) {
        drag = .none
        autoscroll?.cancel()
        autoscroll = nil
    }

    public override func menu(for event: MouseEvent) -> Menu? {
        guard isEnabled else { return nil }
        base?.focus(self)
        commitComposition()
        let hit = offset(at: event.location)
        // A click on selected text is about that text, otherwise about the word there.
        if !editor.selection.contains(hit) {
            let word = isSecureEntry ? hit..<hit : editor.word(at: hit)
            editor.select(anchor: word.lowerBound, caret: word.upperBound)
            selectionChanged()
        }
        let canCopy = editor.hasSelection && !isSecureEntry
        let lookUp = canCopy ? LookUp.item(for: editor.selectedText) : nil
        return Menu((lookUp.map { [$0, .separator] } ?? []) + [
            MenuItem(tr("Cut"), shortcut: Shortcut("x"), isEnabled: canCopy && isEditable) { [weak self] in self?.cut() },
            MenuItem(tr("Copy"), shortcut: Shortcut("c"), isEnabled: canCopy) { [weak self] in self?.copy() },
            MenuItem(tr("Paste"), shortcut: Shortcut("v"), isEnabled: isEditable && Clipboard.shared.hasText) { [weak self] in self?.paste() },
            .separator,
            MenuItem(tr("Select All"), shortcut: Shortcut("a"), isEnabled: editor.length > 0) { [weak self] in self?.selectAll() },
        ])
    }

    // MARK: Keys

    public override func keyDown(_ event: KeyEvent) -> Bool {
        let m = event.modifiers, extending = m.contains(.shift)
        let unit: TextEditor.Unit = m.contains(.option) ? .word : .character

        switch event.key {
        case .left, .right:
            // Arrows move on screen; in right-to-left text that is the other way.
            var forward = event.key == .right
            if unit == .character, isRightToLeft(at: max(0, forward || editor.caret == 0 ? editor.caret : editor.caret - 1)) { forward.toggle() }
            if m.contains(.command) { moveToLineEdge(forward ? .forward : .backward, extending: extending) }
            else { move(unit, forward ? .forward : .backward, extending: extending) }
        case .up, .home: move(.all, .backward, extending: extending)
        case .down, .end: move(.all, .forward, extending: extending)
        case .deleteBackward, .deleteForward:
            let direction: TextEditor.Direction = event.key == .deleteForward ? .forward : .backward
            if m.contains(.command) { deleteToLineEdge(direction) } else { delete(unit, direction) }
        case .character(let c) where m.contains(.command) && !m.contains(.control) && !m.contains(.option):
            return command(c, shift: extending)
        case .character(let c) where m == .control: return emacs(c)
        case .tab, .escape, .returnKey: return false
        default:
            guard m.isDisjoint(with: [.command, .control]), !event.characters.isEmpty, isEditable else { return false }
            Application.shared.hideCursorUntilMoved()
            insertText(event.characters)
        }
        return true
    }

    func move(_ unit: TextEditor.Unit, _ direction: TextEditor.Direction, extending: Bool = false) {
        commitComposition()
        editor.move(unit, direction, extending: extending)
        selectionChanged()
    }
    func moveToLineEdge(_ direction: TextEditor.Direction, extending: Bool = false) {
        commitComposition()
        editor.moveCaret(to: lineEdge(direction), extending: extending)
        selectionChanged()
    }
    func delete(_ unit: TextEditor.Unit, _ direction: TextEditor.Direction) {
        guard isEditable else { return }
        editor.delete(isSecureEntry && unit == .word ? .all : unit, direction)
        contentChanged()
    }
    private func deleteToLineEdge(_ direction: TextEditor.Direction) {
        guard isEditable else { return }
        if !editor.hasSelection { editor.moveCaret(to: lineEdge(direction), extending: true) }
        if editor.hasSelection { delete(.character, direction) }
    }

    public override func canPerform(_ command: EditCommand) -> Bool {
        guard isEnabled else { return false }
        return switch command {
        case .undo: isEditable && canUndo
        case .redo: isEditable && canRedo
        case .cut: isEditable && editor.hasSelection && !isSecureEntry
        case .copy: editor.hasSelection && !isSecureEntry
        case .paste: isEditable && Clipboard.shared.hasText
        case .delete: isEditable && editor.hasSelection
        case .selectAll: editor.length > 0
        }
    }
    public override func perform(_ command: EditCommand) {
        guard canPerform(command) else { return }
        switch command {
        case .undo: undo()
        case .redo: redo()
        case .cut: cut()
        case .copy: copy()
        case .paste: paste()
        case .delete: delete(.character, .backward)
        case .selectAll: selectAll()
        }
    }

    private func command(_ c: Character, shift: Bool) -> Bool {
        switch (c, shift) {
        case ("a", false): selectAll()
        case ("c", false): copy()
        case ("x", false): cut()
        case ("v", _): paste()
        case ("z", false): if isEditable { undo() }
        case ("z", true): if isEditable { redo() }
        default: return false
        }
        return true
    }

    var canUndo: Bool { editor.canUndo }
    var canRedo: Bool { editor.canRedo }
    func undo() { editor.undo(); contentChanged() }
    func redo() { editor.redo(); contentChanged() }

    /// The Control-key editing commands (Emacs style) of every text field.
    func emacs(_ c: Character) -> Bool {
        let p = editor.paragraph(at: editor.caret)
        switch c {
        case "a": editor.moveCaret(to: p.lowerBound); selectionChanged()
        case "e": editor.moveCaret(to: p.upperBound); selectionChanged()
        case "b": move(.character, .backward)
        case "f": move(.character, .forward)
        case "h": delete(.character, .backward)
        case "d": delete(.character, .forward)
        case "k":
            guard isEditable else { return true }
            // To the end of the paragraph, or the line break if already there.
            let end = editor.caret == p.upperBound ? min(editor.length, p.upperBound + 1) : p.upperBound
            editor.select(anchor: editor.caret, caret: end)
            if !isSecureEntry { Self.killed = editor.selectedText }
            if editor.hasSelection { delete(.character, .forward) }
        case "y": if !Self.killed.isEmpty { insertText(Self.killed) }
        default: return false
        }
        return true
    }

    @discardableResult
    public func copy() -> Bool {
        guard !isSecureEntry, editor.hasSelection else { return false }
        Clipboard.shared.copy(editor.selectedText)
        return true
    }
    public func cut() { if isEditable, copy() { delete(.character, .backward) } }
    public func paste() {
        guard isEditable else { return }
        Clipboard.shared.readText { [weak self] text in
            guard let self, isEditable, let text else { return }
            let new = pasted(text)
            if !new.isEmpty { insertText(new) }
        }
    }
    func pasted(_ text: String) -> String { text }

    // MARK: Accessibility

    var accessibilityRole: Accessibility.Role { .textField }
    public override var accessibility: Accessibility? {
        var element = Accessibility(accessibilityRole, label: accessibilityLabel)
        element.isEnabled = isEnabled
        element.text = accessibilityText()
        return element
    }

    /// Describes one laid out stretch of text, starting a new line where it wraps.
    func accessibilityLines(_ shown: String, _ layout: TextLayout, x: Double, y: Double, hidesWords: Bool = false) -> [Accessibility.Text.Line] {
        let words = TextEditor(shown)
        var starts: Set<Int> = []
        var offset = hidesWords ? words.length : 0 // Words would give away where the spaces are.
        while offset < words.length {
            let word = words.word(at: offset)
            starts.insert(word.lowerBound)
            offset = max(offset + 1, word.upperBound)
        }
        let rtl = layout.width > 0 && layout.isRightToLeft(at: 0)
        var lines: [Accessibility.Text.Line] = [.init(characters: [], isRightToLeft: rtl, y: y, height: layout.height / Double(max(1, layout.lineCount)))]
        offset = 0
        for c in shown {
            let range = offset..<offset + c.utf16.count
            offset = range.upperBound
            let place = layout.rects(for: range).reduce(Rect(0, 0, 0, 0)) { $0.union($1) }
            if place.height > 0, !lines[lines.count - 1].characters.isEmpty, y + place.y > lines[lines.count - 1].y + place.height / 2 {
                lines.append(.init(characters: [], isRightToLeft: rtl, y: y + place.y, height: place.height))
            }
            lines[lines.count - 1].characters.append(.init(
                string: String(c), x: x + place.x, width: place.width, startsWord: !c.isWhitespace && starts.contains(range.lowerBound)))
        }
        return lines
    }

    func characterIndex(_ offset: Int) -> Int {
        let from = String.Index(utf16Offset: accessibilityStart, in: editor.text), to = String.Index(utf16Offset: offset, in: editor.text)
        return from <= to ? editor.text[from..<to].count : 0
    }
    private func offset(ofCharacter index: Int) -> Int {
        let text = editor.text, start = String.Index(utf16Offset: accessibilityStart, in: text)
        return (text.index(start, offsetBy: max(0, index), limitedBy: text.endIndex) ?? text.endIndex).utf16Offset(in: text)
    }

    public override func accessibilityEdit(_ edit: AccessibilityTextEdit) {
        guard isEnabled else { return }
        switch edit {
        case .select(let anchor, let caret):
            commitComposition()
            editor.select(anchor: offset(ofCharacter: anchor), caret: offset(ofCharacter: caret))
            selectionChanged()
        case .replaceSelection(let string): if isEditable { insertText(string) }
        case .setValue(let string):
            guard isEditable else { return }
            // As if typed, so that it can be undone.
            editor.selectAll()
            insertText(string)
        }
    }

    // MARK: Input methods

    public func insertText(_ string: String) {
        guard isEditable else { return }
        editor.insert(clean(string))
        contentChanged()
    }
    public func setMarkedText(_ string: String, caret: Int?) {
        guard isEditable else { return }
        editor.setMarked(clean(string), caret: caret)
        contentChanged()
    }
    public func deleteSurrounding(bytesBefore: Int, bytesAfter: Int) {
        guard isEditable else { return }
        editor.deleteSurrounding(bytesBefore: bytesBefore, bytesAfter: bytesAfter)
        contentChanged()
    }
    public var textForInputMethod: (text: String, caret: Int, anchor: Int)? {
        guard !isSecureEntry, editor.marked == nil else { return nil }
        return (editor.text, editor.caret, editor.anchor)
    }
}

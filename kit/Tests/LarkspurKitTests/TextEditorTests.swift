import Testing
@testable import LarkspurKit

private func editor(_ text: String, at caret: Int? = nil) -> TextEditor {
    var e = TextEditor(text)
    if let caret { e.moveCaret(to: caret) }
    return e
}
private func type(_ s: String, into e: inout TextEditor) { for c in s { e.insert(String(c)) } }

@Test func typingReplacesTheSelection() {
    var e = editor("hello world")
    e.select(anchor: 0, caret: 5)
    e.insert("goodbye")
    #expect(e.text == "goodbye world" && e.caret == 7 && !e.hasSelection)
}

@Test(arguments: ["👨‍👩‍👧‍👦", "e\u{301}", "🇯🇵", "👍🏽", "각"])
func movesAndDeletesWholeCharacters(character: String) {
    var e = editor("a" + character + "b", at: 1)
    e.move(.character, .forward)
    #expect(e.caret == 1 + character.utf16.count)
    e.move(.character, .backward)
    #expect(e.caret == 1)
    e.move(.character, .forward)
    e.delete(.character, .backward)
    #expect(e.text == "ab" && e.caret == 1)
}

@Test func offsetsInsideACharacterRoundDown() {
    let family = "👨‍👩‍👧‍👦"
    for offset in 1...family.utf16.count { #expect(editor("a" + family + "b", at: offset).caret == 1) }
    #expect(editor("ab", at: 99).caret == 2 && editor("ab", at: -5).caret == 0)
}

@Test func aCombiningAccentJoinsTheLetterBefore() {
    var e = editor("cafe", at: 4)
    e.insert("\u{301}")
    #expect(e.text.count == 4 && e.caret == 5)
    e.move(.character, .backward)
    #expect(e.caret == 3)
}

@Test func insertingBetweenJoiningPiecesKeepsTheCaretValid() {
    // The second half of a flag completes it, so the caret goes after both.
    var e = editor("🇯", at: 2)
    e.insert("🇵")
    #expect(e.text == "🇯🇵" && e.caret == 4)
}

@Test func wordMovement() {
    var e = editor("one two, three", at: 0)
    e.move(.word, .forward); #expect(e.caret == 3)
    e.move(.word, .forward); #expect(e.caret == 7)
    e.move(.word, .backward); #expect(e.caret == 4)
    e.delete(.word, .backward); #expect(e.text == "two, three")
    e.move(.all, .forward, extending: true); #expect(e.selectedText == "two, three")
    #expect(e.word(at: 1) == 0..<3)
}

@Test func arrowsCollapseASelectionFirst() {
    var e = editor("abcdef")
    e.select(anchor: 1, caret: 4)
    e.move(.character, .backward); #expect(e.caret == 1)
    e.select(anchor: 4, caret: 1)
    e.move(.character, .forward); #expect(e.caret == 4)
    e.move(.character, .backward, extending: true); #expect(e.selection == 3..<4)
}

@Test func undoGoesWordByWordAndRedoReturns() {
    var e = TextEditor()
    type("hello there", into: &e)
    e.undo(); #expect(e.text == "hello ")
    e.undo(); #expect(e.text == "" && !e.canUndo)
    e.undo(); #expect(e.text == "")
    e.redo(); e.redo(); e.redo() // One more than needed is harmless.
    #expect(e.text == "hello there" && !e.canRedo)
    e.undo(); type("x", into: &e)
    #expect(e.text == "hello x" && !e.canRedo)
}

@Test func undoRestoresTheSelection() {
    var e = editor("hello world")
    e.select(anchor: 6, caret: 11)
    e.delete(.character, .backward)
    #expect(e.text == "hello ")
    e.undo()
    #expect(e.text == "hello world" && e.selectedText == "world")
}

@Test func deletingAtTheEdgesDoesNothing() {
    var e = TextEditor()
    e.delete(.character, .backward); e.delete(.word, .forward); e.delete(.all, .backward)
    #expect(e.text.isEmpty && !e.canUndo)
}

@Test func compositionReplacesItselfAndIsOneUndoStep() {
    var e = editor("ab", at: 1)
    e.setMarked("n"); e.setMarked("ni"); e.setMarked("ni hao", caret: 2)
    #expect(e.text == "ani haob" && e.marked == 1..<7 && e.caret == 3)
    e.insert("你好")
    #expect(e.text == "a你好b" && e.marked == nil && e.caret == 3)
    e.undo()
    #expect(e.text == "ab" && e.caret == 1)
}

@Test func cancelledCompositionLeavesNoTrace() {
    var e = editor("ab", at: 1)
    e.setMarked("xyz"); e.setMarked("")
    #expect(e.text == "ab" && e.marked == nil && e.caret == 1 && !e.canUndo)
}

@Test func cancelledCompositionOverASelectionCanBeUndone() {
    var e = editor("hello")
    e.selectAll()
    e.setMarked("x"); e.setMarked("")
    #expect(e.text == "")
    e.undo()
    #expect(e.text == "hello")
}

@Test func deletesSurroundingBytesOnCharacterBoundaries() {
    var e = editor("aé你b", at: 3)
    e.deleteSurrounding(bytesBefore: 3, bytesAfter: 1)
    #expect(e.text == "aé" && e.caret == 2)
    e.deleteSurrounding(bytesBefore: 100, bytesAfter: 100)
    #expect(e.text == "")
}

@Test func longTextIsExcerptedForInputMethods() {
    let text = String(repeating: "你", count: 4000)
    let x = InputMethod.excerpt(text, caret: 2000, anchor: 0, limit: 3000)
    #expect(x.text.utf8.count <= 3000 && x.caret <= x.text.utf8.count && x.anchor == 0)
    #expect(x.caret % 3 == 0 && !x.text.contains("\u{FFFD}"))
    let short = InputMethod.excerpt("a你b", caret: 2, anchor: 1, limit: 3000)
    #expect(short.text == "a你b" && short.caret == 4 && short.anchor == 1)
}

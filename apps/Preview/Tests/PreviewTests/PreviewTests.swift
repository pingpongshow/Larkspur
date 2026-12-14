import Foundation
import class LarkspurPages.PageText
import LarkspurKit
import Testing
@testable import Preview

/// Text as a page has it: each character 10 wide, each line 20 high.
private func page(_ text: String) -> PageText {
    var x = 0.0, y = 0.0, boxes: [Rect] = []
    for c in text.unicodeScalars { boxes.append(Rect(x, y, 10, 16)); x += 10; if c == "\n" { (x, y) = (0, y + 20) } }
    return PageText(text, boxes)
}

@Suite struct TextTests {
    let text = page("One two, it’s\nthe Größe of a hy-\nphen")
    @Test func words() {
        #expect(text.string(text.word(at: 1)) == "One")
        #expect(text.string(text.word(at: 10)) == "it’s")
        #expect(text.string(text.word(at: 7)) == ",")
        #expect(text.string(text.line(around: 20)) == "the Größe of a hy-")
        #expect(text.word(at: 500) == 500..<500)
    }
    @Test func places() {
        #expect(text.place(near: Point(14, 8)) == 1 && text.place(near: Point(16, 8)) == 2)
        // Behind the end of a line, and far below all of them.
        #expect(text.place(near: Point(900, 8)) == 13 && text.place(near: Point(900, 900)) == 37)
        #expect(text.place(near: Point(900, 900), within: 40) == nil)
        #expect(page("").place(near: Point(0, 0)) == nil)
    }
    @Test func columns() {
        // Two columns, the left one with a gap where the right one has a line.
        func line(_ x: Double, _ y: Double) -> [Rect] { (0..<5).map { Rect(x + Double($0) * 10, y, 10, 16) } + [Rect(x + 50, y, 0, 16)] }
        let text = PageText("aaaaa\nbbbbb\nccccc\n", line(0, 0) + line(0, 60) + line(100, 30))
        #expect(text.place(near: Point(12, 34)) == 1 || text.place(near: Point(12, 34)) == 7)
        #expect(text.place(near: Point(112, 34)) == 13 && text.place(near: Point(70, 64)) == 11)
    }
    @Test func boxes() {
        #expect(text.rects(4..<17) == [Rect(40, 0, 90, 16), Rect(0, 20, 30, 16)])
    }
    @Test func finding() {
        func find(_ s: String) -> [String] { text.find(PageText.pattern(s)).map(text.string) }
        #expect(find("ONE") == ["One"] && find("grosse") == [] && find("grösse") == [] && find("GRÖßE") == ["Größe"] && find("große") == ["Größe"])
        // Over the end of a line, and a word that is divided there.
        #expect(find("it’s the") == ["it’s\nthe"] && find("hyphen") == ["hy-\nphen"] && find("") == [] && find("t") == ["t", "t", "t"])
    }
    @Test func surroundings() {
        let long = page("a b c d e f some words before the match here and more after it")
        let range = long.find(PageText.pattern("match"))[0]
        #expect(long.surroundings(range).hasPrefix("…") && long.surroundings(range).hasSuffix("match here and more after it") && long.surroundings(range).count < 45)
        #expect(text.surroundings(0..<3).hasPrefix("One two"))
    }
    @Test func damagedAnswers() {
        #expect(PageText(json: Data("{\"text\":\"abc\",\"boxes\":[[0,0,1,1],[1]]}".utf8))?.characters.count == 2)
        #expect(PageText(json: Data("nothing".utf8)) == nil)
    }
}

@Suite struct TurningTests {
    @Test(arguments: 0..<4) func thereAndBack(_ quarters: Int) {
        let size = Size(100, 200), box = Rect(10, 20, 30, 40), turned = box.turned(quarters, on: size)
        #expect(turned.turned(4 - quarters, on: size.turned(quarters)) == box)
    }
    @Test func right() { #expect(Rect(0, 0, 10, 5).turned(1, on: Size(100, 200)) == Rect(195, 0, 5, 10)) }
}

@Suite struct UndoTests {
    @Test func savedPlace() {
        let document = Document("/nowhere/file")
        var value = 0
        func change(_ new: Int) { let old = value; value = new; document.did("Change", undo: { value = old }, redo: { value = new }) }
        #expect(!document.isEdited && document.undoTitle == nil)
        change(1); change(2)
        #expect(document.isEdited && document.undoTitle == "Change")
        document.undo(); document.undo()
        #expect(value == 0 && !document.isEdited && document.redoTitle == "Change")
        document.redo()
        // What was saved can not be reached any more after another change… but here it is the start.
        change(5)
        #expect(value == 5 && document.redoTitle == nil)
        document.revert()
        #expect(value == 0 && !document.isEdited)
    }
    @Test func forgetting() {
        let document = Document("/nowhere/file")
        for _ in 0..<3 { document.did("x", undo: {}, redo: {}) }
        document.forget(2)
        #expect(document.stepCount == 1 && document.isEdited)
        document.undo()
        // The way back to what was saved is gone.
        #expect(document.undoTitle == nil && document.isEdited)
    }
}

@Suite struct DrawnTests {
    @Test func hits() {
        let line = Drawn(kind: .line, points: [Point(0, 0), Point(100, 0)], color: Color(1, 0, 0), width: 4), box = Drawn(kind: .box, points: [Point(0, 0), Point(100, 100)], color: Color(1, 0, 0), width: 4)
        let oval = Drawn(kind: .oval, points: [Point(100, 100), Point(0, 0)], color: Color(1, 0, 0), width: 4)
        #expect(line.isHit(Point(50, 5), reach: 4) && !line.isHit(Point(50, 9), reach: 4) && !line.isHit(Point(120, 0), reach: 4))
        #expect(box.isHit(Point(0, 50), reach: 4) && !box.isHit(Point(50, 50), reach: 4))
        #expect(oval.isHit(Point(50, 0), reach: 4) && !oval.isHit(Point(50, 50), reach: 4) && !oval.isHit(Point(2, 2), reach: 4))
        #expect(oval.moved(5, 5).bounds == Rect(5, 5, 100, 100))
    }
}

import Testing
@testable import LarkspurKit

@Suite struct ParagraphTests {
    @Test func findsParagraphs() {
        let e = TextEditor("one\n\nthrée 👩‍👩‍👧\n")
        #expect(e.paragraph(at: 0) == 0..<3 && e.paragraph(at: 3) == 0..<3)
        #expect(e.paragraph(at: 4) == 4..<4)
        #expect(e.paragraph(at: 5).lowerBound == 5 && e.paragraph(at: 7).upperBound == e.length - 1)
        #expect(e.paragraph(at: e.length) == e.length..<e.length)
        // In the middle of a character made of several.
        #expect(e.aligned(13) == 11)
    }

    @Test func wordsCrossParagraphs() {
        var e = TextEditor("one two\n\n  three")
        e.moveCaret(to: 4)
        e.move(.word, .forward); #expect(e.caret == 7)
        e.move(.word, .forward); #expect(e.caret == 16)
        e.move(.word, .backward); #expect(e.caret == 11)
        e.move(.word, .backward); #expect(e.caret == 4)
        e.move(.word, .backward); e.move(.word, .backward); #expect(e.caret == 0)
    }

    /// Any run of edits can be taken back and done again exactly.
    @Test func undoIsExact() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<60 {
            var e = TextEditor("start\nمرحبا é 👍🏽 end")
            var states = [e.text]
            for _ in 0..<40 {
                let a = Int.random(in: 0...e.length, using: &random), b = Int.random(in: 0...e.length, using: &random)
                e.select(anchor: a, caret: Bool.random(using: &random) ? b : a)
                switch Int.random(in: 0..<6, using: &random) {
                case 0: e.insert("x")
                case 1: e.insert("\u{301}")
                case 2: e.insert("two\nlines 👩‍👩‍👧")
                case 3: e.delete(.character, .backward)
                case 4: e.delete(.word, .forward)
                default: e.setMarked("ni"); e.setMarked("你"); e.insert("你好")
                }
                if e.text != states.last { states.append(e.text) }
            }
            let end = e.text
            while e.canUndo { e.undo() }
            #expect(e.text == states[0])
            while e.canRedo { e.redo() }
            #expect(e.text == end)
        }
    }

    @Test func cancelledCompositionLeavesNothingToUndo() {
        var e = TextEditor("ab")
        e.setMarked("n"); e.setMarked("")
        #expect(e.text == "ab" && !e.canUndo)
        e.selectAll(); e.setMarked("n"); e.setMarked("")
        #expect(e.text == "" && e.canUndo)
        e.undo(); #expect(e.text == "ab")
    }

    @Test func longTextStaysQuick() {
        var e = TextEditor(String(repeating: "A paragraph of some length.\n", count: 40_000))
        let clock = ContinuousClock()
        let time = clock.measure {
            for _ in 0..<50 { e.moveCaret(to: e.length / 2); e.insert("x"); e.move(.word, .backward); e.undo() }
        }
        #expect(time < .seconds(2), "\(time)")
    }
}

@Test(arguments: [TextAlignment.leading, .center, .trailing]) func nothingTakesNoRoom(_ alignment: TextAlignment) {
    let layout = TextLayout("", font: Font(size: 13), color: Color(hex: 0x000000), alignment: alignment)
    #expect(layout.width == 0)
    #expect(layout.height > 0)
}

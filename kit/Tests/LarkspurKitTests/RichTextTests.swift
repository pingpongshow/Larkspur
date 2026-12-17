import Foundation
import Testing
@testable import LarkspurKit

private var bold: RichText.Style { var s = RichText.Style(); s.isBold = true; return s }

@Test func newTextTakesTheStyleItIsTypedWith() {
    var t = RichText("ab")
    t.follow("aXb", start: 1, oldEnd: 1, newEnd: 2, style: bold)
    #expect(t.string == "aXb")
    #expect(t.runs.map(\.range) == [0..<1, 1..<2, 2..<3])
    #expect(t.style(at: 1).isBold && !t.style(at: 2).isBold)
}

@Test func aLineBreakMakesAParagraphThatGoesOn() {
    var t = RichText("Title", paragraph: RichText.Paragraph(.title))
    t.follow("Title\n", start: 5, oldEnd: 5, newEnd: 6, style: .plain)
    #expect(t.paragraphs.map(\.kind) == [.title, .body])
    var list = RichText("one", paragraph: RichText.Paragraph(.checklist))
    list.setParagraphs(0...0) { $0.isChecked = true }
    list.follow("one\n", start: 3, oldEnd: 3, newEnd: 4, style: .plain)
    #expect(list.paragraphs.map(\.kind) == [.checklist, .checklist])
    #expect(list.paragraphs.map(\.isChecked) == [true, false])
}

@Test func joiningParagraphsKeepsTheFirst() {
    var t = RichText("a\nb")
    t.setParagraphs(1...1) { $0.kind = .heading }
    t.follow("ab", start: 1, oldEnd: 2, newEnd: 1, style: .plain)
    #expect(t.paragraphs.map(\.kind) == [.body])
}

@Test func stylesChangeForARange() {
    var t = RichText("hello world")
    t.setStyle(0..<5) { $0.isBold = true }
    t.setStyle(3..<8) { $0.highlight = .mint }
    #expect(t.runs.map(\.range) == [0..<3, 3..<5, 5..<8, 8..<11])
    #expect(t.all(0..<5) { $0.isBold } && !t.all(0..<6) { $0.isBold })
    #expect(t.typingStyle(at: 5).isBold && t.typingStyle(at: 5).highlight == .mint)
}

@Test func aLinkDoesNotGrowAtItsEnd() {
    var t = RichText("see here")
    t.setStyle(4..<8) { $0.link = "https://example.org" }
    #expect(t.typingStyle(at: 8).link == nil)
    #expect(t.typingStyle(at: 6).link == "https://example.org")
}

@Test func aPartCanBeCopiedAndPutBack() {
    var t = RichText("one\ntwo\nthree")
    t.setParagraphs(1...1) { $0.kind = .bullet }
    t.setStyle(4..<7) { $0.isItalic = true }
    let part = t.slice(4..<8)
    #expect(part.string == "two\n" && part.paragraphs.map(\.kind) == [.bullet, .body])
    var other = RichText("x\n")
    other.insert(part, at: 2)
    #expect(other.string == "x\ntwo\n" && other.paragraphs.map(\.kind) == [.body, .bullet, .body] && other.style(at: 3).isItalic)
}

@Test func plainTextTakesOnItsParagraph() {
    var t = RichText("ab", paragraph: RichText.Paragraph(.heading))
    t.insert(RichText("X"), at: 1)
    #expect(t.string == "aXb" && t.paragraphs.map(\.kind) == [.heading])
}

@Test func storedAndReadBack() throws {
    var t = RichText("Shopping\nmilk\nbread")
    t.setParagraphs(0...0) { $0.kind = .title }
    t.setParagraphs(1...2) { $0.kind = .checklist }
    t.setParagraphs(2...2) { $0.isChecked = true }
    t.setStyle(9..<13) { $0.isBold = true; $0.highlight = .pink }
    let data = try JSONEncoder().encode(t)
    let back = try JSONDecoder().decode(RichText.self, from: data)
    #expect(back == t)
}

@Test func paragraphsJoin() {
    var a = RichText("a", paragraph: RichText.Paragraph(.title)), b = RichText("b")
    b.setStyle(0..<1) { $0.isStruck = true }
    a.setStyle(0..<1) { $0.isBold = true }
    let t = RichText.joined([a, b, RichText("", paragraph: RichText.Paragraph(.dash))])
    #expect(t.string == "a\nb\n" && t.paragraphs.map(\.kind) == [.title, .body, .dash])
    #expect(t.style(at: 0).isBold && t.style(at: 2).isStruck && !t.style(at: 1).isBold)
}

@MainActor @Test func undoBringsBackStyles() {
    let v = RichTextView(RichText("hello"))
    v.select(0..<5)
    v.toggle(\.isBold)
    #expect(v.richText.style(at: 0).isBold)
    v.select(5..<5)
    v.insertText("!")
    #expect(v.richText.string == "hello!" && v.richText.style(at: 5).isBold)
    v.perform(.undo)
    #expect(v.richText.string == "hello" && v.richText.style(at: 0).isBold)
    v.perform(.undo)
    #expect(!v.richText.style(at: 0).isBold)
    v.perform(.redo)
    #expect(v.richText.style(at: 0).isBold)
}

@MainActor @Test func listsBeginAsWritten() {
    let v = RichTextView()
    v.insertText("-")
    v.insertText(" ")
    #expect(v.richText.paragraphs[0].kind == .dash && v.richText.string.isEmpty)
    v.insertText("milk")
    // An empty item ends the list.
    _ = v.keyDown(KeyEvent(key: .returnKey, modifiers: [], characters: "\n", isRepeat: false))
    _ = v.keyDown(KeyEvent(key: .returnKey, modifiers: [], characters: "\n", isRepeat: false))
    #expect(v.richText.paragraphs.map(\.kind) == [.dash, .body])
}

@MainActor @Test func checkedItemsGoDown() {
    var t = RichText("a\nb\nc", paragraph: RichText.Paragraph(.checklist))
    t.setParagraphs(0...0) { $0.isChecked = true }
    let v = RichTextView(t)
    v.moveCheckedToBottom()
    #expect(v.richText.string == "b\nc\na" && v.richText.paragraphs.map(\.isChecked) == [false, false, true])
}

// MARK: RTF

@Test func rtfFromTextEditIsRead() throws {
    let rtf = #"""
    {\rtf1\ansi\ansicpg1252\cocoartf2822
    \cocoatextscaling0\cocoaplatform0{\fonttbl\f0\fswiss\fcharset0 Helvetica;\f1\fswiss\fcharset0 Helvetica-Bold;\f2\froman\fcharset0 Times-Roman;}
    {\colortbl;\red255\green255\blue255;\red251\green2\blue7;}
    {\*\expandedcolortbl;;\cssrgb\c100000\c14913\c0;}
    \paperw11900\paperh16840\margl1440\margr1440\vieww11520\viewh8400\viewkind0
    \pard\tx566\pardirnatural\qc\partightenfactor0

    \f0\fs24 \cf0 Caf\'e9 
    \f1\b bold
    \f0\b0  and \cf2 red\cf0 \
    \pard\qj\sl360\slmult1
    \f2\i\fs36 Big \u8364 ? euro\
    {\field{\*\fldinst{HYPERLINK "https://example.org/"}}{\fldrslt \ul link}}}
    """#
    let t = try #require(RichText(rtf: Data(rtf.utf8)))
    #expect(t.string == "Café bold and red\nBig € euro\nlink")
    #expect(t.paragraphs[0].alignment == .center)
    #expect(t.paragraphs[1].alignment == .justified && t.paragraphs[1].spacing == 1.5)
    #expect(t.style(at: 0).font == "Helvetica" && t.style(at: 0).size == 12)
    #expect(t.style(at: 6).isBold && t.style(at: 6).font == "Helvetica")
    #expect(!t.style(at: 11).isBold)
    #expect(t.style(at: 14).color == 0xFB0207)
    #expect(t.style(at: 18).isItalic && t.style(at: 18).size == 18 && t.style(at: 18).font == "Times")
    #expect(t.style(at: 29).link == "https://example.org/" && t.style(at: 29).isUnderlined)
}

@Test func rtfListsAndWordEndingsAreRead() throws {
    let rtf = #"{\rtf1\ansi{\fonttbl{\f0 Arial;}}\pard\ls1\ilvl0{\listtext\'95\tab}one\par\pard\ls2\ilvl1{\listtext 2.\tab}two\par}"#
    let t = try #require(RichText(rtf: Data(rtf.utf8)))
    #expect(t.string == "one\ntwo")
    #expect(t.paragraphs.map(\.kind) == [.bullet, .number])
    #expect(t.paragraphs[1].indent == 1)
}

@Test func rtfWrittenIsReadTheSame() throws {
    var t = RichText("Title\nPlain bold, in red on yellow\nItem ✓\nItem two\nNext")
    t.setParagraphs(0...0) { $0.alignment = .center }
    t.setStyle(0..<5) { $0.size = 24; $0.font = "DejaVu Serif" }
    t.setStyle(12..<16) { $0.isBold = true }
    t.setStyle(21..<24) { $0.color = 0xFF0000; $0.isUnderlined = true }
    t.setStyle(28..<34) { $0.background = 0xFFFF00; $0.isStruck = true; $0.isItalic = true }
    t.setParagraphs(2...3) { $0.kind = .number }
    t.setParagraphs(4...4) { $0.spacing = 2; $0.alignment = .justified }
    t.setStyle(42..<46) { $0.link = "https://larkspur.example/a b" }
    let back = try #require(RichText(rtf: t.rtf(family: "Inter", size: 12)))
    #expect(back.string == t.string)
    #expect(back.paragraphs.map(\.kind) == t.paragraphs.map(\.kind))
    #expect(back.paragraphs.map(\.alignment) == t.paragraphs.map(\.alignment))
    #expect(back.paragraphs[4].spacing == 2)
    for (i, u) in t.string.utf16.enumerated() where u != 10 {
        let a = t.style(at: i), b = back.style(at: i)
        #expect(a.isBold == b.isBold && a.isItalic == b.isItalic && a.isUnderlined == b.isUnderlined && a.isStruck == b.isStruck, "at \(i)")
        #expect(a.color == b.color && a.background == b.background && a.link == b.link, "at \(i)")
        #expect((a.font ?? "Inter") == b.font && (a.size ?? 12) == b.size, "at \(i)")
    }
}

@Test func notRTFIsNotRead() { #expect(RichText(rtf: Data("hello".utf8)) == nil) }

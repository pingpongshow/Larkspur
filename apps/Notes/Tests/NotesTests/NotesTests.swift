import CLock
import Foundation
import LarkspurKit
import Testing
@testable import Notes

struct MathTests {
    func result(_ line: String, _ earlier: [String] = []) -> String? { MathNotes.result(line, variables: MathNotes.variables(earlier)) }

    @Test func linesEndingInEqualsAreWorkedOut() {
        #expect(result("2 + 3 * 4 =") == "14")
        #expect(result("(2 + 3) * 4=") == "20")
        #expect(result("2^10 =") == MathNotes.format(1024))
        #expect(result("10 / 4 =") == MathNotes.format(2.5))
        #expect(result("5! =") == "120")
    }
    @Test func percentagesAsWritten() {
        #expect(result("20% of 50 =") == "10")
        #expect(result("50 + 10% =") == "55")
        #expect(result("80 - 25% =") == "60")
    }
    @Test func namesHoldValues() {
        let earlier = ["rent = 1200", "food = 300 + 150", "total = rent + food = 1650"]
        #expect(result("rent + food =", earlier) == MathNotes.format(1650))
        #expect(result("total / 3 =", earlier) == "550")
        #expect(result("x = 3 + 4 =") == "7")
    }
    @Test func functionsAndConstants() {
        #expect(result("sqrt(16) + abs(-2) =") == "6")
        #expect(result("round(pi, 2) =") == MathNotes.format(3.14))
        #expect(result("2pi =") == MathNotes.format(2 * .pi))
        #expect(result("max(3, 9, 4) =") == "9")
    }
    @Test func otherLinesAreLeftAlone() {
        #expect(result("Shopping =") == nil)
        #expect(result("12 =") == nil)
        #expect(result("2 + =") == nil)
        #expect(result("no equals here") == nil)
        #expect(result("unknown * 2 =") == nil)
    }
}

struct TagTests {
    @Test func wordsAfterHashAreTags() {
        #expect(Tags.find("Plan for #work and #home, and #work again") == ["work", "home"])
        #expect(Tags.find("#start of a line") == ["start"])
        #expect(Tags.find("issue #12 and C# and a#b") == [])
        #expect(Tags.find("#multi-word_tag!") == ["multi-word_tag"])
    }
}

struct SmartFolderTests {
    func note(tags: [String] = [], features: Notes.Note.Features = [], pinned: Bool = false, created: Date = Date()) -> Notes.Note {
        var n = Notes.Note(folder: "f")
        (n.tags, n.features, n.isPinned, n.created, n.modified) = (tags, features, pinned, created, created)
        return n
    }
    @Test func allOrAny() {
        let both = Smart(match: .all, conditions: [.tags(["work"], any: true), .hasChecklist])
        let either = Smart(match: .any, conditions: [.tags(["work"], any: true), .hasChecklist])
        let n = note(tags: ["Work"])
        #expect(!both.matches(n))
        #expect(either.matches(n))
        #expect(both.matches(note(tags: ["work"], features: [.checklist])))
    }
    @Test func checklistsAndDates() {
        let open = Smart(conditions: [.hasUncheckedItems])
        #expect(open.matches(note(features: [.checklist])))
        #expect(!open.matches(note(features: [.checklist, .done])))
        let recent = Smart(conditions: [.createdWithin(days: 7)])
        #expect(recent.matches(note()))
        #expect(!recent.matches(note(created: Date().addingTimeInterval(-10 * 86400))))
        #expect(!Smart(conditions: []).matches(note()))
    }
}

struct FormatTests {
    func body(_ build: (inout RichText) -> Void) -> NoteBody { var t = RichText(); build(&t); return NoteBody(text: t) }
    func paragraphs(_ b: NoteBody) -> [String] { b.text.paragraphRanges.map { r in String(b.text.string.utf16.dropFirst(r.lowerBound).prefix(r.count)) ?? "" } }

    @Test func markdownComesInWithItsParts() {
        let md = "# Trip\n\nPack **light** and *early*.\n\n## List\n\n- [ ] passport\n- [x] tickets\n* socks\n1. first\n2. second\n\n> said once\n\n```\ncode line\n```\n"
        let b = Formats.read(markdown: md)
        #expect(paragraphs(b) == ["Trip", "Pack light and early.", "List", "passport", "tickets", "socks", "first", "second", "said once", "code line"])
        let kinds = b.text.paragraphs.map(\.kind)
        #expect(kinds == [.title, .body, .heading, .checklist, .checklist, .bullet, .number, .number, .body, .mono])
        #expect(b.text.paragraphs[4].isChecked && !b.text.paragraphs[3].isChecked)
        #expect(b.text.paragraphs[8].isQuote)
        let s = b.text.string as NSString
        #expect(b.text.style(at: s.range(of: "light").location).isBold)
        #expect(b.text.style(at: s.range(of: "early").location).isItalic)
        #expect(!b.text.style(at: s.range(of: "Pack").location).isBold)
    }
    @Test func markdownGoesOutAndBack() {
        let md = "# Title\n\nSome **bold** and ~~gone~~ words with a [link](https://example.org).\n\n- [ ] to do\n- [x] done\n    - [ ] inside\n\n1. one\n2. two\n"
        let once = Formats.read(markdown: md), out = Formats.markdown(once), twice = Formats.read(markdown: out)
        #expect(once.text == twice.text)
        #expect(out.contains("**bold**") && out.contains("~~gone~~") && out.contains("[link](https://example.org)"))
        #expect(out.contains("- [x] done") && out.contains("    - [ ] inside"))
    }
    @Test func pagesGoOutAndBack() {
        let b = Formats.read(markdown: "## Heading\n\nText with **bold**, *italic* and <u>under</u>.\n\n* one\n    * two\n- [x] checked\n\n> quoted\n")
        let back = Formats.read(html: Formats.html(b))
        #expect(paragraphs(back) == paragraphs(b))
        #expect(back.text.paragraphs.map(\.kind) == b.text.paragraphs.map(\.kind))
        #expect(back.text.paragraphs.map(\.indent) == b.text.paragraphs.map(\.indent))
        #expect(back.text.paragraphs.map(\.isChecked) == b.text.paragraphs.map(\.isChecked))
        #expect(back.text.paragraphs.map(\.isQuote) == b.text.paragraphs.map(\.isQuote))
        #expect(back.text.runs.map(\.style) == b.text.runs.map(\.style))
    }
    @Test func applePagesAreRead() {
        // As Notes on a Mac writes a note to a mail server.
        let html = "<html><head></head><body><div><b>Groceries</b></div><div><br></div><ul><li>milk</li><li>bread</li></ul><div>Call <a href=\"tel:123\">Sam</a></div></body></html>"
        let b = Formats.read(html: html)
        #expect(paragraphs(b) == ["Groceries", "", "milk", "bread", "Call Sam"])
        #expect(b.text.paragraphs[2].kind == .bullet)
        #expect(b.text.style(at: 0).isBold)
        #expect(b.text.runs.contains { $0.style.link == "tel:123" })
    }
    @Test func tablesInMarkdown() {
        let b = Formats.read(markdown: "| a | b |\n| --- | --- |\n| 1 | 2 |\n")
        #expect(b.attachments.count == 1)
        #expect(b.attachments.values.first?.cells == [["a", "b"], ["1", "2"]])
        #expect(Formats.markdown(b).contains("| a | b |"))
    }
    @Test func plainTextWithItsMarks() {
        let b = Formats.read(markdown: "- [ ] one\n- [x] two\n1. first\n")
        #expect(Formats.plain(b) == "☐ one\n☑ two\n1. first")
    }
}

struct DateGroupTests {
    @Test func notesFallIntoTheirTimes() {
        let now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 12))!
        func n(_ days: Double) -> Notes.Note { var x = Notes.Note(folder: "f"); x.modified = now.addingTimeInterval(-days * 86400); return x }
        let groups = NotesWindow.byDate([n(0), n(1), n(3), n(20), n(60), n(400)], created: false, now: now) { "month \(Calendar.current.component(.month, from: $0))" }
        #expect(groups.map(\.0).prefix(4) == [tr("Today"), tr("Yesterday"), tr("Previous 7 Days"), tr("Previous 30 Days")])
        #expect(groups.count == 6)
        #expect(groups[4].0 == "month 10" && groups[5].0 == "2025")
    }
}

struct SealTests {
    @Test func sealedTextOpensOnlyWithItsKey() {
        var key = [UInt8](repeating: 0, count: 32), other = [UInt8](repeating: 0, count: 32)
        let salt: [UInt8] = Array(repeating: 7, count: 16)
        #expect(nl_derive("secret", 6, salt, 16, 1000, &key) == 0)
        #expect(nl_derive("Secret", 6, salt, 16, 1000, &other) == 0)
        #expect(key != other)
        let plain = Array("what the note says".utf8)
        var sealed = [UInt8](repeating: 0, count: plain.count + 28)
        #expect(nl_seal(key, plain, plain.count, &sealed) == 0)
        var opened = [UInt8](repeating: 0, count: plain.count)
        #expect(nl_open(key, sealed, sealed.count, &opened) == 0)
        #expect(opened == plain)
        #expect(nl_open(other, sealed, sealed.count, &opened) != 0)
        sealed[20] ^= 1
        #expect(nl_open(key, sealed, sealed.count, &opened) != 0)
    }
}

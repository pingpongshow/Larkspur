import Foundation
import Testing
@testable import LarkspurKit

struct PrintingTests {
    @Test func usualPaper() {
        #expect(PaperSize.usual(forLocale: "en_US.UTF-8") == .letter)
        #expect(PaperSize.usual(forLocale: "fr_CA.UTF-8") == .letter)
        #expect(PaperSize.usual(forLocale: "de_DE.UTF-8") == .a4)
        #expect(PaperSize.usual(forLocale: "C.UTF-8") == .a4)
        #expect(PageSetup(paper: .a4, isLandscape: true).size == Size(841.89, 595.28))
    }

    @Test func longTextBreaksBetweenLines() throws {
        let pages = PrintPages(title: "Long", setup: PageSetup(paper: .a4))
        pages.heading("A long letter")
        pages.text((1...400).map { "Line number \($0) of a long text." }.joined(separator: "\n"))
        #expect(pages.pageCount > 5)
        let pdf = try #require(pages.pdf())
        let text = String(decoding: pdf, as: UTF8.self)
        #expect(text.hasPrefix("%PDF-") && text.contains("/Count \(pages.pageCount)"))
    }

    @Test func viewsBreakWhereAPartEnds() {
        // Twenty rows of 50 points: a page of A4 with its margins holds 14 of them.
        let list = View()
        for i in 0..<20 { list.addSubview(View(frame: Rect(0, Double(i) * 50, 100, 50))) }
        list.frame = Rect(0, 0, 100, 1000)
        let ends = PrintPages.breaks(in: list)
        #expect(ends.contains(700) && ends.contains(1000))
        let pages = PrintPages(title: "Rows", setup: PageSetup(paper: .a4))
        pages.view(list)
        #expect(pages.pageCount == 2)
    }

    @Test func pagesOfAMaker() throws {
        let maker = try #require(PDFMaker(title: "Two"))
        maker.page(Size(200, 200)) { $0.fill(Rect(10, 10, 50, 50), Color(1, 0, 0, 1)) }
        maker.page(Size(300, 200)) { $0.link(Rect(0, 0, 10, 10), to: "https://example.org/") }
        #expect(maker.pageCount == 2)
        let pdf = try #require(maker.finish())
        #expect(String(decoding: pdf, as: UTF8.self).contains("example.org"))
        #expect(maker.finish() == nil)
    }
}

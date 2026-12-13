import Foundation
import Testing
@testable import LarkspurSystem

@Suite struct PrintTests {
    @Test func pages() {
        #expect(PrintDialog.pages("1–3, 7", of: 9) == "1-3,7" && PrintDialog.pages("7,1-3,2 - 4", of: 9) == "1-4,7" && PrintDialog.pages("5", of: 5) == "5")
        for wrong in ["", "0", "6", "3-2", "a", "1-", "1-2-3"] { #expect(PrintDialog.pages(wrong, of: 5) == nil) }
    }
    @Test func words() {
        #expect(Printers.words("/tmp/a.pdf", "Laser", "A “title”", 2, "1-3", true) == ["-d", "Laser", "-t", "A “title”", "-n", "2", "-P", "1-3", "-o", "sides=two-sided-long-edge", "-o", "fit-to-page", "--", "/tmp/a.pdf"])
    }
}

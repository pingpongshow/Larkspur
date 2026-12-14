import Testing
@testable import LarkspurKit

struct ListSelectionTests {
    private func list(_ count: Int) -> ListSelection { var out = ListSelection(); (out.count, out.allowsMultiple) = (count, true); return out }

    @Test func ends() {
        var one = list(5)
        one.jump(toEnd: false, extending: false)
        #expect(one.lead == 0)
        one.jump(toEnd: true, extending: true)
        #expect(Array(one.rows) == [0, 1, 2, 3, 4])
        var none = list(0)
        none.jump(toEnd: true, extending: false)
        #expect(none.rows.isEmpty)
    }
    @Test func arrowsFromNothing() {
        var down = list(5), up = list(5)
        down.move(by: 1, extending: false); up.move(by: -1, extending: false)
        #expect(down.lead == 0 && up.lead == 4)
        down.move(by: 10, extending: false)
        #expect(down.lead == 4)
    }
}

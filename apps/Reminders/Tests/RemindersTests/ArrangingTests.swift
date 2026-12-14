import Foundation
import LarkspurBooks
import Testing
@testable import Reminders

struct ArrangingTests {
    func task(_ uid: String, _ more: String = "", book: String = "a") -> Task {
        Task(book, uid + ".ics", Entry(text: "BEGIN:VCALENDAR\nBEGIN:VTODO\nUID:\(uid)\nSUMMARY:\(uid)\n\(more)END:VTODO\nEND:VCALENDAR")!)
    }
    let names = [(id: "a", name: "A"), (id: "b", name: "B")]

    @Test func partsFollowTheirWhole() {
        let all = [task("part2", "RELATED-TO:whole\nX-APPLE-SORT-ORDER:3\n"), task("other", "X-APPLE-SORT-ORDER:2\n"), task("part1", "RELATED-TO;RELTYPE=PARENT:whole\nX-APPLE-SORT-ORDER:1\n"), task("whole", "X-APPLE-SORT-ORDER:1\n"), task("lone", "RELATED-TO:nobody\nX-APPLE-SORT-ORDER:9\n")]
        let (tasks, depth) = Arranging.nested(all)
        #expect(tasks.map(\.uid) == ["whole", "part1", "part2", "other", "lone"])
        #expect(depth == ["a/part1.ics": 1, "a/part2.ics": 1])
    }
    @Test func circlesEnd() {
        let (tasks, _) = Arranging.nested([task("x", "RELATED-TO:y\n"), task("y", "RELATED-TO:x\n"), task("z", "RELATED-TO:z\n")])
        #expect(Set(tasks.map(\.uid)) == ["x", "y", "z"] && tasks.count == 3)
    }
    @Test func placesBetween() {
        #expect(Arranging.between(10, 20, 1) == [15])
        #expect(Arranging.between(10, 11, 1) == nil)
        #expect(Arranging.between(nil, 5000, 2) == [3000, 4000])
        #expect(Arranging.between(5000, nil, 2) == [6000, 7000])
        #expect(Arranging.between(nil, nil, 1) == [1000])
    }
    @Test func todayHasWhatIsLate() {
        let now = Moment("20261214T120000")!.date()
        let all = [task("late", "DUE;VALUE=DATE:20261210\n"), task("now", "DUE:20261214T150000\n"), task("later", "DUE;VALUE=DATE:20261215\n"), task("whole", "DUE;VALUE=DATE:20261214\n"), task("never"), task("done", "DUE;VALUE=DATE:20261214\nSTATUS:COMPLETED\n")]
        let groups = Arranging.groups(.today, all, names: names, showsDone: false, now: now, day: { _ in "" })
        #expect(groups.count == 1 && groups[0].tasks.map(\.uid) == ["late", "whole", "now"])
        #expect(all[0].isLate(now) && !all[1].isLate(now) && !all[3].isLate(now) && !all[5].isLate(now))
        let staying = Arranging.groups(.today, all, names: names, showsDone: false, staying: ["a/done.ics"], now: now, day: { _ in "" })
        #expect(staying[0].tasks.count == 4)
        let scheduled = Arranging.groups(.scheduled, all, names: names, showsDone: false, now: now, day: { "\(Int($0.timeIntervalSince(now) / 3600))" })
        #expect(scheduled.map(\.title) == ["Overdue", "-12", "12"])
    }
    @Test func listsAndWhatIsDone() {
        let all = [task("x"), task("y", "STATUS:COMPLETED\nCOMPLETED:20261201T100000Z\n"), task("z", "STATUS:COMPLETED\nCOMPLETED:20261203T100000Z\n", book: "b")]
        #expect(Arranging.groups(.list("a"), all, names: names, showsDone: false)[0].tasks.map(\.uid) == ["x"])
        #expect(Arranging.groups(.list("a"), all, names: names, showsDone: true)[0].tasks.count == 2)
        #expect(Arranging.groups(.all, all, names: names, showsDone: true).map(\.tasks.count) == [2, 1])
        #expect(Arranging.groups(.done, all, names: names, showsDone: false, day: { _ in "" }).flatMap(\.tasks).map(\.uid) == ["z", "y"])
        #expect(Arranging.groups(.done, all, names: names, showsDone: false, most: 1, day: { _ in "" }).flatMap(\.tasks).count == 1)
    }
}

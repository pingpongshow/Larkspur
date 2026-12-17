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
        // The whole day first, with what is late; then the morning, the afternoon and the evening.
        #expect(groups.map(\.title) == [nil, "Morning", "Afternoon", "Tonight"])
        #expect(groups[0].tasks.map(\.uid) == ["late", "whole"] && groups[2].tasks.map(\.uid) == ["now"] && groups[1].tasks.isEmpty)
        #expect(groups[2].hour == 14 && groups[0].hour == nil)
        #expect(all[0].isLate(now) && !all[1].isLate(now) && !all[3].isLate(now) && !all[5].isLate(now))
        let staying = Arranging.groups(.today, all, names: names, showsDone: false, staying: ["a/done.ics"], now: now, day: { _ in "" })
        #expect(staying.flatMap(\.tasks).count == 4)
        let scheduled = Arranging.groups(.scheduled, all + [task("spring", "DUE;VALUE=DATE:20270410\n"), task("far", "DUE;VALUE=DATE:20300101\n")], names: names, showsDone: false, now: now,
                                         day: { "\(Int($0.timeIntervalSince(now) / 3600))" }, month: { "M\(Task.calendar.component(.month, from: $0))" }, year: { "\(Task.calendar.component(.year, from: $0))" })
        // Each of the next days, even without any, the rest of the month, and later months and years that have some.
        #expect(scheduled.map(\.title) == ["Overdue", "-12", "12", "36", "60", "84", "108", "132", "Rest of M12", "M4 2027", "2030"])
        #expect(scheduled[1].tasks.map(\.uid) == ["whole", "now"] && scheduled[2].tasks.map(\.uid) == ["later"] && scheduled[3].tasks.isEmpty)
    }
    @Test func listsAndWhatIsDone() {
        let all = [task("x"), task("y", "STATUS:COMPLETED\nCOMPLETED:20261201T100000Z\n"), task("z", "STATUS:COMPLETED\nCOMPLETED:20261203T100000Z\n", book: "b")]
        #expect(Arranging.groups(.list("a"), all, names: names, showsDone: false)[0].tasks.map(\.uid) == ["x"])
        #expect(Arranging.groups(.list("a"), all, names: names, showsDone: true)[0].tasks.count == 2)
        #expect(Arranging.groups(.all, all, names: names, showsDone: true).map(\.tasks.count) == [2, 1])
        #expect(Arranging.groups(.done, all, names: names, showsDone: false, day: { _ in "" }).flatMap(\.tasks).map(\.uid) == ["z", "y"])
        #expect(Arranging.groups(.done, all, names: names, showsDone: false, most: 1, day: { _ in "" }).flatMap(\.tasks).count == 1)
    }
    @Test func sectionsOfAList() {
        var look = ListLook()
        look.sections = [Section(id: "s1", name: "Fruit"), Section(id: "s2", name: "Bread")]
        let all = [task("apples", "X-LARKSPUR-SECTION:s1\nX-APPLE-SORT-ORDER:2\n"), task("pears", "X-LARKSPUR-SECTION:s1\nX-APPLE-SORT-ORDER:1\n"), task("milk"), task("seeds", "RELATED-TO:apples\n"), task("lost", "X-LARKSPUR-SECTION:gone\n")]
        let groups = Arranging.groups(.list("a"), all, names: names, showsDone: false, looks: ["a": look])
        #expect(groups.map(\.title) == [nil, "Fruit", "Bread"])
        // A part stays with its whole; one in a section that is gone has none.
        #expect(Set(groups[0].tasks.map(\.uid)) == ["milk", "lost"] && groups[1].tasks.map(\.uid) == ["pears", "apples", "seeds"] && groups[2].tasks.isEmpty)
        #expect(groups[1].section == "s1" && groups[1].isSection && !groups[0].isSection)
    }
    @Test func sortedLists() {
        var look = ListLook()
        let all = [task("b", "PRIORITY:9\nX-APPLE-SORT-ORDER:1\nCREATED:20261201T100000Z\nDUE;VALUE=DATE:20261220\n"), task("a", "PRIORITY:1\nX-APPLE-SORT-ORDER:3\nCREATED:20261203T100000Z\n"), task("c", "X-APPLE-SORT-ORDER:2\nCREATED:20261202T100000Z\nDUE;VALUE=DATE:20261218\n")]
        func uids() -> [String] { Arranging.groups(.list("a"), all, names: names, showsDone: false, looks: ["a": look])[0].tasks.map(\.uid) }
        #expect(uids() == ["b", "c", "a"])
        look.sort = .title; #expect(uids() == ["a", "b", "c"])
        look.isReversed = true; #expect(uids() == ["c", "b", "a"])
        look.sort = .priority; look.isReversed = false; #expect(uids() == ["a", "b", "c"])
        look.sort = .due; #expect(uids() == ["c", "b", "a"])
        look.sort = .created; #expect(uids() == ["b", "c", "a"])
    }
    @Test func tagsAndSmartLists() {
        let all = [task("x", "CATEGORIES:home,garden\nPRIORITY:1\n"), task("y", "CATEGORIES:Home\nX-LARKSPUR-FLAGGED:1\n", book: "b"), task("z", "CATEGORIES:with\\,comma\n"), task("w")]
        #expect(all[0].tags == ["home", "garden"] && all[2].tags == ["with,comma"])
        #expect(Arranging.groups(.tag("HOME"), all, names: names, showsDone: false).map(\.title) == ["A", "B"])
        #expect(Arranging.groups(.tags, all, names: names, showsDone: false).flatMap(\.tasks).count == 3)
        var smart = SmartList(name: "Home and flagged")
        smart.tags = ["home"]; smart.isFlagged = true
        #expect(!smart.matches(all[0]) && smart.matches(all[1]))
        smart.matchesAll = false
        #expect(smart.matches(all[0]) && smart.matches(all[1]) && !smart.matches(all[3]))
        smart = SmartList(name: "High"); smart.priority = 3
        #expect(smart.matches(all[0]) && !smart.matches(all[1]))
        #expect(!SmartList(name: "Nothing").matches(all[0]))
        let groups = Arranging.groups(.smart(smart.id), all, names: names, showsDone: false, smart: [smart])
        #expect(groups.flatMap(\.tasks).map(\.uid) == ["x"])
    }
    @Test func hashtagsBecomeTags() {
        #expect(Hashtags.take("Buy paint #home #DIY") == ("Buy paint", ["home", "DIY"]))
        #expect(Hashtags.take("Call #2 and C# then #home") == ("Call #2 and C# then", ["home"]))
        #expect(Hashtags.take("Nothing here") == ("Nothing here", []))
        var c = Entry(new: .task).main
        c.setTags(["a,b", "c", "C"])
        #expect(c.tags == ["a,b", "c"])
    }
    @Test func groceriesFindTheirAisle() {
        #expect(Groceries.aisle(of: "Bananas") == .produce)
        #expect(Groceries.aisle(of: "2 l milk") == .dairy)
        #expect(Groceries.aisle(of: "Peanut butter") == .pantry)
        #expect(Groceries.aisle(of: "Vollkornbrot") == nil || Groceries.aisle(of: "Brot") == .bakery)
        #expect(Groceries.aisle(of: "Pain de mie") == .bakery)
        #expect(Groceries.aisle(of: "Leche entera") == .dairy)
        #expect(Groceries.aisle(of: "Toilet paper") == .household)
        #expect(Groceries.aisle(of: "Birthday card") == nil)
    }
}

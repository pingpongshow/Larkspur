import Testing
@testable import CalendarApp

struct ArrangingTests {
    @Test func barsTakeTheFirstFreeLine() {
        let (line, more) = Arranging.week([0...2, 1...1, 3...6, 2...4], lines: 4)
        #expect(line == [0, 1, 0, 1])
        #expect(more == [0, 0, 0, 0, 0, 0, 0])
    }
    @Test func crowdedDaysSayHowManyMore() {
        // Three on one day with two lines: the last line is for "2 more".
        let (line, more) = Arranging.week([2...2, 2...2, 2...2, 4...4], lines: 2)
        #expect(line == [0, nil, nil, 0])
        #expect(more[2] == 2)
        #expect(more[4] == 0)
    }
    @Test func aHiddenBarNeedsTheLastLineOfAllItsDays() {
        let (line, more) = Arranging.week([0...0, 0...0, 0...3, 3...3, 3...3], lines: 2)
        #expect(line[2] == nil)
        #expect(line[4] == nil)
        #expect(more == [2, 1, 1, 2, 0, 0, 0])
    }
    @Test func overlappingEventsStandSideBySide() {
        let all = Arranging.columns([9..<11, 10..<12, 11..<13, 14..<15])
        #expect(all == [.init(column: 0, columns: 2, width: 1), .init(column: 1, columns: 2, width: 1), .init(column: 0, columns: 2, width: 1), .init(column: 0, columns: 1, width: 1)])
    }
    @Test func aFreeColumnIsUsed() {
        // The third one starts when only the first one goes on.
        let all = Arranging.columns([9..<12, 9..<10, 9..<10, 10..<11])
        #expect(all[3] == .init(column: 1, columns: 3, width: 2))
    }
    @Test func weeksBeforeTheFirstOne() {
        #expect(Days.floorDiv(-1, 7) == -1)
        #expect(Days.floorDiv(-7, 7) == -1)
        #expect(Days.floorDiv(-8, 7) == -2)
        #expect(Days.split(-30).days == -1)
        #expect(Days.split(-30).minutes == 1410)
    }
}

import XCTest
@_spi(Shell) import LarkspurKit
@testable import LarkspurSystem

final class DesktopTests: XCTestCase {
    let grid = DesktopGrid(area: Rect(0, 30, 1000, 500), cell: Size(100, 110))

    func testFillsColumnsFromTheTopRight() {
        XCTAssertEqual([grid.rows, grid.columns], [4, 10])
        XCTAssertEqual(grid.point(0), Point(900, 30))
        XCTAssertEqual(grid.point(1), Point(900, 140))
        XCTAssertEqual(grid.point(4), Point(800, 30))
        let mirrored = DesktopGrid(area: grid.area, cell: grid.cell, isMirrored: true)
        XCTAssertEqual(mirrored.point(4), Point(100, 30))
    }
    func testKeepsPlacesFromTheCorner() {
        let spot = grid.spot(Point(800, 140), screen: nil)
        XCTAssertEqual(grid.point(spot), Point(800, 140))
        let wider = DesktopGrid(area: Rect(0, 30, 1500, 900), cell: grid.cell)
        XCTAssertEqual(wider.point(spot), Point(1300, 140))
        // On a small screen it stays where it can be seen.
        XCTAssertEqual(DesktopGrid(area: Rect(0, 30, 150, 110), cell: grid.cell).point(spot), Point(0, 30))
    }
    func testNewOnesTakeFreePlaces() {
        let spots = ["b": grid.spot(grid.point(0), screen: nil)]
        XCTAssertEqual(grid.arrange(["a", "b", "c"], spots), ["b": grid.point(0), "a": grid.point(1), "c": grid.point(2)])
        XCTAssertEqual(grid.arrange(["a", "b"], spots, near: Point(890, 35))["a"], grid.point(4))
        XCTAssertEqual(grid.arrange(["a"], [:], near: Point(12, 33))["a"], Point(0, 30))
        // More than there is room for still have places.
        let many = grid.arrange((0..<90).map(String.init), [:])
        XCTAssertEqual(many.count, 90)
    }
    func testReadsWhatItCanOfSettings() throws {
        let some = try JSONDecoder().decode(DesktopSettings.self, from: Data(#"{"iconSize": 900, "sorting": "kind", "spots": {"a": {"x": 1, "y": 2}}}"#.utf8))
        XCTAssertEqual([some.iconSize, some.spots["a"]!.y], [128, 2])
        XCTAssertEqual(some.sorting, .kind)
        XCTAssertTrue(some.showsFiles && some.snaps)
        let odd = try JSONDecoder().decode(DesktopSettings.self, from: Data(#"{"sorting": "colour", "spots": 3}"#.utf8))
        XCTAssertEqual(odd, DesktopSettings())
    }
}

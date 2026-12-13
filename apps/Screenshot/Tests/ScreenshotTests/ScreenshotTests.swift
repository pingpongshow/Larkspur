import Foundation
import LarkspurKit
import Testing
@testable import Screenshot

@Suite struct SelectionTests {
    private let size = Size(1000, 600), one = Selection(rect: Rect(100, 100, 200, 100))

    @Test func parts() {
        #expect(one.part(at: Point(100, 100)) == .topLeft && one.part(at: Point(302, 203)) == .bottomRight)
        #expect(one.part(at: Point(200, 98)) == .top && one.part(at: Point(98, 150)) == .left)
        #expect(one.part(at: Point(200, 150)) == .inside && one.part(at: Point(50, 150)) == nil && one.part(at: Point(98, 400)) == nil)
    }
    @Test func dragging() {
        #expect(one.dragged(.inside, by: Point(-500, 20), within: size).rect == Rect(0, 120, 200, 100))
        #expect(one.dragged(.inside, by: Point(5000, 5000), within: size).rect == Rect(800, 500, 200, 100))
        #expect(one.dragged(.right, by: Point(5000, 50), within: size).rect == Rect(100, 100, 900, 100))
        // It never turns inside out.
        #expect(one.dragged(.left, by: Point(900, 0), within: size).rect == Rect(292, 100, 8, 100))
        #expect(one.dragged(.topLeft, by: Point(10, 20), within: size).rect == Rect(110, 120, 190, 80))
    }
    @Test func drawing() {
        #expect(Selection.between(Point(50, 60), Point(20, 100), fromMiddle: false, isSquare: false, within: size) == Rect(20, 60, 30, 40))
        #expect(Selection.between(Point(100, 100), Point(120, 90), fromMiddle: true, isSquare: false, within: size) == Rect(80, 90, 40, 20))
        #expect(Selection.between(Point(100, 100), Point(130, 90), fromMiddle: false, isSquare: true, within: size) == Rect(100, 70, 30, 30))
        #expect(Selection.between(Point(100, 100), Point(-50, 90), fromMiddle: false, isSquare: false, within: size) == Rect(0, 90, 100, 10))
    }
    @Test func pixels() {
        #expect(Selection.pixels(Rect(10.2, 10, 20, 20), scale: 1.5) == (15, 15, 30, 30))
        #expect(Selection.pixels(Rect(0, 0, 0.1, 0.1), scale: 1) == (0, 0, 1, 1))
    }
}

@Suite struct SavingTests {
    private let date = Date(timeIntervalSince1970: 1_786_000_000)

    @Test func names() {
        #expect(Saving.name("Screenshot", date, "png", in: TimeZone(identifier: "UTC")!) == "Screenshot 2026-08-06 at 07.06.40.png")
        #expect(Saving.name("Screenshot", date, "png", number: 3, in: TimeZone(identifier: "UTC")!) == "Screenshot 2026-08-06 at 07.06.40 (3).png")
    }
    @Test func freeNames() throws {
        let folder = NSTemporaryDirectory() + "screenshot-\(getpid())"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let first = Saving.path("Screenshot", date, "png", in: folder)
        FileManager.default.createFile(atPath: first, contents: nil)
        #expect(Saving.path("Screenshot", date, "png", in: folder) == first.replacingOccurrences(of: ".png", with: " (2).png"))
    }
    @Test func sharpness() {
        #expect(Saving.checksum(Data("IEND".utf8)) == 0xAE42_6082)
        let file = Data(count: 60), out = Saving.png(file, scale: 2)
        #expect(Saving.png(file, scale: 1) == file)
        // 144 pixels in an inch are 5669 in a meter.
        #expect(out.count == 81 && Array(out[33..<50]) == [0, 0, 0, 9] + Array("pHYs".utf8) + [0, 0, 0x16, 0x25, 0, 0, 0x16, 0x25, 1])
    }
    @Test func damagedChoices() throws {
        let read = try JSONDecoder().decode(Choices.self, from: Data(#"{"delay": 900, "area": [1, 2], "subject": "moon", "showsPointer": true}"#.utf8))
        #expect(read.delay == 60 && read.area == nil && read.subject == .area && read.showsPointer && read.showsThumbnail)
    }
}

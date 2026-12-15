import XCTest
@testable import LarkspurSystem

final class DesktopStacksTests: XCTestCase {
    private var folder = ""
    override func setUp() {
        folder = NSTemporaryDirectory() + "stacks-\(UUID().uuidString)"
        try! FileManager.default.createDirectory(atPath: folder + "/Folder", withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(atPath: folder) }
    private func file(_ name: String, daysAgo: Double = 0) -> FileEntry {
        let path = folder + "/" + name
        FileManager.default.createFile(atPath: path, contents: Data("x".utf8))
        let date = Date(timeIntervalSinceNow: -daysAgo * 86400)
        try! FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: path)
        return FileEntry(path)!
    }

    func testGathersByKind() {
        let files = [file("a.png"), file("b.jpg"), file("Screenshot 1.png"), file("Screenshot 2.png"), file("report.pdf"), file("notes.txt"),
                     file("list.md"), file("song.mp3"), FileEntry(folder + "/Folder")!]
        let (stacks, alone) = DesktopStacks.gather(files, by: .kind)
        XCTAssertEqual(stacks.map(\.title), ["Documents", "Images", "Screenshots"])
        XCTAssertEqual(stacks.map { $0.files.count }, [2, 2, 2])
        // A pile of one is none; folders stay apart.
        XCTAssertEqual(alone.map(\.name), ["Folder", "report.pdf", "song.mp3"])
        XCTAssertTrue(stacks[0].entry.isStack && DesktopStacks.isStack(stacks[0].entry.path))
        XCTAssertEqual(stacks[0].entry.kind, "Stack")
        XCTAssertNil(FileEntry(stacks[0].entry.path), "a pile is no file")
    }
    func testGathersByDate() {
        let files = [file("1.txt"), file("2.txt"), file("3.txt", daysAgo: 1), file("4.txt", daysAgo: 1), file("5.txt", daysAgo: 3), file("6.txt", daysAgo: 5),
                     file("7.txt", daysAgo: 800), file("8.txt", daysAgo: 800.01)]
        let titles = DesktopStacks.gather(files, by: .modified).stacks.map(\.title)
        XCTAssertEqual(Array(titles.prefix(3)), ["Today", "Yesterday", "Previous 7 Days"])
        XCTAssertEqual(titles.count, 4)
        XCTAssertTrue(Int(titles[3]) != nil, "older ones by year: \(titles)")
    }
    func testNewestFirstInAPile() {
        let files = [file("old.png", daysAgo: 2), file("new.png")]
        XCTAssertEqual(DesktopStacks.gather(files, by: .kind).stacks[0].files.map(\.name), ["new.png", "old.png"])
    }
    func testPeriodsOfTheYear() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 12))!
        let march = calendar.date(from: DateComponents(year: 2026, month: 3, day: 2))!, before = calendar.date(from: DateComponents(year: 2024, month: 5, day: 1))!
        XCTAssertEqual(DesktopStacks.period(march, now: now, calendar: calendar).1, calendar.standaloneMonthSymbols[2])
        XCTAssertEqual(DesktopStacks.period(before, now: now, calendar: calendar).1, "2024")
        XCTAssertLessThan(DesktopStacks.period(march, now: now, calendar: calendar).2, DesktopStacks.period(before, now: now, calendar: calendar).2)
    }
    func testSettingsKeepStacks() throws {
        var settings = DesktopSettings()
        (settings.usesStacks, settings.stacksBy) = (true, .tags)
        let back = try JSONDecoder().decode(DesktopSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertTrue(back.usesStacks)
        XCTAssertEqual(back.stacksBy, .tags)
        XCTAssertFalse(try JSONDecoder().decode(DesktopSettings.self, from: Data("{}".utf8)).usesStacks)
    }
}

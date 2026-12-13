import Foundation
import Testing
@testable import LarkspurSystem

/// Each test has a folder of its own, deleted afterwards.
final class FileWorkTests {
    let root = NSTemporaryDirectory() + "files-\(UInt32.random(in: 0...UInt32.max))"
    let fm = FileManager.default
    init() throws { for folder in ["a", "b"] { try fm.createDirectory(atPath: "\(root)/\(folder)", withIntermediateDirectories: true) } }
    deinit { FileWork.erase(root) }

    private func make(_ name: String, _ text: String = "text") { fm.createFile(atPath: "\(root)/\(name)", contents: Data(text.utf8)) }
    private func text(_ name: String) -> String? { fm.contents(atPath: "\(root)/\(name)").map { String(decoding: $0, as: UTF8.self) } }
    private func names(_ folder: String) -> [String] { ((try? fm.contentsOfDirectory(atPath: "\(root)/\(folder)")) ?? []).sorted() }
    @discardableResult
    private func run(_ kind: FileWork.Kind, _ files: [String], into: String, _ answers: FileWork.Answer..., forAll: Bool = false) -> FileWork.Result {
        var answers = answers
        return FileWork(kind, files.map { "\(root)/\($0)" }, into: "\(root)/\(into)").run { _, _ in
            (answers.isEmpty ? { Issue.record("asked too often"); return .stop }() : answers.removeFirst(), forAll)
        }
    }

    @Test func copiesEverythingAboutAFile() throws {
        make("a/one")
        let file = "\(root)/a/one"
        chmod(file, 0o640)
        FileTags.write(["Red", "Work, later"], to: file)
        let times = [timespec(tv_sec: 1_000_000, tv_nsec: 0), timespec(tv_sec: 2_000_000, tv_nsec: 5)]
        utimensat(AT_FDCWD, file, times, 0)
        let result = run(.copy, ["a/one"], into: "b")
        #expect(result.items == [.init(from: file, to: "\(root)/b/one")] && result.failures.isEmpty)
        let copy = try #require(FileEntry("\(root)/b/one"))
        #expect(text("b/one") == "text" && copy.tags == ["Red", "Work  later"] && Int(copy.modified) == 2_000_000)
        var info = stat()
        stat("\(root)/b/one", &info)
        #expect(info.st_mode & 0o777 == 0o640)
        #expect(names("a") == ["one"] && names("b") == ["one"])
    }

    @Test func copiesFoldersWithLinksAndLockedParts() throws {
        try fm.createDirectory(atPath: "\(root)/a/tree/in/deep", withIntermediateDirectories: true)
        make("a/tree/in/file", "inside")
        try fm.createSymbolicLink(atPath: "\(root)/a/tree/link", withDestinationPath: "in/file")
        try fm.createSymbolicLink(atPath: "\(root)/a/tree/broken", withDestinationPath: "nowhere")
        chmod("\(root)/a/tree/in", 0o500)
        let result = run(.copy, ["a/tree"], into: "b")
        #expect(result.failures.isEmpty, "\(result.failures)")
        #expect(text("b/tree/link") == "inside" && (try? fm.destinationOfSymbolicLink(atPath: "\(root)/b/tree/broken")) == "nowhere")
        #expect(names("b/tree/in") == ["deep", "file"])
        // What may not be changed can still be taken away again.
        #expect(FileWork.erase("\(root)/b/tree") && names("b").isEmpty)
    }

    @Test func aFolderCannotGoIntoItself() throws {
        try fm.createDirectory(atPath: "\(root)/a/in", withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: "\(root)/b/way", withDestinationPath: "\(root)/a/in")
        for (kind, goal) in [(FileWork.Kind.copy, "a/in"), (.move, "a/in"), (.move, "b/way"), (.copy, "a")] {
            #expect(run(kind, ["a"], into: goal).failures.count == 1)
        }
        #expect(names("a") == ["in"] && names("a/in").isEmpty)
    }

    @Test func namesForCopies() {
        make("a/Letter.txt"); make("a/data.tar.gz"); make("a/.hidden"); make("a/Song 9.mp3")
        run(.copy, ["a/Letter.txt"], into: "a"); run(.copy, ["a/Letter.txt"], into: "a"); run(.copy, ["a/Letter copy.txt"], into: "a")
        #expect(names("a").filter { $0.hasPrefix("Letter") } == ["Letter copy 2.txt", "Letter copy 3.txt", "Letter copy.txt", "Letter.txt"])
        #expect(FileWork.free("\(root)/a/data.tar.gz") == "\(root)/a/data 2.tar.gz")
        #expect(FileWork.free("\(root)/a/.hidden") == "\(root)/a/.hidden 2")
        #expect(FileWork.free("\(root)/a/Song 9.mp3") == "\(root)/a/Song 10.mp3")
        try? fm.createDirectory(atPath: "\(root)/a/Version 1.5", withIntermediateDirectories: true)
        #expect(FileWork.free("\(root)/a/Version 1.5") == "\(root)/a/Version 1.5 2")
    }

    @Test func conflicts() {
        for name in ["one", "two", "three"] { make("a/" + name, "new"); make("b/" + name, "old") }
        var result = run(.copy, ["a/one", "a/two", "a/three"], into: "b", .skip, .keepBoth, .stop)
        #expect(result.wasStopped && result.items.count == 1)
        #expect(text("b/one") == "old" && text("b/two") == "old" && text("b/two 2") == "new" && text("b/three") == "old")
        // One answer for all that follow; what was there is in the trash.
        result = run(.move, ["a/one", "a/two", "a/three"], into: "b", .replace, forAll: true)
        #expect(result.replaced.count == 3 && result.failures.isEmpty && names("a").isEmpty, "\(result)")
        #expect(text("b/one") == "new" && text("b/three") == "new")
        for item in result.replaced {
            #expect((try? String(contentsOfFile: item.to, encoding: .utf8)) == "old")
            #expect(Trash.origin(of: item.to)?.path == item.from)
            unlink(item.from)
            #expect(Trash.putBack(item.to) == item.from)
        }
        #expect(text("b/one") == "old")
    }

    @Test func foldersCanBeMerged() throws {
        for folder in ["a/pics", "a/pics/in", "b/pics", "b/pics/in"] { try fm.createDirectory(atPath: "\(root)/\(folder)", withIntermediateDirectories: true) }
        make("a/pics/one"); make("a/pics/in/two", "new"); make("b/pics/in/two", "old"); make("b/pics/three")
        let result = run(.move, ["a/pics"], into: "b", .merge, .merge, .keepBoth)
        #expect(result.failures.isEmpty && names("a").isEmpty)
        #expect(names("b/pics") == ["in", "one", "three"] && text("b/pics/in/two") == "old" && text("b/pics/in/two 2") == "new")
    }

    @Test func stoppingLeavesNothingHalfDone() {
        fm.createFile(atPath: "\(root)/a/large", contents: Data(count: 64 << 20))
        let work = FileWork(.move, ["\(root)/a/large"], into: "\(root)/b")
        work.stop()
        #expect(work.run { _, _ in (.stop, false) }.wasStopped)
        #expect(names("a") == ["large"] && names("b").isEmpty)
    }

    @Test func movesToAnotherDisk() throws {
        let other = "/dev/shm/files-\(UInt32.random(in: 0...UInt32.max))"
        try fm.createDirectory(atPath: other, withIntermediateDirectories: true)
        defer { FileWork.erase(other) }
        try fm.createDirectory(atPath: "\(root)/a/tree", withIntermediateDirectories: true)
        make("a/tree/file", "far")
        let work = FileWork(.move, ["\(root)/a/tree"], into: other), result = work.run { _, _ in (.stop, false) }
        #expect(!FileWork.sameDisk(root, other + "/x") && result.failures.isEmpty && names("a").isEmpty)
        #expect(fm.contents(atPath: other + "/tree/file") == Data("far".utf8) && work.progress.done == 3 && work.progress.total == 3)
        #expect((try fm.contentsOfDirectory(atPath: other)) == ["tree"])
    }

    @Test func onlyWhatCanGoAsAWholeGoesToAnotherTrash() throws {
        try fm.createDirectory(atPath: "\(root)/a/tree/locked", withIntermediateDirectories: true)
        make("a/tree/locked/file")
        chmod("\(root)/a/tree/locked", 0o500)
        #expect(Trash.canRemove("\(root)/a/tree") && !Trash.canRemove("/usr/bin/env") && !Trash.canRemove("/usr/share/doc") && !Trash.canRemove("\(root)/a/missing"))
        chmod("\(root)/a", 0o500)
        #expect(!Trash.canRemove("\(root)/a/tree"))
        chmod("\(root)/a", 0o700)
    }

    @Test func tellsWhatWentWrong() {
        make("a/one")
        chmod("\(root)/b", 0o500)
        defer { chmod("\(root)/b", 0o700) }
        let result = run(.move, ["a/one", "a/missing"], into: "b")
        #expect(result.failures.map(\.reason) == ["You are not allowed to do this here.", "It is no longer there."] && names("a") == ["one"])
    }

    @Test func sizesAndKinds() {
        #expect([0, 1, 999, 1000, 1_500_000, 12_340_000_000, 999_600].map(FileSize.text) == ["0 bytes", "1 byte", "999 bytes", "1 KB", "1.5 MB", "12.34 GB", "1 MB"])
        #expect(FileKinds.shared.description(ofFileNamed: "a.png") == "PNG image" && FileKinds.shared.description(ofFileNamed: "a.qqq") == "QQQ file")
    }

    @Test func orders() {
        for (name, text) in [("b 10", "1"), ("b 2", "333"), ("A", "22")] { make("a/" + name, text) }
        try? fm.createDirectory(atPath: "\(root)/a/z", withIntermediateDirectories: true)
        let files = FolderListing.read("\(root)/a").files
        func order(_ o: FileOrder) -> [String] { o.sorted(files).map(\.name) }
        #expect(order(FileOrder()) == ["A", "b 2", "b 10", "z"] && order(FileOrder(ascending: false)) == ["z", "b 10", "b 2", "A"])
        #expect(order(FileOrder(.size, ascending: false)) == ["b 2", "A", "b 10", "z"] && order(FileOrder(foldersFirst: true)).first == "z")
        #expect(FolderListing.read("\(root)/none").problem == "This folder is no longer there.")
    }
}

@Test func userFolders() {
    let found = UserFolder.read("# comment\nXDG_DOWNLOAD_DIR=\"$HOME/Laden/\"\nXDG_MUSIC_DIR=\"$HOME/\"\nXDG_PICTURES_DIR=\"/data/Fotos\"\n", home: "/home/a")
    #expect(found[.downloads] == "/home/a/Laden" && found[.music] == nil && found[.pictures] == "/data/Fotos" && found[.documents] == "/home/a/Documents")
}

@Test func namesOfSavedPictures() {
    #expect(MD5.text(of: "") == "d41d8cd98f00b204e9800998ecf8427e")
    #expect(MD5.text(of: "12345678901234567890123456789012345678901234567890123456789012345678901234567890") == "57edf4a22be3c955ac49da2e2107b67a")
    // The example in the standard that desktops follow.
    #expect(MD5.text(of: ThumbnailStore.address(of: "/home/jens/photos/me.png")) == "c6ee772d9e49320e97ec29a7eb5b1697")
    #expect(ThumbnailStore.address(of: "/a/ü b#.png") == "file:///a/%C3%BC%20b%23.png")
}

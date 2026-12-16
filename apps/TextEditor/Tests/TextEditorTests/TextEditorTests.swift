import Foundation
import Testing
@testable import TextEditor

@Suite struct FileTests {
    @Test func everyEncodingComesBack() throws {
        for (title, encoding) in TextEncoding.all {
            let text = "Plain text, nothing else.\nLine two\n"
            let data = try #require(encoding.encode(text), "\(title)")
            #expect(encoding.decode(data) == text, "\(title)")
        }
    }
    @Test(arguments: [
        ("CP1252", "Café – naïve “Übergröße” für 5 €, señor.\n"), ("CP1252", "Größe\r\nzweite Zeile\r\n"), ("CP1252", "Füße"), ("CP932", "これは日本語の文章です。漢字とひらがなとカタカナが入っています。\n"), ("EUC-JP", "これは日本語の文章です。漢字とひらがなとカタカナが入っています。\n"),
        ("CP949", "이것은 한국어로 쓴 글입니다. 한글이 잘 보여야 합니다.\n"), ("GB18030", "这是一个用中文写的文件。我们希望它能够正确显示出来。\n"),
        ("CP1251", "Это текст на русском языке. Он должен читаться правильно.\n"), ("KOI8-R", "Это текст на русском языке. Он должен читаться правильно.\n"),
        ("UTF-16LE", "Plain text without a mark"), ("UTF-8", "Ünïcödé 👩‍👩‍👧 中文\n"),
    ])
    func recognizesEncodings(name: String, text: String) throws {
        let data = try #require(TextEncoding(name: name).encode(text))
        #expect(TextEncoding.guess(data).name == name)
        #expect(TextFile(data)?.text == text.replacingOccurrences(of: "\r\n", with: "\n"))
    }
    @Test func marksStay() throws {
        for encoding in TextEncoding.all.map(\.encoding) where encoding.hasMark {
            let data = try #require(encoding.encode("ab\n"))
            let file = try #require(TextFile(data))
            #expect(file.encoding == encoding && file.text == "ab\n" && file.data == data)
        }
    }
    @Test func sayWhatCannotBeWritten() {
        #expect(TextEncoding(name: "CP1252").encode("日本") == nil && TextEncoding(name: "ISO-8859-1").encode("€") == nil)
        #expect(TextEncoding(name: "UTF-8").decode(Data([0x61, 0xFF])) == nil)
    }
    @Test func lineEndingsStay() throws {
        for (text, ending) in [("a\r\nb\r\n", LineEnding.windows), ("a\rb\r", .oldStyle), ("a\nb\n", .unix), ("", .unix), ("none", .unix)] {
            let data = Data(text.utf8), file = try #require(TextFile(data))
            #expect(file.ending == ending && file.data == data && !file.text.contains("\r"))
        }
    }
    @Test func tellsTextFromOtherFiles() {
        #expect(TextFile.looksBinary(Data([0x7F, 0x45, 0x4C, 0x46, 1, 1, 0, 0, 0, 0, 0, 0, 0xFF, 0x90, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36])))
        #expect(!TextFile.looksBinary(Data("text".utf8)) && !TextFile.looksBinary(Data()))
    }
    @Test func savingKeepsWhatBelongsToTheFile() throws {
        let folder = NSTemporaryDirectory() + "larkspur-\(UInt32.random(in: 0 ... .max))"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let file = folder + "/script.sh", link = folder + "/link", other = folder + "/other"
        func info(_ path: String) -> stat { var s = stat(); lstat(path, &s); return s }
        try TextFile.write(Data("one".utf8), to: file)
        chmod(file, 0o751)
        symlink("script.sh", link)
        try TextFile.write(Data("two".utf8), to: link)
        #expect(info(link).st_mode & S_IFMT == S_IFLNK && info(file).st_mode & 0o777 == 0o751)
        #expect(FileManager.default.contents(atPath: file) == Data("two".utf8))
        Glibc.link(file, other)
        try TextFile.write(Data("three".utf8), to: file)
        #expect(FileManager.default.contents(atPath: other) == Data("three".utf8) && info(file).st_nlink == 2)
        chmod(file, 0o444)
        #expect(throws: TextFile.Problem.self) { try TextFile.write(Data("four".utf8), to: file) }
        #expect(FileManager.default.contents(atPath: file) == Data("three".utf8))
        #expect(throws: TextFile.Problem.self) { try TextFile.write(Data(), to: folder + "/missing/file") }
        // Nothing is left behind.
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder).sorted() == ["link", "other", "script.sh"])
    }
}

@Suite struct PatternTests {
    @Test func findsText() {
        let text = "One one ONE stone 👩‍👩‍👧 one."
        #expect(Pattern(text: "one").matches(in: text).count == 5)
        #expect(Pattern(text: "one", matchesCase: true).matches(in: text).count == 3)
        #expect(Pattern(text: "one", wholeWords: true).matches(in: text).count == 4)
        let last = Pattern(text: "one", wholeWords: true).matches(in: text).last!
        #expect(String(decoding: Array(text.utf16)[last], as: UTF16.self) == "one")
        #expect(Pattern(text: "a.c").matches(in: "abc a.c") == [4..<7] && Pattern(text: "").matches(in: "x").isEmpty)
    }
    @Test func replacesByExpression() {
        let pattern = Pattern(text: "(\\w+)@(\\w+)", isExpression: true), text = "me@here you@there"
        let places = pattern.replacements(for: pattern.matches(in: text), in: text, with: "$2\\t$1")
        #expect(places.map(\.text) == ["here\tme", "there\tyou"] && places.map(\.range) == [0..<7, 8..<17])
        #expect(Pattern(text: "a").replacements(for: [0..<1], in: "a", with: "$1\\n").map(\.text) == ["$1\\n"])
        #expect(throws: (any Error).self) { try Pattern(text: "(", isExpression: true).compiled() }
        #expect(Pattern(text: "^b", isExpression: true).matches(in: "a\nb\nb") == [2..<3, 4..<5])
    }
}

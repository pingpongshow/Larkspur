import Foundation
import Testing
@testable import larkspur_shell

@Suite struct FileKindsTests {
    @Test func iconsForFiles() throws {
        let root = NSTemporaryDirectory() + "kinds-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: root) }
        try "# a comment\n50:application/gzip:*.gz\n50:application/x-compressed-tar:*.tar.gz\n50:image/png:*.png\n10:text/x-none:*.png\n50:text/x-makefile:makefile\n".write(toFile: root + "/globs2", atomically: true, encoding: .utf8)
        try "application/x-compressed-tar:package-x-generic\n".write(toFile: root + "/generic-icons", atomically: true, encoding: .utf8)
        let kinds = FileKinds(roots: [root])
        #expect(kinds.kind(ofFileNamed: "Photo.PNG") == "image/png" && kinds.kind(ofFileNamed: "Makefile") == "text/x-makefile")
        #expect(kinds.kind(ofFileNamed: "a.b.tar.gz") == "application/x-compressed-tar" && kinds.kind(ofFileNamed: "notes") == nil)
        #expect(kinds.icons(forFileNamed: "x.tar.gz") == ["application-x-compressed-tar", "package-x-generic", "application-x-generic", "unknown"])
        #expect(kinds.icons(forFileNamed: "x.png") == ["image-png", "image-x-generic", "unknown"] && kinds.icons(forFileNamed: "strange.zzz") == ["unknown"])
        #expect(FileKinds.icons(forFolder: NSHomeDirectory() + "/") == ["user-home", "folder"] && FileKinds.icons(forFolder: "/usr") == ["folder"])
    }
}

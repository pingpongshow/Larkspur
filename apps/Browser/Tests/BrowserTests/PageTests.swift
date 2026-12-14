import Foundation
import Testing
@testable import Browser

@Suite struct PageTests {
    @Test func namesOfFiles() throws {
        let folder = NSTemporaryDirectory() + "/down-\(UUID().uuidString)"; try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(atPath: folder) }
        func name(_ s: String) -> String { Downloads.name(s, in: folder) }
        #expect(name("../../.bashrc") == "bashrc" && name("a\\b\\c.txt") == "c.txt" && name("..") == "Download" && name("") == "Download" && name("a\u{202E}gpj.sh\n") == "agpj.sh")
        FileManager.default.createFile(atPath: folder + "/a.txt", contents: nil); FileManager.default.createFile(atPath: folder + "/b.tar.gz", contents: nil); try FileManager.default.createSymbolicLink(atPath: folder + "/l", withDestinationPath: "/nowhere")
        #expect(name("a.txt") == "a 2.txt" && name("b.tar.gz") == "b 2.tar.gz" && name("l") == "l 2")
        #expect(name(String(repeating: "ü", count: 300) + ".pdf").utf8.count <= 200 && name(String(repeating: "x", count: 300) + ".pdf").hasSuffix(".pdf"))
    }
    @Test func wherePasswordsMayGo() {
        #expect(Passwords.place("https://A.example.com/x") == "a.example.com" && Passwords.place("https://a.org:8443/") == "a.org:8443" && Passwords.place("http://localhost:3000/") == "localhost:3000")
        #expect(Passwords.place("http://a.org/") == nil && Passwords.place("file:///x") == nil && Passwords.place("data:text/html,x") == nil)
    }
    @Test func strongPasswords() {
        let all = (0..<200).map { _ in Passwords.strong() }
        #expect(Set(all).count == 200 && all.allSatisfy { $0.count == 20 && $0.contains(where: \.isNumber) && $0.contains(where: \.isUppercase) && $0.filter { $0 == "-" }.count == 2 })
    }
    @Test func wordsInScripts() { #expect(Passwords.fill("a\"b\\", "x</script>\u{2028}\n") == #"window.larkspurFill("a\"b\\", "x<\/script>\u2028\n", false)"#) }
    @Test func rulesAreRight() throws {
        let all = try #require(JSONSerialization.jsonObject(with: Data(Privacy.rules().utf8)) as? [[String: Any]])
        #expect(all.count == Privacy.followers.count && Set(Privacy.followers).count == all.count)
        let filter = try NSRegularExpression(pattern: (JSONSerialization.jsonObject(with: Data(Privacy.rules(["a.com", "b.com/x"]).utf8)) as! [[String: [String: Any]]])[0]["trigger"]!["url-filter"] as! String)
        func blocks(_ s: String) -> Bool { filter.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil }
        #expect(blocks("https://a.com/") && blocks("http://x.y.a.com:80/p") && !blocks("https://aXcom/") && !blocks("https://ba.com/") && !blocks("https://z.org/a.com/"))
    }
    @Test func readerKeepsOthersOut() {
        let page = Reader.html(.init(title: "<script>x</script>", author: "A & B", language: "en\"><script>", text: "<p>t</p>", isRightToLeft: false), .init(theme: "x", font: "y; } body { color: red", size: 900), from: "https://a.org/")
        #expect(!page.contains("<script>") && page.contains("A &amp; B · a.org") && page.contains("40px") && page.contains("\"Inter\""))
    }
}

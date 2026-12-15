import Foundation
import Testing
@_spi(Shell) import LarkspurKit
@testable import Browser

@Suite struct ExtensionTests {
    private func folder(_ files: [String: String]) throws -> String {
        let path = NSTemporaryDirectory() + "/ext-test-" + UUID().uuidString
        for (name, text) in files {
            let full = path + "/" + name
            try FileManager.default.createDirectory(atPath: (full as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try text.write(toFile: full, atomically: true, encoding: .utf8)
        }
        return path
    }

    @Test func readsAManifestWithCommentsAndWords() throws {
        let path = try folder([
            "manifest.json": """
            // Chrome lets one write this.
            { "manifest_version": 3, "name": "__MSG_name__", "version": "2.0", "default_locale": "en", /* and this */ "description": "A // not a comment",
              "permissions": ["storage", "https://old.example/*", "webRequest"], "host_permissions": ["*://*.example.com/*"],
              "content_scripts": [{"matches": ["https://*/*"], "js": ["a.js"], "run_at": "document_start", "world": "MAIN"}, {"matches": ["not a pattern"], "js": ["b.js"]}],
              "background": {"service_worker": "sw.js", "type": "module"}, "action": {"default_popup": "p.html"}, "icons": {"16": "s.png", "128": "l.png"},
              "web_accessible_resources": [{"resources": ["img/*"], "matches": ["https://site.org/*"]}],
              "declarative_net_request": {"rule_resources": [{"id": "a", "path": "r.json", "enabled": true}]} }
            """,
            "_locales/en/messages.json": #"{"Name": {"message": "Tidy $$ Tabs"}}"#,
        ])
        defer { try? FileManager.default.removeItem(atPath: path) }
        let ext = try Extension(folder: path)
        #expect(ext.name == "Tidy $ Tabs" && ext.versionName == "2.0" && ext.summary == "A // not a comment")
        #expect(ext.permissions == ["storage", "webRequest"] && ext.hosts == ["https://old.example/*", "*://*.example.com/*"])
        #expect(ext.scripts.count == 1 && ext.scripts[0].atStart && ext.scripts[0].isMain)
        #expect(ext.background?.isWorker == true && ext.background?.isModule == true && ext.action?.popup == "p.html" && ext.action?.icons[128] == "l.png")
        #expect(ext.missing == ["webRequest"] && ext.mayBlock == false && ext.rules.first?.id == "a")
        #expect(ext.id.count == 32 && ext.id.allSatisfy { ("a"..."p").contains($0) })
        #expect(ext.reaches("https://www.example.com/x") && !ext.reaches("https://example.org/"))
        #expect(ext.isAccessible("/img/a.png", from: "https://site.org/page") && !ext.isAccessible("/img/a.png", from: "https://other.org/") && !ext.isAccessible("/secret.js", from: "https://site.org/"))
        #expect(Extension.icon(ext.icons, 32) == "l.png" && Extension.icon(ext.icons, 16) == "s.png")
    }
    @Test func refusesWhatItCantRead() throws {
        let none = try folder(["x.txt": ""]), old = try folder(["manifest.json": #"{"manifest_version": 1, "name": "x", "version": "1"}"#])
        #expect(throws: Extension.Problem.noManifest) { try Extension(folder: none) }
        #expect(throws: Extension.Problem.unsupported("Manifest version 1 is not known.")) { try Extension(folder: old) }
    }
    @Test func keepsItsFilesInItsFolder() throws {
        let path = try folder(["manifest.json": #"{"manifest_version": 2, "name": "x", "version": "1"}"#, "a b.js": "1"])
        let ext = try Extension(folder: path)
        #expect(ext.file("/a%20b.js") != nil && ext.file("/../../etc/passwd") == nil && ext.file("/%2e%2e/x") == nil && ext.file("/") == nil)
    }
    @Test func matchesPatterns() {
        #expect(MatchPattern("<all_urls>")?.matches("http://a.b/c") == true && MatchPattern("<all_urls>")?.isEverywhere == true)
        let p = MatchPattern("*://*.example.com/foo*")!
        #expect(p.matches("https://example.com/foo") && p.matches("http://a.example.com/foobar?x=1") && !p.matches("https://example.com/bar") && !p.matches("ftp://example.com/foo") && !p.matches("https://badexample.com/foo"))
        #expect(MatchPattern("https://localhost:8000/*")?.matches("https://localhost:9/x") == true)
        for bad in ["https://*foo.com/*", "chrome://x/*", "https://site.org", "nothing"] { #expect(MatchPattern(bad) == nil, "\(bad)") }
        #expect(MatchPattern("*://*/*")?.forWebKit == ["http://*/*", "https://*/*"])
        #expect(Glob.matches("a*c?e", "abbbcde") && !Glob.matches("a*c", "ab") && Glob.matches("*", ""))
    }
    @Test func turnsRulesIntoThoseOfWebKit() throws {
        #expect(ExtensionRules.urlFilter("||ads.example.com^") == #"^[a-z][a-z0-9+.-]*://([^/:]*\.)?ads\.example\.com([^a-zA-Z0-9_.%-].*)?$"#)
        #expect(ExtensionRules.urlFilter("|https://x.org/a*b|") == #"^https://x\.org/a.*b$"#)
        #expect(ExtensionRules.isSupported("^https?://[a-z]+\\.com") && !ExtensionRules.isSupported("a|b") && !ExtensionRules.isSupported("\\d{3}") && !ExtensionRules.isSupported("(?=x)"))
        let rules: [[String: Any]] = [
            ["id": 2, "priority": 1, "action": ["type": "allow"], "condition": ["urlFilter": "good"]],
            ["id": 1, "priority": 1, "action": ["type": "block"], "condition": ["urlFilter": "ads", "resourceTypes": ["script", "main_frame"], "domainType": "thirdParty", "initiatorDomains": ["news.org"]]],
            ["id": 3, "priority": 5, "action": ["type": "redirect", "redirect": ["extensionPath": "/empty.js"]], "condition": ["urlFilter": "track.js"]],
            ["id": 4, "action": ["type": "block"], "condition": ["regexFilter": "a|b"]],
        ]
        let converted = ExtensionRules.convert(rules, base: "larkspur-extension://abc/")
        #expect(converted.skipped == 1)
        let list = try #require(try JSONSerialization.jsonObject(with: Data(converted.json.utf8)) as? [[String: Any]])
        let actions = list.map { ($0["action"] as? [String: Any])?["type"] as? String ?? "" }
        // At the same priority what blocks comes before what allows, and the most important comes last.
        // Each has a rule for what pages load and one for frames.
        #expect(actions == ["block", "block", "ignore-previous-rules", "ignore-previous-rules", "redirect", "redirect"], "\(actions)")
        let page = try #require(list[1]["trigger"] as? [String: Any])
        #expect(page["resource-type"] as? [String] == ["document"] && page["load-context"] as? [String] == ["top-frame"] && page["load-type"] as? [String] == ["third-party"] && page["if-domain"] as? [String] == ["*news.org"])
        #expect((list[4]["action"] as? [String: Any])?["redirect"] as? [String: String] == ["url": "larkspur-extension://abc/empty.js"])
        // Without kinds, everything but the page itself.
        let all = ExtensionRules.resourceTypes(nil, except: ["image"])
        #expect(!all.plain.contains("image") && all.plain.contains("script") && all.document == .some("child-frame"))
    }
    @Test func findsTheZipInFilesOfChrome() throws {
        let zip = Data([0x50, 0x4B, 3, 4, 9, 9])
        #expect(try ExtensionPackage.zipPart(of: zip) == zip)
        let three = Data("Cr24".utf8) + Data([3, 0, 0, 0, 2, 0, 0, 0, 7, 7]) + zip
        #expect(try ExtensionPackage.zipPart(of: three) == zip)
        let two = Data("Cr24".utf8) + Data([2, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 8, 8]) + zip
        #expect(try ExtensionPackage.zipPart(of: two) == zip)
        #expect(throws: ExtensionPackage.Problem.self) { try ExtensionPackage.zipPart(of: Data("Cr24".utf8) + Data([3, 0, 0, 0, 200, 0, 0, 0])) }
        #expect(throws: ExtensionPackage.Problem.self) { try ExtensionPackage.zipPart(of: Data("hello".utf8)) }
    }
    @Test func keepsWhatFitsAndTellsWhatChanged() {
        let s = ExtensionStorage(path: nil, quota: 40, perItem: 20)
        #expect(s.change(set: [("a", "1"), ("b", "\"x\"")]) == #"{"a":{"newValue":1},"b":{"newValue":"x"}}"#)
        #expect(s.change(set: [("a", "2")], remove: ["b"]) == #"{"a":{"oldValue":1,"newValue":2},"b":{"oldValue":"x"}}"#)
        #expect(s.change(set: [("a", "2")]) == "{}")
        #expect(s.change(set: [("big", String(repeating: "9", count: 30))]) == nil && s.values == ["a": "2"])
        #expect(Extensions.color("#36c") == Color(0.2, 0.4, 0.8) && Extensions.color([255, 0, 0, 255]) == Color(1, 0, 0, 1) && Extensions.color("nope") == nil)
    }
}

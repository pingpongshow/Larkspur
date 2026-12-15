import Foundation
import LarkspurKit
import LarkspurSystem
import LarkspurWeb

/// An extension as its manifest describes it: what it runs in pages, in the background and
/// behind its button, and what it may do. Manifests of version 2 and 3 are read, as made for
/// Chrome or Firefox.
struct Extension {
    struct Script {
        var matches: [String], excludes: [String], includeGlobs: [String], excludeGlobs: [String]
        var js: [String], css: [String]
        var atStart, allFrames: Bool
        /// In the page's own world, without the extension's API.
        var isMain: Bool
    }
    // Apart, as Swift 6.4.3 makes a wrong initializer for several in one statement.
    struct Action {
        var popup: String?
        var title: String?
        var icons: [Int: String]
    }
    struct Accessible { var resources: [String], matches: [String] }
    struct Rules { var id: String, path: String, isEnabled: Bool }

    let id: String, folder: String
    let version: Int
    let name, shortName, versionName, summary: String
    let icons: [Int: String]
    let permissions: Set<String>
    /// Patterns of the sites it may read and change.
    let hosts: [String]
    let scripts: [Script]
    let background: (scripts: [String], page: String?, isWorker: Bool, isModule: Bool)?
    let action: Action?
    let options: String?
    let accessible: [Accessible]
    let rules: [Rules]
    let policy: String?
    let defaultLocale: String?
    /// What its words are in the language that is used, by their lowercased names.
    let messages: [String: Message]
    struct Message: Codable { var message: String, placeholders: [String: Placeholder]? }
    struct Placeholder: Codable { var content: String? }
    /// The manifest itself, for runtime.getManifest.
    let manifest: String

    enum Problem: Error, Equatable { case noManifest, unreadable(String), unsupported(String) }

    var url: String { "\(Self.scheme)://\(id)/" }
    static let scheme = "larkspur-extension"

    init(folder: String, id given: String? = nil) throws {
        guard let data = FileManager.default.contents(atPath: folder + "/manifest.json") else { throw Problem.noManifest }
        guard let object = try? JSONSerialization.jsonObject(with: Self.withoutComments(data)), let m = object as? [String: Any] else { throw Problem.unreadable(tr("Its manifest is not valid JSON.")) }
        version = m["manifest_version"] as? Int ?? 0
        guard version == 2 || version == 3 else { throw Problem.unsupported(tr("Manifest version \(m["manifest_version"].map { "\($0)" } ?? "none") is not known.")) }
        guard let rawName = m["name"] as? String, !rawName.isEmpty, let rawVersion = m["version"] as? String else { throw Problem.unreadable(tr("Its manifest has no name or version.")) }
        self.folder = folder
        defaultLocale = m["default_locale"] as? String
        messages = Self.messages(folder, defaultLocale)
        let words = messages
        func local(_ text: String?) -> String? { text.map { Self.localize($0, words) } }
        name = local(rawName)!
        shortName = local(m["short_name"] as? String) ?? name
        versionName = m["version_name"] as? String ?? rawVersion
        summary = local(m["description"] as? String) ?? ""
        let allIcons = Self.iconList(m["icons"])
        icons = allIcons
        let gecko = ((m["browser_specific_settings"] ?? m["applications"]) as? [String: Any])?["gecko"] as? [String: Any]
        id = given ?? Self.id(key: m["key"] as? String, gecko: gecko?["id"] as? String, name: rawName)

        var permissions = Set<String>(), hosts: [String] = []
        for one in (m["permissions"] as? [Any] ?? []).compactMap({ $0 as? String }) {
            if MatchPattern(one) != nil { hosts.append(one) } else { permissions.insert(one) }
        }
        // Version 3 keeps sites apart from the rest. What is optional is not given at first.
        hosts += (m["host_permissions"] as? [Any] ?? []).compactMap { $0 as? String }.filter { MatchPattern($0) != nil }
        self.permissions = permissions
        self.hosts = hosts

        scripts = (m["content_scripts"] as? [[String: Any]] ?? []).compactMap { s in
            func list(_ key: String) -> [String] { (s[key] as? [Any] ?? []).compactMap { $0 as? String } }
            let matches = list("matches").filter { MatchPattern($0) != nil }
            guard !matches.isEmpty, !list("js").isEmpty || !list("css").isEmpty else { return nil }
            return Script(matches: matches, excludes: list("exclude_matches").filter { MatchPattern($0) != nil }, includeGlobs: list("include_globs"), excludeGlobs: list("exclude_globs"),
                          js: list("js"), css: list("css"), atStart: s["run_at"] as? String == "document_start", allFrames: s["all_frames"] as? Bool ?? false,
                          isMain: (s["world"] as? String)?.uppercased() == "MAIN")
        }
        if let b = m["background"] as? [String: Any] {
            let worker = b["service_worker"] as? String, page = b["page"] as? String
            let scripts = (b["scripts"] as? [Any] ?? []).compactMap { $0 as? String }
            // Firefox takes scripts where Chrome takes a worker, and some give both.
            if !scripts.isEmpty || page != nil {
                background = (scripts, scripts.isEmpty ? page : nil, false, b["type"] as? String == "module")
            } else if let worker {
                background = ([worker], nil, true, b["type"] as? String == "module")
            } else { background = nil }
        } else { background = nil }
        let a = (m["action"] ?? m["browser_action"] ?? m["page_action"]) as? [String: Any]
        if let a {
            let own = Self.iconList(a["default_icon"]), popup = a["default_popup"] as? String
            action = Action(popup: popup?.isEmpty == false ? popup : nil, title: local(a["default_title"] as? String), icons: own.isEmpty ? allIcons : own)
        } else { action = nil }
        options = ((m["options_ui"] as? [String: Any])?["page"] as? String) ?? m["options_page"] as? String
        accessible = (m["web_accessible_resources"] as? [Any] ?? []).compactMap { one in
            if let path = one as? String { return Accessible(resources: [path], matches: ["<all_urls>"]) }
            guard let o = one as? [String: Any] else { return nil }
            return Accessible(resources: (o["resources"] as? [Any] ?? []).compactMap { $0 as? String }, matches: (o["matches"] as? [Any] ?? []).compactMap { $0 as? String })
        }
        rules = ((m["declarative_net_request"] as? [String: Any])?["rule_resources"] as? [[String: Any]] ?? []).compactMap { r in
            guard let id = r["id"] as? String, let path = r["path"] as? String else { return nil }
            return Rules(id: id, path: path, isEnabled: r["enabled"] as? Bool ?? false)
        }
        let csp = m["content_security_policy"]
        policy = (csp as? [String: Any])?["extension_pages"] as? String ?? csp as? String
        manifest = String(decoding: data, as: UTF8.self)
    }

    // MARK: What it may do

    var mayBlock: Bool { permissions.contains("declarativeNetRequest") || permissions.contains("declarativeNetRequestWithHostAccess") }
    /// Where it may read and change pages, without being asked each time.
    func reaches(_ address: String) -> Bool { hosts.contains { MatchPattern($0)?.matches(address) == true } }
    /// Where its scripts go by themselves.
    func injects(_ address: String) -> Bool {
        scripts.contains { s in s.matches.contains { MatchPattern($0)?.matches(address) == true } && !s.excludes.contains { MatchPattern($0)?.matches(address) == true } }
    }
    static let supported: Set<String> = ["storage", "unlimitedStorage", "tabs", "activeTab", "scripting", "alarms", "notifications", "contextMenus", "menus",
                                         "declarativeNetRequest", "declarativeNetRequestWithHostAccess", "declarativeNetRequestFeedback", "background", "clipboardWrite", "idle"]
    /// What it asks for that is not here, so that it may not work as it should.
    var missing: [String] { permissions.subtracting(Self.supported).sorted() }

    /// What it may do, in words, for asking whether it may.
    var abilities: [String] {
        var all: [String] = []
        let patterns = hosts + scripts.flatMap(\.matches)
        if patterns.contains(where: { MatchPattern($0)?.isEverywhere == true }) {
            all.append(tr("Read and change what you see and enter on all websites"))
        } else {
            let sites = Array(Set(patterns.compactMap { MatchPattern($0)?.site })).sorted()
            if sites.count == 1 { all.append(tr("Read and change what you see and enter on \(sites[0])")) }
            else if sites.count > 1 {
                let (some, more) = (sites.prefix(3).joined(separator: ", "), sites.count - 3)
                all.append(more > 0 ? tr("Read and change what you see and enter on \(some) and \(more) other sites", one: "Read and change what you see and enter on \(some) and \(more) other site", count: more)
                    : tr("Read and change what you see and enter on \(some)"))
            }
        }
        if permissions.contains("tabs") { all.append(tr("See the addresses and titles of your tabs")) }
        if mayBlock { all.append(tr("Block or change what pages load")) }
        if permissions.contains("notifications") { all.append(tr("Show notifications")) }
        if permissions.contains("activeTab") && hosts.isEmpty { all.append(tr("Read and change a page when you use it there")) }
        return all
    }

    // MARK: Its files

    /// The file of an address of its own, if there is one: never anything outside of its folder.
    func file(_ path: String) -> String? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true).map { $0.removingPercentEncoding ?? String($0) }
        guard !parts.isEmpty, !parts.contains(where: { $0 == ".." || $0 == "." || $0.contains("\0") }) else { return nil }
        let full = folder + "/" + parts.joined(separator: "/")
        var info = stat()
        guard lstat(full, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        return full
    }
    /// Whether a page of `address` may use this file of it.
    func isAccessible(_ path: String, from address: String) -> Bool {
        let path = path.hasPrefix("/") ? String(path.dropFirst()) : path
        return accessible.contains { a in
            a.resources.contains { Glob.matches($0.hasPrefix("/") ? String($0.dropFirst()) : $0, path) } && a.matches.contains { MatchPattern($0)?.matches(address) == true }
        }
    }
    /// The best of its pictures for `size` pixels.
    static func icon(_ icons: [Int: String], _ size: Int) -> String? {
        icons.keys.sorted().first { $0 >= size }.flatMap { icons[$0] } ?? icons.keys.max().flatMap { icons[$0] }
    }
    func iconFile(_ size: Int, of icons: [Int: String]? = nil) -> String? { Self.icon(icons ?? self.icons, size).flatMap(file) }

    // MARK: Reading

    /// Chrome allows comments in a manifest, which JSON does not.
    static func withoutComments(_ data: Data) -> Data {
        var out = [UInt8](), bytes = [UInt8](data), i = 0, inString = false
        out.reserveCapacity(bytes.count)
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes.removeFirst(3) }
        while i < bytes.count {
            let c = bytes[i]
            if inString {
                out.append(c)
                if c == UInt8(ascii: "\\"), i + 1 < bytes.count { out.append(bytes[i + 1]); i += 2; continue }
                if c == UInt8(ascii: "\"") { inString = false }
            } else if c == UInt8(ascii: "\"") { inString = true; out.append(c) }
            else if c == UInt8(ascii: "/"), i + 1 < bytes.count, bytes[i + 1] == UInt8(ascii: "/") {
                while i < bytes.count, bytes[i] != UInt8(ascii: "\n") { i += 1 }
                continue
            } else if c == UInt8(ascii: "/"), i + 1 < bytes.count, bytes[i + 1] == UInt8(ascii: "*") {
                i += 2
                while i + 1 < bytes.count, !(bytes[i] == UInt8(ascii: "*") && bytes[i + 1] == UInt8(ascii: "/")) { i += 1 }
                i += 2
                continue
            } else { out.append(c) }
            i += 1
        }
        return Data(out)
    }
    private static func iconList(_ value: Any?) -> [Int: String] {
        if let one = value as? String { return [128: one] }
        var all: [Int: String] = [:]
        for (size, path) in value as? [String: Any] ?? [:] { if let n = Int(size), let path = path as? String { all[n] = path } }
        return all
    }
    /// Chrome's way: from the key it is signed with, else from what Firefox calls it, else from its name, as 32 letters a to p.
    static func id(key: String?, gecko: String?, name: String) -> String {
        let source: Data
        if let key, let der = Data(base64Encoded: key.filter { !$0.isWhitespace }) { source = der }
        else { source = Data(("larkspur:" + (gecko ?? name)).utf8) }
        return String(sha256(source).prefix(32).map { c in Character(UnicodeScalar(UInt8(ascii: "a") + UInt8(Int(String(c), radix: 16)!))) })
    }
    /// The languages to look in, best first.
    static var languages: [String] {
        let raw = ProcessInfo.processInfo.environment["LANGUAGE"].flatMap { $0.isEmpty ? nil : $0 }?.split(separator: ":").map(String.init)
            ?? [ProcessInfo.processInfo.environment["LC_ALL"] ?? ProcessInfo.processInfo.environment["LANG"] ?? "en_US"]
        var all: [String] = []
        for one in raw {
            let name = String(one.split(separator: ".").first ?? "en")
            if name == "C" || name == "POSIX" { continue }
            all.append(name)
            if let short = name.split(separator: "_").first.map(String.init), short != name { all.append(short) }
        }
        return all.isEmpty ? ["en"] : all
    }
    static var language: String { (languages.first ?? "en").replacingOccurrences(of: "_", with: "-") }
    private static func messages(_ folder: String, _ fallback: String?) -> [String: Message] {
        guard let fallback else { return [:] }
        var all: [String: Message] = [:]
        // The fallback first, so that the language that is used wins.
        for language in ([fallback] + languages.reversed()) {
            guard let data = FileManager.default.contents(atPath: "\(folder)/_locales/\(language)/messages.json"),
                  let found = try? JSONDecoder().decode([String: Message].self, from: withoutComments(data)) else { continue }
            for (k, v) in found { all[k.lowercased()] = v }
        }
        return all
    }
    /// `__MSG_name__` in what the manifest says.
    static func localize(_ text: String, _ messages: [String: Message]) -> String {
        guard text.contains("__MSG_") else { return text }
        var out = "", rest = Substring(text)
        while let start = rest.range(of: "__MSG_") {
            out += rest[..<start.lowerBound]
            let after = rest[start.upperBound...]
            guard let end = after.range(of: "__") else { out += rest[start.lowerBound...]; return out }
            let key = after[..<end.lowerBound].lowercased()
            out += messages[key]?.message.replacingOccurrences(of: "$$", with: "$") ?? ""
            rest = after[end.upperBound...]
        }
        return out + rest
    }
}

/// Where an extension may go: `<all_urls>`, or a scheme, host and path such as `*://*.example.com/*`.
struct MatchPattern: Equatable {
    let schemes: [String], host: String, path: String
    let isEverywhere: Bool

    init?(_ text: String) {
        if text == "<all_urls>" { (schemes, host, path, isEverywhere) = (["http", "https", "file", "ws", "wss"], "*", "/*", true); return }
        guard let sep = text.range(of: "://") else { return nil }
        let scheme = String(text[..<sep.lowerBound]), rest = text[sep.upperBound...]
        let known = ["http", "https", "file", "ws", "wss", "ftp", "data", "urn"]
        guard scheme == "*" || known.contains(scheme) else { return nil }
        schemes = scheme == "*" ? ["http", "https", "ws", "wss"] : [scheme]
        let slash = rest.firstIndex(of: "/")
        if scheme == "file" {
            host = ""
            path = slash.map { String(rest[$0...]) } ?? "/*"
        } else {
            guard let slash else { return nil }
            var h = String(rest[..<slash])
            // A port is matched as any.
            if let colon = h.lastIndex(of: ":"), !h.hasSuffix("]") { h = String(h[..<colon]) }
            guard !h.isEmpty, h == "*" || !h.dropFirst(h.hasPrefix("*.") ? 2 : 0).contains("*") else { return nil }
            host = h.lowercased()
            path = String(rest[slash...])
        }
        isEverywhere = host == "*" && path == "/*" && schemes.contains("https")
    }
    /// The site it names, for telling.
    var site: String? { host == "*" || host.isEmpty ? nil : host.hasPrefix("*.") ? String(host.dropFirst(2)) : host }

    func matches(_ address: String) -> Bool {
        guard let c = URLComponents(string: address), let scheme = c.scheme?.lowercased(), schemes.contains(scheme) else { return false }
        if scheme != "file" {
            let h = (c.host ?? "").lowercased()
            if host != "*" {
                if host.hasPrefix("*.") {
                    let base = String(host.dropFirst(2))
                    guard h == base || h.hasSuffix("." + base) else { return false }
                } else if h != host { return false }
            }
        }
        let p = (c.percentEncodedPath.isEmpty ? "/" : c.percentEncodedPath) + (c.percentEncodedQuery.map { "?" + $0 } ?? "")
        return Glob.matches(path, p)
    }
    /// For WebKit, which knows `*` as a scheme only in newer versions.
    var forWebKit: [String] {
        if isEverywhere { return ["http://*/*", "https://*/*"] }
        let h = host.isEmpty ? "" : host
        return schemes.filter { $0 != "ws" && $0 != "wss" }.map { "\($0)://\(h)\(path)" }
    }
}

/// `*` for anything and `?` for one character, as in the globs of a manifest.
enum Glob {
    static func matches(_ glob: String, _ text: String) -> Bool {
        let g = Array(glob.unicodeScalars), t = Array(text.unicodeScalars)
        var gi = 0, ti = 0, star = -1, mark = 0
        while ti < t.count {
            if gi < g.count, g[gi] == "?" || g[gi] == t[ti], g[gi] != "*" { gi += 1; ti += 1 }
            else if gi < g.count, g[gi] == "*" { star = gi; mark = ti; gi += 1 }
            else if star >= 0 { gi = star + 1; mark += 1; ti = mark }
            else { return false }
        }
        while gi < g.count, g[gi] == "*" { gi += 1 }
        return gi == g.count
    }
}

/// Unpacks what an extension comes in: a folder, a zip file, or a signed file of Chrome (.crx) or Firefox (.xpi).
enum ExtensionPackage {
    enum Problem: Error, Equatable { case unreadable(String) }

    /// Into a new folder below `into`, which is returned with the folder the manifest is in.
    static func unpack(_ path: String, into: String) throws -> (folder: String, root: String) {
        let fm = FileManager.default
        try fm.createDirectory(atPath: into, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let staging = into + "/new-" + UUID().uuidString
        do {
            var isFolder: ObjCBool = false
            guard fm.fileExists(atPath: path, isDirectory: &isFolder) else { throw Problem.unreadable(tr("The file is not there.")) }
            if isFolder.boolValue {
                try copyFolder(path, to: staging)
            } else {
                guard let data = fm.contents(atPath: path) else { throw Problem.unreadable(tr("The file can’t be read.")) }
                let zip = try zipPart(of: data)
                try fm.createDirectory(atPath: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
                let archive = staging + ".zip"
                guard fm.createFile(atPath: archive, contents: zip, attributes: [.posixPermissions: 0o600]) else { throw Problem.unreadable(tr("There is no room for it.")) }
                defer { try? fm.removeItem(atPath: archive) }
                try extract(archive, to: staging)
            }
            try removeLinks(staging)
            // Some put everything into one folder.
            var root = staging
            if !fm.fileExists(atPath: root + "/manifest.json"), let inner = try? fm.contentsOfDirectory(atPath: root).filter({ !$0.hasPrefix(".") && !$0.hasPrefix("__MACOSX") }),
               inner.count == 1, fm.fileExists(atPath: root + "/" + inner[0] + "/manifest.json") { root += "/" + inner[0] }
            guard fm.fileExists(atPath: root + "/manifest.json") else { throw Extension.Problem.noManifest }
            return (staging, root)
        } catch {
            try? fm.removeItem(atPath: staging)
            throw error
        }
    }
    /// A zip file as it is, or what follows the header of a signed file of Chrome.
    static func zipPart(of data: Data) throws -> Data {
        let bytes = [UInt8](data.prefix(16))
        func word(_ at: Int) -> Int { Int(bytes[at]) | Int(bytes[at + 1]) << 8 | Int(bytes[at + 2]) << 16 | Int(bytes[at + 3]) << 24 }
        if bytes.count >= 4, bytes[0] == 0x50, bytes[1] == 0x4B { return data }
        guard bytes.count >= 12, bytes.starts(with: Array("Cr24".utf8)) else { throw Problem.unreadable(tr("It is not an extension.")) }
        let start: Int
        switch word(4) {
        case 2: guard bytes.count >= 16 else { throw Problem.unreadable(tr("It is damaged.")) }; start = 16 + word(8) + word(12)
        case 3: start = 12 + word(8)
        default: throw Problem.unreadable(tr("This kind of extension file is not known."))
        }
        guard start < data.count else { throw Problem.unreadable(tr("It is damaged.")) }
        return data.subdata(in: data.startIndex + start ..< data.endIndex)
    }
    private static func extract(_ archive: String, to folder: String) throws {
        guard let bsdtar = Launcher.find("bsdtar") else { throw Problem.unreadable(tr("“bsdtar” is not installed.")) }
        let process = Process(), errors = Pipe()
        process.executableURL = URL(fileURLWithPath: bsdtar)
        // Never outside of the folder, nor with the owners and modes of the file.
        process.arguments = ["-x", "--no-same-owner", "--no-same-permissions", "-f", archive, "-C", folder]
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        let said = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Problem.unreadable(tr("It can’t be unpacked: \(String(decoding: said, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))")) }
    }
    private static func copyFolder(_ from: String, to: String) throws {
        let fm = FileManager.default
        try fm.createDirectory(atPath: to, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        for name in try fm.contentsOfDirectory(atPath: from) where name != ".git" {
            var info = stat()
            guard lstat(from + "/" + name, &info) == 0 else { continue }
            switch info.st_mode & S_IFMT {
            case S_IFDIR: try copyFolder(from + "/" + name, to: to + "/" + name)
            case S_IFREG: try fm.copyItem(atPath: from + "/" + name, toPath: to + "/" + name)
            default: continue
            }
        }
    }
    /// Links could point anywhere, and are not needed.
    private static func removeLinks(_ folder: String) throws {
        let fm = FileManager.default
        for name in try fm.contentsOfDirectory(atPath: folder) {
            let path = folder + "/" + name
            var info = stat()
            guard lstat(path, &info) == 0 else { continue }
            switch info.st_mode & S_IFMT {
            case S_IFDIR: chmod(path, 0o700); try removeLinks(path)
            case S_IFREG: chmod(path, 0o600)
            default: try fm.removeItem(atPath: path)
            }
        }
    }
}

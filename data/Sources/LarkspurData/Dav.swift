import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

public struct WebRequest: Sendable {
    public var method: String, url: String, headers: [(String, String)] = [], body = ""
}
public struct WebAnswer: Sendable {
    public var status: Int, headers: [String: String], body: Data
    /// Where it came from in the end.
    public var url: String
}
/// What went wrong, in words for the user.
public struct SyncProblem: Error, Equatable, Sendable {
    public enum Kind: Sendable { case offline, password, server, unsafe, other }
    public var kind: Kind, message: String
    public init(_ kind: Kind, _ message: String) { (self.kind, self.message) = (kind, message) }
}
public protocol Transport { func send(_ request: WebRequest) throws -> WebAnswer }

/// Talks to a server through curl, which runs on its own for each question. The
/// password goes through a pipe, so that no other user can see it.
public final class CurlTransport: Transport {
    private let user: String, password: String
    private var isDigest = false
    public init(user: String, password: String) { (self.user, self.password) = (user, password) }

    private static func quoted(_ text: String) -> String {
        var out = "\""
        for c in text.unicodeScalars { switch c { case "\\": out += "\\\\"; case "\"": out += "\\\""; case "\n": out += "\\n"; case "\r": out += "\\r"; case "\t": out += "\\t"; case "\0": break; default: out.unicodeScalars.append(c) } }
        return out + "\""
    }
    public func send(_ request: WebRequest) throws -> WebAnswer {
        let answer = try run(request)
        // Some servers want the password only in this form.
        if answer.status == 401, !isDigest, answer.headers["www-authenticate"]?.lowercased().contains("digest") == true, !user.isEmpty { isDigest = true; return try run(request) }
        return answer
    }
    private func run(_ request: WebRequest) throws -> WebAnswer {
        guard let program = ["/usr/bin/curl", "/bin/curl"].first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { throw SyncProblem(.other, "The program “curl” is missing.") }
        var config = ["url = " + Self.quoted(request.url), "request = " + Self.quoted(request.method)]
        if !user.isEmpty { config.append("user = " + Self.quoted(user + ":" + password)) }
        config += request.headers.map { "header = " + Self.quoted("\($0.0): \($0.1)") }
        if !request.body.isEmpty { config.append("data-raw = " + Self.quoted(request.body)) }
        let process = Process(), input = Pipe(), output = Pipe(), errors = Pipe()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = ["-q", "-sS", "-i", "-K", "-", "--proto", "=https,http", "--proto-redir", "=https", "--location", "--max-redirs", "5", "--connect-timeout", "20", "--max-time", "120", "--max-filesize", "100000000", "--compressed", "-A", "Larkspur", "-H", "Expect:", isDigest ? "--digest" : "--basic"]
        (process.standardInput, process.standardOutput, process.standardError) = (input, output, errors)
        do { try process.run() } catch { throw SyncProblem(.other, "The program “curl” can’t be started.") }
        // Both sides may have much to say, so neither waits for the other.
        let text = Data(config.joined(separator: "\n").utf8)
        DispatchQueue.global().async { try? input.fileHandleForWriting.write(contentsOf: text); try? input.fileHandleForWriting.close() }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let host = URL(string: request.url)?.host ?? "the server"
        switch process.terminationStatus {
        case 0: break
        case 6: throw SyncProblem(.offline, "“\(host)” can’t be found.")
        case 5, 7, 28, 52, 55, 56: throw SyncProblem(.offline, "“\(host)” does not answer.")
        case 35, 51, 58, 60, 77, 83: throw SyncProblem(.unsafe, "The connection to “\(host)” is not safe: its certificate is not valid.")
        default: throw SyncProblem(.other, "“\(host)” can’t be reached.")
        }
        guard let answer = Self.parse(data, url: request.url) else { throw SyncProblem(.server, "“\(host)” gave an answer that makes no sense.") }
        return answer
    }
    /// The last of the answers: before it there may be some that led elsewhere.
    static func parse(_ data: Data, url: String) -> WebAnswer? {
        var rest = data[...], out: WebAnswer?, url = url
        while rest.starts(with: Data("HTTP/".utf8)) {
            guard let end = rest.range(of: Data("\r\n\r\n".utf8)) else { return nil }
            let lines = String(decoding: rest[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n"), words = lines[0].split(separator: " ")
            guard words.count > 1, let status = Int(words[1]) else { return nil }
            var headers: [String: String] = [:]
            for line in lines.dropFirst() {
                let pair = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                if pair.count == 2 { headers[pair[0].lowercased()] = (headers[pair[0].lowercased()].map { $0 + ", " } ?? "") + pair[1] }
            }
            rest = rest[end.upperBound...]
            out = WebAnswer(status: status, headers: headers, body: Data(rest), url: url)
            if (300..<400).contains(status), let place = headers["location"] { url = Dav.join(url, place) }
            else if status >= 200, status != 401 { break }
        }
        return out
    }
}

/// An element of an XML document.
final class Tag {
    let name: String
    var attributes: [String: String] = [:], text = "", children: [Tag] = []
    init(_ name: String) { self.name = name }
    /// The first one with this name below it, however deep.
    subscript(_ name: String) -> Tag? { for child in children { if child.name == name { return child }; if let found = child[name] { return found } }; return nil }
    func all(_ name: String) -> [Tag] { children.flatMap { $0.name == name ? [$0] : $0.all(name) } }
    var value: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    static func parse(_ data: Data) -> Tag? {
        final class Reader: NSObject, XMLParserDelegate {
            let root = Tag("")
            lazy var open = [root]
            // The name without the prefix, which every server chooses for itself.
            func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
                let tag = Tag((name.split(separator: ":").last.map(String.init) ?? name).lowercased())
                tag.attributes = attributes
                open.last!.children.append(tag)
                open.append(tag)
            }
            func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) { if open.count > 1 { open.removeLast() } }
            func parser(_ parser: XMLParser, foundCharacters text: String) { open.last!.text += text }
            func parser(_ parser: XMLParser, foundCDATA data: Data) { open.last!.text += String(decoding: data, as: UTF8.self) }
        }
        let parser = XMLParser(data: data), reader = Reader()
        parser.delegate = reader
        parser.shouldResolveExternalEntities = false
        return parser.parse() ? reader.root : nil
    }
    static func escape(_ text: String) -> String { text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;") }
}

/// The questions to a server for calendars (CalDAV) and contacts (CardDAV).
public struct Dav {
    let transport: Transport
    public init(_ transport: Transport) { self.transport = transport }

    /// What a server says about one address.
    struct Entry { var url: String, properties: Tag }
    public struct Found: Equatable, Sendable { public var url: String, name: String, color: String?, kinds: Set<BookInfo.Kind>, isReadOnly: Bool }

    static func join(_ base: String, _ place: String) -> String { URL(string: place, relativeTo: URL(string: base))?.absoluteString ?? place }
    /// The same address may be written in several ways.
    static func same(_ url: String) -> String {
        guard let parts = URLComponents(string: url) else { return url }
        let path = parts.percentEncodedPath.removingPercentEncoding ?? parts.path
        return (parts.host ?? "").lowercased() + (path.hasSuffix("/") ? String(path.dropLast()) : path)
    }

    private static let spaces = "xmlns:d=\"DAV:\" xmlns:c=\"urn:ietf:params:xml:ns:caldav\" xmlns:r=\"urn:ietf:params:xml:ns:carddav\" xmlns:s=\"http://calendarserver.org/ns/\" xmlns:a=\"http://apple.com/ns/ical/\""
    func ask(_ method: String, _ url: String, _ body: String = "", _ headers: [(String, String)] = [], allowing: Set<Int> = []) throws -> WebAnswer {
        let isXML = body.hasPrefix("<")
        let answer = try transport.send(WebRequest(method: method, url: url, headers: (isXML ? [("Content-Type", "application/xml; charset=utf-8")] : []) + headers, body: isXML ? "<?xml version=\"1.0\" encoding=\"utf-8\"?>" + body : body))
        guard !(200..<300).contains(answer.status), !allowing.contains(answer.status) else { return answer }
        switch answer.status {
        case 401: throw SyncProblem(.password, "The name or the password is not right.")
        case 403: throw SyncProblem(.server, "The server does not allow this.")
        case 404, 410: throw SyncProblem(.server, "The server does not have it any more.")
        case 429, 503: throw SyncProblem(.offline, "The server is too busy at the moment.")
        case 507: throw SyncProblem(.server, "The server has no room left.")
        default: throw SyncProblem(.server, "The server reports a problem (\(answer.status)).")
        }
    }
    static func read(_ answer: WebAnswer) -> [Entry] {
        guard let root = Tag.parse(answer.body) else { return [] }
        return root.all("response").compactMap { response in
            guard let place = response.children.first(where: { $0.name == "href" })?.value else { return nil }
            let all = Tag("prop")
            for status in response.children where status.name == "propstat" && status["status"]?.value.contains(" 200") != false { all.children += status["prop"]?.children ?? [] }
            return Entry(url: join(answer.url, place), properties: all)
        }
    }
    func properties(_ url: String, depth: Int, _ names: String) throws -> [Entry] {
        let answer = try ask("PROPFIND", url, "<d:propfind \(Self.spaces)><d:prop>\(names)</d:prop></d:propfind>", [("Depth", String(depth))])
        guard answer.status == 207 else { throw SyncProblem(.server, "This server has no calendars or contacts.") }
        return Self.read(answer)
    }

    // MARK: Finding what there is

    /// The servers of those who are known by the address alone.
    static let known: [String: (calendars: String, contacts: String)] = {
        let icloud = ("https://caldav.icloud.com/", "https://contacts.icloud.com/"), fastmail = ("https://caldav.fastmail.com/", "https://carddav.fastmail.com/"), yahoo = ("https://caldav.calendar.yahoo.com/", "https://carddav.address.yahoo.com/")
        return ["icloud.com": icloud, "me.com": icloud, "mac.com": icloud, "fastmail.com": fastmail, "fastmail.fm": fastmail, "yahoo.com": yahoo, "mailbox.org": ("https://dav.mailbox.org/", "https://dav.mailbox.org/"),
                "posteo.de": ("https://posteo.de:8443/", "https://posteo.de:8843/"), "gmx.net": ("https://caldav.gmx.net/", "https://carddav.gmx.net/"), "gmx.de": ("https://caldav.gmx.net/", "https://carddav.gmx.net/"), "web.de": ("https://caldav.web.de/", "https://carddav.web.de/")]
    }()
    static func starts(_ address: String, user: String, isContacts: Bool) -> [String] {
        var text = address.trimmingCharacters(in: .whitespaces)
        if text.isEmpty { text = user.split(separator: "@").last.map(String.init) ?? "" }
        if let one = known[text.lowercased()] { return [isContacts ? one.contacts : one.calendars] }
        if !text.contains("://") { text = "https://" + text }
        guard let url = URL(string: text), url.host != nil else { return [] }
        let root = join(text, "/")
        var out = [text, join(root, isContacts ? ".well-known/carddav" : ".well-known/caldav"), root + "remote.php/dav/", root + "dav/", root]
        // What has been typed with a path is most likely right.
        if url.path.isEmpty || url.path == "/" { out.append(out.removeFirst()) }
        return out.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
    /// All calendars or address books of a user.
    public func find(_ address: String, user: String, isContacts: Bool) throws -> (home: String, books: [Found]) {
        let domain = (address.isEmpty ? user.split(separator: "@").last.map(String.init) ?? "" : address).lowercased()
        if ["gmail.com", "googlemail.com", "google.com"].contains(where: domain.hasSuffix) { throw SyncProblem(.other, "Google does not let other programs in with a password.") }
        let set = isContacts ? "addressbook-home-set" : "calendar-home-set", prefix = isContacts ? "r" : "c"
        var last = SyncProblem(.server, "There are no \(isContacts ? "contacts" : "calendars") at this address.")
        for start in Self.starts(address, user: user, isContacts: isContacts) {
            do {
                let wanted = "<d:current-user-principal/><d:resourcetype/><\(prefix):\(set)/>"
                var found = try properties(start, depth: 0, wanted).first
                if found?.properties[set] == nil, let place = found?.properties["current-user-principal"]?["href"]?.value {
                    let principal = Self.join(found!.url, place)
                    found = try properties(principal, depth: 0, wanted).first ?? found
                }
                if let found, let place = found.properties[set]?["href"]?.value {
                    let home = Self.join(found.url, place)
                    return (home, try list(home, isContacts: isContacts))
                }
                // The address of one calendar alone.
                let books = try list(start, isContacts: isContacts)
                if !books.isEmpty { return (start, books) }
            } catch let problem as SyncProblem {
                if problem.kind != .server { if problem.kind == .password || last.kind == .server { last = problem }; if problem.kind != .other { break } }
            }
        }
        throw last
    }
    public func list(_ home: String, isContacts: Bool) throws -> [Found] {
        try properties(home, depth: 1, "<d:resourcetype/><d:displayname/><a:calendar-color/><c:supported-calendar-component-set/><d:current-user-privilege-set/>").compactMap { one in
            let p = one.properties, types = p["resourcetype"]?.children.map(\.name) ?? []
            guard types.contains(isContacts ? "addressbook" : "calendar") else { return nil }
            var kinds: Set<BookInfo.Kind> = [.people]
            if !isContacts {
                let names = p["supported-calendar-component-set"]?.all("comp").compactMap { $0.attributes["name"]?.uppercased() } ?? []
                kinds = names.isEmpty ? [.events, .tasks] : Set((names.contains("VEVENT") ? [.events] : []) + (names.contains("VTODO") ? [.tasks] : []))
                if kinds.isEmpty { return nil }
            }
            let rights = p["current-user-privilege-set"]?.all("privilege").flatMap { $0.children.map(\.name) }
            let canWrite = rights.map { !$0.allSatisfy { !["all", "write", "write-content"].contains($0) } } ?? true
            let last = URL(string: one.url)?.lastPathComponent ?? "", name = p["displayname"]?.value ?? ""
            return Found(url: one.url, name: name.isEmpty ? last : name, color: p["calendar-color"].flatMap { Self.color($0.value) }, kinds: kinds, isReadOnly: !canWrite)
        }
    }
    /// "#RRGGBBAA" or "#RGB".
    static func color(_ text: String) -> String? {
        let digits = text.drop { $0 == "#" }
        guard text.hasPrefix("#"), digits.allSatisfy(\.isHexDigit) else { return nil }
        return digits.count >= 6 ? "#" + digits.prefix(6).uppercased() : digits.count == 3 ? "#" + digits.uppercased().map { "\($0)\($0)" }.joined() : nil
    }

    // MARK: Books

    func create(_ home: String, _ info: BookInfo) throws -> String {
        let url = Self.join(home.hasSuffix("/") ? home : home + "/", info.id.lowercased() + "/"), name = Tag.escape(info.name)
        if info.kinds.contains(.people) {
            _ = try ask("MKCOL", url, "<d:mkcol \(Self.spaces)><d:set><d:prop><d:resourcetype><d:collection/><r:addressbook/></d:resourcetype><d:displayname>\(name)</d:displayname></d:prop></d:set></d:mkcol>")
        } else {
            let kinds = (info.kinds.contains(.events) ? "<c:comp name=\"VEVENT\"/>" : "") + (info.kinds.contains(.tasks) ? "<c:comp name=\"VTODO\"/>" : "")
            _ = try ask("MKCALENDAR", url, "<c:mkcalendar \(Self.spaces)><d:set><d:prop><d:displayname>\(name)</d:displayname><a:calendar-color>\(Tag.escape(info.color))</a:calendar-color><c:supported-calendar-component-set>\(kinds)</c:supported-calendar-component-set></d:prop></d:set></c:mkcalendar>")
        }
        return url
    }
    func rename(_ url: String, _ info: BookInfo) throws {
        let color = info.kinds.contains(.people) ? "" : "<a:calendar-color>\(Tag.escape(info.color))</a:calendar-color>"
        _ = try ask("PROPPATCH", url, "<d:propertyupdate \(Self.spaces)><d:set><d:prop><d:displayname>\(Tag.escape(info.name))</d:displayname>\(color)</d:prop></d:set></d:propertyupdate>", allowing: [403, 405, 409])
    }
    func delete(_ url: String) throws { _ = try ask("DELETE", url, allowing: [404, 410]) }
    /// Another one means that something in the book has changed.
    func version(_ url: String) throws -> String? { try properties(url, depth: 0, "<s:getctag/><d:sync-token/>").first.flatMap { ($0.properties["getctag"] ?? $0.properties["sync-token"])?.value } }

    // MARK: What is in them

    func entries(_ url: String) throws -> [String: String] {
        var out: [String: String] = [:]
        for one in try properties(url, depth: 1, "<d:getetag/><d:resourcetype/>") where Self.same(one.url) != Self.same(url) && one.properties["collection"] == nil {
            if let tag = one.properties["getetag"]?.value, !tag.isEmpty { out[one.url] = tag }
        }
        return out
    }
    func load(_ book: String, _ urls: [String], isContacts: Bool) throws -> [(url: String, tag: String, text: String)] {
        var out: [(url: String, tag: String, text: String)] = []
        let kind = isContacts ? "r:addressbook" : "c:calendar", part = isContacts ? "<r:address-data/>" : "<c:calendar-data/>"
        for at in stride(from: 0, to: urls.count, by: 50) {
            let some = urls[at..<min(at + 50, urls.count)].map { "<d:href>\(Tag.escape(URLComponents(string: $0)?.percentEncodedPath ?? $0))</d:href>" }.joined()
            let answer = try ask("REPORT", book, "<\(kind)-multiget \(Self.spaces)><d:prop><d:getetag/>\(part)</d:prop>\(some)</\(kind)-multiget>", [("Depth", "1")])
            for one in Self.read(answer) {
                if let tag = one.properties["getetag"]?.value, let text = one.properties[isContacts ? "address-data" : "calendar-data"]?.text, !text.isEmpty { out.append((one.url, tag, text)) }
            }
        }
        return out
    }
    /// Returns the new tag, or nil if somebody else has changed it meanwhile. It is
    /// empty if the server did not tell, as when it changed something itself.
    func put(_ url: String, _ text: String, replacing tag: String?, isContacts: Bool) throws -> String? {
        let answer = try ask("PUT", url, text, [("Content-Type", isContacts ? "text/vcard; charset=utf-8" : "text/calendar; charset=utf-8"), tag.map { ("If-Match", $0) } ?? ("If-None-Match", "*")], allowing: [412, 409])
        return answer.status == 412 || answer.status == 409 ? nil : answer.headers["etag"] ?? ""
    }
    /// False if somebody else has changed it meanwhile.
    func remove(_ url: String, tag: String) throws -> Bool { try ask("DELETE", url, "", [("If-Match", tag)], allowing: [404, 410, 412]).status != 412 }
}

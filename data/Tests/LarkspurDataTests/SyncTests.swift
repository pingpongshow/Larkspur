import Foundation
import Testing
@testable import LarkspurData

/// A small server in memory, with two users' worth of patience.
private final class FakeServer: Transport {
    struct File { var text: String, tag: String }
    struct Folder { var name: String, color = "#FF0000FF", kinds = ["VEVENT"], isBook = false, canWrite = true, files: [String: File] = [:], version = 0 }
    var folders: [String: Folder] = ["/me/home/": Folder(name: "Home")]
    var count = 0, asked: [String] = [], isClosed = false, keepsTags = true
    /// Runs before the next PUT, as somebody else who is faster.
    var before: (() -> Void)?
    func set(_ folder: String, _ name: String, _ text: String?) {
        count += 1
        folders[folder]!.files[name] = text.map { File(text: $0, tag: "\"\(count)\"") }
        folders[folder]!.version = count
    }
    func send(_ r: WebRequest) throws -> WebAnswer {
        if isClosed { throw SyncProblem(.offline, "closed") }
        let path = URL(string: r.url)!.path + (r.url.hasSuffix("/") ? "/" : ""), clean = path.replacingOccurrences(of: "//", with: "/"), depth = r.headers.first { $0.0 == "Depth" }?.1
        asked.append(r.method + " " + clean)
        func answer(_ status: Int, _ body: String = "", _ headers: [String: String] = [:]) -> WebAnswer { WebAnswer(status: status, headers: headers, body: Data(body.utf8), url: r.url) }
        func many(_ all: [(String, String)]) -> WebAnswer { answer(207, "<?xml version=\"1.0\"?><D:multistatus xmlns:D=\"DAV:\" xmlns:C=\"c\" xmlns:X=\"x\">" + all.map { "<D:response><D:href>\($0.0)</D:href><D:propstat><D:prop>\($0.1)</D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat><D:propstat><D:prop><X:nothing/></D:prop><D:status>HTTP/1.1 404 Not Found</D:status></D:propstat></D:response>" }.joined() + "</D:multistatus>") }
        func about(_ f: Folder) -> String {
            "<D:resourcetype><D:collection/>\(f.isBook ? "<C:addressbook/>" : "<C:calendar/>")</D:resourcetype><D:displayname>\(Tag.escape(f.name))</D:displayname><X:calendar-color>\(f.color)</X:calendar-color><X:getctag>\(f.version)</X:getctag><C:supported-calendar-component-set>\(f.kinds.map { "<C:comp name=\"\($0)\"/>" }.joined())</C:supported-calendar-component-set><D:current-user-privilege-set><D:privilege><D:read/></D:privilege>\(f.canWrite ? "<D:privilege><D:write/></D:privilege>" : "")</D:current-user-privilege-set>"
        }
        let cut = clean.lastIndex(of: "/")!, folder = String(clean[...cut]), name = String(clean[clean.index(after: cut)...])
        switch r.method {
        case "PROPFIND":
            if clean == "/.well-known/caldav" || clean == "/" { return many([("/", "<D:current-user-principal><D:href>/me/</D:href></D:current-user-principal>")]) }
            if clean == "/me/", depth == "0" { return many([("/me/", "<C:calendar-home-set><D:href>/me/</D:href></C:calendar-home-set><C:addressbook-home-set><D:href>/me/</D:href></C:addressbook-home-set>")]) }
            if clean == "/me/" { return many([("/me/", "<D:resourcetype><D:collection/></D:resourcetype>")] + folders.sorted { $0.key < $1.key }.map { ($0.key, about($0.value)) }) }
            guard let f = folders[clean] else { return answer(404) }
            return many([(clean, about(f))] + (depth == "1" ? f.files.map { (clean + $0.key.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!, "<D:getetag>\($0.value.tag)</D:getetag>") } : []))
        case "REPORT":
            let wanted = Tag.parse(Data(r.body.utf8))!.all("href").map { ($0.value as NSString).lastPathComponent.removingPercentEncoding! }, f = folders[folder]!
            return many(wanted.compactMap { n in f.files[n].map { (folder + n, "<D:getetag>\($0.tag)</D:getetag><C:\(f.isBook ? "address" : "calendar")-data>\(Tag.escape($0.text))</C:\(f.isBook ? "address" : "calendar")-data>") } })
        case "PUT":
            before?(); before = nil
            let old = folders[folder]?.files[name], match = r.headers.first { $0.0 == "If-Match" }?.1
            if match == nil ? old != nil : old?.tag != match { return answer(412) }
            set(folder, name, r.body)
            return answer(201, "", keepsTags ? ["etag": folders[folder]!.files[name]!.tag] : [:])
        case "DELETE":
            if name.isEmpty { folders[folder] = nil; return answer(204) }
            guard let old = folders[folder]?.files[name] else { return answer(404) }
            if old.tag != r.headers.first(where: { $0.0 == "If-Match" })?.1 { return answer(412) }
            set(folder, name, nil)
            return answer(204)
        case "MKCALENDAR", "MKCOL":
            let body = Tag.parse(Data(r.body.utf8))!
            folders[clean] = Folder(name: body["displayname"]!.value, color: body["calendar-color"]?.value ?? "", kinds: body.all("comp").map { $0.attributes["name"]! }, isBook: r.method == "MKCOL")
            return answer(201)
        case "PROPPATCH":
            let body = Tag.parse(Data(r.body.utf8))!
            (folders[clean]!.name, folders[clean]!.color) = (body["displayname"]!.value, body["calendar-color"]?.value ?? "")
            return many([])
        default: return answer(405)
        }
    }
}

private func event(_ uid: String, _ title: String, _ time: String = "20260101T000000Z") -> String {
    "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VEVENT\r\nUID:\(uid)\r\nDTSTART:20260301T080000Z\r\nLAST-MODIFIED:\(time)\r\nSUMMARY:\(title)\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n"
}

final class SyncTests {
    private let server = FakeServer(), storage = Storage(NSTemporaryDirectory() + "larkspur-\(UUID().uuidString)"), sync: Sync
    private var account = Account(name: "Me", user: "me", server: "https://example.org")
    init() throws {
        sync = Sync(storage, Dav(server))
        account.calendars = "https://example.org/me/"
        server.set("/me/home/", "a.ics", event("a", "One"))
        try all()
    }
    deinit { try? FileManager.default.removeItem(atPath: storage.root) }
    private func all() throws { try sync.books(account); for book in storage.read() { try sync.items(book.info) } }
    private var book: Book { storage.read().first { $0.info.name == "Home" }! }
    private var titles: [String] { book.items.values.map { $0.entry!.main.text("SUMMARY") }.sorted() }
    private var theirs: [String] { server.folders["/me/home/"]!.files.values.map { Entry(text: $0.text)!.main.text("SUMMARY") }.sorted() }
    private func write(_ uid: String, _ title: String, _ time: String = "20260202T000000Z") throws { try storage.write(Data(event(uid, title, time).utf8), uid + ".ics", in: book.id) }

    @Test func finding() throws {
        server.folders["/me/people/"] = .init(name: "People", isBook: true)
        let dav = Dav(server), calendars = try dav.find("example.org", user: "me", isContacts: false), people = try dav.find("https://example.org", user: "me", isContacts: true)
        #expect(calendars.home == "https://example.org/me/" && calendars.books.map(\.name) == ["Home"] && calendars.books[0].color == "#FF0000" && calendars.books[0].kinds == [.events] && people.books.map(\.name) == ["People"])
        #expect(throws: SyncProblem.self) { try dav.find("", user: "x@gmail.com", isContacts: false) }
    }
    @Test func comingAndGoing() throws {
        #expect(titles == ["One"])
        try write("b", "Two"); try all()
        #expect(theirs == ["One", "Two"])
        // Nothing to do: one question is enough.
        server.asked = []
        let changed = [try sync.items(book.info), try sync.items(book.info)]
        #expect(changed == [false, false] && server.asked.suffix(1) == ["PROPFIND /me/home/"])
        server.set("/me/home/", "a.ics", event("a", "New")); try all()
        #expect(titles == ["New", "Two"])
        try write("b", "Too"); try all()
        #expect(theirs == ["New", "Too"])
        try storage.remove("a.ics", in: book.id); try all()
        #expect(theirs == ["Too"])
        server.set("/me/home/", "b.ics", nil); try all()
        #expect(titles.isEmpty && theirs.isEmpty)
    }
    @Test func bothChanged() throws {
        try write("a", "Mine", "20260203T000000Z"); server.set("/me/home/", "a.ics", event("a", "Theirs", "20260202T000000Z")); try all()
        #expect(theirs == ["Mine"] && titles == ["Mine"])
        try write("a", "Old", "20260204T000000Z"); server.set("/me/home/", "a.ics", event("a", "Later", "20260205T000000Z")); try all()
        #expect(theirs == ["Later"] && titles == ["Later"])
        // One deletes what the other changes: the change stays.
        try storage.remove("a.ics", in: book.id); server.set("/me/home/", "a.ics", event("a", "Kept", "20260206T000000Z")); try all()
        #expect(titles == ["Kept"])
        try write("a", "Again", "20260207T000000Z"); server.set("/me/home/", "a.ics", nil); try all()
        #expect(theirs == ["Again"] && titles == ["Again"])
    }
    @Test func somebodyFaster() throws {
        try write("a", "Mine", "20260203T000000Z")
        server.before = { [server] in server.set("/me/home/", "a.ics", event("a", "Theirs", "20260202T000000Z")) }
        try all()
        #expect(titles == ["Mine"] && theirs == ["Theirs"])
        try all()
        #expect(titles == ["Mine"] && theirs == ["Mine"])
    }
    @Test func offline() throws {
        try write("a", "Mine"); server.isClosed = true
        #expect(throws: SyncProblem.self) { try self.all() }
        server.isClosed = false; try all()
        #expect(theirs == ["Mine"])
    }
    @Test func serversThatDoNotTell() throws {
        server.keepsTags = false
        try write("b", "Two"); try all(); try all()
        #expect(theirs == ["One", "Two"] && titles == ["One", "Two"] && !sync.state(book.id).items["b.ics"]!.tag.isEmpty)
    }
    @Test func readOnly() throws {
        server.folders["/me/home/"]!.canWrite = false; try all()
        #expect(book.info.isReadOnly)
        try write("a", "Mine"); try write("c", "New"); try all()
        #expect(titles == ["One"] && theirs == ["One"])
        try storage.remove("a.ics", in: book.id); try all()
        #expect(titles == ["One"])
    }
    @Test func bookChanges() throws {
        var info = book.info
        info.name = "Work"; info.color = "#00FF00"; try storage.save(info); try all()
        #expect(server.folders["/me/home/"]?.name == "Work")
        server.folders["/me/home/"]!.name = "Home"; try all()
        #expect(book.info.name == "Home" && book.items.count == 1)
        let new = BookInfo("To & Do", [.tasks], account: account.id)
        try storage.save(new); try all()
        #expect(server.folders["/me/\(new.id.lowercased())/"].map { $0.name == "To & Do" && $0.kinds == ["VTODO"] } == true && storage.read().count == 2)
        try storage.delete(storage.read().first { $0.info.name == "To & Do" }!.info); try all()
        #expect(server.folders.count == 1 && storage.read().count == 1)
        server.folders = [:]; try all()
        #expect(storage.read().isEmpty)
    }
    @Test func names() {
        #expect(Storage.name("../../etc/passwd", ".ics") == Storage.name("../../etc/passwd", ".ics") && !Storage.name("../../etc/passwd", ".ics").contains("/") && !Storage.name(".hidden", ".ics").hasPrefix("."))
        #expect(Dav.starts("me.example", user: "", isContacts: false).first == "https://me.example/.well-known/caldav" && Dav.starts("", user: "a@fastmail.com", isContacts: true) == ["https://carddav.fastmail.com/"])
        #expect(Dav.color("#abc") == "#AABBCC" && Dav.color("red") == nil)
    }
    @Test func answers() {
        let text = "HTTP/1.1 401 No\r\nWWW-Authenticate: Digest x\r\n\r\nHTTP/1.1 301 Moved\r\nLocation: /dav/\r\n\r\nHTTP/2 207 \r\nETag: \"1\"\r\n\r\n<a/>"
        let answer = CurlTransport.parse(Data(text.utf8), url: "https://a.b/c")
        #expect(answer?.status == 207 && answer?.url == "https://a.b/dav/" && answer?.headers["etag"] == "\"1\"" && answer.map { String(decoding: $0.body, as: UTF8.self) } == "<a/>")
    }
}

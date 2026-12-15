import Foundation
import LarkspurLanguage

/// Somebody's account on a server. The password is kept elsewhere.
public struct Account: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID().uuidString, name: String, user: String, server: String
    /// Where its calendars and its address books are. Nil for what is not wanted or not there.
    public var calendars: String?, contacts: String?
    public init(name: String, user: String, server: String) { (self.name, self.user, self.server) = (name, user, server) }
}

/// Makes a book the same here and on the server. What the server had when both
/// were the same is remembered, so that each change is known by where it was
/// made. Nothing is told by the apps; they only write files.
public struct Sync {
    let storage: Storage, dav: Dav
    public init(_ storage: Storage, _ dav: Dav) { (self.storage, self.dav) = (storage, dav) }

    struct Known: Codable, Equatable { var url: String, tag: String, hash: UInt64 }
    struct State: Codable, Equatable { var version: String?, items: [String: Known] = [:], name = "", color = "" }
    private func path(_ book: String) -> String { storage.folder(book) + "/.sync.json" }
    func state(_ book: String) -> State { FileManager.default.contents(atPath: path(book)).flatMap { try? JSONDecoder().decode(State.self, from: $0) } ?? State() }
    private func save(_ state: State, _ book: String) throws { try storage.write(JSONEncoder().encode(state), ".sync.json", in: book) }

    /// The books of an account: new ones from the server, new ones from here, and those that are gone.
    public func books(_ account: Account) throws {
        for isContacts in [false, true] {
            guard let home = isContacts ? account.contacts : account.calendars else { continue }
            func mine() -> [BookInfo] { storage.ids().compactMap(storage.info).filter { $0.account == account.id && $0.kinds.contains(.people) == isContacts } }
            for book in mine() where book.isDeleted {
                if let url = book.address { try dav.delete(url) }
                try storage.erase(book.id)
            }
            for var book in mine() where book.address == nil {
                book.address = try dav.create(home, book)
                try storage.save(book)
                try save(State(name: book.name, color: book.color), book.id)
            }
            let there = try dav.list(home, isContacts: isContacts), here = mine()
            for (i, one) in there.enumerated() {
                guard var book = here.first(where: { $0.address.map(Dav.same) == Dav.same(one.url) }) else {
                    var new = BookInfo(one.name, one.kinds, color: one.color ?? Self.colors[i % Self.colors.count], account: account.id)
                    (new.address, new.isReadOnly, new.order) = (one.url, one.isReadOnly, 100 + i)
                    try storage.save(new)
                    try save(State(name: new.name, color: new.color), new.id)
                    continue
                }
                var state = state(book.id)
                let before = (book, state)
                if book.name != state.name || book.color != state.color, !state.name.isEmpty { if !one.isReadOnly { try dav.rename(one.url, book) } }
                else { (book.name, book.color) = (one.name, one.color ?? book.color) }
                (book.isReadOnly, book.kinds) = (one.isReadOnly, one.kinds)
                (state.name, state.color) = (book.name, book.color)
                if book != before.0 { try storage.save(book) }
                if state != before.1 { try save(state, book.id) }
            }
            for book in here where !there.contains(where: { Dav.same($0.url) == Dav.same(book.address!) }) { try storage.erase(book.id) }
        }
    }
    static let colors = ["#3B82F6", "#10B981", "#F59E0B", "#EF4444", "#8B5CF6", "#EC4899", "#14B8A6", "#F97316"]

    /// What is in one book. Returns whether anything has changed here.
    @discardableResult
    public func items(_ book: BookInfo) throws -> Bool {
        guard let url = book.address, !book.isDeleted else { return false }
        let isContacts = book.kinds.contains(.people), old = state(book.id)
        var state = old, changed = false
        defer { if state != old { try? save(state, book.id) } }
        func local(_ name: String) -> (text: String, hash: UInt64)? { storage.text(name, in: book.id).map { ($0, Storage.hash(Data($0.utf8))) } }
        let names = Set(storage.names(book.id))
        let edited = names.filter { name in state.items[name] == nil || local(name)?.hash != state.items[name]!.hash }, deleted = Set(state.items.keys).subtracting(names)

        let version = try dav.version(url)
        if edited.isEmpty, deleted.isEmpty, let version, version == state.version { return false }
        state.version = nil
        let there = try dav.entries(url)
        var byPlace: [String: String] = [:]
        for place in there.keys { byPlace[Dav.same(place)] = place }
        func tag(_ known: Known) -> String? { byPlace[Dav.same(known.url)].flatMap { there[$0] } }
        var wanted: [String] = [], hasSent = false

        func forget(_ name: String) throws { try storage.remove(name, in: book.id); state.items[name] = nil; changed = true }
        /// Sends one to the server. If somebody was faster, the next turn sees that both have changed it.
        func send(_ name: String, _ text: String, _ hash: UInt64, to place: String, replacing old: String?) throws {
            hasSent = true
            guard let new = try dav.put(place, text, replacing: old, isContacts: isContacts) else { return }
            state.items[name] = Known(url: place, tag: new, hash: hash)
            if new.isEmpty { wanted.append(place) }
        }

        for name in names.sorted() {
            guard let now = local(name) else { continue }
            let isEdited = edited.contains(name)
            guard let known = state.items[name] else {
                // It was made here.
                if book.isReadOnly { try forget(name); continue }
                let place = Dav.join(url.hasSuffix("/") ? url : url + "/", name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name)
                if let same = byPlace[Dav.same(place)] { wanted.append(same) } else { try send(name, now.text, now.hash, to: place, replacing: nil) }
                continue
            }
            guard let tag = tag(known) else {
                // Gone there. What was changed here since is worth keeping.
                if isEdited, !book.isReadOnly { try send(name, now.text, now.hash, to: known.url, replacing: nil) } else { try forget(name) }
                continue
            }
            if isEdited, book.isReadOnly { state.items[name] = nil; wanted.append(known.url) }
            else if isEdited, tag == known.tag { try send(name, now.text, now.hash, to: known.url, replacing: tag) }
            else if isEdited {
                // Both have changed it: the later one stays.
                guard let theirs = try dav.load(url, [known.url], isContacts: isContacts).first else { continue }
                if Self.time(now.text) > Self.time(theirs.text) { try send(name, now.text, now.hash, to: known.url, replacing: theirs.tag) } else { wanted.append(known.url) }
            } else if tag != known.tag { wanted.append(known.url) }
        }
        for name in deleted {
            let known = state.items[name]!
            guard let tag = tag(known) else { state.items[name] = nil; continue }
            // What somebody else has changed meanwhile comes back.
            if !book.isReadOnly, tag == known.tag, try dav.remove(known.url, tag: tag) { state.items[name] = nil; hasSent = true } else { state.items[name] = nil; wanted.append(known.url) }
        }
        let places = Set(state.items.values.map { Dav.same($0.url) })
        wanted += there.keys.filter { !places.contains(Dav.same($0)) }
        let known = Dictionary(state.items.map { (Dav.same($1.url), $0) }) { a, _ in a }
        for one in try dav.load(url, Array(Set(wanted)).sorted(), isContacts: isContacts) {
            let uid: String
            if isContacts { guard let person = Component.parse(one.text).first, person.name == "VCARD" else { continue }; uid = person.text("UID") }
            else { guard let entry = Entry(text: one.text) else { continue }; uid = entry.uid }
            var name = known[Dav.same(one.url)] ?? Storage.name(uid.isEmpty ? one.url : uid, isContacts ? ".vcf" : ".ics")
            // Two of them may say the same about who they are.
            if let other = state.items[name], Dav.same(other.url) != Dav.same(one.url) { name = Storage.name(one.url, isContacts ? ".vcf" : ".ics") }
            // An app may have written it while we were talking; then it is for the next turn.
            if let now = local(name), let before = state.items[name], now.hash != before.hash, known[Dav.same(one.url)] != nil, !edited.contains(name) { continue }
            let data = Data(one.text.utf8), hash = Storage.hash(data)
            if local(name)?.hash != hash { try storage.write(data, name, in: book.id); changed = true }
            state.items[name] = Known(url: one.url, tag: one.tag, hash: hash)
        }
        if !hasSent { state.version = version }
        return changed
    }
    /// When it was changed last.
    static func time(_ text: String) -> Date {
        guard let file = Component.parse(text).first else { return .distantPast }
        return ([file] + file.children).flatMap { one in ["LAST-MODIFIED", "REV", "DTSTAMP"].compactMap { name in one[name].flatMap { p in Moment(p) ?? Moment(p.value.filter { $0 != "-" && $0 != ":" }.replacingOccurrences(of: ".000", with: "")) }?.date() } }.max() ?? .distantPast
    }

    /// A calendar that somebody publishes is read as a whole.
    public static func subscription(_ book: BookInfo, _ storage: Storage, _ transport: Transport) throws -> Bool {
        guard let address = book.subscription else { return false }
        let url = address.lowercased().hasPrefix("webcal") ? "https" + address.drop { $0 != ":" } : address
        let answer = try Dav(transport).ask("GET", url)
        guard let file = Component.parse(String(decoding: answer.body, as: UTF8.self)).first(where: { $0.name == "VCALENDAR" }) else { throw SyncProblem(.server, tr("There is no calendar at this address.")) }
        var left = Set(storage.names(book.id)), changed = false
        for entry in Entry.split(file) {
            let name = Storage.name(entry.uid, ".ics"), text = entry.written
            left.remove(name)
            if storage.text(name, in: book.id) != text { try storage.write(Data(text.utf8), name, in: book.id); changed = true }
        }
        for name in left { try storage.remove(name, in: book.id); changed = true }
        return changed
    }
}

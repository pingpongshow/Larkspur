import Foundation
import LarkspurBooks
import LarkspurKit
import LarkspurSystem

/// Somebody in one of the address books.
struct Contact: Equatable {
    var book: String, item: String, person: Person, name: String, sort: String, face: Face
    var key: String { book + "/" + item }
    init(_ book: String, _ item: String, _ person: Person, familyFirst: Bool, showsFamilyFirst: Bool = false) {
        (self.book, self.item, self.person) = (book, item, person)
        // "Park Ada" where names are said so.
        name = showsFamilyFirst && !person.isCompany && !person.family.isEmpty && !person.given.isEmpty ? [person.prefix, person.family, person.given, person.middle, person.suffix].filter { !$0.isEmpty }.joined(separator: " ") : person.name
        face = Face(person)
        sort = Self.simple(person.key(familyFirst: familyFirst))
    }
    static func simple(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil) }
    /// The letter it is listed under; "#" for a number or a sign.
    var letter: String { sort.first.map { $0.isLetter ? String($0).uppercased() : "#" } ?? "#" }
    /// Names that begin with a letter come before those with a number or a sign.
    static func inOrder(_ a: Contact, _ b: Contact) -> Bool {
        let (x, y) = (a.sort.first?.isLetter ?? false, b.sort.first?.isLetter ?? false)
        return x != y ? x : (a.sort, a.key) < (b.sort, b.key)
    }
}
/// A list of people that the user put together.
struct Team: Equatable { var book: String, item: String, name: String, members: Set<String>; var key: String { book + "/" + item } }

enum Place: Hashable, Codable { case all, book(String), team(String), smart(String) }

/// What a card has, as it is typed: only what is another one than before is put into the file.
struct Draft: Equatable {
    var given = "", family = "", middle = "", prefix = "", suffix = "", nickname = "", pronouns = "", company = "", title = "", note = "", isCompany = false
    var phones: [Person.Way] = [], emails: [Person.Way] = [], pages: [Person.Way] = [], addresses: [Place] = [], birthday: Person.Day?, photo: Data?
    var related: [Person.Way] = [], profiles: [Person.Way] = [], chats: [Person.Way] = []
    /// Other days than the birthday, with the day written as in a card.
    var dates: [Person.Way] = []
    struct Place: Equatable { var label: String, value: Person.Address }
    init() {}
    init(_ p: Person) {
        (given, family, middle, prefix, suffix, nickname) = (p.given, p.family, p.middle, p.prefix, p.suffix, p.nickname)
        (company, title, note, isCompany, birthday, photo) = (p.company, p.title, p.note, p.isCompany, p.birthday, p.photo)
        (phones, emails, pages) = (p.phones, p.emails, p.pages)
        (related, profiles, chats, pronouns) = (p.related, p.profiles, p.chats, p.pronouns)
        dates = p.dates.map { Person.Way($0.label, $0.day.text) }
        addresses = p.addresses.map { Place(label: $0.label, value: $0.value) }
    }
    var isEmpty: Bool {
        var bare = self
        // A label alone says nothing.
        func filled(_ ways: [Person.Way]) -> [Person.Way] { ways.filter { !$0.value.allSatisfy(\.isWhitespace) } }
        (bare.phones, bare.emails, bare.pages, bare.addresses, bare.isCompany) = (filled(phones), filled(emails), filled(pages), addresses.filter { !$0.value.isEmpty }, false)
        (bare.related, bare.profiles, bare.chats) = (filled(related), filled(profiles), filled(chats))
        return bare == Draft()
    }
    func apply(to p: inout Person, since old: Draft) {
        func set<T: Equatable>(_ path: KeyPath<Draft, T>, _ to: WritableKeyPath<Person, T>) { if self[keyPath: path] != old[keyPath: path] { p[keyPath: to] = self[keyPath: path] } }
        set(\.given, \.given); set(\.family, \.family); set(\.middle, \.middle); set(\.prefix, \.prefix); set(\.suffix, \.suffix); set(\.nickname, \.nickname)
        set(\.company, \.company); set(\.title, \.title); set(\.note, \.note); set(\.isCompany, \.isCompany)
        set(\.phones, \.phones); set(\.emails, \.emails); set(\.pages, \.pages); set(\.birthday, \.birthday); set(\.photo, \.photo)
        set(\.related, \.related); set(\.profiles, \.profiles); set(\.chats, \.chats); set(\.pronouns, \.pronouns)
        if dates != old.dates { p.dates = dates.compactMap { way in Person.Day(way.value).map { (way.label, $0) } } }
        if addresses != old.addresses { p.addresses = addresses.map { ($0.label, $0.value) } }
    }
}

final class People {
    static let shared = People()
    private(set) var all: [Contact] = [], teams: [Team] = []
    private var known: [String: (item: Item, contact: Contact)] = [:], familyFirst = true, showsFamilyFirst = false

    var books: [Book] { Books.shared.books(.people).sorted { ($0.info.order, $0.info.name) < ($1.info.order, $1.info.name) } }
    func isFixed(_ book: String) -> Bool { Books.shared[book].map { $0.info.isReadOnly } ?? true }
    var bookForNew: String? {
        let open = books.filter { !isFixed($0.id) }
        return (open.first { $0.id == ContactsSettings.now.book } ?? open.first)?.id
    }
    subscript(_ key: String) -> Contact? { known[key]?.contact }

    func reload() {
        let first = ContactsSettings.now.familyFirst, shows = ContactsSettings.now.showsFamilyFirst
        if first != familyFirst || shows != showsFamilyFirst { (familyFirst, showsFamilyFirst, known) = (first, shows, [:]) }
        var new: [String: (item: Item, contact: Contact)] = [:], teams: [Team] = []
        new.reserveCapacity(known.count)
        for book in books {
            for (name, item) in book.items {
                let key = book.id + "/" + name
                if let old = known[key], old.item == item { new[key] = old; continue }
                guard let person = item.person else { continue }
                if person.isGroup { teams.append(Team(book: book.id, item: name, name: person.name, members: Set(person.members))); continue }
                new[key] = (item, Contact(book.id, name, person, familyFirst: first, showsFamilyFirst: shows))
            }
        }
        if new.count != known.count || new.contains(where: { known[$0]?.item != $1.item }) { all = new.values.map(\.contact).sorted(by: Contact.inOrder) }
        known = new
        self.teams = teams.sorted { ($0.name.lowercased(), $0.key) < ($1.name.lowercased(), $1.key) }
    }
    func find(_ place: Place, _ words: String) -> [Contact] {
        let words = words.trimmingCharacters(in: .whitespaces)
        var out = all
        switch place {
        case .all: break
        case .book(let id): out = out.filter { $0.book == id }
        case .team(let key): let team = teams.first { $0.key == key }; out = out.filter { $0.book == team?.book && team!.members.contains($0.person.uid) }
        case .smart(let id):
            let month = Calendar.current.component(.month, from: Date())
            out = ContactsSettings.now.smart.first { $0.id == id }.map { group in out.filter { group.matches($0.person, month: month) } } ?? []
        }
        return words.isEmpty ? out : out.filter { $0.person.matches(words) }
    }

    // MARK: Changing

    /// As it is now, which may be newer than what was shown.
    func person(_ key: String) -> Person? { known[key].flatMap { Books.shared[$0.contact.book]?.items[$0.contact.item]?.person ?? $0.contact.person } }
    func save(_ draft: Draft, since old: Draft, _ key: String) {
        guard draft != old, let one = known[key]?.contact, var person = person(key) else { return }
        draft.apply(to: &person, since: old)
        Books.shared.step(tr("Change Contact", context: "undo")) { Books.shared.save(person, as: one.item, in: one.book) }
    }
    func add(_ draft: Draft, to book: String, team: String?) -> String {
        var person = Person(), item = ""
        draft.apply(to: &person, since: Draft())
        Books.shared.step(tr("Add Contact", context: "undo")) {
            Books.shared.together {
                item = Books.shared.save(person, in: book)
                if let team = teams.first(where: { $0.key == team && $0.book == book }) { change(team) { $0.members.append(person.uid) } }
            }
        }
        return book + "/" + item
    }
    func changeMembers(_ team: Team, _ body: (inout [String]) -> Void) { change(team) { body(&$0.members) } }
    private func change(_ team: Team, _ body: (inout Person) -> Void) {
        guard var group = Books.shared[team.book]?.items[team.item]?.person else { return }
        body(&group)
        Books.shared.save(group, as: team.item, in: team.book)
    }
    func delete(_ some: [Contact]) {
        let some = some.filter { !isFixed($0.book) }, gone = Set(some.map(\.person.uid))
        Books.shared.step(some.count == 1 ? tr("Delete Contact", context: "undo") : tr("Delete \(some.count) Contacts", one: "Delete \(some.count) Contact", count: some.count, context: "undo")) {
            Books.shared.together {
                for team in teams where !team.members.isDisjoint(with: gone) && !isFixed(team.book) { change(team) { $0.members.removeAll(where: gone.contains) } }
                for one in some { Books.shared.remove(one.item, in: one.book) }
            }
        }
    }
    func move(_ some: [Contact], to book: String) {
        let some = some.filter { $0.book != book && !isFixed($0.book) }
        Books.shared.step(tr("Move to Address Book", context: "undo")) { Books.shared.together { for one in some { Books.shared.move(one.item, from: one.book, to: book) } } }
    }
    func newTeam(_ name: String, in book: String, with some: [Contact] = []) -> String {
        var group = Person.group(name), item = ""
        group.members = some.filter { $0.book == book }.map(\.person.uid)
        Books.shared.step(tr("New Group")) { item = Books.shared.save(group, in: book) }
        return book + "/" + item
    }
    func rename(_ team: Team, _ name: String) { Books.shared.step(tr("Rename Group", context: "undo")) { change(team) { $0.rename(name) } } }
    func delete(_ team: Team) { Books.shared.step(tr("Delete Group")) { Books.shared.remove(team.item, in: team.book) } }
    func set(_ some: [Contact], in team: Team, _ isIn: Bool) {
        let uids = some.filter { $0.book == team.book }.map(\.person.uid)
        Books.shared.step(isIn ? tr("Add to Group", context: "undo") : tr("Remove from Group", context: "undo")) {
            change(team) { group in
                if isIn { group.members += uids.filter { !team.members.contains($0) } } else { group.members.removeAll(where: uids.contains) }
            }
        }
    }
}

struct ContactsSettings: Codable, Equatable {
    var familyFirst = true, book: String?, showsSidebar = true
    /// Names said with the last name first, as in Hungarian or Japanese.
    var showsFamilyFirst = false
    /// The UID of the user's own card.
    var me: String?
    var smart: [SmartGroup] = []
    /// What goes into cards that are exported or shared.
    var exportsPhotos = true, exportsNotes = true
    static let store = SettingsStore<ContactsSettings>("contacts", initial: .init())
    static var now: ContactsSettings { store.settings }
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        familyFirst = (try? c.decode(Bool.self, forKey: .familyFirst)) ?? true
        book = try? c.decode(String.self, forKey: .book)
        showsSidebar = (try? c.decode(Bool.self, forKey: .showsSidebar)) ?? true
        showsFamilyFirst = (try? c.decode(Bool.self, forKey: .showsFamilyFirst)) ?? false
        me = try? c.decode(String.self, forKey: .me)
        smart = (try? c.decode([SmartGroup].self, forKey: .smart)) ?? []
        exportsPhotos = (try? c.decode(Bool.self, forKey: .exportsPhotos)) ?? true
        exportsNotes = (try? c.decode(Bool.self, forKey: .exportsNotes)) ?? true
    }
}

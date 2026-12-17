import Foundation
import LarkspurBooks
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// A group that fills itself: everybody whose card matches its rules.
struct SmartGroup: Codable, Equatable {
    enum Field: String, Codable, CaseIterable {
        case any, name, company, title, email, phone, address, note, page, related, birthday
        var title: String {
            switch self {
            case .any: tr("Any field")
            case .name: tr("Name")
            case .company: tr("Company")
            case .title: tr("Job title")
            case .email: tr("Email")
            case .phone: tr("Phone")
            case .address: tr("Address")
            case .note: tr("Note")
            case .page: tr("Web page")
            case .related: tr("Related name")
            case .birthday: tr("Birthday")
            }
        }
    }
    enum Test: String, Codable, CaseIterable {
        case contains, lacks, isExactly, beginsWith, isSet, isNotSet, thisMonth
        var title: String {
            switch self {
            case .contains: tr("contains")
            case .lacks: tr("does not contain")
            case .isExactly: tr("is")
            case .beginsWith: tr("begins with")
            case .isSet: tr("is set")
            case .isNotSet: tr("is not set")
            case .thisMonth: tr("is this month")
            }
        }
        /// Whether words are typed for it.
        var hasWords: Bool { ![.isSet, .isNotSet, .thisMonth].contains(self) }
        static func choices(for field: Field) -> [Test] { field == .birthday ? [.isSet, .isNotSet, .thisMonth] : [.contains, .lacks, .isExactly, .beginsWith, .isSet, .isNotSet] }
    }
    struct Rule: Codable, Equatable { var field = Field.any, test = Test.contains, words = "" }

    var id = UUID().uuidString
    var name = ""
    var matchesAll = true
    var rules = [Rule()]

    static func texts(_ p: Person, _ field: Field) -> [String] {
        switch field {
        case .any: [p.name, p.nickname, p.company, p.title, p.note, p.pronouns] + (p.phones + p.emails + p.pages + p.related + p.profiles + p.chats).map(\.value) + p.addresses.flatMap(\.value.lines)
        case .name: [p.name, p.nickname, p.given, p.family, p.middle].filter { !$0.isEmpty }
        case .company: [p.company]
        case .title: [p.title]
        case .email: p.emails.map(\.value)
        case .phone: p.phones.map(\.value)
        case .address: p.addresses.flatMap(\.value.lines)
        case .note: [p.note]
        case .page: p.pages.map(\.value)
        case .related: p.related.map(\.value)
        case .birthday: []
        }
    }
    static func holds(_ rule: Rule, _ p: Person, month: Int) -> Bool {
        if rule.field == .birthday {
            switch rule.test {
            case .isNotSet: return p.birthday == nil
            case .thisMonth: return p.birthday?.month == month
            default: return p.birthday != nil
            }
        }
        let texts = texts(p, rule.field).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }, words = rule.words.trimmingCharacters(in: .whitespaces)
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        switch rule.test {
        case .isSet: return !texts.isEmpty
        case .isNotSet: return texts.isEmpty
        case .contains: return words.isEmpty || texts.contains { $0.range(of: words, options: options) != nil }
        case .lacks: return words.isEmpty || !texts.contains { $0.range(of: words, options: options) != nil }
        case .isExactly: return texts.contains { $0.compare(words, options: options) == .orderedSame }
        case .beginsWith: return texts.contains { $0.range(of: words, options: options.union(.anchored)) != nil }
        case .thisMonth: return false
        }
    }
    func matches(_ p: Person, month: Int = Calendar.current.component(.month, from: Date())) -> Bool {
        guard !rules.isEmpty else { return false }
        return matchesAll ? rules.allSatisfy { Self.holds($0, p, month: month) } : rules.contains { Self.holds($0, p, month: month) }
    }
}

/// Cards of the same person, found and made one.
enum Duplicates {
    /// Groups of two or more in the same address book: the same name, or the same mail address or number.
    static func find(_ all: [Contact]) -> [[Contact]] {
        var parent = Array(all.indices)
        func root(_ i: Int) -> Int { var i = i; while parent[i] != i { parent[i] = parent[parent[i]]; i = parent[i] }; return i }
        func join(_ a: Int, _ b: Int) { let (x, y) = (root(a), root(b)); if x != y { parent[max(x, y)] = min(x, y) } }
        var seen: [String: Int] = [:]
        for (i, one) in all.enumerated() {
            let p = one.person
            var keys: [String] = []
            if !p.name.isEmpty, p.name != tr("No Name") { keys.append("n:" + Contact.simple(p.name)) }
            keys += p.emails.map { "e:" + $0.value.lowercased().trimmingCharacters(in: .whitespaces) }
            keys += p.phones.map { $0.value.filter(\.isNumber) }.filter { $0.count >= 6 }.map { "p:" + String($0.suffix(9)) }
            for key in keys { let key = one.book + "|" + key; if let other = seen[key] { join(other, i) } else { seen[key] = i } }
        }
        let groups = Dictionary(grouping: all.indices, by: root).values.filter { $0.count > 1 }
        return groups.map { $0.sorted().map { all[$0] } }.sorted { $0[0].sort < $1[0].sort }
    }
    /// One card with all that the others have; the first one stays, the others go.
    static func merged(_ some: [Person]) -> Person {
        var out = some[0]
        for other in some.dropFirst() {
            if out.given.isEmpty { out.given = other.given }
            if out.family.isEmpty { out.family = other.family }
            if out.middle.isEmpty { out.middle = other.middle }
            if out.nickname.isEmpty { out.nickname = other.nickname }
            if out.pronouns.isEmpty { out.pronouns = other.pronouns }
            if out.company.isEmpty { out.company = other.company }
            if out.title.isEmpty { out.title = other.title }
            if out.birthday == nil { out.birthday = other.birthday }
            if out.photo == nil, let photo = other.photo { out.photo = photo }
            if !other.note.isEmpty, !out.note.contains(other.note) { out.note = out.note.isEmpty ? other.note : out.note + "\n\n" + other.note }
            func add(_ path: WritableKeyPath<Person, [Person.Way]>, _ same: (String) -> String) {
                let have = Set(out[keyPath: path].map { same($0.value) })
                let new = other[keyPath: path].filter { !have.contains(same($0.value)) }
                if !new.isEmpty { out[keyPath: path] = out[keyPath: path] + new }
            }
            add(\.phones) { $0.filter(\.isNumber) }
            add(\.emails) { $0.lowercased() }
            add(\.pages) { $0.lowercased() }
            add(\.related) { $0.lowercased() }
            add(\.profiles) { $0.lowercased() }
            add(\.chats) { $0.lowercased() }
            let places = out.addresses.map(\.value)
            let more = other.addresses.filter { !places.contains($0.value) }
            if !more.isEmpty { out.addresses = out.addresses + more }
            let days = out.dates.map(\.day)
            let otherDays = other.dates.filter { !days.contains($0.day) }
            if !otherDays.isEmpty { out.dates = out.dates + otherDays }
        }
        return out
    }
    /// Makes each group one card, in groups and as My Card too.
    static func merge(_ groups: [[Contact]], title: String) {
        let people = People.shared
        Books.shared.step(title) {
            Books.shared.together {
                for group in groups {
                    let group = group.filter { !people.isFixed($0.book) }
                    guard group.count > 1, let keep = group.first, let first = people.person(keep.key) else { continue }
                    let all = [first] + group.dropFirst().compactMap { people.person($0.key) }
                    Books.shared.save(merged(all), as: keep.item, in: keep.book)
                    let gone = Set(group.dropFirst().map(\.person.uid))
                    for team in people.teams where team.book == keep.book && !team.members.isDisjoint(with: gone) {
                        people.changeMembers(team) { members in
                            let had = members.contains(keep.person.uid)
                            members.removeAll(where: gone.contains)
                            if !had { members.append(keep.person.uid) }
                        }
                    }
                    if let me = ContactsSettings.now.me, gone.contains(me) { ContactsSettings.store.change { $0.me = keep.person.uid } }
                    for one in group.dropFirst() { Books.shared.remove(one.item, in: one.book) }
                }
            }
        }
    }
}

/// Cards that go to others: by mail with the card attached, or as a file.
enum Sharing {
    static func file(_ some: [Contact]) -> String? {
        let folder = NSTemporaryDirectory() + "larkspur-contacts-\(getuid())/" + UUID().uuidString // never shown
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let name = (some.count == 1 ? some[0].name : tr("Contacts")).replacingOccurrences(of: "/", with: "-")
        let path = folder + "/" + name + ".vcf"
        let text = some.map { Sheets.written($0.person) }.joined()
        return (try? Data(text.utf8).write(to: URL(fileURLWithPath: path), options: .atomic)) != nil ? path : nil
    }
    static func mail(_ some: [Contact], on window: Window) {
        guard let path = file(some), let app = DesktopEntry.find("org.larkspur.Mail") else {
            Alert(tr("The card can’t be sent."), message: tr("Mail is not there."), style: .warning).show(on: window)
            return
        }
        Launcher.open(app, files: [path])
    }
}

/// The name, whether all or any rule must hold, and the rules, each a line.
enum SmartGroupSheet {
    static func show(_ old: SmartGroup?, on window: Window, _ done: @escaping (SmartGroup) -> Void) {
        var group = old ?? SmartGroup()
        let name = TextField(group.name, placeholder: tr("Smart Group Name"))
        name.accessibilityLabel = tr("Name")
        let match = PopUpButton([tr("all", context: "rules"), tr("any", context: "rules")], selected: group.matchesAll ? 0 : 1) { group.matchesAll = $0 == 0 }
        match.accessibilityLabel = tr("Contacts that match")
        let rules = Stack(.vertical, spacing: 8, alignment: .fill), scroller = ScrollView(rules)
        let size = Size(600, 420)
        let sheet = Window(title: old == nil ? tr("New Smart Group") : tr("Edit Smart Group"), size: size, minimumSize: size, kind: .sheet(on: window))
        let count = Label("", font: Font(size: 12), isSecondary: true)
        func counted() {
            let n = People.shared.all.filter { group.matches($0.person) }.count
            count.text = tr("\(n) contacts match", one: "\(n) contact matches", count: n)
        }
        func fill() {
            rules.subviews.forEach { $0.removeFromSuperview() }
            for (i, rule) in group.rules.enumerated() {
                let fields = SmartGroup.Field.allCases, tests = SmartGroup.Test.choices(for: rule.field)
                let field = PopUpButton(fields.map(\.title), selected: fields.firstIndex(of: rule.field) ?? 0)
                let test = PopUpButton(tests.map(\.title), selected: tests.firstIndex(of: rule.test) ?? 0)
                let words = TextField(rule.words, placeholder: "")
                (field.accessibilityLabel, test.accessibilityLabel, words.accessibilityLabel) = (tr("Field"), tr("Test"), tr("Words"))
                // Without words, the room goes to nothing and the buttons stay at the end.
                let gap = Spacer()
                (words.isHidden, gap.isHidden) = (!rule.test.hasWords, rule.test.hasWords)
                field.onChange = { f in
                    group.rules[i].field = fields[f]
                    let allowed = SmartGroup.Test.choices(for: fields[f])
                    if !allowed.contains(group.rules[i].test) { group.rules[i].test = allowed[0] }
                    fill(); counted()
                }
                test.onChange = { t in group.rules[i].test = tests[t]; (words.isHidden, gap.isHidden) = (!tests[t].hasWords, tests[t].hasWords); words.superview?.setNeedsLayout(); counted() }
                words.onChange = { text in group.rules[i].words = text; counted() }
                let less = Button(tr("–", context: "remove rule")) { group.rules.remove(at: i); fill(); counted() }
                let more = Button("+") { group.rules.insert(SmartGroup.Rule(), at: i + 1); fill(); counted() }
                (less.accessibilityLabel, more.accessibilityLabel) = (tr("Remove Rule"), tr("Add Rule"))
                less.isEnabled = group.rules.count > 1
                rules.addSubview(Stack(.horizontal, spacing: 8, alignment: .center, [Sized(field, Size(140, 24)), Sized(test, Size(150, 24)), words, gap, Sized(less, Size(28, 24)), Sized(more, Size(28, 24))]).stretching(words))
            }
            rules.setNeedsLayout()
            scroller.setNeedsLayout()
        }
        let ok = Button(old == nil ? tr("OK") : tr("Save"), style: .prominent) { [unowned sheet] in
            let text = name.text.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { return }
            group.name = String(text.prefix(200))
            sheet.close()
            done(group)
        }
        let cancel = Button(tr("Cancel")) { [unowned sheet] in sheet.close() }
        (ok.isDefault, cancel.isCancel, ok.isEnabled) = (true, true, !group.name.isEmpty)
        name.onChange = { ok.isEnabled = !$0.allSatisfy(\.isWhitespace) }
        let head = Stack(.horizontal, spacing: 8, alignment: .center, [Label(tr("Contacts that match"), font: Font(size: 13)), match, Label(tr("of these rules:"), font: Font(size: 13)), Spacer()])
        let stack = Stack(.vertical, spacing: 14, insets: Insets(20), alignment: .fill, [
            Stack(.horizontal, spacing: 10, alignment: .center, [Label(tr("Name"), font: Font(size: 13)), name]).stretching(name), head, scroller, Stack(.horizontal, spacing: 8, alignment: .center, [count, Spacer(), cancel, ok]),
        ]).stretching(scroller)
        stack.frame = Rect(size: size)
        sheet.content.addSubview(Filling(stack))
        fill(); counted()
        Application.shared.loop.schedule(after: 0) { sheet.focus(name) }
    }
}

import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// A playlist that gathers songs by rules, and keeps up by itself.
struct SmartPlaylist: Codable, Equatable {
    enum Field: String, Codable, CaseIterable {
        case title, artist, album, albumArtist, genre, year, plays, time, added, played, loved
        var title: String {
            switch self {
            case .title: tr("Title"); case .artist: tr("Artist"); case .album: tr("Album"); case .albumArtist: tr("Album Artist"); case .genre: tr("Genre")
            case .year: tr("Year"); case .plays: tr("Plays"); case .time: tr("Time"); case .added: tr("Date Added"); case .played: tr("Last Played"); case .loved: tr("Favorite")
            }
        }
        var kind: Kind { switch self { case .year, .plays, .time: .number; case .added, .played: .date; case .loved: .yes; default: .text } }
        enum Kind { case text, number, date, yes }
    }
    enum Test: String, Codable, CaseIterable {
        case contains, lacks, isExactly, isNot, beginsWith, isMore, isLess, inLast, notInLast, isTrue, isFalse
        var title: String {
            switch self {
            case .contains: tr("contains"); case .lacks: tr("does not contain"); case .isExactly: tr("is", context: "text"); case .isNot: tr("is not")
            case .beginsWith: tr("begins with"); case .isMore: tr("is greater than"); case .isLess: tr("is less than")
            case .inLast: tr("is in the last"); case .notInLast: tr("is not in the last"); case .isTrue: tr("is true"); case .isFalse: tr("is false")
            }
        }
        static func choices(for field: Field) -> [Test] {
            switch field.kind {
            case .text: [.contains, .lacks, .isExactly, .isNot, .beginsWith]
            case .number: [.isExactly, .isNot, .isMore, .isLess]
            case .date: [.inLast, .notInLast]
            case .yes: [.isTrue, .isFalse]
            }
        }
        var wantsValue: Bool { ![.isTrue, .isFalse].contains(self) }
        var wantsDays: Bool { self == .inLast || self == .notInLast }
    }
    struct Rule: Codable, Equatable {
        var field = Field.artist, test = Test.contains, value = ""
    }
    enum Limit: String, Codable, CaseIterable {
        case random, mostPlayed, leastPlayed, recentlyAdded, recentlyPlayed, title
        var title: String {
            switch self {
            case .random: tr("random"); case .mostPlayed: tr("most played"); case .leastPlayed: tr("least played"); case .recentlyAdded: tr("most recently added")
            case .recentlyPlayed: tr("most recently played"); case .title: tr("title")
            }
        }
    }
    var id = UUID().uuidString, name = "", rules = [Rule()], matchesAll = true
    /// The folder it is in, if any.
    var folder: String? = nil
    /// At most so many songs, chosen so; 0 for all.
    var limit = 0, limitBy = Limit.random

    /// What a song is, for one rule.
    static func matches(_ rule: Rule, _ s: Song, _ note: Library.Mine.Note, now: Double) -> Bool {
        let v = rule.value.trimmingCharacters(in: .whitespaces)
        switch rule.field.kind {
        case .text:
            let have: String = switch rule.field { case .title: s.title; case .artist: s.artist; case .album: s.album; case .albumArtist: s.albumArtist; default: s.genre }
            let text = Song.plain(have), want = Song.plain(v)
            switch rule.test {
            case .contains: return want.isEmpty || text.contains(want)
            case .lacks: return want.isEmpty || !text.contains(want)
            case .isExactly: return text == want
            case .isNot: return text != want
            case .beginsWith: return text.hasPrefix(want)
            default: return false
            }
        case .number:
            let have = rule.field == .year ? Double(s.year) : rule.field == .plays ? Double(note.plays) : s.duration / 60
            guard let want = Double(v.replacingOccurrences(of: ",", with: ".")) else { return rule.test == .isNot }
            switch rule.test {
            case .isExactly: return rule.field == .time ? abs(have - want) < 0.5 : have == want
            case .isNot: return rule.field == .time ? abs(have - want) >= 0.5 : have != want
            case .isMore: return have > want
            case .isLess: return have < want
            default: return false
            }
        case .date:
            let when = rule.field == .added ? s.added : note.last, days = Double(Int(v) ?? 30)
            let inside = when > 0 && when >= now - days * 86400
            return rule.test == .inLast ? inside : !inside
        case .yes:
            return (rule.test == .isTrue) == note.isLoved
        }
    }
    func songs(in library: [Song], notes: (String) -> Library.Mine.Note, now: Double = Date().timeIntervalSince1970) -> [Song] {
        var found = library.filter { s in
            let n = notes(s.path)
            return matchesAll ? rules.allSatisfy { Self.matches($0, s, n, now: now) } : rules.contains { Self.matches($0, s, n, now: now) }
        }
        found.sort { Song.isBefore($0.title, $1.title) }
        guard limit > 0, found.count > limit else { return found }
        switch limitBy {
        case .random:
            // The same each time, until the songs change: it doesn't jump while one looks at it.
            func mix(_ s: Song) -> UInt64 { var h: UInt64 = 0xCBF2_9CE4_8422_2325; for b in (id + s.path).utf8 { h = (h ^ UInt64(b)) &* 0x100_0000_01B3 }; return h }
            found = Array(found.sorted { mix($0) < mix($1) }.prefix(limit)).sorted { Song.isBefore($0.title, $1.title) }
        case .mostPlayed: found = Array(found.sorted { notes($0.path).plays > notes($1.path).plays }.prefix(limit))
        case .leastPlayed: found = Array(found.sorted { notes($0.path).plays < notes($1.path).plays }.prefix(limit))
        case .recentlyAdded: found = Array(found.sorted { $0.added > $1.added }.prefix(limit))
        case .recentlyPlayed: found = Array(found.sorted { notes($0.path).last > notes($1.path).last }.prefix(limit))
        case .title: found = Array(found.prefix(limit))
        }
        return found
    }
}

enum SmartPlaylistSheet {
    static func show(_ old: SmartPlaylist?, on window: Window, _ done: @escaping (SmartPlaylist) -> Void) {
        var list = old ?? SmartPlaylist()
        let name = TextField(list.name, placeholder: tr("Smart Playlist Name"))
        name.accessibilityLabel = tr("Name")
        let match = PopUpButton([tr("all", context: "rules"), tr("any", context: "rules")], selected: list.matchesAll ? 0 : 1) { list.matchesAll = $0 == 0 }
        match.accessibilityLabel = tr("Songs that match")
        let rules = Stack(.vertical, spacing: 8, alignment: .fill), scroller = ScrollView(rules)
        let size = Size(640, 440)
        let sheet = Window(title: old == nil ? tr("New Smart Playlist") : tr("Edit Smart Playlist"), size: size, minimumSize: size, kind: .sheet(on: window))
        let count = Label("", font: Font(size: 12), isSecondary: true)
        func counted() {
            let n = list.songs(in: Library.shared.songs, notes: Library.shared.note).count
            count.text = tr("\(n) songs match", one: "\(n) song matches", count: n)
        }
        func fill() {
            rules.subviews.forEach { $0.removeFromSuperview() }
            for (i, rule) in list.rules.enumerated() {
                let fields = SmartPlaylist.Field.allCases, tests = SmartPlaylist.Test.choices(for: rule.field)
                let field = PopUpButton(fields.map(\.title), selected: fields.firstIndex(of: rule.field) ?? 0)
                let test = PopUpButton(tests.map(\.title), selected: tests.firstIndex(of: rule.test) ?? 0)
                let value = TextField(rule.value, placeholder: "")
                let unit = Label(rule.test.wantsDays ? tr("days", context: "in the last") : rule.field == .time ? tr("minutes", context: "length") : "", font: Font(size: 13))
                (field.accessibilityLabel, test.accessibilityLabel, value.accessibilityLabel) = (tr("Field"), tr("Test"), tr("Value"))
                let gap = Spacer()
                value.isHidden = !rule.test.wantsValue
                gap.isHidden = rule.test.wantsValue
                unit.isHidden = unit.text.isEmpty
                field.onChange = { f in
                    list.rules[i].field = fields[f]
                    let allowed = SmartPlaylist.Test.choices(for: fields[f])
                    if !allowed.contains(list.rules[i].test) || fields[f].kind != rule.field.kind { list.rules[i].test = allowed[0]; list.rules[i].value = allowed[0].wantsDays ? "30" : "" }
                    fill(); counted()
                }
                test.onChange = { t in
                    list.rules[i].test = tests[t]
                    if tests[t].wantsDays, Int(list.rules[i].value) == nil { list.rules[i].value = "30" }
                    fill(); counted()
                }
                value.onChange = { list.rules[i].value = String($0.prefix(200)); counted() }
                let less = Button(tr("–", context: "remove rule")) { list.rules.remove(at: i); fill(); counted() }
                let more = Button("+") { list.rules.insert(SmartPlaylist.Rule(), at: i + 1); fill(); counted() }
                (less.accessibilityLabel, more.accessibilityLabel) = (tr("Remove Rule"), tr("Add Rule"))
                less.isEnabled = list.rules.count > 1
                rules.addSubview(Stack(.horizontal, spacing: 8, alignment: .center, [Sized(field, Size(130, 24)), Sized(test, Size(160, 24)), value, unit, gap, Sized(less, Size(28, 24)), Sized(more, Size(28, 24))]).stretching(value))
            }
            rules.setNeedsLayout()
            scroller.setNeedsLayout()
        }
        // Limit to 25 songs chosen by …
        let limits = SmartPlaylist.Limit.allCases
        let limited = Checkbox(tr("Limit to"), state: list.limit > 0 ? .on : .off)
        let amount = TextField(String(list.limit > 0 ? list.limit : 25), placeholder: "")
        amount.accessibilityLabel = tr("Number of Songs")
        let by = PopUpButton(limits.map(\.title), selected: limits.firstIndex(of: list.limitBy) ?? 0) { list.limitBy = limits[$0]; counted() }
        by.accessibilityLabel = tr("Chosen by")
        func readLimit() { list.limit = (limited.state == .on) ? max(1, min(Int(amount.text.filter(\.isNumber)) ?? 25, 100_000)) : 0; (amount.isEnabled, by.isEnabled) = ((limited.state == .on), (limited.state == .on)); counted() }
        limited.onChange = { _ in readLimit() }
        amount.onChange = { _ in readLimit() }
        (amount.isEnabled, by.isEnabled) = ((limited.state == .on), (limited.state == .on))
        let limitRow = Stack(.horizontal, spacing: 8, alignment: .center, [limited, Sized(amount, Size(60, 24)), Label(tr("songs, chosen by"), font: Font(size: 13)), by, Spacer()])

        let ok = Button(old == nil ? tr("OK") : tr("Save"), style: .prominent) { [unowned sheet] in
            let text = name.text.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { return }
            list.name = String(text.prefix(200))
            sheet.close()
            done(list)
        }
        let cancel = Button(tr("Cancel")) { [unowned sheet] in sheet.close() }
        (ok.isDefault, cancel.isCancel, ok.isEnabled) = (true, true, !list.name.isEmpty)
        name.onChange = { ok.isEnabled = !$0.allSatisfy(\.isWhitespace) }
        let head = Stack(.horizontal, spacing: 8, alignment: .center, [Label(tr("Songs that match"), font: Font(size: 13)), match, Label(tr("of these rules:"), font: Font(size: 13)), Spacer()])
        let stack = Stack(.vertical, spacing: 14, insets: Insets(20), alignment: .fill, [
            Stack(.horizontal, spacing: 10, alignment: .center, [Label(tr("Name"), font: Font(size: 13)), name]).stretching(name), head, scroller, limitRow,
            Stack(.horizontal, spacing: 8, alignment: .center, [count, Spacer(), cancel, ok]),
        ]).stretching(scroller)
        stack.frame = Rect(size: size)
        sheet.content.addSubview(Filling(stack))
        fill(); counted()
        Application.shared.loop.schedule(after: 0) { sheet.focus(name) }
    }
}

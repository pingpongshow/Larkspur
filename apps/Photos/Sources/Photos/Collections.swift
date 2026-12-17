import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// An album that fills itself: every photo that matches its rules.
struct SmartAlbum: Codable, Equatable {
    enum Field: String, Codable, CaseIterable {
        case text, title, caption, keyword, camera, filename, album, kind, favorite, edited, date
        var title: String {
            switch self {
            case .text: tr("Any text")
            case .title: tr("Title")
            case .caption: tr("Caption")
            case .keyword: tr("Keyword")
            case .camera: tr("Camera")
            case .filename: tr("Filename")
            case .album: tr("Album")
            case .kind: tr("Kind")
            case .favorite: tr("Favorite")
            case .edited: tr("Edited")
            case .date: tr("Date taken")
            }
        }
    }
    enum Test: String, Codable, CaseIterable {
        case contains, lacks, isExactly, isPhoto, isVideo, isScreenshot, isTrue, isFalse, inLast, before, after
        var title: String {
            switch self {
            case .contains: tr("includes")
            case .lacks: tr("does not include")
            case .isExactly: tr("is", context: "text")
            case .isPhoto: tr("is a photo")
            case .isVideo: tr("is a video")
            case .isScreenshot: tr("is a screenshot")
            case .isTrue: tr("is", context: "true")
            case .isFalse: tr("is not")
            case .inLast: tr("is in the last")
            case .before: tr("is before")
            case .after: tr("is after")
            }
        }
        var wantsText: Bool { [.contains, .lacks, .isExactly].contains(self) }
        var wantsDays: Bool { self == .inLast }
        var wantsDate: Bool { self == .before || self == .after }
        static func choices(for field: Field) -> [Test] {
            switch field {
            case .kind: [.isPhoto, .isVideo, .isScreenshot]
            case .favorite, .edited: [.isTrue, .isFalse]
            case .date: [.inLast, .before, .after]
            default: [.contains, .lacks, .isExactly]
            }
        }
    }
    struct Rule: Codable, Equatable {
        var field = Field.text, test = Test.contains
        /// Words, a number of days, or a day as “2026-12-16”.
        var value = ""
    }
    var id = UUID().uuidString
    var name = ""
    var matchesAll = true
    var rules = [Rule()]

    /// Photos have their times as a clock showed them; days are counted in that clock too.
    static func day(_ text: String) -> Double? {
        let n = text.split(separator: "-").compactMap { Int($0) }
        guard n.count == 3 else { return nil }
        return Photo.calendar.date(from: DateComponents(year: n[0], month: n[1], day: n[2]))?.timeIntervalSince1970
    }
    static func dayText(_ time: Double) -> String {
        let c = Photo.calendar.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: time))
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
    func matches(_ p: Photo, _ albums: [String], now: Double = Photo.local(Date().timeIntervalSince1970)) -> Bool {
        guard !rules.isEmpty else { return false }
        let library = Library.shared, notes = library.notes(p.path)
        func holds(_ rule: Rule) -> Bool {
            let texts: [String]
            switch rule.field {
            case .kind: return rule.test == .isVideo ? p.isFilm : rule.test == .isScreenshot ? p.isScreenshot : !p.isFilm
            case .favorite: return library.isLoved(p.path) == (rule.test == .isTrue)
            case .edited: return (library.mine.edits[p.path] != nil) == (rule.test == .isTrue)
            case .date:
                switch rule.test {
                case .inLast: return Double(rule.value).map { p.taken >= now - $0 * 86400 } ?? false
                case .before: return Self.day(rule.value).map { p.taken < $0 } ?? false
                default: return Self.day(rule.value).map { p.taken >= $0 + 86400 } ?? false
                }
            case .text: texts = [p.name, p.camera, notes.title, notes.caption] + notes.keywords + albums
            case .title: texts = [notes.title]
            case .caption: texts = [notes.caption]
            case .keyword: texts = notes.keywords
            case .camera: texts = [p.camera]
            case .filename: texts = [p.name]
            case .album: texts = albums
            }
            let words = Photo.plain(rule.value.trimmingCharacters(in: .whitespaces)), plain = texts.map(Photo.plain)
            switch rule.test {
            case .lacks: return words.isEmpty || !plain.contains { $0.contains(words) }
            case .isExactly: return plain.contains(words)
            default: return words.isEmpty || plain.contains { $0.contains(words) }
            }
        }
        return matchesAll ? rules.allSatisfy(holds) : rules.contains(where: holds)
    }
}

/// Photos in the Trash that came from the library, for 30 days.
enum RecentlyDeleted {
    struct Item { var photo: Photo, origin: String, deleted: Double }
    static let days = 30.0
    /// Looks through the trash folders; slow, so not on the main thread.
    static func find(in trashes: [String], from folders: [String]) -> [Item] {
        let fm = FileManager.default, now = Date().timeIntervalSince1970
        let format = DateFormatter()
        (format.dateFormat, format.locale) = ("yyyy-MM-dd'T'HH:mm:ss", Locale(identifier: "en_US_POSIX"))
        var out: [Item] = []
        for trash in trashes {
            for name in (try? fm.contentsOfDirectory(atPath: trash + "/files")) ?? [] where Photo.isOne(name) {
                let path = trash + "/files/" + name
                guard let (origin, note) = Trash.origin(of: path), folders.contains(where: { origin.hasPrefix($0 + "/") }),
                      let text = try? String(contentsOfFile: note, encoding: .utf8),
                      let line = text.split(separator: "\n").first(where: { $0.hasPrefix("DeletionDate=") }),
                      let when = format.date(from: String(line.dropFirst(13)))?.timeIntervalSince1970, now - when < days * 86400 else { continue }
                var s = stat()
                guard stat(path, &s) == 0, s.st_mode & S_IFMT == S_IFREG, let photo = Photo.read(path, s, added: when) else { continue }
                out.append(Item(photo: photo, origin: origin, deleted: when))
            }
        }
        return out.sorted { $0.deleted > $1.deleted }
    }
    /// How many days are left before it is gone from here.
    static func daysLeft(_ item: Item) -> Int { max(1, Int((days - (Date().timeIntervalSince1970 - item.deleted) / 86400).rounded(.up))) }
}

/// Photos that are the same file more than once.
enum Duplicates {
    /// Sets of two or more, the same to the byte. Slow, so not on the main thread.
    static func find(_ photos: [Photo]) -> [[String]] {
        let fm = FileManager.default
        var out: [[String]] = []
        for (_, same) in Dictionary(grouping: photos.filter { $0.size > 0 }, by: \.size) where same.count > 1 {
            var sets: [[String]] = []
            for p in same {
                if let i = sets.firstIndex(where: { fm.contentsEqual(atPath: $0[0], andPath: p.path) }) { sets[i].append(p.path) } else { sets.append([p.path]) }
            }
            out += sets.filter { $0.count > 1 }
        }
        return out
    }
    /// The one that stays: a favourite, a changed one, one in more albums, or the first that came.
    static func keeper(_ set: [String], _ library: Library) -> String {
        func score(_ path: String) -> (Int, Int, Int, Double) {
            (library.isLoved(path) ? 1 : 0, library.mine.edits[path] != nil ? 1 : 0, library.mine.albums.filter { $0.photos.contains(path) }.count, -(library[path]?.added ?? 0))
        }
        return set.max { score($0) < score($1) } ?? set[0]
    }
}

/// The name, whether all or any rule must hold, and the rules, each a line.
enum SmartAlbumSheet {
    static func show(_ old: SmartAlbum?, on window: Window, _ done: @escaping (SmartAlbum) -> Void) {
        var album = old ?? SmartAlbum()
        let name = TextField(album.name, placeholder: tr("Smart Album Name"))
        name.accessibilityLabel = tr("Name")
        let match = PopUpButton([tr("all", context: "rules"), tr("any", context: "rules")], selected: album.matchesAll ? 0 : 1) { album.matchesAll = $0 == 0 }
        match.accessibilityLabel = tr("Photos that match")
        let rules = Stack(.vertical, spacing: 8, alignment: .fill), scroller = ScrollView(rules)
        let size = Size(640, 420)
        let sheet = Window(title: old == nil ? tr("New Smart Album") : tr("Edit Smart Album"), size: size, minimumSize: size, kind: .sheet(on: window))
        let count = Label("", font: Font(size: 12), isSecondary: true)
        func counted() {
            var names: [String: [String]] = [:]
            for a in Library.shared.mine.albums { for path in a.photos { names[path, default: []].append(a.name) } }
            let n = Library.shared.photos.filter { !Library.shared.isHidden($0.path) && album.matches($0, names[$0.path] ?? []) }.count
            count.text = tr("\(n) photos match", one: "\(n) photo matches", count: n)
        }
        func fill() {
            rules.subviews.forEach { $0.removeFromSuperview() }
            for (i, rule) in album.rules.enumerated() {
                let fields = SmartAlbum.Field.allCases, tests = SmartAlbum.Test.choices(for: rule.field)
                let field = PopUpButton(fields.map(\.title), selected: fields.firstIndex(of: rule.field) ?? 0)
                let test = PopUpButton(tests.map(\.title), selected: tests.firstIndex(of: rule.test) ?? 0)
                let words = TextField(rule.test.wantsText ? rule.value : "", placeholder: "")
                let days = TextField(rule.test.wantsDays ? rule.value : "30", placeholder: "")
                let daysWord = Label(tr("days", context: "in the last"), font: Font(size: 13))
                let start = SmartAlbum.day(rule.value) ?? Photo.local(Date().timeIntervalSince1970)
                let parts = Photo.calendar.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: start))
                let region = RegionSettings.store.settings.calendar
                let day = DateField(region.date(from: DateComponents(year: parts.year, month: parts.month, day: parts.day, hour: 12)) ?? Date())
                (field.accessibilityLabel, test.accessibilityLabel, words.accessibilityLabel, days.accessibilityLabel, day.accessibilityLabel) = (tr("Field"), tr("Test"), tr("Words"), tr("Days"), tr("Date"))
                let gap = Spacer()
                func shown(_ t: SmartAlbum.Test) {
                    words.isHidden = !t.wantsText
                    (days.isHidden, daysWord.isHidden) = (!t.wantsDays, !t.wantsDays)
                    day.isHidden = !t.wantsDate
                    gap.isHidden = t.wantsText
                    words.superview?.setNeedsLayout()
                }
                shown(rule.test)
                func read(_ t: SmartAlbum.Test) {
                    if t.wantsText { album.rules[i].value = words.text }
                    else if t.wantsDays { album.rules[i].value = String(max(1, Int(days.text.filter(\.isNumber)) ?? 30)) }
                    else if t.wantsDate { let d = region.dateComponents([.year, .month, .day], from: day.date); album.rules[i].value = String(format: "%04d-%02d-%02d", d.year!, d.month!, d.day!) }
                    else { album.rules[i].value = "" }
                }
                field.onChange = { f in
                    album.rules[i].field = fields[f]
                    let allowed = SmartAlbum.Test.choices(for: fields[f])
                    if !allowed.contains(album.rules[i].test) { album.rules[i].test = allowed[0]; album.rules[i].value = allowed[0].wantsDays ? "30" : "" }
                    fill(); counted()
                }
                test.onChange = { t in album.rules[i].test = tests[t]; shown(tests[t]); read(tests[t]); counted() }
                words.onChange = { _ in read(album.rules[i].test); counted() }
                days.onChange = { _ in read(album.rules[i].test); counted() }
                day.onChange = { _ in read(album.rules[i].test); counted() }
                if rule.test.wantsDays || rule.test.wantsDate { read(rule.test) }
                let less = Button(tr("–", context: "remove rule")) { album.rules.remove(at: i); fill(); counted() }
                let more = Button("+") { album.rules.insert(SmartAlbum.Rule(), at: i + 1); fill(); counted() }
                (less.accessibilityLabel, more.accessibilityLabel) = (tr("Remove Rule"), tr("Add Rule"))
                less.isEnabled = album.rules.count > 1
                rules.addSubview(Stack(.horizontal, spacing: 8, alignment: .center, [Sized(field, Size(130, 24)), Sized(test, Size(150, 24)), words, Sized(days, Size(56, 24)), daysWord, day, gap, Sized(less, Size(28, 24)), Sized(more, Size(28, 24))]).stretching(words))
            }
            rules.setNeedsLayout()
            scroller.setNeedsLayout()
        }
        let ok = Button(old == nil ? tr("OK") : tr("Save"), style: .prominent) { [unowned sheet] in
            let text = name.text.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { return }
            album.name = String(text.prefix(200))
            sheet.close()
            done(album)
        }
        let cancel = Button(tr("Cancel")) { [unowned sheet] in sheet.close() }
        (ok.isDefault, cancel.isCancel, ok.isEnabled) = (true, true, !album.name.isEmpty)
        name.onChange = { ok.isEnabled = !$0.allSatisfy(\.isWhitespace) }
        let head = Stack(.horizontal, spacing: 8, alignment: .center, [Label(tr("Photos that match"), font: Font(size: 13)), match, Label(tr("of these rules:"), font: Font(size: 13)), Spacer()])
        let stack = Stack(.vertical, spacing: 14, insets: Insets(20), alignment: .fill, [
            Stack(.horizontal, spacing: 10, alignment: .center, [Label(tr("Name"), font: Font(size: 13)), name]).stretching(name), head, scroller, Stack(.horizontal, spacing: 8, alignment: .center, [count, Spacer(), cancel, ok]),
        ]).stretching(scroller)
        stack.frame = Rect(size: size)
        sheet.content.addSubview(Filling(stack))
        fill(); counted()
        Application.shared.loop.schedule(after: 0) { sheet.focus(name) }
    }
}

import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurPages
import LarkspurSystem

struct Book: Codable, Equatable {
    var path: String, modified: Double, size: Int
    var title: String, author = "", about = "", added = Date().timeIntervalSince1970
    /// Why it can't be read, if so: `protected` or `unreadable`.
    var trouble: String?
    /// Its title and first page are yet to be found out.
    var isNew = false
    var isPDF: Bool { Self.ending(path) == "pdf" }
    /// Where its picture is kept. A changed file gets a new one.
    var cover: String { var h: UInt64 = 0xcbf29ce484222325; for b in "\(path)\(modified)\(size)".utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }; return String(h, radix: 16) + ".png" }
    static func ending(_ path: String) -> String { (path as NSString).pathExtension.lowercased() }
    static func isOne(_ path: String) -> Bool { ["epub", "pdf"].contains(ending(path)) }
    static func fold(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
    /// Without “The” and the like at the start, as on a shelf.
    var order: String {
        let t = Self.fold(title)
        for a in ["the ", "a ", "an "] where t.hasPrefix(a) && t.count > a.count { return String(t.dropFirst(a.count)) }
        return t
    }
}
/// A place in a book: a chapter and a place in its text, or a page.
struct Spot: Codable, Hashable, Comparable {
    var chapter = 0, offset = 0
    static func < (a: Spot, b: Spot) -> Bool { (a.chapter, a.offset) < (b.chapter, b.offset) }
}
struct Bookmark: Codable, Equatable { var spot: Spot, title: String, date = Date().timeIntervalSince1970 }
struct Note: Codable, Equatable {
    var id = UUID().uuidString
    var spot: Spot, end: Int, color: String, text: String, words: String
    var date = Date().timeIntervalSince1970
}
/// What the reader made of a book.
struct Reading: Codable, Equatable {
    var spot = Spot(), progress = 0.0, opened = 0.0, isFinished = false
    var bookmarks: [Bookmark] = [], notes: [Note] = []
    /// On the list of what to read next.
    var wantsToRead = false
    /// When it was finished, for the books of a year.
    var finished: Double?
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ k: CodingKeys, _ value: inout T) { if let v = try? c.decodeIfPresent(T.self, forKey: k) { value = v } }
        get(.spot, &spot); get(.progress, &progress); get(.opened, &opened); get(.isFinished, &isFinished)
        get(.bookmarks, &bookmarks); get(.notes, &notes); get(.wantsToRead, &wantsToRead)
        finished = try? c.decodeIfPresent(Double.self, forKey: .finished)
    }
}
struct Collection: Codable, Equatable {
    var id = UUID().uuidString
    var name: String
    var books: [String] = []
}

/// All books on this computer, and what their reader made of them.
final class Shelf {
    static let shared = Shelf()
    struct Mine: Codable, Equatable {
        var collections: [Collection] = [], readings: [String: Reading] = [:]
        /// Books that were opened and lie elsewhere.
        var loose: [String] = []
        /// Seconds of reading on each day, such as 2026-12-16.
        var days: [String: Double] = [:]
        init() {}
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            func get<T: Decodable>(_ k: CodingKeys, _ value: inout T) { if let v = try? c.decodeIfPresent(T.self, forKey: k) { value = v } }
            get(.collections, &collections); get(.readings, &readings); get(.loose, &loose); get(.days, &days)
        }
        mutating func follow(_ moves: [String: String]) {
            for (old, new) in moves { if let r = readings.removeValue(forKey: old) { readings[new] = r } }
            loose = loose.map { moves[$0] ?? $0 }
            for i in collections.indices { collections[i].books = collections[i].books.map { moves[$0] ?? $0 } }
        }
    }
    private(set) var books: [Book] = [], mine = Mine()
    private(set) var isScanning = false, hasLoaded = false
    private let observers = Observers()
    private let base: String, covers: String
    private var watches: [FolderWatch] = [], watched: Set<String> = [], again: EventLoop.Timer?, saving: EventLoop.Timer?, scans = 0
    private var loop: EventLoop { Application.shared.loop }

    private init() {
        let e = ProcessInfo.processInfo.environment, home = NSHomeDirectory()
        base = (e["XDG_DATA_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? home + "/.local/share") + "/larkspur/books"
        covers = (e["XDG_CACHE_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? home + "/.cache") + "/larkspur/books"
        for p in [base, covers] { try? FileManager.default.createDirectory(atPath: p, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }
    }
    func observe(_ run: @escaping () -> Void) -> Observation { observers.add(run) }
    private func changed() { observers.tell() }
    subscript(path: String) -> Book? { books.first { $0.path == path } }
    static var home: String { (UserFolder.documents.path ?? NSHomeDirectory() + "/Documents") + "/Books" }
    static var folders: [String] { [home] + BookSettings.now.folders }

    // MARK: Reading

    func start() {
        let file = base + "/library.json", own = base + "/reading.json"
        loop.inBackground({ () -> ([Book], Mine?) in
            let d = JSONDecoder(), mine = FileManager.default.contents(atPath: own), read = mine.flatMap { try? d.decode(Mine.self, from: $0) }
            // What can't be read is kept for whoever can.
            if mine != nil, read == nil { try? FileManager.default.moveItem(atPath: own, toPath: own + ".broken") }
            return (FileManager.default.contents(atPath: file).flatMap { try? d.decode([Book].self, from: $0) } ?? [], read)
        }) { [self] books, read in
            if let read { mine = read }
            self.books = books
            hasLoaded = true
            changed()
            look()
        }
    }
    /// Looks for books that came, went or changed.
    func look() {
        again?.cancel(); again = nil
        scans += 1
        isScanning = true
        let me = scans, known = Dictionary(books.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a }), folders = Self.folders, loose = mine.loose, covers = covers
        loop.inBackground({ () -> ([Book], Set<String>) in
            var found: [Book] = [], watched = Set(folders), seen: Set<String> = []
            func take(_ path: String) {
                var info = stat()
                guard !seen.contains(path), stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return }
                seen.insert(path)
                let modified = Double(info.st_mtim.tv_sec) + Double(info.st_mtim.tv_nsec) / 1e9
                if let k = known[path], k.modified == modified, k.size == Int(info.st_size) { return found.append(k) }
                var b = Book(path: path, modified: modified, size: Int(info.st_size), title: ((path as NSString).lastPathComponent as NSString).deletingPathExtension)
                if let k = known[path] { b.added = k.added }
                if b.isPDF { b.isNew = true } else { Self.read(&b, covers) }
                found.append(b)
            }
            for folder in folders {
                guard let all = FileManager.default.enumerator(atPath: folder) else { continue }
                while let next = all.nextObject() as? String {
                    let name = (next as NSString).lastPathComponent, isFolder = all.fileAttributes?[.type] as? FileAttributeType == .typeDirectory
                    if name.hasPrefix(".") { if isFolder { all.skipDescendants() }; continue }
                    if isFolder { if watched.count < 400 { watched.insert(folder + "/" + next) } } else if Book.isOne(name) { take(folder + "/" + next) }
                }
            }
            loose.forEach(take)
            return (found, watched)
        }) { [self] found, folders in
            guard me == scans else { return }
            isScanning = false
            let old = books, moves = Self.moves(from: old, to: found)
            if !moves.isEmpty { mine.follow(moves); saveMine() }
            books = found.sorted { $0.order < $1.order }
            if books != old { save() }
            if folders != watched {
                watched = folders
                watches = folders.map { FolderWatch($0) { [unowned self] in look(after: 1) } }
            }
            changed()
            readPDFs()
        }
    }
    private func look(after seconds: Double) { again?.cancel(); again = loop.schedule(after: seconds) { [unowned self] in look() } }
    /// A file that is gone and a new one with the same book in it are one that was moved.
    static func moves(from old: [Book], to new: [Book]) -> [String: String] {
        let had = Set(old.map(\.path)), has = Set(new.map(\.path))
        var came = Dictionary(grouping: new.filter { !had.contains($0.path) }) { "\($0.size) \($0.modified)" }, moves: [String: String] = [:]
        for b in old where !has.contains(b.path) { if let to = came["\(b.size) \(b.modified)"]?.popLast() { moves[b.path] = to.path } }
        return moves
    }
    private static func read(_ b: inout Book, _ covers: String) {
        switch Epub.open(b.path) {
        case .failure(let t): b.trouble = t == .protected ? "protected" : "unreadable"
        case .success(let e):
            if !e.title.isEmpty { b.title = e.title }
            if e.isLocked { b.trouble = "protected" }
            (b.author, b.about) = (e.author, String(e.about.prefix(3000)))
            if let c = e.cover.flatMap(e.data), let r = try? PictureFile.read(c, fitting: 480, 720).get().frames.first { _ = r.write(to: covers + "/" + b.cover, as: .png) }
        }
    }
    /// Those are read by a program of their own, one after the other.
    private var reader: PageReader?
    private func readPDFs() {
        guard reader == nil, let b = books.first(where: \.isNew) else { return }
        let reader = PageReader(b.path), to = covers + "/" + b.cover
        self.reader = reader
        func done(_ edit: (inout Book) -> Void) {
            self.reader = nil
            if let i = books.firstIndex(where: { $0.path == b.path && $0.modified == b.modified }) { books[i].isNew = false; edit(&books[i]) }
            books.sort { $0.order < $1.order }
            save(); changed(); readPDFs()
        }
        reader.ask(["open", ""], { try? JSONDecoder().decode(PDFInfo.self, from: $0) }) { answer in
            guard case .success(let info) = answer, let first = info.pages.first, first.width > 0, first.height > 0 else {
                if case .failure(.said("password")) = answer { return done { _ in } }
                return done { $0.trouble = "unreadable" }
            }
            let f = min(480 / first.width, 720 / first.height), w = max(1, Int(first.width * f)), h = max(1, Int(first.height * f))
            reader.ask(["render", "0", "0", "\(f)", "0", "0", "\(w)", "\(h)"], { $0.withUnsafeBytes { $0.count >= w * h * 4 && Image.write($0.baseAddress!, width: w, height: h, to: to, as: .png) } }) { _ in
                done { b in
                    // Many only have the name of the file they were made from.
                    let t = info.title.trimmingCharacters(in: .whitespacesAndNewlines)
                    if t.count > 2, !t.hasPrefix("Microsoft"), !t.lowercased().hasSuffix(".doc"), !t.lowercased().hasSuffix(".docx"), t.lowercased() != "untitled" { b.title = t }
                    b.author = info.author.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
        }
    }
    private func save() {
        let books = books, file = base + "/library.json"
        loop.inBackground({ if let d = try? JSONEncoder().encode(books) { try? d.write(to: URL(fileURLWithPath: file), options: .atomic) } }) { _ in }
    }
    private func saveMine() { saving?.cancel(); saving = loop.schedule(after: 0.5) { [unowned self] in saveNow() } }
    func saveNow() {
        guard saving != nil else { return }
        saving?.cancel(); saving = nil
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
        if let d = try? e.encode(mine) { try? d.write(to: URL(fileURLWithPath: base + "/reading.json"), options: .atomic) }
    }

    // MARK: Covers

    private var pictures: [String: Image?] = [:], asked: Set<String> = []
    func picture(_ b: Book) -> Image? {
        let name = b.cover
        if let p = pictures[name] { return p }
        guard !b.isNew, asked.insert(name).inserted else { return nil }
        let path = covers + "/" + name
        loop.inBackground({ Image(path: path, fitting: 480, 720) }) { [self] i in pictures[name] = .some(i); asked.remove(name); changed() }
        return nil
    }

    // MARK: What the reader makes

    private func change(_ edit: (inout Mine) -> Void) { let old = mine; edit(&mine); if mine != old { saveMine(); changed() } }
    func reading(_ path: String) -> Reading { mine.readings[path] ?? Reading() }
    func edit(_ path: String, _ edit: (inout Reading) -> Void) {
        var r = reading(path)
        let was = r.isFinished
        edit(&r)
        if r.isFinished != was { r.finished = r.isFinished ? Date().timeIntervalSince1970 : nil }
        if r.isFinished { r.wantsToRead = false }
        change { $0.readings[path] = r }
    }

    // MARK: Reading goals

    static func day(_ date: Date = Date()) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
    /// Time spent reading, counted while a book is in front and being read.
    func addReading(_ seconds: Double) { change { $0.days[Self.day(), default: 0] += seconds } }
    var secondsToday: Double { mine.days[Self.day()] ?? 0 }
    /// Days in a row up to today, or up to yesterday if today has not reached it yet, on which the goal was met.
    func streak(goal minutes: Int) -> (now: Int, best: Int) {
        let need = Double(minutes * 60), calendar = Calendar.current
        var now = 0, date = Date()
        if (mine.days[Self.day(date)] ?? 0) < need { date = calendar.date(byAdding: .day, value: -1, to: date)! }
        while (mine.days[Self.day(date)] ?? 0) >= need { now += 1; date = calendar.date(byAdding: .day, value: -1, to: date)! }
        // The longest of all, from the days that are known.
        var best = now, run = 0, last: Date?
        for key in mine.days.keys.sorted() where mine.days[key]! >= need {
            guard let d = Self.date(key) else { continue }
            run = last.map { calendar.dateComponents([.day], from: $0, to: d).day == 1 } == true ? run + 1 : 1
            best = max(best, run)
            last = d
        }
        return (now, best)
    }
    static func date(_ day: String) -> Date? {
        let p = day.split(separator: "-").compactMap { Int($0) }
        return p.count == 3 ? Calendar.current.date(from: DateComponents(year: p[0], month: p[1], day: p[2])) : nil
    }
    /// The books finished this year, the latest first.
    var finishedThisYear: [Book] {
        let year = Calendar.current.component(.year, from: Date())
        return books.filter { b in reading(b.path).finished.map { Calendar.current.component(.year, from: Date(timeIntervalSince1970: $0)) == year } ?? false }
            .sorted { (reading($0.path).finished ?? 0) > (reading($1.path).finished ?? 0) }
    }
    func collection(_ id: String) -> Collection? { mine.collections.first { $0.id == id } }
    @discardableResult func makeCollection(_ name: String, _ books: [String] = []) -> String {
        let all = Set(mine.collections.map(\.name)), free = all.contains(name) ? (2...).lazy.map { "\(name) \($0)" }.first { !all.contains($0) }! : name
        let new = Collection(name: free, books: books)
        change { $0.collections.append(new) }
        return new.id
    }
    func editCollection(_ id: String, _ edit: (inout Collection) -> Void) { change { m in if let i = m.collections.firstIndex(where: { $0.id == id }) { edit(&m.collections[i]) } } }
    func add(_ paths: [String], toCollection id: String) { editCollection(id) { c in let known = Set(c.books); c.books += paths.filter { !known.contains($0) } } }
    func removeCollection(_ id: String) { change { $0.collections.removeAll { $0.id == id } } }
    /// A book that lies elsewhere stays there and is remembered.
    func remember(_ path: String) -> Book? {
        if let b = self[path] { return b }
        guard Book.isOne(path), FileManager.default.fileExists(atPath: path) else { return nil }
        if !Self.folders.contains(where: { path.hasPrefix($0 + "/") }) { change { $0.loose.append(path) } }
        look()
        return Book(path: path, modified: 0, size: 0, title: ((path as NSString).lastPathComponent as NSString).deletingPathExtension)
    }
    func forget(_ path: String) { change { $0.loose.removeAll { $0 == path } }; look() }

    /// Copies books into the folder for them.
    func add(_ paths: [String], _ done: @escaping (_ added: [String], _ problem: String?) -> Void) {
        let folders = Self.folders, home = Self.home
        loop.inBackground({ () -> ([String], String?) in
            var added: [String] = [], problem: String?
            let fm = FileManager.default
            try? fm.createDirectory(atPath: home, withIntermediateDirectories: true)
            for path in paths where Book.isOne(path) {
                if folders.contains(where: { path.hasPrefix($0 + "/") }) { added.append(path); continue }
                let name = (path as NSString).lastPathComponent, bare = (name as NSString).deletingPathExtension, ending = (name as NSString).pathExtension
                var to = home + "/" + name, n = 2, isThere = false
                while fm.fileExists(atPath: to) {
                    if fm.contentsEqual(atPath: path, andPath: to) { isThere = true; break }
                    to = home + "/\(bare) \(n).\(ending)"; n += 1
                }
                if isThere { added.append(to); continue }
                do { try fm.copyItem(atPath: path, toPath: to); added.append(to) } catch { try? fm.removeItem(atPath: to); problem = tr("“\(name)” could not be copied. Is there enough space?") }
            }
            return (added, problem)
        }) { [self] added, problem in look(); done(added, problem) }
    }
    func trash(_ paths: [String], _ done: @escaping (_ left: [String]) -> Void) {
        loop.inBackground({ paths.filter { Trash.move($0) == nil } }) { [self] left in
            let gone = Set(paths).subtracting(left)
            books.removeAll { gone.contains($0.path) }
            changed(); look(); done(left)
        }
    }
}

/// What is known about a PDF file once it is open.
struct PDFInfo: Decodable {
    struct Page: Decodable { var width, height: Double, label: String }
    struct Entry: Decodable { var title: String, level: Int, page: Int? }
    var pages: [Page], title, author: String, mayCopy: Bool, outline: [Entry]
}

struct BookSettings: Codable, Equatable {
    /// How pages look.
    struct Look: Codable, Equatable {
        var theme = "auto", font = "book", size = 18.0, spacing = 1.5, isJustified = true, columns = 0
    }
    /// What the user means to read: minutes each day, books each year.
    struct Goals: Codable, Equatable { var isOn = true, minutes = 5, books = 3 }
    var goals = Goals()
    /// The library as covers, or as a list.
    var isList = false
    var folders: [String] = []
    var showsSidebar = true, tile = 150.0, place = "home", order = "opened"
    var look = Look(), showsContents = false

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self), d = BookSettings()
        func get<T: Decodable>(_ k: CodingKeys, _ usual: T) -> T { (try? c.decodeIfPresent(T.self, forKey: k)) ?? usual }
        (folders, showsSidebar, tile, place) = (get(.folders, d.folders), get(.showsSidebar, true), min(320, max(90, get(.tile, d.tile))), get(.place, d.place))
        (order, look, showsContents) = (get(.order, d.order), get(.look, d.look), get(.showsContents, false))
        (goals, isList) = (get(.goals, d.goals), get(.isList, false))
        goals.minutes = min(1440, max(1, goals.minutes)); goals.books = min(999, max(1, goals.books))
        look.size = min(48, max(10, look.size)); look.spacing = min(2.4, max(1, look.spacing))
    }
    private static let store = SettingsStore("books", initial: BookSettings())
    static var now: BookSettings { store.settings }
    static func change(_ edit: (inout BookSettings) -> Void) { store.change(edit) }
}

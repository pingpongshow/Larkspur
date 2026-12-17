import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

struct Album: Codable, Equatable {
    var id = UUID().uuidString
    var name: String
    var photos: [String] = []
    /// How it is shown; nil keeps the order they were put in.
    var sort: AlbumSort?
}
enum AlbumSort: String, Codable, CaseIterable { case oldest, newest, title }

/// All photos on this computer, and what their user made of them.
final class Library {
    static let shared = Library()

    struct Mine: Codable, Equatable {
        /// What was changed about a photo, and where its original is.
        struct Edit: Codable, Equatable { var look: Look, original: String, name: String, taken: Double }
        var albums: [Album] = [], loved: Set<String> = [], edits: [String: Edit] = [:]
        /// Those that are only seen in the album Hidden.
        var hidden: Set<String> = []
        /// Titles, captions, keywords and corrected times.
        var notes: [String: Notes] = [:]
        var smart: [SmartAlbum] = []

        init() {}
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            albums = try c.decodeIfPresent([Album].self, forKey: .albums) ?? []
            loved = try c.decodeIfPresent(Set<String>.self, forKey: .loved) ?? []
            edits = try c.decodeIfPresent([String: Edit].self, forKey: .edits) ?? [:]
            hidden = (try? c.decodeIfPresent(Set<String>.self, forKey: .hidden)) ?? []
            notes = (try? c.decodeIfPresent([String: Notes].self, forKey: .notes)) ?? [:]
            smart = (try? c.decodeIfPresent([SmartAlbum].self, forKey: .smart)) ?? []
        }

        /// Files that went elsewhere keep what is known of them.
        mutating func follow(_ moves: [String: String]) {
            for (old, new) in moves {
                if loved.remove(old) != nil { loved.insert(new) }
                if hidden.remove(old) != nil { hidden.insert(new) }
                if let e = edits.removeValue(forKey: old) { edits[new] = e }
                if let n = notes.removeValue(forKey: old) { notes[new] = n }
            }
            for i in albums.indices { albums[i].photos = albums[i].photos.map { moves[$0] ?? $0 } }
        }
    }
    /// What the user wrote about a photo.
    struct Notes: Codable, Equatable {
        var title = "", caption = "", keywords: [String] = []
        /// When it was taken, if the camera's clock was wrong.
        var taken: Double?
        var isEmpty: Bool { self == Notes() }
        init() {}
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
            caption = (try? c.decodeIfPresent(String.self, forKey: .caption)) ?? ""
            keywords = (try? c.decodeIfPresent([String].self, forKey: .keywords)) ?? []
            taken = try? c.decodeIfPresent(Double.self, forKey: .taken)
        }
    }
    /// In order of time.
    private(set) var photos: [Photo] = [], mine = Mine()
    private(set) var isScanning = false, hasLoaded = false
    private var places: [String: Int] = [:], texts: [String: String] = [:]
    private let observers = Observers()
    private let base: String
    private var originals: String { base + "/originals" }
    private var watches: [FolderWatch] = [], watched: Set<String> = [], again: EventLoop.Timer?, saving: EventLoop.Timer?, scan: Scan?
    private var loop: EventLoop { Application.shared.loop }

    private init() {
        let data = ProcessInfo.processInfo.environment["XDG_DATA_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory() + "/.local/share"
        base = data + "/larkspur/photos"
        try? FileManager.default.createDirectory(atPath: base + "/originals", withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
    func observe(_ run: @escaping () -> Void) -> Observation { observers.add(run) }
    private func changed() { texts = [:]; observers.tell() }

    subscript(path: String) -> Photo? { places[path].map { photos[$0] } }
    func find(_ paths: [String]) -> [Photo] { paths.compactMap { self[$0] } }
    private func set(_ new: [Photo]) {
        // A time the user corrected is the time.
        let notes = mine.notes
        photos = new.map { p in
            var p = p
            if let t = notes[p.path]?.taken { if p.original == nil { p.original = p.taken }; p.taken = t } else if let o = p.original { (p.taken, p.original) = (o, nil) }
            return p
        }.sorted(by: Photo.isBefore)
        places = Dictionary(photos.enumerated().map { ($1.path, $0) }, uniquingKeysWith: { a, _ in a })
    }
    func matches(_ p: Photo, _ words: [String]) -> Bool {
        if words.isEmpty { return true }
        if texts.isEmpty {
            var names: [String: [String]] = [:]
            for a in mine.albums { for path in a.photos { names[path, default: []].append(a.name) } }
            for (path, n) in mine.notes { names[path, default: []] += [n.title, n.caption] + n.keywords }
            texts = Dictionary(photos.map { ($0.path, $0.text(albums: names[$0.path] ?? [])) }, uniquingKeysWith: { a, _ in a })
        }
        let text = texts[p.path] ?? ""
        return words.allSatisfy(text.contains)
    }

    // MARK: Reading

    func start() {
        let file = base + "/library.json", own = base + "/albums.json"
        loop.inBackground({ () -> ([Photo], Mine?) in
            let d = JSONDecoder(), mine = FileManager.default.contents(atPath: own), read = mine.flatMap { try? d.decode(Mine.self, from: $0) }
            // What can't be read is kept for whoever can.
            if mine != nil, read == nil { try? FileManager.default.moveItem(atPath: own, toPath: own + ".broken") }
            return (FileManager.default.contents(atPath: file).flatMap { try? d.decode([Photo].self, from: $0) } ?? [], read)
        }) { [self] photos, read in
            if let read { mine = read }
            set(photos)
            hasLoaded = true
            changed()
            look()
        }
    }
    static var folders: [String] { [UserFolder.pictures.path ?? NSHomeDirectory() + "/Pictures"] + PhotoSettings.now.folders }

    /// Looks for photos that came, went or changed.
    func look() {
        again?.cancel(); again = nil
        scan?.isCancelled = true
        let new = Scan(Self.folders, photos)
        (scan, isScanning) = (new, true)
        let loop = loop
        Thread.detachNewThread { [self] in
            new.run { some in loop.post { [self] in if scan === new { set(some); changed() } } }
            loop.post { [self] in if scan === new { finish(new) } }
        }
    }
    private func finish(_ s: Scan) {
        (scan, isScanning) = (nil, false)
        // One that was changed here meanwhile is known better than it was found.
        if busy > 0 { return look(after: 1) }
        let moves = Self.moves(from: s.known, to: s.found)
        if !moves.isEmpty { mine.follow(moves); saveMine() }
        let isNew = s.found != s.known
        set(s.found)
        if isNew { save() }
        if s.watched != watched {
            watched = s.watched
            watches = s.watched.map { FolderWatch($0) { [unowned self] in look(after: 1.5) } }
        }
        changed()
    }
    private func look(after seconds: Double) {
        again?.cancel()
        again = loop.schedule(after: seconds) { [unowned self] in look() }
    }
    /// A file that is gone and a new one that is the same otherwise are one that was moved.
    static func moves(from old: [Photo], to new: [Photo]) -> [String: String] {
        let oldPaths = Set(old.map(\.path)), newPaths = Set(new.map(\.path))
        func same(_ p: Photo) -> String { "\(p.size) \(p.isSure ? p.taken : p.modified) \(p.duration) \(p.camera)" }
        var came = Dictionary(grouping: new.filter { !oldPaths.contains($0.path) }, by: same), moves: [String: String] = [:]
        for p in old where !newPaths.contains(p.path) { if let to = came[same(p)]?.popLast() { moves[p.path] = to.path } }
        return moves
    }
    private func save() {
        let photos = photos, file = base + "/library.json"
        loop.inBackground({ if let d = try? JSONEncoder().encode(photos) { try? d.write(to: URL(fileURLWithPath: file), options: .atomic) } }) { _ in }
    }
    private func saveMine() {
        saving?.cancel()
        saving = loop.schedule(after: 0.5) { [unowned self] in saveNow() }
    }
    func saveNow() {
        guard saving != nil else { return }
        saving?.cancel(); saving = nil
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
        if let d = try? e.encode(mine) { try? d.write(to: URL(fileURLWithPath: base + "/albums.json"), options: .atomic) }
    }

    // MARK: What the user makes

    private func change(_ edit: (inout Mine) -> Void) { let old = mine; edit(&mine); if mine != old { saveMine(); changed() } }
    func isLoved(_ path: String) -> Bool { mine.loved.contains(path) }
    func isHidden(_ path: String) -> Bool { mine.hidden.contains(path) }
    func hide(_ paths: [String], _ on: Bool) { change { m in if on { m.hidden.formUnion(paths) } else { m.hidden.subtract(paths) } } }
    func notes(_ path: String) -> Notes { mine.notes[path] ?? Notes() }
    func setNotes(_ path: String, _ edit: (inout Notes) -> Void) {
        let old = notes(path)
        var new = old
        edit(&new)
        guard new != old else { return }
        change { $0.notes[path] = new.isEmpty ? nil : new }
        if new.taken != old.taken { set(photos); save(); changed() }
    }
    /// Moves when they were taken by the same time, such as for a camera that was set to another zone.
    func shiftTime(_ paths: [String], by seconds: Double) {
        let some = find(paths)
        change { m in for p in some { var n = m.notes[p.path] ?? Notes(); n.taken = p.taken + seconds; if n.taken == p.original { n.taken = nil }; m.notes[p.path] = n.isEmpty ? nil : n } }
        set(photos)
        save(); changed()
    }
    /// Makes each set of the same photo one: the others go to the Trash, and what was known of them stays with the one that is kept.
    func merge(_ sets: [[String]], _ done: @escaping (_ left: [String]) -> Void) {
        let keeps = sets.map { Duplicates.keeper($0, self) }
        var gone: [String] = []
        change { m in
            for (set, keep) in zip(sets, keeps) {
                let others = set.filter { $0 != keep }
                gone += others
                if others.contains(where: m.loved.contains) { m.loved.insert(keep) }
                if !set.allSatisfy(m.hidden.contains) { m.hidden.remove(keep) }
                for i in m.albums.indices where m.albums[i].photos.contains(where: others.contains) {
                    let had = m.albums[i].photos.contains(keep)
                    m.albums[i].photos = m.albums[i].photos.compactMap { others.contains($0) ? (had ? nil : keep) : $0 }
                    var seen = Set<String>()
                    m.albums[i].photos = m.albums[i].photos.filter { seen.insert($0).inserted }
                }
                var n = m.notes[keep] ?? Notes()
                for other in others { if let o = m.notes[other] {
                    if n.title.isEmpty { n.title = o.title }
                    if n.caption.isEmpty { n.caption = o.caption }
                    n.keywords += o.keywords.filter { !n.keywords.contains($0) }
                } }
                m.notes[keep] = n.isEmpty ? nil : n
            }
        }
        trash(gone, done)
    }
    /// Makes a copy next to each, with what was written about it.
    func duplicate(_ paths: [String], _ done: @escaping (_ made: [String]) -> Void) {
        loop.inBackground({ () -> [(String, String)] in
            let fm = FileManager.default
            return paths.compactMap { path in
                let folder = (path as NSString).deletingLastPathComponent, name = (path as NSString).lastPathComponent
                let bare = (name as NSString).deletingPathExtension, ending = (name as NSString).pathExtension
                var to = "\(folder)/\(bare) \(tr("copy", context: "file name")).\(ending)", n = 2
                while fm.fileExists(atPath: to) { to = "\(folder)/\(bare) \(tr("copy", context: "file name")) \(n).\(ending)"; n += 1 }
                return (try? fm.copyItem(atPath: path, toPath: to)) == nil ? nil : (path, to)
            }
        }) { [self] made in
            change { m in for (from, to) in made {
                if m.loved.contains(from) { m.loved.insert(to) }
                if let n = m.notes[from] { m.notes[to] = n }
                for i in m.albums.indices { if let at = m.albums[i].photos.firstIndex(of: from) { m.albums[i].photos.insert(to, at: at + 1) } }
            } }
            look()
            done(made.map(\.1))
        }
    }
    func smartAlbum(_ id: String) -> SmartAlbum? { mine.smart.first { $0.id == id } }
    func saveSmart(_ album: SmartAlbum) { change { m in if let i = m.smart.firstIndex(where: { $0.id == album.id }) { m.smart[i] = album } else { m.smart.append(album) } } }
    func removeSmart(_ id: String) { change { $0.smart.removeAll { $0.id == id } } }
    func love(_ paths: [String], _ on: Bool) { change { m in if on { m.loved.formUnion(paths) } else { m.loved.subtract(paths) } } }
    func album(_ id: String) -> Album? { mine.albums.first { $0.id == id } }
    @discardableResult func makeAlbum(_ name: String, _ photos: [String] = []) -> String {
        let all = Set(mine.albums.map(\.name)), free = all.contains(name) ? (2...).lazy.map { "\(name) \($0)" }.first { !all.contains($0) }! : name
        let new = Album(name: free, photos: photos)
        change { $0.albums.append(new) }
        return new.id
    }
    func edit(_ id: String, _ edit: (inout Album) -> Void) { change { m in if let i = m.albums.firstIndex(where: { $0.id == id }) { edit(&m.albums[i]) } } }
    /// A photo is in an album once.
    func add(_ paths: [String], to id: String) { edit(id) { a in let known = Set(a.photos); a.photos += paths.filter { !known.contains($0) } } }
    func removeAlbum(_ id: String) { change { $0.albums.removeAll { $0.id == id } } }

    /// Copies files into the folder for pictures. Folders come with the photos in them.
    func add(_ paths: [String], _ done: @escaping (_ added: [String], _ problem: String?) -> Void) {
        let folders = Self.folders, home = folders[0]
        loop.inBackground({ () -> ([String], String?) in
            var added: [String] = [], problem: String?
            let fm = FileManager.default
            try? fm.createDirectory(atPath: home, withIntermediateDirectories: true)
            func take(_ path: String) {
                if folders.contains(where: { path.hasPrefix($0 + "/") }) { added.append(path); return }
                let name = (path as NSString).lastPathComponent, bare = (name as NSString).deletingPathExtension, ending = (name as NSString).pathExtension
                var to = home + "/" + name, n = 2
                while fm.fileExists(atPath: to) {
                    // The same one again, such as from a camera that still has the old ones.
                    if fm.contentsEqual(atPath: path, andPath: to) { added.append(to); return }
                    to = home + "/\(bare) \(n).\(ending)"; n += 1
                }
                do { try fm.copyItem(atPath: path, toPath: to); added.append(to) } catch { try? fm.removeItem(atPath: to); problem = tr("“\(name)” could not be copied. Is there enough space?") }
            }
            for path in paths {
                var isFolder: ObjCBool = false
                guard fm.fileExists(atPath: path, isDirectory: &isFolder) else { continue }
                if !isFolder.boolValue { if Photo.isOne(path) { take(path) }; continue }
                guard let all = fm.enumerator(atPath: path) else { continue }
                while let next = all.nextObject() as? String { if Photo.isOne(next), !next.split(separator: "/").contains(where: { $0.hasPrefix(".") }) { take(path + "/" + next) } }
            }
            return (added, problem)
        }) { [self] added, problem in look(); done(added, problem) }
    }
    /// Photos that go to the Trash go as they are, and can come back so.
    func trash(_ paths: [String], _ done: @escaping (_ left: [String]) -> Void) {
        loop.inBackground({ paths.filter { Trash.move($0) == nil } }) { [self] left in
            let gone = Set(paths).subtracting(left)
            set(photos.filter { !gone.contains($0.path) })
            changed(); look(); done(left)
        }
    }

    // MARK: Corrections

    private var busy = 0
    /// The file that corrections start from.
    func source(_ path: String) -> String { mine.edits[path].map { originals + "/" + $0.original } ?? path }
    func look(of path: String) -> Look { mine.edits[path]?.look ?? Look() }
    static func format(_ path: String) -> Image.Format? { switch Photo.ending(path) { case "png": .png; case "jpg", "jpeg", "jpe": .jpeg; case "webp": .webp; default: nil } }

    /// Writes a photo as it is to look. What it was like at first is kept aside.
    func apply(_ look: Look, to photo: Photo, _ done: @escaping (_ path: String?, _ problem: SafeFile.Problem?) -> Void) {
        let old = mine.edits[photo.path]
        guard look != (old?.look ?? Look()) else { return done(photo.path, nil) }
        if look.isNothing { return revert(photo, done) }
        busy += 1
        let path = photo.path, originals = originals, kept = old?.original ?? UUID().uuidString + "." + Photo.ending(path)
        loop.inBackground({ () -> Result<(String, Photo), SafeFile.Problem> in
            let fm = FileManager.default, original = originals + "/" + kept
            func fail(_ why: String) -> Result<(String, Photo), SafeFile.Problem> {
                if old == nil { try? fm.removeItem(atPath: original) }
                return .failure(SafeFile.Problem(title: tr("“\(photo.name)” can’t be changed."), message: why))
            }
            if old == nil { do { try fm.copyItem(atPath: path, toPath: original) } catch { return fail(tr("There is not enough room to keep its original.")) } }
            guard let before = fm.contents(atPath: original) else { return fail(tr("Its original can’t be read.")) }
            // Those that can't be written as what they are become JPEG.
            let name = old?.name ?? photo.name, folder = (path as NSString).deletingLastPathComponent
            let format = Self.format(name), bare = folder + "/" + (name as NSString).deletingPathExtension
            var to = path
            if format == nil, Self.format(path) == nil { to = bare + ".jpg"; var n = 2; while fm.fileExists(atPath: to) { to = "\(bare) \(n).jpg"; n += 1 } }
            var data: Data?
            if format == .jpeg, look.isOnlyTurned { data = PictureNotes.turning(before, to: PictureNotes.orientation(of: before).then(look.orientation)) }
            if data == nil {
                guard case .success(let found) = PictureFile.read(original), let first = found.frames.first else { return fail(tr("Its picture can’t be read.")) }
                guard found.frames.count == 1 else { return fail(tr("It moves, and only pictures that stand still can be changed.")) }
                let temporary = originals + "/.\(UUID().uuidString)"
                defer { unlink(temporary) }
                let out = Render.make(first, look), kind = format ?? .jpeg
                guard out.write(to: temporary, as: kind, quality: 94), let new = fm.contents(atPath: temporary) else { return fail(tr("There is not enough room for it.")) }
                data = kind == .jpeg ? PictureNotes.copying(from: before, into: new) : kind == .png ? PictureNotes.copying(fromPNG: before, into: new) : new
            }
            do { try SafeFile.write(data!, to: to) } catch let p as SafeFile.Problem { _ = fail(""); return .failure(p) } catch { return fail("\(error.localizedDescription)") }
            if to != path { unlink(path) }
            var s = stat()
            guard stat(to, &s) == 0 else { return fail(tr("It is gone.")) }
            var new = photo
            (new.path, new.modified, new.size) = (to, Photo.modified(s), Int(s.st_size))
            return .success((path, new))
        }) { [self] result in
            busy -= 1
            switch result {
            case .success((let before, let new)):
                replace(before, new) { $0.edits[new.path] = .init(look: look, original: kept, name: old?.name ?? photo.name, taken: photo.taken) }
                done(new.path, nil)
            case .failure(let problem): done(nil, problem)
            }
        }
    }
    /// Puts the original back.
    func revert(_ photo: Photo, _ done: @escaping (_ path: String?, _ problem: SafeFile.Problem?) -> Void) {
        guard let edit = mine.edits[photo.path] else { return done(photo.path, nil) }
        busy += 1
        let path = photo.path, original = originals + "/" + edit.original
        loop.inBackground({ () -> Result<Photo, SafeFile.Problem> in
            let fm = FileManager.default, folder = (path as NSString).deletingLastPathComponent
            guard let data = fm.contents(atPath: original) else { return .failure(SafeFile.Problem(title: tr("“\(photo.name)” can’t be put back."), message: tr("Its original is gone."))) }
            var to = path
            if Photo.ending(edit.name) != Photo.ending(path) {
                let bare = (edit.name as NSString).deletingPathExtension, ending = (edit.name as NSString).pathExtension
                to = folder + "/" + edit.name
                var n = 2; while fm.fileExists(atPath: to) { to = "\(folder)/\(bare) \(n).\(ending)"; n += 1 }
            }
            do { try SafeFile.write(data, to: to) } catch let p as SafeFile.Problem { return .failure(p) } catch { return .failure(SafeFile.Problem(title: tr("“\(photo.name)” can’t be put back."), message: error.localizedDescription)) }
            if to != path { unlink(path) }
            unlink(original)
            var s = stat()
            stat(to, &s)
            var new = photo
            (new.path, new.modified, new.size) = (to, Photo.modified(s), Int(s.st_size))
            return .success(new)
        }) { [self] result in
            busy -= 1
            switch result {
            case .success(let new): replace(path, new) { $0.edits[new.path] = nil }; done(new.path, nil)
            case .failure(let problem): done(nil, problem)
            }
        }
    }
    private func replace(_ path: String, _ new: Photo, _ edit: (inout Mine) -> Void) {
        if let i = places[path] { var all = photos; all[i] = new; set(all) }
        if new.path != path { mine.follow([path: new.path]) }
        edit(&mine)
        saveMine(); save(); changed()
    }
    /// Originals of photos that are gone for good are not needed any more; those in the Trash may come back.
    func tidy() {
        let fm = FileManager.default, old = mine.edits.filter { path, e in
            var s = stat()
            return !fm.fileExists(atPath: path) && fm.fileExists(atPath: (path as NSString).deletingLastPathComponent) && stat(originals + "/" + e.original, &s) == 0 && Date().timeIntervalSince1970 - Double(s.st_ctim.tv_sec) > 90 * 86400
        }
        if !old.isEmpty { mine.edits = mine.edits.filter { old[$0.key] == nil }; saveMine() }
        let used = Set(mine.edits.values.map(\.original)), originals = originals
        loop.inBackground({
            for name in (try? FileManager.default.contentsOfDirectory(atPath: originals)) ?? [] where !used.contains(name) {
                var s = stat()
                if stat(originals + "/" + name, &s) == 0, Date().timeIntervalSince1970 - Photo.modified(s) > 86400 { unlink(originals + "/" + name) }
            }
        }) { _ in }
    }
}

/// One look through the folders, on a thread of its own.
final class Scan: @unchecked Sendable {
    var isCancelled = false
    let known: [Photo], folders: [String]
    private(set) var found: [Photo] = [], watched: Set<String> = []
    init(_ folders: [String], _ known: [Photo]) { (self.folders, self.known) = (folders, known) }

    func run(_ progress: ([Photo]) -> Void) {
        let old = Dictionary(known.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a }), fm = FileManager.default, now = Date().timeIntervalSince1970
        var seen: Set<String> = [], told = Date()
        for folder in folders {
            guard fm.fileExists(atPath: folder), let all = fm.enumerator(atPath: folder) else {
                // A disk that is not here now keeps its photos.
                found += known.filter { $0.path.hasPrefix(folder + "/") && seen.insert($0.path).inserted }
                continue
            }
            watched.insert(folder)
            while let next = all.nextObject() as? String {
                if isCancelled { return }
                let path = folder + "/" + next, name = (next as NSString).lastPathComponent
                var s = stat()
                guard stat(path, &s) == 0 else { continue }
                if name.hasPrefix(".") { if s.st_mode & S_IFMT == S_IFDIR { all.skipDescendants() }; continue }
                if s.st_mode & S_IFMT == S_IFDIR { if watched.count < 3000 { watched.insert(path) }; continue }
                guard s.st_mode & S_IFMT == S_IFREG, s.st_size > 0, Photo.isOne(name), seen.insert(path).inserted else { continue }
                let k = old[path]
                if let k, abs(k.modified - Photo.modified(s)) < 0.001, k.size == Int(s.st_size) { found.append(k); continue }
                guard var new = Photo.read(path, s, added: k?.added ?? now) else { continue }
                // Changing it later doesn't change when it was taken.
                if !new.isSure, let k { new.taken = k.original ?? k.taken }
                found.append(new)
                // Those that were here stay in view until everything is known.
                if Date().timeIntervalSince(told) > 1.5 { told = Date(); progress(found + known.filter { !seen.contains($0.path) }) }
            }
        }
        found.sort(by: Photo.isBefore)
    }
}

/// Small pictures in the sizes that are drawn. What is in view now is made first.
final class Thumbs {
    static let shared = Thumbs()
    private struct Key: Hashable { var path: String, modified: Double, pixels: Int }
    private var images: [Key: (image: Image?, used: Int)] = [:], waiting: [Key] = [], loading: Set<Key> = [], clock = 0, bytes = 0, newest: [String: Key] = [:]
    let onLoad = Observers()

    /// Nil until it is there. Until then another size may be, or how it was before.
    func image(_ p: Photo, _ wanted: Int) -> Image? {
        let key = Key(path: p.path, modified: p.modified, pixels: [256, 512, 1024].first { $0 >= wanted } ?? 1024)
        clock += 1
        if images[key] != nil { images[key]!.used = clock; newest[p.path] = key; return images[key]!.image }
        if !loading.contains(key) {
            waiting.removeAll { $0 == key }
            waiting.append(key)
            // Those that were scrolled away long ago.
            if waiting.count > 400 { waiting.removeFirst(200) }
            next()
        }
        return newest[p.path].flatMap { images[$0]?.image }
    }
    /// It can't be shown.
    func isBroken(_ p: Photo) -> Bool { images.contains { $0.key.path == p.path && $0.key.modified == p.modified && $0.value.image == nil } }
    private func next() {
        while loading.count < 4, let key = waiting.popLast() {
            loading.insert(key)
            Application.shared.loop.inBackground({ Thumbnail.kept(key.path, pixels: key.pixels) }) { [self] image in
                loading.remove(key)
                images[key] = (image, clock)
                if image != nil { newest[key.path] = key }
                bytes += image.map { $0.width * $0.height * 4 } ?? 0
                if bytes > 300_000_000 { drop() }
                onLoad.tell()
                next()
            }
        }
    }
    private func drop() {
        for (key, value) in images.sorted(by: { $0.value.used < $1.value.used }) {
            guard bytes > 200_000_000 else { return }
            bytes -= value.image.map { $0.width * $0.height * 4 } ?? 0
            images[key] = nil
            if newest[key.path] == key { newest[key.path] = nil }
        }
    }
}

struct PhotoSettings: Codable, Equatable {
    /// Besides the one for pictures.
    var folders: [String] = []
    var showsSidebar = true, tile = 148.0, place = "all", grouping = Grouping.days, slideSeconds = 4.0
    /// Which photos are shown, as `ShowOnly`.
    var only = "all"
    /// Each photo fills a square; else it is shown whole.
    var squares = true
    var showsHidden = true
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ key: CodingKeys, _ value: inout T) { if let new = try? c.decode(T.self, forKey: key) { value = new } }
        get(.folders, &folders); get(.showsSidebar, &showsSidebar); get(.tile, &tile); get(.place, &place); get(.grouping, &grouping); get(.slideSeconds, &slideSeconds)
        get(.only, &only); get(.squares, &squares); get(.showsHidden, &showsHidden)
        tile = tile.isFinite ? min(max(tile, 80), 340) : 148
        slideSeconds = slideSeconds.isFinite ? min(max(slideSeconds, 2), 60) : 4
    }
    static let store = SettingsStore("photos", initial: PhotoSettings())
    static var now: PhotoSettings { store.settings }
    static func change(_ edit: (inout PhotoSettings) -> Void) { store.change(edit) }
}

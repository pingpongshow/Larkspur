import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurMedia
import LarkspurSystem

/// All the music on this computer, and what its user made of it.
final class Library {
    static let shared = Library()

    struct Mine: Codable, Equatable {
        struct Note: Codable, Equatable {
            var plays = 0, last = 0.0, isLoved = false
            var isEmpty: Bool { self == Note() }
        }
        var playlists: [Playlist] = [], notes: [String: Note] = [:], smart: [SmartPlaylist] = [], folders: [PlaylistFolder] = []
        init() {}
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            playlists = try c.decodeIfPresent([Playlist].self, forKey: .playlists) ?? []
            notes = try c.decodeIfPresent([String: Note].self, forKey: .notes) ?? [:]
            smart = (try? c.decodeIfPresent([SmartPlaylist].self, forKey: .smart)) ?? []
            folders = (try? c.decodeIfPresent([PlaylistFolder].self, forKey: .folders)) ?? []
        }

        /// Files that went elsewhere keep what is known of them.
        mutating func follow(_ moves: [String: String]) {
            for (old, new) in moves { if let n = notes.removeValue(forKey: old) { notes[new] = n } }
            for i in playlists.indices { playlists[i].songs = playlists[i].songs.map { moves[$0] ?? $0 } }
        }
    }
    private(set) var songs: [Song] = [], mine = Mine(), albums: [Album] = []
    private(set) var isScanning = false, hasLoaded = false
    private var places: [String: Int] = [:]
    private let observers = Observers()
    private let base: String, cache: String
    private var watches: [FolderWatch] = [], watched: Set<String> = [], again: EventLoop.Timer?, saving: EventLoop.Timer?, scan: Scan?
    private var loop: EventLoop { Application.shared.loop }

    private init() {
        func folder(_ name: String, _ usual: String) -> String { ProcessInfo.processInfo.environment[name].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory() + usual }
        base = folder("XDG_DATA_HOME", "/.local/share") + "/larkspur/music"
        cache = folder("XDG_CACHE_HOME", "/.cache") + "/larkspur/music"
        for f in [base, cache] { try? FileManager.default.createDirectory(atPath: f, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }
    }
    func observe(_ run: @escaping () -> Void) -> Observation { observers.add(run) }
    private func changed() { observers.tell() }

    subscript(path: String) -> Song? { places[path].map { songs[$0] } }
    func find(_ paths: [String]) -> [Song] { paths.compactMap { self[$0] } }
    private func set(_ new: [Song]) {
        songs = new
        places = Dictionary(new.enumerated().map { ($1.path, $0) }, uniquingKeysWith: { a, _ in a })
        albums = Album.make(new).sorted(by: Album.byTitle)
    }

    // MARK: Reading

    func start() {
        let file = base + "/library.json", own = base + "/playlists.json"
        loop.inBackground({ () -> ([Song], Mine?) in
            let d = JSONDecoder()
            let mine = FileManager.default.contents(atPath: own)
            let read = mine.flatMap { try? d.decode(Mine.self, from: $0) }
            // What can't be read is kept for whoever can.
            if mine != nil, read == nil { try? FileManager.default.moveItem(atPath: own, toPath: own + ".broken") }
            return (FileManager.default.contents(atPath: file).flatMap { try? d.decode([Song].self, from: $0) } ?? [], read)
        }) { [self] songs, read in
            if let read { mine = read }
            set(songs)
            hasLoaded = true
            changed()
            look()
        }
    }
    static var folders: [String] { [UserFolder.music.path ?? NSHomeDirectory() + "/Music"] + MusicSettings.now.folders }

    /// Looks for music that came, went or changed.
    func look() {
        again?.cancel(); again = nil
        scan?.isCancelled = true
        let new = Scan(Self.folders, songs, cache)
        (scan, isScanning) = (new, true)
        let loop = loop
        Thread.detachNewThread { [self] in
            new.run { some in loop.post { [self] in if scan === new { set(some); changed() } } }
            loop.post { [self] in if scan === new { finish(new) } }
        }
    }
    private func finish(_ s: Scan) {
        (scan, isScanning) = (nil, false)
        let moves = Self.moves(from: songs, s.known, to: s.found)
        if !moves.isEmpty { mine.follow(moves); saveMine() }
        let isNew = s.found != s.known
        set(s.found)
        if isNew { save() }
        if s.watched != watched {
            watched = s.watched
            watches = s.watched.map { FolderWatch($0) { [unowned self] in
                again?.cancel()
                again = loop.schedule(after: 1.5) { [unowned self] in look() }
            } }
        }
        changed()
    }
    /// A file that is gone and a new one that is the same otherwise are one that was moved.
    static func moves(from _: [Song], _ old: [Song], to new: [Song]) -> [String: String] {
        let oldPaths = Set(old.map(\.path)), newPaths = Set(new.map(\.path))
        func same(_ s: Song) -> String { "\(s.size) \(s.duration) \(s.title)\u{1}\(s.album)\u{1}\(s.artist)" }
        var came = Dictionary(grouping: new.filter { !oldPaths.contains($0.path) }, by: same), moves: [String: String] = [:]
        for s in old where !newPaths.contains(s.path) { if let to = came[same(s)]?.popLast() { moves[s.path] = to.path } }
        return moves
    }
    private func save() {
        let songs = songs, file = base + "/library.json"
        loop.inBackground({ if let d = try? JSONEncoder().encode(songs) { try? d.write(to: URL(fileURLWithPath: file), options: .atomic) } }) { _ in }
    }
    private func saveMine() {
        saving?.cancel()
        saving = loop.schedule(after: 0.5) { [unowned self] in saveNow() }
    }
    func saveNow() {
        guard saving != nil else { return }
        saving?.cancel(); saving = nil
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
        if let d = try? e.encode(mine) { try? d.write(to: URL(fileURLWithPath: base + "/playlists.json"), options: .atomic) }
    }

    // MARK: What the user makes

    private func change(_ edit: (inout Mine) -> Void) { let old = mine; edit(&mine); if mine != old { saveMine(); changed() } }
    func note(_ path: String) -> Mine.Note { mine.notes[path] ?? .init() }
    private func note(_ path: String, _ edit: (inout Mine.Note) -> Void) { change { m in var n = m.notes[path] ?? .init(); edit(&n); m.notes[path] = n.isEmpty ? nil : n } }
    func love(_ paths: [String], _ on: Bool) { change { m in for p in paths { var n = m.notes[p] ?? .init(); n.isLoved = on; m.notes[p] = n.isEmpty ? nil : n } } }
    func wasPlayed(_ path: String) { if self[path] != nil { note(path) { $0.plays += 1; $0.last = Date().timeIntervalSince1970 } } }
    var loved: [Song] { songs.filter { note($0.path).isLoved }.sorted { Song.isBefore($0.title, $1.title) } }

    func playlist(_ id: String) -> Playlist? { mine.playlists.first { $0.id == id } }
    @discardableResult func makePlaylist(_ name: String, _ songs: [String] = [], in folder: String? = nil) -> String {
        let id = UUID().uuidString
        let new = Playlist(id: id, name: freeName(name), songs: songs, folder: folder)
        change { $0.playlists.append(new) }
        return id
    }
    private func freeName(_ name: String) -> String {
        let all = Set(mine.playlists.map(\.name) + mine.smart.map(\.name))
        return all.contains(name) ? (2...).lazy.map { "\(name) \($0)" }.first { !all.contains($0) }! : name
    }
    func edit(_ id: String, _ edit: (inout Playlist) -> Void) { change { m in if let i = m.playlists.firstIndex(where: { $0.id == id }) { edit(&m.playlists[i]) } } }
    func removePlaylist(_ id: String) { change { $0.playlists.removeAll { $0.id == id } } }
    func smart(_ id: String) -> SmartPlaylist? { mine.smart.first { $0.id == id } }
    func saveSmart(_ list: SmartPlaylist) {
        var list = list
        if mine.smart.contains(where: { $0.id == list.id }) { change { m in if let i = m.smart.firstIndex(where: { $0.id == list.id }) { m.smart[i] = list } } }
        else { list.name = freeName(list.name); change { $0.smart.append(list) } }
    }
    func removeSmart(_ id: String) { change { $0.smart.removeAll { $0.id == id } } }

    // MARK: Folders

    func folder(_ id: String) -> PlaylistFolder? { mine.folders.first { $0.id == id } }
    @discardableResult func makeFolder(_ name: String, in parent: String? = nil) -> String {
        let all = Set(mine.folders.map(\.name))
        let free = all.contains(name) ? (2...).lazy.map { "\(name) \($0)" }.first { !all.contains($0) }! : name
        let new = PlaylistFolder(name: free, folder: parent)
        change { $0.folders.append(new) }
        return new.id
    }
    func renameFolder(_ id: String, _ name: String) { change { m in if let i = m.folders.firstIndex(where: { $0.id == id }) { m.folders[i].name = name } } }
    /// The folders in it, and theirs, and so on.
    func folders(within id: String) -> Set<String> {
        var out: Set<String> = [id], grew = true
        while grew {
            grew = false
            for f in mine.folders where f.folder.map(out.contains) == true && !out.contains(f.id) { out.insert(f.id); grew = true }
        }
        return out
    }
    /// A folder goes with all that is in it, as in Apple Music.
    func removeFolder(_ id: String) {
        let gone = folders(within: id)
        change { m in
            m.folders.removeAll { gone.contains($0.id) }
            m.playlists.removeAll { $0.folder.map(gone.contains) == true }
            m.smart.removeAll { $0.folder.map(gone.contains) == true }
        }
    }
    /// Puts a playlist or folder into a folder, or at the top with nil. A folder can't go into itself.
    func move(_ id: String, into folder: String?) {
        if let folder, folders(within: id).contains(folder) { return }
        change { m in
            if let i = m.playlists.firstIndex(where: { $0.id == id }) { m.playlists[i].folder = folder }
            if let i = m.smart.firstIndex(where: { $0.id == id }) { m.smart[i].folder = folder }
            if let i = m.folders.firstIndex(where: { $0.id == id }) { m.folders[i].folder = folder }
        }
    }
    /// The songs of all playlists in a folder, each once, as Apple Music plays a folder.
    func songs(inFolder id: String) -> [Song] {
        let all = folders(within: id)
        var seen = Set<String>(), out: [Song] = []
        func take(_ some: [Song]) { for s in some where seen.insert(s.path).inserted { out.append(s) } }
        for list in mine.smart where list.folder.map(all.contains) == true { take(songs(of: list)) }
        for list in mine.playlists where list.folder.map(all.contains) == true { take(find(list.songs)) }
        return out
    }
    /// The number of things that a folder holds right in it.
    func count(inFolder id: String) -> Int {
        mine.folders.filter { $0.folder == id }.count + mine.playlists.filter { $0.folder == id }.count + mine.smart.filter { $0.folder == id }.count
    }
    func songs(of smart: SmartPlaylist) -> [Song] { smart.songs(in: songs, notes: note) }

    /// Copies files into the music folder. Folders come with all that is in them.
    func add(_ paths: [String], _ done: @escaping (_ added: [String], _ problem: String?) -> Void) {
        let folders = Self.folders, home = folders[0]
        loop.inBackground({ () -> ([String], String?) in
            var added: [String] = [], problem: String?
            let fm = FileManager.default
            try? fm.createDirectory(atPath: home, withIntermediateDirectories: true)
            for path in paths {
                if folders.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) { added.append(path); continue }
                var isFolder: ObjCBool = false
                guard fm.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue || MediaFile.sounds.contains((path as NSString).pathExtension.lowercased()) else { continue }
                let name = (path as NSString).lastPathComponent, bare = (name as NSString).deletingPathExtension, ending = (name as NSString).pathExtension
                let to = fm.fileExists(atPath: home + "/" + name) ? (2...).lazy.map { home + "/\(bare) \($0)" + (ending.isEmpty ? "" : "." + ending) }.first { !fm.fileExists(atPath: $0) }! : home + "/" + name
                do { try fm.copyItem(atPath: path, toPath: to); added.append(to) } catch { try? fm.removeItem(atPath: to); problem = tr("“\(name)” could not be copied. Is there enough space?") }
            }
            return (added, problem)
        }) { [self] added, problem in look(); done(added, problem) }
    }
}

/// One look through the folders, on a thread of its own.
final class Scan: @unchecked Sendable {
    var isCancelled = false
    let known: [Song], folders: [String], cache: String
    private(set) var found: [Song] = [], watched: Set<String> = []
    init(_ folders: [String], _ known: [Song], _ cache: String) { (self.folders, self.known, self.cache) = (folders, known, cache) }

    func run(_ progress: ([Song]) -> Void) {
        let old = Dictionary(known.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a }), fm = FileManager.default, now = Date().timeIntervalSince1970
        var seen: Set<String> = [], news = 0, told = Date(), pictures: [String: String] = [:]
        for folder in folders {
            guard fm.fileExists(atPath: folder), let all = fm.enumerator(atPath: folder) else {
                // A disk that is not here now keeps its music.
                found += known.filter { $0.path.hasPrefix(folder + "/") && seen.insert($0.path).inserted }
                continue
            }
            if watched.count < 3000 { watched.insert(folder) }
            while let next = all.nextObject() as? String {
                if isCancelled { return }
                let path = folder + "/" + next, name = (next as NSString).lastPathComponent
                var s = stat()
                guard stat(path, &s) == 0 else { continue }
                if name.hasPrefix(".") { if s.st_mode & S_IFMT == S_IFDIR { all.skipDescendants() }; continue }
                if s.st_mode & S_IFMT == S_IFDIR { if watched.count < 3000 { watched.insert(path) }; continue }
                guard s.st_mode & S_IFMT == S_IFREG, MediaFile.sounds.contains((name as NSString).pathExtension.lowercased()), seen.insert(path).inserted else { continue }
                let modified = Double(s.st_mtim.tv_sec) + Double(s.st_mtim.tv_nsec) / 1e9, size = Int(s.st_size)
                if let k = old[path], abs(k.modified - modified) < 0.001, k.size == size, k.cover.isEmpty || access(k.cover, R_OK) == 0 { found.append(k); continue }
                autoreleased {
                    guard let file = try? MediaFile(path), file.hasSound, !file.hasPictures else { return }
                    let dir = (path as NSString).deletingLastPathComponent
                    var cover = file.cover.flatMap(keep) ?? ""
                    if cover.isEmpty { if pictures[dir] == nil { pictures[dir] = Self.picture(in: dir) ?? "" }; cover = pictures[dir]! }
                    found.append(Song(path: path, modified: modified, size: size, duration: file.duration, tags: file.tags, cover: cover, added: old[path]?.added ?? now))
                }
                news += 1
                // Those that were here stay in view until everything is known.
                if news % 25 == 0, Date().timeIntervalSince(told) > 1.5 { told = Date(); progress(found + known.filter { !seen.contains($0.path) }) }
            }
        }
    }
    private func autoreleased(_ body: () -> Void) { body() }
    /// An image beside the songs.
    static func picture(in folder: String) -> String? {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        for wanted in ["cover", "folder", "front", "album"] {
            if let n = names.first(where: { let n = $0.lowercased() as NSString; return n.deletingPathExtension == wanted && ["jpg", "jpeg", "png", "webp"].contains(n.pathExtension) }) { return folder + "/" + n }
        }
        return nil
    }
    /// The songs of an album have the same picture, which is kept once.
    private func keep(_ picture: Data) -> String? {
        var a: UInt64 = 0xCBF2_9CE4_8422_2325, b: UInt64 = 0x9E37_79B9_7F4A_7C15
        picture.withUnsafeBytes { for x in $0 { a = (a ^ UInt64(x)) &* 0x100_0000_01B3; b = (b &+ UInt64(x)) &* 0xD6E8_FEB8_6659_FD93; b ^= b >> 32 } }
        let path = cache + "/" + String(a, radix: 16) + String(b, radix: 16)
        if access(path, R_OK) == 0 { return path }
        return (try? picture.write(to: URL(fileURLWithPath: path), options: .atomic)) != nil ? path : nil
    }
}

/// Covers in the sizes that are drawn.
final class Covers {
    static let shared = Covers()
    private struct Key: Hashable { var path: String, pixels: Int }
    private var images: [Key: (image: Image?, used: Int)] = [:], loading: Set<Key> = [], clock = 0
    let onLoad = Observers()

    /// Nil until it is loaded, and if there is none.
    func image(_ path: String, _ wanted: Int) -> Image? {
        guard !path.isEmpty else { return nil }
        // Few sizes, so that the same ones do for many.
        let key = Key(path: path, pixels: [64, 128, 256, 512, 1024].first { $0 >= wanted } ?? 1024)
        clock += 1
        if images[key] != nil { images[key]!.used = clock; return images[key]!.image }
        guard loading.insert(key).inserted else { return nil }
        Application.shared.loop.inBackground({ PictureFile.image(path, fitting: key.pixels * 2, key.pixels) ?? nil }) { [self] image in
            loading.remove(key)
            if images.count > 500 { for old in images.sorted(by: { $0.value.used < $1.value.used }).prefix(150) { images[old.key] = nil } }
            images[key] = (image, clock)
            onLoad.tell()
        }
        return nil
    }
    func forget() { images = [:] }
}

struct MusicSettings: Codable, Equatable {
    /// Besides the one for music.
    var folders: [String] = []
    var volume = 1.0, evensLoudness = true, shuffles = false, repeats = Queue.Repeat.off
    /// Songs fade into each other over so many seconds, as in Apple Music.
    var crossfades = false, crossfadeSeconds = 6.0
    var showsSidebar = true, tile = 168.0, place = "recent"
    /// Folders of playlists that are closed in the sidebar.
    var closedFolders: [String] = []
    var songSort = 0, songAscending = true
    /// How albums are put in order: title, artist, year or added.
    var albumSort = "title"
    var equalizer = EqualizerSetting()
    var showsMiniPlayer = false
    /// What was heard when it ended.
    var queue: [String] = [], position = 0, time = 0.0
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ key: CodingKeys, _ value: inout T) { if let new = try? c.decode(T.self, forKey: key) { value = new } }
        get(.folders, &folders); get(.volume, &volume); get(.evensLoudness, &evensLoudness); get(.shuffles, &shuffles); get(.repeats, &repeats); get(.showsSidebar, &showsSidebar)
        get(.tile, &tile); get(.place, &place); get(.songSort, &songSort); get(.songAscending, &songAscending); get(.queue, &queue); get(.position, &position); get(.time, &time)
        get(.albumSort, &albumSort); get(.equalizer, &equalizer); get(.crossfades, &crossfades); get(.crossfadeSeconds, &crossfadeSeconds); get(.closedFolders, &closedFolders)
        crossfadeSeconds = crossfadeSeconds.isFinite ? min(max(crossfadeSeconds, 1), 12) : 6
        volume = volume.isFinite ? min(max(volume, 0), 1) : 1
        tile = tile.isFinite ? min(max(tile, 110), 280) : 168
        time = time.isFinite ? max(0, time) : 0
    }
    static let store = SettingsStore("music", initial: MusicSettings())
    static var now: MusicSettings { store.settings }
    static func change(_ edit: (inout MusicSettings) -> Void) { store.change(edit) }
}

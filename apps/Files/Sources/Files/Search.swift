import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// What someone looks for in a window, and where.
struct Search: Hashable, Codable {
    var text = ""
    /// The folder that the window showed before.
    var folder: String?
    /// Only in that folder, not in all of the user's files.
    var isHere = false
    var kind: SearchKind?

    var words: String { text.trimmingCharacters(in: .whitespaces) }
    /// The service knows what is in the home folder, except what is hidden there.
    static func isKnown(_ folder: String) -> Bool {
        (folder + "/").hasPrefix(Place.home + "/") && !folder.dropFirst(Place.home.count).split(separator: "/").contains { $0.hasPrefix(".") }
    }
    static func from(_ folder: String?) -> Search {
        Search(folder: folder, isHere: folder.map { !isKnown($0) || $0 != Place.home && FilesSettings.now.searchesFolder } ?? false)
    }

    func listing(order: FileOrder?) -> FolderListing {
        final class Interest {}
        let words = words, kind = kind, folder = isHere ? folder ?? Place.home : Place.home, home = Place.home
        let asks = Self.isKnown(folder) || folder == "/", isKnown = Self.isKnown(folder), interest = Interest()
        guard !words.isEmpty || kind != nil else { return FolderListing(watching: [], order: order) { ([], nil) } }
        let out = FolderListing(watching: [], order: order, find: { done in
            guard asks else { return done([], true) }
            SearchService.find(words, in: folder == "/" ? nil : folder, kinds: [kind].compactMap { $0 }, limit: 2000) { found in
                done((found ?? []).map(\.path), !isKnown || found == nil)
            }
        }) { [weak interest] in
            // What the service found is there already.
            (FileWalk.find(words, kind, in: folder, except: folder == "/" ? home : nil) { interest == nil }, nil)
        }
        out.interest = interest
        return out
    }
}

/// Looks at every name in a folder, for disks that the service does not know.
enum FileWalk {
    static func find(_ text: String, _ kind: SearchKind?, in root: String, except: String?, isOver: () -> Bool) -> [FileEntry] {
        func plain(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        let words = plain(text).split(separator: " ").map(String.init), whole = words.joined(separator: " ")
        let skipped: Set<String> = Set(["/proc", "/sys", "/dev", "/run"].filter { !(root + "/").hasPrefix($0 + "/") } + [except].compactMap { $0 })
        var found: [(file: FileEntry, rank: Int)] = [], folders = [root], next = 0
        let end = EventLoop.now + 60
        // Level by level, as what is near is more likely meant.
        while next < folders.count, found.count < 2000, EventLoop.now < end, !isOver() {
            let folder = folders[next]
            next += 1
            if next > 4096 { folders.removeFirst(next); next = 0 }
            guard let stream = opendir(folder) else { continue }
            defer { closedir(stream) }
            while let entry = readdir(stream) {
                let name = withUnsafePointer(to: &entry.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: 256) { String(cString: $0) } }
                guard !name.hasPrefix(".") else { continue }
                let path = (folder == "/" ? "" : folder) + "/" + name
                guard !skipped.contains(path) else { continue }
                var isFolder = entry.pointee.d_type == UInt8(DT_DIR)
                if entry.pointee.d_type == UInt8(DT_UNKNOWN) { var info = stat(); isFolder = lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR }
                if isFolder { folders.append(path) }
                let simple = plain(name)
                guard words.allSatisfy({ simple.contains($0) }), kind == nil || SearchKind(name, isFolder: isFolder) == kind, let file = FileEntry(path) else { continue }
                found.append((file, simple == whole || (simple as NSString).deletingPathExtension == whole ? 0 : simple.hasPrefix(whole) ? 1 : 2))
            }
        }
        return (0...2).flatMap { rank in found.filter { $0.rank == rank }.map(\.file) }
    }
}

/// Where to look and what for, above what was found.
final class SearchBar: View {
    static let height = 40.0
    var onChange: ((inout Search) -> Void) -> Void = { _ in }
    private let label = Label(tr("Search in:"), font: Font(size: 12), isSecondary: true)
    private var places: SegmentedControl?, shown: [String] = []
    private let kinds: PopUpButton

    init() {
        kinds = PopUpButton([tr("All Kinds")] + SearchKind.allCases.map(\.title))
        super.init()
        kinds.accessibilityLabel = tr("Kind")
        kinds.onChange = { [unowned self] i in onChange { $0.kind = i == 0 ? nil : SearchKind.allCases[i - 1] } }
        addSubview(label)
        addSubview(kinds)
    }
    func show(_ search: Search) {
        kinds.selected = search.kind.flatMap { SearchKind.allCases.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
        let titles = [tr("Home")] + (search.folder.flatMap { $0 == Place.home ? nil : ["“\(Place.folder($0).title)”"] } ?? [])
        if titles != shown {
            shown = titles
            places?.removeFromSuperview()
            // With only one place there is nothing to choose.
            places = titles.count < 2 ? nil : SegmentedControl(titles.map { $0.count > 24 ? $0.prefix(21) + "…”" : $0 }, selected: search.isHere ? 1 : 0) { [unowned self] i in
                onChange { $0.isHere = i == 1 }
                if let folder = search.folder, Search.isKnown(folder) { FilesSettings.change { $0.searchesFolder = i == 1 } }
            }
            places?.accessibilityLabel = tr("Where")
            if let places { addSubview(places) }
            label.text = titles.count < 2 ? tr("Search in Home Folder") : tr("Search in:")
        }
        places?.select(search.isHere ? 1 : 0)
        setNeedsLayout()
    }
    override func layout() {
        let rtl = Theme.isRightToLeft, w = bounds.width, y = 6.0
        func put(_ view: View, _ x: Double, _ width: Double, _ height: Double = 28) { view.frame = Rect(rtl ? w - x - width : x, ((y * 2 + 28 - height) / 2).rounded(), width, height) }
        let kindWidth = min(kinds.naturalSize().width, 150), text = label.naturalSize()
        let room = w - 14 - kindWidth - 22
        // In a narrow window the buttons explain themselves.
        label.isHidden = places.map { text.width + 8 + $0.naturalSize().width > room } ?? (text.width > room)
        var x = 14.0
        if !label.isHidden { put(label, x, text.width, text.height); x += text.width + 8 }
        if let places { put(places, x, max(60, min(places.naturalSize().width, w - x - kindWidth - 22))) }
        put(kinds, w - 12 - kindWidth, kindWidth)
    }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, theme.windowBackground)
        canvas.fill(Rect(0, bounds.height - 1, bounds.width, 1), theme.separator)
    }
}

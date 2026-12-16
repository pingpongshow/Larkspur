import Foundation
import FoundationXML
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// What a window can show.
enum Place: Hashable, Codable {
    case folder(String), recents, trash, tag(String), search(Search)

    static let home = NSHomeDirectory()
    var folder: String? { if case .folder(let path) = self { path } else { nil } }
    var search: Search? { if case .search(let search) = self { search } else { nil } }
    /// What the order is called in which the files are found, if that says something.
    var ownOrder: String? {
        switch self {
        case .recents: tr("Last Opened")
        case .search: tr("Relevance")
        default: nil
        }
    }
    /// Its files are in different folders.
    var isGathered: Bool { switch self { case .recents, .tag, .search: true; default: false } }
    var title: String {
        switch self {
        case .folder("/"): tr("Computer")
        case .folder(let path):
            if let disk = Disks.shared.name(of: path) { disk }
            // Apps have names of their own.
            else if path.hasSuffix(".app") || path.hasSuffix(".desktop"), let file = FileEntry(path) { file.title }
            else { (path as NSString).lastPathComponent }
        case .recents: tr("Recents")
        case .trash: tr("Trash")
        case .tag(let name): name
        case .search(let search): search.words.isEmpty ? tr("Search") : tr("Search for “\(search.words)”")
        }
    }
    var symbol: Symbol {
        switch self {
        case .recents: .clock
        case .trash: .trash
        case .tag: .tag
        case .search: .search
        case .folder("/"): .computer
        case .folder(let path):
            if path == Self.home { .home } else if Disks.shared.name(of: path) != nil { .drive } else { Self.special[path] ?? .folder }
        }
    }
    /// The user's own folders, wherever they are.
    static let special: [String: Symbol] = {
        let symbols: [UserFolder: Symbol] = [.desktop: .desktop, .documents: .document, .downloads: .download, .pictures: .picture, .music: .music, .videos: .film, .shared: .people]
        return Dictionary(symbols.compactMap { folder, symbol in folder.path.map { ($0, symbol) } } + [(AppsFolder.path, .apps), (AppsFolder.own, .apps), (AppsFolder.utilities, .tools)]) { a, _ in a }
    }()

    /// Its files, found in the background.
    func listing(order: FileOrder?, showsHidden: Bool) -> FolderListing {
        switch self {
        case .folder(let path): return AppsFolder.listing(path, order: order ?? FileOrder(), showsHidden: showsHidden)
        case .trash:
            let folders = Trash.shared.folders.map { $0 + "/files" }
            return FolderListing(watching: folders, order: order, showsHidden: true) { (folders.flatMap { FolderListing.read($0).files }, nil) }
        case .recents:
            let list = Recents.file
            return FolderListing(watching: [(list as NSString).deletingLastPathComponent], order: order) { (Recents.read(), nil) }
        case .tag(let name):
            let home = Self.home
            return FolderListing(watching: [], order: order, find: { done in
                SearchService.find("", tag: name, limit: 5000) { found in
                    // A service that just started may not know the files yet.
                    guard let found, !found.isEmpty else { return done([], true) }
                    done(found.map(\.path), false)
                }
            }) { (TagSearch.find(name, in: home), nil) }
        case .search(let search): return search.listing(order: order)
        }
    }
}

enum TagSearch {
    /// All files below a folder that have a tag.
    static func find(_ tag: String, in root: String) -> [FileEntry] {
        var found: [FileEntry] = []
        walk(root, 0) { path in if FileTags.read(path).contains(tag), let file = FileEntry(path) { found.append(file) } }
        return found
    }
    private static func walk(_ folder: String, _ depth: Int, _ visit: (String) -> Void) {
        guard depth < 24, let stream = opendir(folder) else { return }
        var folders: [String] = []
        while let entry = readdir(stream) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: 256) { String(cString: $0) } }
            guard !name.hasPrefix(".") else { continue }
            let path = folder + "/" + name
            // A link shows the tags of its original, which is found too.
            if entry.pointee.d_type != UInt8(DT_LNK) { visit(path) }
            if entry.pointee.d_type == UInt8(DT_DIR) { folders.append(path) }
        }
        closedir(stream)
        for inner in folders { walk(inner, depth + 1, visit) }
    }
}

extension Symbol {
    /// An A made of tools for drawing.
    static let apps = Symbol(path: "M10.9 4 L5.2 14.6 M9.1 4 L14.8 14.6 M3.4 12 H16.6 M4.6 15.8 L4.2 16.5 M15.4 15.8 L15.8 16.5")
    /// A wrench.
    static let tools = Symbol(path: "M12.2 8.9 A3.6 3.6 0 0 1 16.6 4.6 L14.2 6.9 L15.1 8 L16.2 8.9 L16.9 6 A3.6 3.6 0 0 1 11.1 7.8 M11.6 8.4 L4.4 14.1 A1.5 1.5 0 0 0 6.3 16.3 L12.6 9.5")
    static let music = Symbol(path: "M8 14.2 V5 L15.5 3.5 V12.6 M8 14.2 A2 1.7 0 1 1 4 14.2 A2 1.7 0 1 1 8 14.2 M15.5 12.6 A2 1.7 0 1 1 11.5 12.6 A2 1.7 0 1 1 15.5 12.6")
    static let film = Symbol(path: "M4.5 4.5 H15.5 A1.5 1.5 0 0 1 17 6 V14 A1.5 1.5 0 0 1 15.5 15.5 H4.5 A1.5 1.5 0 0 1 3 14 V6 A1.5 1.5 0 0 1 4.5 4.5 Z M6.2 4.5 V15.5 M13.8 4.5 V15.5 M3 8.2 H6.2 M3 11.8 H6.2 M13.8 8.2 H17 M13.8 11.8 H17")
    static let drive = Symbol(path: "M5.6 5 H14.4 L17 11 V14.5 A1.2 1.2 0 0 1 15.8 15.7 H4.2 A1.2 1.2 0 0 1 3 14.5 V11 Z M3 11 H17 M13.8 13.4 H13.9")
    static let columnsView = Symbol(path: "M4.5 4.5 H15.5 A1.5 1.5 0 0 1 17 6 V14 A1.5 1.5 0 0 1 15.5 15.5 H4.5 A1.5 1.5 0 0 1 3 14 V6 A1.5 1.5 0 0 1 4.5 4.5 Z M7.7 4.5 V15.5 M12.3 4.5 V15.5")
    static let newFolder = Symbol(path: "M3 6 A1.5 1.5 0 0 1 4.5 4.5 H8 L9.8 6.5 H15.5 A1.5 1.5 0 0 1 17 8 V14 A1.5 1.5 0 0 1 15.5 15.5 H4.5 A1.5 1.5 0 0 1 3 14 Z M10 8.8 V13.2 M7.8 11 H12.2")
}

/// What the user chose, for all windows.
struct FilesSettings: Codable, Equatable {
    enum Layout: String, Codable, CaseIterable { case icons, list, columns, gallery }
    var layout = Layout.icons
    var order = FileOrder()
    var iconSize = 64.0
    var columns: [RowsView.Column] = [.name, .modified, .size, .kind]
    var widths: [String: Double] = [:]
    var columnWidth = 220.0
    var showsHidden = false, showsPathBar = true, showsStatusBar = true
    /// Also with one tab, so that the next one is a click away.
    var showsTabBar = false
    /// The file that is chosen, large, beside the files.
    var showsPreview = false
    /// Whether a search looks only in the folder where it starts.
    var searchesFolder = false
    var sidebarWidth = 190.0, windowWidth = 920.0, windowHeight = 560.0
    /// Of the dialog to open and save files.
    var dialogWidth = 800.0, dialogHeight = 440.0
    /// Nil until the user changed them.
    var favorites: [Place]?

    init() {}
    /// Takes what is there, so that old files stay useful.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ key: CodingKeys, _ value: inout T) { if let new = try? c.decode(T.self, forKey: key) { value = new } }
        get(.layout, &layout); get(.order, &order); get(.iconSize, &iconSize); get(.columns, &columns); get(.widths, &widths); get(.columnWidth, &columnWidth)
        get(.showsHidden, &showsHidden); get(.showsPathBar, &showsPathBar); get(.showsStatusBar, &showsStatusBar); get(.showsTabBar, &showsTabBar); get(.showsPreview, &showsPreview); get(.searchesFolder, &searchesFolder)
        get(.sidebarWidth, &sidebarWidth); get(.windowWidth, &windowWidth); get(.windowHeight, &windowHeight)
        get(.dialogWidth, &dialogWidth); get(.dialogHeight, &dialogHeight)
        favorites = try? c.decode([Place].self, forKey: .favorites)
        if !columns.contains(.name) { columns.insert(.name, at: 0) }
        iconSize = max(32, min(256, iconSize))
    }

    static let store = SettingsStore("files", initial: FilesSettings())
    static var now: FilesSettings { store.settings }
    static func change(_ edit: (inout FilesSettings) -> Void) { store.change(edit) }
    static var favoritePlaces: [Place] {
        now.favorites ?? [.recents, .folder(AppsFolder.path), .folder(Place.home)] + [UserFolder.desktop, .documents, .downloads, .pictures, .music, .videos]
            .compactMap(\.path).filter { FileManager.default.fileExists(atPath: $0) }.map { .folder($0) }
    }
}

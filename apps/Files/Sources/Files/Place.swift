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
        case .recents: "Last Opened"
        case .search: "Relevance"
        default: nil
        }
    }
    /// Its files are in different folders.
    var isGathered: Bool { switch self { case .recents, .tag, .search: true; default: false } }
    var title: String {
        switch self {
        case .folder("/"): "Computer"
        case .folder(let path): Disks.shared.name(of: path) ?? (path as NSString).lastPathComponent
        case .recents: "Recents"
        case .trash: "Trash"
        case .tag(let name): name
        case .search(let search): search.words.isEmpty ? "Search" : "Search for “\(search.words)”"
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
        return Dictionary(symbols.compactMap { folder, symbol in folder.path.map { ($0, symbol) } }) { a, _ in a }
    }()

    /// Its files, found in the background.
    func listing(order: FileOrder?, showsHidden: Bool) -> FolderListing {
        switch self {
        case .folder(let path): return FolderListing(path, order: order ?? FileOrder(), showsHidden: showsHidden)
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

/// Files that apps opened lately, from the list that they all keep.
enum Recents {
    static let file = (ProcessInfo.processInfo.environment["XDG_DATA_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory() + "/.local/share") + "/recently-used.xbel"

    static func read() -> [FileEntry] {
        guard let data = FileManager.default.contents(atPath: file) else { return [] }
        final class Reader: NSObject, XMLParserDelegate {
            var found: [(path: String, time: String)] = []
            func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
                guard name == "bookmark", let address = attributes["href"], let url = URL(string: address), url.isFileURL else { return }
                found.append((url.path, attributes["visited"] ?? attributes["modified"] ?? ""))
            }
        }
        let reader = Reader(), parser = XMLParser(data: data)
        parser.delegate = reader
        _ = parser.parse()
        var seen: Set<String> = []
        // The times sort as text.
        return reader.found.sorted { $0.time > $1.time }.filter { seen.insert($0.path).inserted }.prefix(200).compactMap { FileEntry($0.path) }.filter { !$0.isFolder }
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
    static let home = Symbol(path: "M3.5 9.5 L10 3.8 L16.5 9.5 M5.2 8.2 V16 H14.8 V8.2 M8.4 16 V11.6 H11.6 V16")
    static let desktop = Symbol(path: "M4.5 4 H15.5 A1.5 1.5 0 0 1 17 5.5 V12 A1.5 1.5 0 0 1 15.5 13.5 H4.5 A1.5 1.5 0 0 1 3 12 V5.5 A1.5 1.5 0 0 1 4.5 4 Z M6.5 10.8 H13.5")
    static let download = Symbol(path: "M17 10 A7 7 0 1 1 3 10 A7 7 0 1 1 17 10 M10 6.3 V13.3 M7 10.6 L10 13.6 L13 10.6")
    static let music = Symbol(path: "M8 14.2 V5 L15.5 3.5 V12.6 M8 14.2 A2 1.7 0 1 1 4 14.2 A2 1.7 0 1 1 8 14.2 M15.5 12.6 A2 1.7 0 1 1 11.5 12.6 A2 1.7 0 1 1 15.5 12.6")
    static let film = Symbol(path: "M4.5 4.5 H15.5 A1.5 1.5 0 0 1 17 6 V14 A1.5 1.5 0 0 1 15.5 15.5 H4.5 A1.5 1.5 0 0 1 3 14 V6 A1.5 1.5 0 0 1 4.5 4.5 Z M6.2 4.5 V15.5 M13.8 4.5 V15.5 M3 8.2 H6.2 M3 11.8 H6.2 M13.8 8.2 H17 M13.8 11.8 H17")
    static let people = Symbol(path: "M9.8 7 A2.4 2.4 0 1 1 5 7 A2.4 2.4 0 1 1 9.8 7 M2.8 15.5 C2.8 12.5 4.6 11 7.4 11 C10.2 11 12 12.5 12 15.5 M12 4.8 A2.3 2.3 0 0 1 12 9.2 M13.6 11.3 C15.9 11.7 17.2 13.1 17.2 15.5")
    static let clock = Symbol(path: "M17 10 A7 7 0 1 1 3 10 A7 7 0 1 1 17 10 M10 5.8 V10 L12.8 11.8")
    static let drive = Symbol(path: "M5.6 5 H14.4 L17 11 V14.5 A1.2 1.2 0 0 1 15.8 15.7 H4.2 A1.2 1.2 0 0 1 3 14.5 V11 Z M3 11 H17 M13.8 13.4 H13.9")
    static let server = Symbol(path: "M4.5 4 H15.5 A1 1 0 0 1 16.5 5 V8.4 A1 1 0 0 1 15.5 9.4 H4.5 A1 1 0 0 1 3.5 8.4 V5 A1 1 0 0 1 4.5 4 Z M4.5 10.8 H15.5 A1 1 0 0 1 16.5 11.8 V15.2 A1 1 0 0 1 15.5 16.2 H4.5 A1 1 0 0 1 3.5 15.2 V11.8 A1 1 0 0 1 4.5 10.8 Z M6.4 6.7 H6.5 M6.4 13.5 H6.5")
    static let eject = Symbol(path: "M10 5 L15.5 11.5 H4.5 Z M4.5 14.5 H15.5")
    static let tag = Symbol(path: "M3.5 4.8 A1.3 1.3 0 0 1 4.8 3.5 H9.6 L16.3 10.2 A1.3 1.3 0 0 1 16.3 12 L12 16.3 A1.3 1.3 0 0 1 10.2 16.3 L3.5 9.6 Z M7 6.9 H7.1")
    static let columnsView = Symbol(path: "M4.5 4.5 H15.5 A1.5 1.5 0 0 1 17 6 V14 A1.5 1.5 0 0 1 15.5 15.5 H4.5 A1.5 1.5 0 0 1 3 14 V6 A1.5 1.5 0 0 1 4.5 4.5 Z M7.7 4.5 V15.5 M12.3 4.5 V15.5")
    static let sort = Symbol(path: "M6.5 4.5 V15.5 M3.8 12.8 L6.5 15.5 L9.2 12.8 M11.5 5.5 H17 M11.5 10 H15.5 M11.5 14.5 H14")
    static let eye = Symbol(path: "M2.5 10 C4.5 6.6 7 5 10 5 C13 5 15.5 6.6 17.5 10 C15.5 13.4 13 15 10 15 C7 15 4.5 13.4 2.5 10 Z M12.4 10 A2.4 2.4 0 1 1 7.6 10 A2.4 2.4 0 1 1 12.4 10")
    static let newFolder = Symbol(path: "M3 6 A1.5 1.5 0 0 1 4.5 4.5 H8 L9.8 6.5 H15.5 A1.5 1.5 0 0 1 17 8 V14 A1.5 1.5 0 0 1 15.5 15.5 H4.5 A1.5 1.5 0 0 1 3 14 Z M10 8.8 V13.2 M7.8 11 H12.2")
}

/// What the user chose, for all windows.
struct FilesSettings: Codable, Equatable {
    enum Layout: String, Codable, CaseIterable { case icons, list, columns }
    var layout = Layout.icons
    var order = FileOrder()
    var iconSize = 64.0
    var columns: [RowsView.Column] = [.name, .modified, .size, .kind]
    var widths: [String: Double] = [:]
    var columnWidth = 220.0
    var showsHidden = false, showsPathBar = true, showsStatusBar = true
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
        get(.showsHidden, &showsHidden); get(.showsPathBar, &showsPathBar); get(.showsStatusBar, &showsStatusBar); get(.searchesFolder, &searchesFolder)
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
        now.favorites ?? [.recents, .folder(Place.home)] + [UserFolder.desktop, .documents, .downloads, .pictures, .music, .videos]
            .compactMap(\.path).filter { FileManager.default.fileExists(atPath: $0) }.map { .folder($0) }
    }
}

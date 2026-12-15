import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// A file or folder in a stack.
struct FolderItem: Equatable {
    var path: String, name: String, isFolder: Bool
    var modified: Double, added: Double
    var subject: Icons.Subject { .file(path: path, isFolder: isFolder, changed: modified) }
    var kind: String { isFolder ? "" : URL(fileURLWithPath: path).pathExtension.lowercased() }
}

/// What is in a folder, kept up to date.
final class FolderContents {
    private(set) var files: [FolderItem] = []
    private let path: String, changed: () -> Void
    private var watch: FolderWatch?

    init(_ path: String, _ changed: @escaping () -> Void) {
        (self.path, self.changed) = (path, changed)
        files = Self.read(path)
        watch = FolderWatch(path) { [unowned self] in
            let new = Self.read(path)
            guard new != files else { return }
            files = new
            self.changed()
        }
    }

    static func read(_ path: String) -> [FolderItem] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
        let unfinished = [".part", ".crdownload", ".download"]
        return names.compactMap { name in
            var info = stat()
            let file = path + "/" + name
            guard !name.hasPrefix("."), !unfinished.contains(where: name.hasSuffix), stat(file, &info) == 0 else { return nil }
            let isApp = AppBundle.isBundle(file)
            // When it came here is not kept by Linux; its last change of place
            // or rights comes closest.
            return FolderItem(path: file, name: isApp ? String(name.dropLast(4)) : name, isFolder: info.st_mode & S_IFMT == S_IFDIR && !isApp,
                              modified: Double(info.st_mtim.tv_sec), added: Double(info.st_ctim.tv_sec) + Double(info.st_ctim.tv_nsec) / 1e9)
        }
    }

    static func sort(_ files: [FolderItem], by order: DockSettings.Stack.Order) -> [FolderItem] {
        func byName(_ a: FolderItem, _ b: FolderItem) -> Bool { a.name.localizedStandardCompare(b.name) == .orderedAscending }
        return files.sorted { a, b in
            switch order {
            case .name: byName(a, b)
            case .added: a.added == b.added ? byName(a, b) : a.added > b.added
            case .modified: a.modified == b.modified ? byName(a, b) : a.modified > b.modified
            case .kind: a.kind == b.kind ? byName(a, b) : a.kind < b.kind
            }
        }
    }
    func sorted(by order: DockSettings.Stack.Order) -> [FolderItem] { Self.sort(files, by: order) }

    /// Moves files into a folder without replacing any. Returns those that
    /// stayed where they were.
    static func move(_ files: [String], to folder: String) -> [String] {
        files.filter { file in
            let url = URL(fileURLWithPath: file).standardizedFileURL
            if url.deletingLastPathComponent().path == folder { return false }
            guard !(folder + "/").hasPrefix(url.path + "/") else { return true }
            let name = url.lastPathComponent as NSString, ending = name.pathExtension
            for n in 1..<1000 {
                let free = n == 1 ? name as String : ending.isEmpty ? "\(name) \(n)" : "\(name.deletingPathExtension) \(n).\(ending)"
                let target = folder + "/" + free
                if FileManager.default.fileExists(atPath: target) { continue }
                return (try? FileManager.default.moveItem(atPath: url.path, toPath: target)) == nil
            }
            return true
        }
    }
}

/// A folder as a menu, with the folders in it as submenus.
enum FolderMenu {
    private static let most = 200
    static func menu(_ path: String, order: DockSettings.Stack.Order) -> Menu {
        let menu = Menu()
        fill(menu, path, order)
        return menu
    }
    private static func fill(_ menu: Menu, _ path: String, _ order: DockSettings.Stack.Order) {
        let files = FolderContents.sort(FolderContents.read(path), by: order)
        menu.items = files.prefix(most).map { file in
            let item: MenuItem
            if file.isFolder {
                // What is in it is only read when it opens.
                let inner = Menu([MenuItem(tr("Empty Folder"), isEnabled: false) {}])
                inner.willOpen = { fill($0, file.path, order) }
                item = MenuItem(file.name, submenu: inner)
            } else { item = MenuItem(file.name) { Launcher.openFiles([file.path]) } }
            item.image = Icons.shared.image(file.subject, pixels: 64) { [weak item] in item?.image = $0 }
            return item
        }
        if files.isEmpty { menu.items = [MenuItem(tr("Empty Folder"), isEnabled: false) {}] }
        menu.items += [.separator, MenuItem(files.count > most ? tr("\(files.count - most) More in Files…") : tr("Open in Files")) { Launcher.openFiles([path]) }]
    }
}

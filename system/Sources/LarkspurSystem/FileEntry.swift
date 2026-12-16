import CFiles
import Foundation
@_spi(Shell) import LarkspurKit

/// A file or folder, as lists show it.
public struct FileEntry: Equatable, Sendable {
    public var path: String, name: String
    /// What people see, which for an app is its own name.
    public var title: String
    public var isFolder = false, isLink = false
    /// It is opened as an app, though it may be a folder.
    public var isApp = false
    /// A link to something that is gone.
    public var isBroken = false
    public var isHidden = false
    /// The folder of a whole disk, or of another computer.
    public var isDisk = false, isServer = false
    /// Of a file, in bytes.
    public var size: Int64 = 0
    /// In seconds since 1970. `created` is 0 where the disk does not keep it.
    public var modified = 0.0, created = 0.0
    public var tags: [String] = []
    /// A folder's own colour, emoji or symbol, or that of its tags.
    public var look: FolderLook?
    /// Several files of the desktop shown as one pile; see DesktopStacks.
    public var isStack = false

    /// Nil if there is no such file.
    public init?(_ path: String) {
        var own = stat(), target = stat()
        guard lstat(path, &own) == 0 else { return nil }
        (self.path, name) = (path, path == "/" ? "/" : String(path[path.index(after: path.lastIndex(of: "/") ?? path.startIndex)...]))
        title = name
        isLink = own.st_mode & S_IFMT == S_IFLNK
        isHidden = name.hasPrefix(".")
        if isLink { isBroken = stat(path, &target) != 0 }
        let info = isLink && !isBroken ? target : own
        isFolder = info.st_mode & S_IFMT == S_IFDIR
        size = isFolder ? 0 : Int64(info.st_size)
        modified = Double(info.st_mtim.tv_sec) + Double(info.st_mtim.tv_nsec) / 1e9
        created = Double(cf_created(path))
        tags = FileTags.read(path)
        if isFolder, AppBundle.isBundle(path) { (isFolder, isApp, size, title) = (false, true, 0, String(name.dropLast(4))) }
        else if isFolder { look = FolderLook.of(path, tags: tags) }
        else if name.hasSuffix(".desktop"), !isFolder, !isBroken {
            // Links to those that are installed, too. Others could pretend to be a document, so they show their whole name.
            let file = isLink ? URL(fileURLWithPath: path).resolvingSymlinksInPath().path : path
            if AppsFolder.isEntry(file) || AppsFolder.isEntry(path), let entry = DesktopEntry(contentsOf: file) { (isApp, size, title) = (true, 0, entry.name) }
        }
    }
    /// A pile of files on the desktop. Its path is no place on a disk.
    public init(stack title: String, key: String) {
        (path, name, self.title, isStack) = (DesktopStacks.prefix + key, title, title, true)
    }
    /// The size of a folder or an app is not known before someone looks into it.
    public var hasSize: Bool { !isFolder && !isApp }
    /// An app that came with the system or a store, which keeps it where it is.
    public var isInstalled: Bool { isApp && AppsFolder.isEntry(path) }

    /// Such as `txt`; empty for a folder.
    public var ending: String { isFolder ? "" : (name as NSString).pathExtension.lowercased() }
    /// What it is, in words, such as “PNG image”.
    public var kind: String { isStack ? tr("Stack") : isServer ? tr("Server") : isDisk ? tr("Disk") : isBroken ? tr("Broken link") : isApp ? tr("App") : isFolder ? tr("Folder") : FileKinds.shared.description(ofFileNamed: name) }
    /// The folder that it is in.
    public var folder: String { isInstalled ? AppsFolder.folder(of: path) : (path as NSString).deletingLastPathComponent }
    /// A folder in words, from the home folder on.
    public static func place(_ folder: String, home: String = NSHomeDirectory()) -> String {
        if folder == home { return tr("Home") }
        let rest = folder.hasPrefix(home + "/") ? String(folder.dropFirst(home.count + 1)) : folder
        return rest.split(separator: "/").joined(separator: Theme.isRightToLeft ? " ◂ " : " ▸ ")
    }
    public var subject: Icons.Subject {
        if isServer { return .server }
        if isDisk { return .disk }
        if let look { return .dressedFolder(path: path, look: look) }
        return .file(path: path, isFolder: isFolder, changed: modified)
    }
}

/// Labels that the user gives files, kept where other Linux desktops look for
/// them too (the attribute `user.xdg.tags`).
public enum FileTags {
    private static let attribute = "user.xdg.tags"
    /// Those with a colour of their own.
    public static let usual = ["Red", "Orange", "Yellow", "Green", "Blue", "Purple", "Gray"]

    public static func read(_ path: String) -> [String] {
        var buffer = [UInt8](repeating: 0, count: 1024)
        var n = cf_attribute(path, attribute, &buffer, buffer.count, 1)
        if n < 0, errno == ERANGE {
            buffer = [UInt8](repeating: 0, count: 65536)
            n = cf_attribute(path, attribute, &buffer, buffer.count, 1)
        }
        guard n > 0 else { return [] }
        return String(decoding: buffer[..<n], as: UTF8.self).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
    /// Returns false where the disk cannot keep them.
    @discardableResult
    public static func write(_ tags: [String], to path: String) -> Bool {
        if tags.isEmpty { return cf_remove_attribute(path, attribute) == 0 || errno == ENODATA }
        let bytes = Array(tags.map { $0.replacingOccurrences(of: ",", with: " ") }.joined(separator: ",").utf8)
        return cf_set_attribute(path, attribute, bytes, bytes.count) == 0
    }
}

/// In which order a folder's files are shown.
public struct FileOrder: Codable, Equatable, Sendable {
    public enum Key: String, Codable, CaseIterable, Sendable { case name, kind, modified, created, size, tags, folder }
    public var key = Key.name, ascending = true, foldersFirst = false
    public init(_ key: Key = .name, ascending: Bool = true, foldersFirst: Bool = false) {
        (self.key, self.ascending, self.foldersFirst) = (key, ascending, foldersFirst)
    }

    public func sorted(_ files: [FileEntry]) -> [FileEntry] {
        // Names of kinds take a while to find, so only once for each file.
        let kinds = key == .kind ? Dictionary(files.map { ($0.path, $0.kind) }) { a, _ in a } : [:]
        func compare<T: Comparable>(_ a: T, _ b: T) -> ComparisonResult { a < b ? .orderedAscending : a > b ? .orderedDescending : .orderedSame }
        return files.sorted { a, b in
            if foldersFirst, a.isFolder != b.isFolder { return a.isFolder }
            let order: ComparisonResult = switch key {
            case .name: .orderedSame
            case .kind: kinds[a.path]!.localizedCaseInsensitiveCompare(kinds[b.path]!)
            case .modified: compare(a.modified, b.modified)
            case .created: compare(a.created, b.created)
            case .size: compare(a.hasSize ? a.size : -1, b.hasSize ? b.size : -1)
            case .folder: a.folder.localizedStandardCompare(b.folder)
            // Files without any come last in both directions.
            case .tags: a.tags.isEmpty != b.tags.isEmpty ? (b.tags.isEmpty == ascending ? .orderedAscending : .orderedDescending) : compare(a.tags.first ?? "", b.tags.first ?? "")
            }
            if order != .orderedSame { return (order == .orderedAscending) == ascending }
            let names = a.title.localizedStandardCompare(b.title)
            return (names == .orderedAscending) == (key == .name ? ascending : true) && names != .orderedSame || names == .orderedSame && a.path < b.path
        }
    }
}

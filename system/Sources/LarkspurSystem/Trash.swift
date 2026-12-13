import Foundation
@_spi(Shell) import LarkspurKit

/// What was thrown away, kept as all Linux desktops do (freedesktop.org's trash
/// specification).
public final class Trash {
    public static let shared = Trash()
    private let fm = FileManager.default
    public private(set) var isFull = false
    public var onChange: () -> Void = {}
    private var watches: [FolderWatch] = []
    private var watched: [String] = []

    public var home: String { Self.home }
    public static let home: String = {
        let data = ProcessInfo.processInfo.environment["XDG_DATA_HOME"].flatMap { $0.isEmpty ? nil : $0 }
        return (data ?? NSHomeDirectory() + "/.local/share") + "/Trash"
    }()

    private init() { update() }

    /// Disks that are plugged in have a trash of their own.
    public var folders: [String] {
        let mounts = (try? String(contentsOfFile: "/proc/self/mounts", encoding: .utf8)) ?? ""
        let disks = mounts.split(separator: "\n").compactMap { line -> String? in
            let parts = line.split(separator: " ")
            guard parts.count > 1 else { return nil }
            let place = parts[1].replacingOccurrences(of: "\\040", with: " ")
            return ["/media/", "/mnt/", "/run/media/"].contains { place.hasPrefix($0) } ? place : nil
        }
        return [home] + disks.map { "\($0)/.Trash-\(getuid())" }.filter { fm.fileExists(atPath: $0) }
    }

    public func update() {
        let folders = folders
        let now = folders.contains { !((try? fm.contentsOfDirectory(atPath: $0 + "/files")) ?? []).isEmpty }
        if folders != watched {
            watched = folders
            watches = folders.map { FolderWatch($0 + "/files") { [weak self] in self?.update() } }
        }
        guard now != isFull else { return }
        isFull = now
        onChange()
    }

    /// Asks, and then deletes everything in it for good.
    public func empty() {
        Alert("Are you sure you want to permanently erase the items in the Trash?", message: "You can’t undo this action.", style: .warning)
            .button("Empty Trash", role: .destructive) { [self] in
                let folders = folders
                Application.shared.loop.inBackground({ folders.flatMap(Self.erase) }) { [self] failed in
                    update()
                    if !isFull { Sound.emptyTrash.play() }
                    guard let first = failed.first else { return }
                    Alert("Some items could not be erased.", message: "“\(first)” may belong to another user, or be in use.", style: .warning).show()
                }
            }
            .button("Cancel", role: .cancel)
            .show()
    }

    /// Returns what is still there.
    private static func erase(_ trash: String) -> [String] {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(atPath: trash + "/files")) ?? []
        for file in files {
            let path = "\(trash)/files/\(file)"
            if (try? fm.removeItem(atPath: path)) == nil {
                // Folders that may not be changed keep what is in them.
                for case let inner as String in fm.enumerator(atPath: path) ?? .init() { makeWritable("\(path)/\(inner)") }
                makeWritable(path)
                try? fm.removeItem(atPath: path)
            }
            if !exists(path) { try? fm.removeItem(atPath: "\(trash)/info/\(file).trashinfo") }
        }
        return files.filter { exists("\(trash)/files/\($0)") }
    }
    private static func makeWritable(_ path: String) {
        var info = stat()
        if lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR { chmod(path, info.st_mode & 0o7777 | 0o700) }
    }
    private static func exists(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0
    }

    /// Whether a folder shows what was thrown away, on this disk or another.
    public func contains(_ folder: String) -> Bool { watched.contains { folder == $0 + "/files" } }

    /// Moves files there, and then tells which could not be moved.
    public func put(_ files: [String], then: @escaping (_ failed: [String]) -> Void) {
        let trusted = KnownApps.trusted(files)
        Application.shared.loop.inBackground({ files.map { (from: $0, to: Self.move($0)) } }) { [self] results in
            update()
            KnownApps.keepTrust(trusted, results.compactMap { result in result.to.map { (result.from, $0) } })
            then(results.filter { $0.to == nil }.map(\.from))
        }
    }

    /// Moves a file there and returns its new place. For any thread.
    public static func move(_ file: String) -> String? {
        let file = URL(fileURLWithPath: file).standardizedFileURL.path
        // Never the trash itself, nor something that holds it.
        guard exists(file), !file.hasPrefix(home + "/"), file != home, !home.hasPrefix(file + "/") else { return nil }
        if let place = move(file, into: home, saved: file) { return place }
        guard errno == EXDEV else { return nil }
        if let disk = disk(of: file) { return move(file, into: "\(disk)/.Trash-\(getuid())", saved: String(file.dropFirst(disk.count + 1))) }
        // Nobody but the administrator can make a trash on the system's own
        // disk, which is where the apps are. So these go to the one at home.
        return canRemove(file) ? move(file, into: home, saved: file, copies: true) : nil
    }

    /// Whether a file can be removed with all that is in it. It is copied before
    /// that, and should not be there twice or lose a part.
    static func canRemove(_ file: String) -> Bool {
        var folder = stat(), info = stat()
        let parent = (file as NSString).deletingLastPathComponent
        guard access(parent, W_OK | X_OK) == 0, stat(parent, &folder) == 0, lstat(file, &info) == 0 else { return false }
        if folder.st_mode & S_ISVTX != 0, getuid() != 0, folder.st_uid != getuid(), info.st_uid != getuid() { return false }
        return canEmpty(file)
    }
    private static func canEmpty(_ path: String) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0 else { return false }
        guard info.st_mode & S_IFMT == S_IFDIR else { return true }
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: path) else { return false }
        // The rights of one's own folders can be changed.
        return names.isEmpty || (info.st_uid == getuid() || access(path, W_OK | X_OK) == 0) && names.allSatisfy { canEmpty(path + "/" + $0) }
    }

    /// Moves, also to another disk if asked to.
    private static func bring(_ file: String, to place: String, copies: Bool) -> Bool {
        if rename(file, place) == 0 { return true }
        guard errno == EXDEV, copies else { return false }
        let result = FileWork(.move, [.init(from: file, to: place)]).run { _, _ in (.stop, false) }
        errno = EIO
        return !result.items.isEmpty
    }

    private static func move(_ file: String, into trash: String, saved: String, copies: Bool = false) -> String? {
        for part in ["files", "info"] {
            do { try FileManager.default.createDirectory(atPath: "\(trash)/\(part)", withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }
            catch { return nil }
        }
        let name = URL(fileURLWithPath: file).lastPathComponent
        let base = name as NSString, ending = base.pathExtension
        let date = DateFormatter()
        date.locale = Locale(identifier: "en_US_POSIX")
        date.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        let path = saved.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? saved
        let info = Data("[Trash Info]\nPath=\(path)\nDeletionDate=\(date.string(from: Date()))\n".utf8)
        for n in 1..<10_000 {
            let free = n == 1 ? name : ending.isEmpty ? "\(name) \(n)" : "\(base.deletingPathExtension) \(n).\(ending)"
            // Whoever makes the note first has the name.
            let note = "\(trash)/info/\(free).trashinfo"
            let fd = open(note, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, 0o600)
            if fd < 0 { if errno == EEXIST { continue } else { return nil } }
            let written = info.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
            close(fd)
            if written == info.count, !exists("\(trash)/files/\(free)"), bring(file, to: "\(trash)/files/\(free)", copies: copies) { return "\(trash)/files/\(free)" }
            let reason = errno
            unlink(note)
            if exists("\(trash)/files/\(free)") { continue }
            errno = reason
            return nil
        }
        return nil
    }

    /// Where a file in the trash was before, and the note about it.
    public static func origin(of file: String) -> (path: String, note: String)? {
        let files = (file as NSString).deletingLastPathComponent, trash = (files as NSString).deletingLastPathComponent
        let note = "\(trash)/info/\((file as NSString).lastPathComponent).trashinfo"
        guard files.hasSuffix("/files"), let text = try? String(contentsOfFile: note, encoding: .utf8),
              let line = text.split(separator: "\n").first(where: { $0.hasPrefix("Path=") }),
              let path = line.dropFirst(5).removingPercentEncoding, !path.isEmpty else { return nil }
        // On other disks it counts from where the disk begins.
        return (path.hasPrefix("/") ? path : (trash as NSString).deletingLastPathComponent + "/" + path, note)
    }
    /// Removes the notes about files that were deleted from the trash.
    public static func forget(_ files: [String]) {
        for file in files { if let note = origin(of: file)?.note { unlink(note) } }
    }
    /// Puts a file back, next to one that has taken its name if need be. Returns
    /// where it is now.
    public static func putBack(_ file: String) -> String? {
        guard let (path, note) = origin(of: file) else { return nil }
        let folder = (path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let place = exists(path) ? FileWork.free(path) : path
        guard bring(file, to: place, copies: true) else { return nil }
        unlink(note)
        return place
    }

    /// Where the disk that holds a file begins.
    private static func disk(of file: String) -> String? {
        var info = stat()
        guard lstat(file, &info) == 0 else { return nil }
        let device = info.st_dev
        var folder = URL(fileURLWithPath: file).deletingLastPathComponent(), last: String?
        while stat(folder.path, &info) == 0, info.st_dev == device {
            last = folder.path
            if folder.path == "/" { return nil }
            folder.deleteLastPathComponent()
        }
        return last
    }
}

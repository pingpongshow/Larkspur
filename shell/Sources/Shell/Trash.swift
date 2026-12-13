import Foundation
@_spi(Shell) import LarkspurKit

/// What was thrown away, kept as all Linux desktops do (freedesktop.org's trash
/// specification).
final class Trash {
    static let shared = Trash()
    private let fm = FileManager.default
    private(set) var isFull = false
    var onChange: () -> Void = {}
    private var watches: [FolderWatch] = []
    private var watched: [String] = []

    let home: String = {
        let data = ProcessInfo.processInfo.environment["XDG_DATA_HOME"].flatMap { $0.isEmpty ? nil : $0 }
        return (data ?? NSHomeDirectory() + "/.local/share") + "/Trash"
    }()

    private init() { update() }

    /// Disks that are plugged in have a trash of their own.
    private var folders: [String] {
        let mounts = (try? String(contentsOfFile: "/proc/self/mounts", encoding: .utf8)) ?? ""
        let disks = mounts.split(separator: "\n").compactMap { line -> String? in
            let parts = line.split(separator: " ")
            guard parts.count > 1 else { return nil }
            let place = parts[1].replacingOccurrences(of: "\\040", with: " ")
            return ["/media/", "/mnt/", "/run/media/"].contains { place.hasPrefix($0) } ? place : nil
        }
        return [home] + disks.map { "\($0)/.Trash-\(getuid())" }.filter { fm.fileExists(atPath: $0) }
    }

    func update() {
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
    func empty() {
        Alert("Are you sure you want to permanently erase the items in the Trash?", message: "You can’t undo this action.", style: .warning)
            .button("Empty Trash", role: .destructive) { [self] in
                let folders = folders
                Application.shared.loop.inBackground({ folders.flatMap(Self.erase) }) { [self] failed in
                    update()
                    Sound.emptyTrash.play()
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

    /// Moves files there. Returns those that could not be moved.
    func put(_ files: [String]) -> [String] {
        let failed = files.filter { !put($0) }
        update()
        return failed
    }

    private func put(_ file: String) -> Bool {
        let file = URL(fileURLWithPath: file).standardizedFileURL.path
        // Never the trash itself, nor something that holds it.
        guard Self.exists(file), !file.hasPrefix(home + "/"), file != home, !home.hasPrefix(file + "/") else { return false }
        if move(file, into: home, saved: file) { return true }
        guard errno == EXDEV, let disk = disk(of: file) else { return false }
        let relative = String(file.dropFirst(disk.count + 1))
        return move(file, into: "\(disk)/.Trash-\(getuid())", saved: relative)
    }

    private func move(_ file: String, into trash: String, saved: String) -> Bool {
        for part in ["files", "info"] {
            do { try fm.createDirectory(atPath: "\(trash)/\(part)", withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }
            catch { return false }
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
            if fd < 0 { if errno == EEXIST { continue } else { return false } }
            let written = info.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
            close(fd)
            if written == info.count, !Self.exists("\(trash)/files/\(free)"), rename(file, "\(trash)/files/\(free)") == 0 { return true }
            let reason = errno
            unlink(note)
            if Self.exists("\(trash)/files/\(free)") { continue }
            errno = reason
            return false
        }
        return false
    }

    /// Where the disk that holds a file begins.
    private func disk(of file: String) -> String? {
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

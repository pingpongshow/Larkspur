import CFiles
import Foundation
import LarkspurKit

/// Copies or moves files, on a thread of its own. Nothing half done ever has the
/// name of the finished file, and what gets replaced goes to the trash.
public final class FileWork: @unchecked Sendable { // `lock` guards what both sides use.
    public enum Kind: Sendable { case copy, move }
    public struct Item: Equatable, Sendable {
        public var from: String, to: String
        public init(from: String, to: String) { (self.from, self.to) = (from, to) }
    }
    public enum Answer: Sendable { case replace, keepBoth, merge, skip, stop }
    public struct Conflict: Sendable {
        public var from: FileEntry, to: FileEntry
        /// Both are folders, whose contents can be put together.
        public var canMerge: Bool { from.isFolder && to.isFolder && !from.isLink && !to.isLink }
    }
    public struct Progress: Sendable {
        public var done: Int64 = 0, total: Int64 = 0
        /// The size is not known yet.
        public var isPreparing = true
        public var current = ""
        public init() {}
    }
    public struct Result: Sendable {
        /// Files that are now at their new place.
        public var items: [Item] = []
        /// What they replaced, and where that is in the trash.
        public var replaced: [Item] = []
        public var failures: [(name: String, reason: String)] = []
        public var wasStopped = false
    }

    public let kind: Kind
    private let items: [Item]
    private let lock = NSLock()
    private var state = Progress(), isStopped = false
    private var result = Result()
    private var ask: (Conflict, _ isLast: Bool) -> (Answer, forAll: Bool) = { _, _ in (.stop, false) }
    private var answerForAll: Answer?

    /// Into a folder. Files that are there already get another name when copied;
    /// there is nothing to do when they are moved.
    public init(_ kind: Kind, _ files: [String], into folder: String) {
        self.kind = kind
        items = files.compactMap { file in
            let from = Self.clean(file), name = (from as NSString).lastPathComponent
            let to = folder == "/" ? "/" + name : folder + "/" + name
            return kind == .move && from == to ? nil : Item(from: from, to: to)
        }
    }
    /// To places with names of their own.
    public init(_ kind: Kind, _ items: [Item]) { (self.kind, self.items) = (kind, items) }

    /// Without `.`, `..` and a slash at the end, but with links as they are.
    static func clean(_ path: String) -> String { (path as NSString).standardizingPath }

    public var progress: Progress { lock.withLock { state } }
    public func stop() { lock.withLock { isStopped = true } }
    private var shouldStop: Bool { lock.withLock { isStopped } }

    /// Does it all and returns what came of it. Not for the main thread. `ask`
    /// may wait for the user.
    public func run(ask: @escaping (Conflict, _ isLast: Bool) -> (Answer, forAll: Bool)) -> Result {
        self.ask = ask
        // Only what is really copied counts.
        let sizes = items.map { item in kind == .move && Self.sameDisk(item.from, item.to) ? 0 : size(of: item.from) }
        lock.withLock { (state.total, state.isPreparing) = (sizes.reduce(0, +), false) }
        for (i, item) in items.enumerated() {
            if shouldStop { result.wasStopped = true; break }
            lock.withLock { state.current = (item.from as NSString).lastPathComponent }
            do { try place(item, isLast: i == items.count - 1) }
            catch let problem as Problem { fail(item.from, problem) }
            catch { fail(item.from, Problem(message: "\(error)")) }
        }
        return result
    }

    private struct Problem: Error {
        var message: String, isStop = false
        /// Why the system refused.
        var code: Int32 = 0
        static var last: Problem {
            let code = errno
            let message = switch code {
                case EACCES, EPERM: tr("You are not allowed to do this here.")
                case ENOSPC, EDQUOT: tr("There is not enough space.")
                case EROFS: tr("This disk cannot be changed.")
                case ENAMETOOLONG: tr("The name is too long for this disk.")
                case EFBIG: tr("The file is too large for this disk.")
                case EINVAL: tr("This disk does not allow such a name.")
                case ENOENT: tr("It is no longer there.")
                default: String(cString: strerror(code)) + "."
            }
            return Problem(message: message, code: code)
        }
        static let stop = Problem(message: "", isStop: true)
    }
    private func fail(_ path: String, _ problem: Problem) {
        if problem.isStop { result.wasStopped = true } else { result.failures.append(((path as NSString).lastPathComponent, problem.message)) }
    }

    /// Brings one file or folder to its place, whatever is there.
    private func place(_ item: Item, isLast: Bool) throws {
        guard let from = FileEntry(item.from) else { errno = ENOENT; throw Problem.last }
        if from.isFolder, !from.isLink, (Self.real(Self.parent(item.to)) + "/").hasPrefix(Self.real(item.from) + "/") {
            throw Problem(message: tr("A folder cannot be put into itself."))
        }
        guard let there = FileEntry(item.to) else { return try put(item) }
        // A copy next to the original.
        if Self.isSame(item.from, item.to) {
            if kind == .copy || item.from != item.to && from.name.lowercased() != there.name.lowercased() { return try put(Item(from: item.from, to: Self.free(item.to, isCopy: true))) }
            return try put(item) // Only upper and lower case changed.
        }
        let conflict = Conflict(from: from, to: there)
        var answer = answerForAll
        if answer == .merge, !conflict.canMerge { answer = nil }
        if answer == nil {
            let (new, forAll) = ask(conflict, isLast)
            if forAll { answerForAll = new }
            answer = new
        }
        switch answer! {
        case .stop: stop(); throw Problem.stop
        case .skip:
            let skipped = size(of: item.from)
            lock.withLock { state.done += skipped }
        case .keepBoth: try put(Item(from: item.from, to: Self.free(item.to)))
        case .merge: try merge(item)
        case .replace:
            // Not if what is replaced holds the new one.
            guard !(Self.real(item.from) + "/").hasPrefix(Self.real(item.to) + "/") else { throw Problem(message: tr("It is in the folder that it would replace.")) }
            if kind == .copy || !Self.sameDisk(item.from, item.to) {
                // The old one stays until the new one is complete.
                let ready = try copy(item)
                do { try clear(item.to); try moveNew(ready, item.to) } catch { Self.erase(ready); throw error }
                if kind == .move { try removeOriginal(item) }
                result.items.append(item)
            } else {
                try clear(item.to)
                try put(item)
            }
        }
    }

    /// Puts what is in the way into the trash.
    private func clear(_ path: String) throws {
        guard let place = Trash.move(path) else { throw Problem(message: tr("What is there already could not be moved to the Trash.")) }
        result.replaced.append(Item(from: path, to: place))
    }

    private func merge(_ item: Item) throws {
        let names = try FileManager.default.contentsOfDirectory(atPath: item.from).sorted()
        for name in names {
            if shouldStop { throw Problem.stop }
            do { try place(Item(from: item.from + "/" + name, to: item.to + "/" + name), isLast: false) }
            catch let problem as Problem { if problem.isStop { throw problem }; fail(item.from + "/" + name, problem) }
        }
        // Nothing left in it, unless something was skipped.
        if kind == .move { rmdir(item.from) }
    }

    /// To a place where nothing is.
    private func put(_ item: Item) throws {
        if kind == .move, Self.sameDisk(item.from, item.to) {
            do { try moveNew(item.from, item.to); result.items.append(item); return }
            catch let problem as Problem where problem.code == EXDEV {} // Parts of a disk can look like one and not be.
        }
        let ready = try copy(item)
        do { try moveNew(ready, item.to) } catch { Self.erase(ready); throw error }
        if kind == .move { try removeOriginal(item) }
        result.items.append(item)
    }
    private func removeOriginal(_ item: Item) throws {
        // Not before the copy is safe, should the power fail or the stick be pulled.
        guard cf_sync_disk(Self.parent(item.to)) == 0, Self.erase(item.from) else { throw Problem(message: tr("It was copied, but the original could not be removed.")) }
    }

    /// Fails if something has the name already.
    private func moveNew(_ from: String, _ to: String) throws {
        if cf_rename_new(from, to) == 0 { return }
        // Some disks do not know this flag, or call other case the same name.
        guard errno == EINVAL || errno == ENOSYS || errno == EEXIST && Self.isSame(from, to) else { throw Problem.last }
        var info = stat()
        if lstat(to, &info) == 0, !Self.isSame(from, to) { errno = EEXIST; throw Problem.last }
        guard rename(from, to) == 0 else { throw Problem.last }
    }

    // MARK: Copying

    /// Makes a complete copy next to the goal, under a name that tells everyone
    /// that it is not ready. Returns that name.
    private func copy(_ item: Item) throws -> String {
        let folder = Self.parent(item.to)
        var space = statvfs()
        if statvfs(folder, &space) == 0, space.f_blocks > 0 {
            let room = Int64(clamping: UInt64(space.f_bavail) * UInt64(space.f_frsize)), needed = size(of: item.from)
            if needed > room { throw Problem(message: tr("There is not enough space: \(FileSize.text(needed - room)) more are needed.")) }
        }
        let name = (item.to as NSString).lastPathComponent
        let ready = "\(folder)/.\(name.prefix(120)).\(UInt32.random(in: 0x1000...0xFFFF_FFFF)).part"
        do { try copyTree(item.from, ready) } catch { Self.erase(ready); throw error }
        return ready
    }

    private func copyTree(_ from: String, _ to: String) throws {
        if shouldStop { throw Problem.stop }
        var info = stat()
        guard lstat(from, &info) == 0 else { throw Problem.last }
        switch info.st_mode & S_IFMT {
        case S_IFDIR:
            guard mkdir(to, 0o700) == 0 else { throw Problem.last }
            guard let folder = opendir(from) else { throw Problem.last }
            var names: [String] = []
            while let entry = readdir(folder) {
                let name = withUnsafePointer(to: &entry.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: 256) { String(cString: $0) } }
                if name != ".", name != ".." { names.append(name) }
            }
            closedir(folder)
            for name in names { try copyTree(from + "/" + name, to + "/" + name) }
        case S_IFREG: return try copyFile(from, to, info)
        case S_IFLNK:
            var buffer = [CChar](repeating: 0, count: Int(PATH_MAX) + 1)
            guard readlink(from, &buffer, Int(PATH_MAX)) >= 0, symlink(buffer, to) == 0 else { throw Problem.last }
            let times = [info.st_atim, info.st_mtim]
            utimensat(AT_FDCWD, to, times, AT_SYMLINK_NOFOLLOW)
            return
        case S_IFIFO: guard mkfifo(to, info.st_mode & 0o7777) == 0 else { throw Problem.last }
        default: throw Problem(message: tr("“\((from as NSString).lastPathComponent)” is not a file that can be copied."))
        }
        let fd = open(to, O_RDONLY | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw Problem.last }
        finish(fd, like: from, info)
        close(fd)
    }

    private func copyFile(_ from: String, _ to: String, _ info: stat) throws {
        let source = open(from, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard source >= 0 else { throw Problem.last }
        defer { close(source) }
        let target = open(to, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard target >= 0 else { throw Problem.last }
        var isOpen = true
        defer { if isOpen { close(target) } }
        lock.withLock { state.current = (from as NSString).lastPathComponent }
        if cf_clone(target, source) == 0 {
            lock.withLock { state.done += Int64(info.st_size) }
        } else {
            var usesKernel = true, buffer: [UInt8] = []
            while true {
                if shouldStop { throw Problem.stop }
                var n = 0
                if usesKernel {
                    n = cf_copy_range(source, target, 8 << 20)
                    // Also files that say they are empty but are not, as in /proc.
                    if n < 0 && [EXDEV, EINVAL, ENOSYS, EOPNOTSUPP, EBADF, EPERM].contains(errno) || n == 0 {
                        usesKernel = false
                        buffer = [UInt8](repeating: 0, count: 1 << 20)
                        continue
                    }
                } else {
                    n = read(source, &buffer, buffer.count)
                    var sent = 0
                    while n > 0, sent < n {
                        let m = buffer[sent..<n].withUnsafeBytes { write(target, $0.baseAddress, $0.count) }
                        if m < 0 { if errno == EINTR { continue }; throw Problem.last }
                        sent += m
                    }
                }
                if n < 0 { if errno == EINTR { continue }; throw Problem.last }
                if n == 0 { break }
                lock.withLock { state.done += Int64(n) }
            }
        }
        finish(target, like: from, info)
        // Full disks and network shares sometimes only complain now.
        isOpen = false
        guard close(target) == 0 || errno == EINTR else { throw Problem.last }
    }

    /// Rights, times and attributes, as far as this disk can keep them.
    private func finish(_ fd: Int32, like from: String, _ info: stat) {
        cf_copy_attributes(from, fd)
        fchmod(fd, info.st_mode & 0o777)
        let times = [info.st_atim, info.st_mtim]
        futimens(fd, times)
    }

    private func size(of path: String) -> Int64 {
        if shouldStop { return 0 }
        var info = stat()
        guard lstat(path, &info) == 0 else { return 0 }
        guard info.st_mode & S_IFMT == S_IFDIR else { return info.st_mode & S_IFMT == S_IFREG ? Int64(info.st_size) : 0 }
        return ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).reduce(0) { $0 + size(of: path + "/" + $1) }
    }

    // MARK: Paths

    static func parent(_ path: String) -> String { (path as NSString).deletingLastPathComponent }
    /// With all links followed.
    static func real(_ path: String) -> String {
        guard let p = realpath(path, nil) else { return path }
        defer { Glibc.free(p) }
        return String(cString: p)
    }
    static func isSame(_ a: String, _ b: String) -> Bool {
        var one = stat(), two = stat()
        return lstat(a, &one) == 0 && lstat(b, &two) == 0 && one.st_ino == two.st_ino && one.st_dev == two.st_dev
            && (a == b || real(parent(a)) == real(parent(b)))
    }
    public static func sameDisk(_ file: String, _ goal: String) -> Bool {
        var one = stat(), two = stat()
        return lstat(file, &one) == 0 && stat(parent(goal), &two) == 0 && one.st_dev == two.st_dev
    }
    /// A name that nothing has yet: “Letter 2.txt”, or “Letter copy.txt”.
    public static func free(_ path: String, isCopy: Bool = false) -> String {
        let folder = parent(path), name = (path as NSString).lastPathComponent
        var isFolder: ObjCBool = false
        let hasEnding = !(FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) && isFolder.boolValue)
        var ending = hasEnding ? (name as NSString).pathExtension : ""
        if hasEnding, name.lowercased().hasSuffix(".tar.\(ending.lowercased())") { ending = String(name.suffix(ending.count + 4)) }
        var base = ending.isEmpty ? name : String(name.dropLast(ending.count + 1))
        if base.isEmpty { (base, ending) = (name, "") }
        let tail = ending.isEmpty ? "" : "." + ending
        var first = 2
        // A copy of a copy counts on.
        // The word for a copy follows the name in every language there is so far: "Brief Kopie".
        let copy = NSRegularExpression.escapedPattern(for: tr("\("") copy"))
        if let match = base.range(of: isCopy ? copy + "( [0-9]+)?$" : " [0-9]+$", options: .regularExpression) {
            let number = Int(base[match].filter(\.isNumber)) ?? 1
            if number < 1000 { (base, first) = (String(base[..<match.lowerBound]), number + 1) }
        } else if isCopy { first = 1 }
        var info = stat()
        for n in first... {
            let new = isCopy ? (n == 1 ? tr("\(base) copy") : tr("\(base) copy \(n)")) : "\(base) \(n)"
            let place = (folder == "/" ? "" : folder) + "/" + new + tail
            if lstat(place, &info) != 0 { return place }
        }
        return path
    }

    /// For good, whatever rights are set inside.
    @discardableResult
    public static func erase(_ path: String) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0 else { return true }
        if info.st_mode & S_IFMT == S_IFDIR {
            chmod(path, info.st_mode & 0o7777 | 0o700)
            for name in (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [] { erase(path + "/" + name) }
            return rmdir(path) == 0
        }
        return unlink(path) == 0
    }
}

public enum FileSize {
    /// Such as “4.2 MB”, with thousands of 1000, not 1024.
    public static func text(_ bytes: Int64) -> String {
        if bytes < 1000 { return tr("\(bytes) bytes", one: "\(bytes) byte", count: Int(bytes)) }
        var value = Double(bytes) / 1000, unit = 0
        let units = [tr("KB"), tr("MB"), tr("GB"), tr("TB"), tr("PB")]
        while value >= 999.5, unit < units.count - 1 { value /= 1000; unit += 1 }
        let digits = unit == 0 || value >= 99.95 ? 0 : unit == 1 ? 1 : 2
        let number = value.formatted(.number.precision(.fractionLength(0...digits)))
        return tr("\(number) \(units[unit])", context: "size")
    }
}

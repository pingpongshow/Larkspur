import Foundation
@_spi(Shell) import LarkspurKit

/// The files of a folder in order, kept up to date. It is read in the background,
/// as a disk in the network can be slow.
public final class FolderListing {
    public let path: String
    public private(set) var files: [FileEntry] = []
    public private(set) var isLoaded = false
    /// Why it cannot be read.
    public private(set) var problem: String?
    /// Nil leaves them as they were found.
    public var order: FileOrder? { didSet { if order != oldValue { arrange() } } }
    public var showsHidden: Bool { didSet { if showsHidden != oldValue { arrange() } } }
    /// Something in it changed, or it was read for the first time.
    public var onChange: () -> Void = {}
    private var all: [FileEntry] = []
    private var watches: [FolderWatch] = []
    /// Finds files with the help of something else, and tells whether `read`
    /// has to look too.
    public typealias Finder = (_ done: @escaping (_ paths: [String], _ readsToo: Bool) -> Void) -> Void
    private let find: Finder?
    /// Lives as long as the listing, so that a long `read` can tell from a weak
    /// reference to it that nobody waits any more.
    public var interest: AnyObject?
    private let read: @Sendable () -> (files: [FileEntry], problem: String?)
    private var isReading = false, isStale = false, round = 0

    public convenience init(_ path: String, order: FileOrder = FileOrder(), showsHidden: Bool = false) {
        self.init(path, watching: [path], order: order, showsHidden: showsHidden) { Self.read(path) }
    }
    /// Files from several places, found by `read` in the background whenever
    /// something in the watched folders changes.
    public init(_ path: String = "", watching folders: [String], order: FileOrder? = FileOrder(), showsHidden: Bool = false, find: Finder? = nil,
                read: @escaping @Sendable () -> (files: [FileEntry], problem: String?)) {
        (self.path, self.order, self.showsHidden, self.find, self.read) = (path, order, showsHidden, find, read)
        watches = folders.map { FolderWatch($0) { [weak self] in self?.reload() } }
        reload()
    }

    public func reload() {
        // One at a time; what changes meanwhile is read afterwards.
        if isReading { isStale = true; return }
        (isReading, isStale) = (true, false)
        guard let find else { return load(read) }
        find { [weak self] paths, readsToo in
            guard let self else { return }
            let read = read
            load {
                let files = paths.compactMap { FileEntry($0) }
                guard readsToo else { return (files, nil) }
                let more = read()
                return (files + more.files, more.problem)
            }
        }
    }
    private func load(_ read: @escaping @Sendable () -> (files: [FileEntry], problem: String?)) {
        let order = order, old = all
        Application.shared.loop.inBackground({ () -> (all: [FileEntry], sorted: [FileEntry], problem: String?) in
            let (new, problem) = read()
            return (new, new == old ? [] : order?.sorted(new) ?? new, problem)
        }) { [weak self] result in
            guard let self else { return }
            isReading = false
            let isNew = !isLoaded || result.all != all || result.problem != problem
            (isLoaded, problem) = (true, result.problem)
            if result.all != all {
                all = result.all
                if order == self.order { show(result.sorted) } else { arrange() }
            } else if isNew { onChange() }
            if isStale { reload() }
        }
    }

    /// Puts what is known in another order.
    private func arrange() {
        round += 1
        let round = round, order = order, all = all
        // At once for most folders, so that nothing flickers.
        guard let order else { return show(all) }
        if all.count < 2000 { return show(order.sorted(all)) }
        Application.shared.loop.inBackground({ order.sorted(all) }) { [weak self] sorted in
            if let self, self.round == round { show(sorted) }
        }
    }
    private func show(_ sorted: [FileEntry]) {
        files = showsHidden ? sorted : sorted.filter { !$0.isHidden }
        onChange()
    }

    public static func read(_ path: String) -> (files: [FileEntry], problem: String?) {
        guard let folder = opendir(path) else {
            let reason = switch errno {
                case EACCES, EPERM: tr("You are not allowed to see what is in this folder.")
                case ENOENT: tr("This folder is no longer there.")
                default: String(cString: strerror(errno)) + "."
            }
            return ([], reason)
        }
        defer { closedir(folder) }
        var names: [String] = []
        while let entry = readdir(folder) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: 256) { String(cString: $0) } }
            if name != ".", name != ".." { names.append(name) }
        }
        // Some programs list more files to hide here.
        let hidden: Set<String> = names.contains(".hidden")
            ? Set(((try? String(contentsOfFile: path + "/.hidden", encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)) : []
        let base = path == "/" ? "" : path
        return (names.sorted().compactMap { name in
            var file = FileEntry(base + "/" + name)
            if hidden.contains(name) { file?.isHidden = true }
            return file
        }, nil)
    }
}

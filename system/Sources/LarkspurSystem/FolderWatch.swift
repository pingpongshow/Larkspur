import Foundation
@_spi(Shell) import LarkspurKit

/// Tells when something in a folder is added, removed, renamed or saved. The
/// folder need not exist yet.
public final class FolderWatch {
    private let path: String, changed: () -> Void
    private var watch: Int32 = -1, timer: EventLoop.Timer?, retry: EventLoop.Timer?

    private static let fd = inotify_init1(Int32(IN_NONBLOCK | IN_CLOEXEC))
    private static var active: [ObjectIdentifier: () -> FolderWatch?] = [:]
    private static var isReading = false

    public init(_ path: String, _ changed: @escaping () -> Void) {
        (self.path, self.changed) = (path, changed)
        Self.active[ObjectIdentifier(self)] = { [weak self] in self }
        Self.startReading()
        begin()
    }
    deinit {
        Self.active[ObjectIdentifier(self)] = nil
        timer?.cancel()
        retry?.cancel()
        // Others may watch the same folder, which then has the same number.
        let watch = watch
        if watch >= 0, !Self.active.values.contains(where: { $0()?.watch == watch }) { inotify_rm_watch(Self.fd, watch) }
    }

    private func begin() {
        let events = UInt32(IN_CREATE | IN_DELETE | IN_MOVED_FROM | IN_MOVED_TO | IN_CLOSE_WRITE | IN_ATTRIB | IN_DELETE_SELF | IN_MOVE_SELF | IN_ONLYDIR)
        watch = inotify_add_watch(Self.fd, path, events)
        guard watch < 0 else { return }
        retry = Application.shared.loop.schedule(after: 3) { [weak self] in
            guard let self else { return }
            begin()
            if watch >= 0 { changed() }
        }
    }

    private static func startReading() {
        guard !isReading, fd >= 0 else { return }
        isReading = true
        Application.shared.loop.whenReadable(fd) {
            var buffer = [UInt8](repeating: 0, count: 16384), touched: Set<Int32> = [], gone: Set<Int32> = []
            while true {
                let n = read(fd, &buffer, buffer.count)
                guard n > 0 else { break }
                buffer.withUnsafeBytes { bytes in
                    var at = 0
                    while at + 16 <= n {
                        let watch = bytes.loadUnaligned(fromByteOffset: at, as: Int32.self)
                        let mask = bytes.loadUnaligned(fromByteOffset: at + 4, as: UInt32.self)
                        let length = bytes.loadUnaligned(fromByteOffset: at + 12, as: UInt32.self)
                        touched.insert(watch)
                        if mask & UInt32(IN_IGNORED | IN_DELETE_SELF | IN_MOVE_SELF) != 0 { gone.insert(watch) }
                        at += 16 + Int(length)
                    }
                }
            }
            for item in active.values.compactMap({ $0() }) where touched.contains(item.watch) {
                if gone.contains(item.watch) { item.watch = -1; item.begin() }
                item.report()
            }
        }
    }
    /// Many files can change at once, as when a folder is emptied.
    private func report() {
        timer?.cancel()
        timer = Application.shared.loop.schedule(after: 0.08) { [weak self] in self?.changed() }
    }
}

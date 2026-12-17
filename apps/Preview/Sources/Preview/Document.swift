import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// What a window shows: a picture, or pages. Sizes are in units of the document:
/// a pixel of a picture, or 1/72 inch on paper.
class Document {
    private(set) var path: String
    var name: String { (path as NSString).lastPathComponent }
    /// Its name, or whether it has changes.
    var onChange: () -> Void = {}
    /// There are other pages now, or they lie in another order.
    var onPages: () -> Void = {}
    /// Some look different, or all of them.
    var onLook: (Set<Int>?) -> Void = { _ in }
    /// What is drawn on top changed, which needs no new pictures of the pages.
    var onDrawn: () -> Void = {}

    init(_ path: String) {
        self.path = path
        stamp = Stamp(path)
        guard stamp != nil else { return }
        watch = FolderWatch((path as NSString).deletingLastPathComponent) { [weak self] in self?.look() }
    }

    // MARK: Pages

    var count: Int { 0 }
    /// Stays with a page wherever it goes.
    func id(_ i: Int) -> Int { i }
    func index(id: Int) -> Int? { (0..<count).first { self.id($0) == id } }
    func extent(_ i: Int) -> Size { Size(1, 1) }
    /// Points on the screen for each unit at 100 %.
    func unit(_ pixelScale: Double) -> Double { 1 }
    func label(_ i: Int) -> String { "\(i + 1)" }
    /// White paper that lies on a desk, instead of a picture.
    var isPaper: Bool { false }
    /// A picture of the whole page, perhaps too small. Asks for it if there is none yet.
    func small(_ i: Int) -> Image? { nil }
    /// In which scale to ask for parts if so many pixels are wanted for each
    /// unit; nil if the small picture will do.
    func partScale(_ i: Int, wanted: Double) -> Double? { nil }
    func part(_ i: Int, scale: Double, x: Int, y: Int, width: Int, height: Int, isWanted: @escaping () -> Bool, _ done: @escaping (Image?) -> Void) { done(nil) }
    func cannotShow(_ i: Int) -> Bool { false }

    // MARK: Changes

    private struct Step { var title: String, undo: () -> Void, redo: () -> Void }
    private var steps: [Step] = [], at = 0, savedAt = 0
    var canEdit: Bool { true }
    var isEdited: Bool { savedAt != at }
    var undoTitle: String? { at > 0 ? steps[at - 1].title : nil }
    var redoTitle: String? { at < steps.count ? steps[at].title : nil }

    /// Remembers how to take back what was just done.
    func did(_ title: String, undo: @escaping () -> Void, redo: @escaping () -> Void) {
        steps.removeSubrange(at...)
        if savedAt > at { savedAt = -1 }
        steps.append(Step(title: title, undo: undo, redo: redo))
        at += 1
        onChange()
    }
    func undo() { guard at > 0 else { return }; at -= 1; steps[at].undo(); onChange() }
    func redo() { guard at < steps.count else { return }; at += 1; steps[at - 1].redo(); onChange() }
    /// Takes back all since it was saved or opened.
    func revert() { while at > max(0, savedAt) { undo() }; while at < savedAt { redo() } }
    /// Gives up the oldest steps, which may hold much memory.
    func forget(_ count: Int) {
        steps.removeFirst(min(count, at))
        savedAt = savedAt >= count ? savedAt - count : -1
        at -= min(count, at)
    }
    var stepCount: Int { at }

    // MARK: Files

    struct Stamp: Equatable {
        var seconds: Int, nanoseconds: Int, size: Int, node: UInt64
        init?(_ path: String) {
            var info = stat()
            guard stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
            (seconds, nanoseconds, size, node) = (info.st_mtim.tv_sec, info.st_mtim.tv_nsec, Int(info.st_size), UInt64(info.st_ino))
        }
    }
    private var stamp: Stamp?, watch: FolderWatch?, checking: EventLoop.Timer?
    /// The file has another name or lies elsewhere now.
    func moved(to new: String) {
        path = new
        stamp = Stamp(new)
        watch = stamp == nil ? nil : FolderWatch((new as NSString).deletingLastPathComponent) { [weak self] in self?.look() }
        onChange()
    }
    /// Its file may not be changed, as it is locked, or lies where one may not write.
    var isFileLocked: Bool { access(path, W_OK) != 0 && access(path, F_OK) == 0 }
    /// Another app changed the file.
    var onReplaced: () -> Void = {}
    var isStale: Bool { Stamp(path).map { $0 != stamp } ?? false }
    private func look() {
        guard isStale else { return }
        // It may still be writing. Show it once nothing has changed for a moment.
        checking?.cancel()
        let seen = Stamp(path)
        checking = Application.shared.loop.schedule(after: 0.4) { [weak self] in
            guard let self, isStale else { return }
            if Stamp(path) == seen { onReplaced() } else { look() }
        }
    }

    /// The file with all changes, in the format of its ending. `done` gets nil and a reason if that fails.
    func content(_ done: @escaping (Result<Data, SafeFile.Problem>) -> Void) { done(.failure(.init(title: "", message: ""))) }
    func save(_ done: @escaping (SafeFile.Problem?) -> Void) {
        let savedAt = at
        write(to: path) { [weak self] problem in
            if let self, problem == nil {
                self.savedAt = savedAt
                stamp = Stamp(path)
                onChange()
            }
            done(problem)
        }
    }
    func write(to path: String, _ done: @escaping (SafeFile.Problem?) -> Void) {
        content { result in
            Application.shared.loop.inBackground({ () -> SafeFile.Problem? in
                do { try SafeFile.write(try result.get(), to: path); return nil }
                catch { return error as? SafeFile.Problem ?? .init(title: tr("“\((path as NSString).lastPathComponent)” can’t be saved."), message: error.localizedDescription) }
            }, then: done)
        }
    }
}

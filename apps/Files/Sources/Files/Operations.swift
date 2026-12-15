import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Everything that changes files, for all windows together, with one history
/// that can be undone.
final class Operations {
    static let shared = Operations()
    /// What happened to one file.
    enum Change {
        case moved(from: String, to: String)
        /// It is new here: made, copied or put back.
        case appeared(String)
        case trashed(String, place: String)
        case tagged(String, old: [String], new: [String])
    }
    struct Step { var title: String, changes: [Change] }
    private(set) var undoSteps: [Step] = [], redoSteps: [Step] = []
    private(set) var isUndoing = false
    private var loop: EventLoop { Application.shared.loop }
    private var jobs: [Job] = []
    var isWorking: Bool { !jobs.isEmpty }
    /// Files to show once they are there, such as those that were just copied.
    var onArrival: ([String]) -> Void = { _ in }
    private init() { loop.acceptPosts() }

    private func record(_ title: String, _ changes: [Change]) {
        guard !changes.isEmpty else { return }
        undoSteps.append(Step(title: title, changes: changes))
        if undoSteps.count > 50 { undoSteps.removeFirst() }
        redoSteps = []
    }
    private static func name(_ file: String) -> String { AppBundle.isBundle(file) ? Place.folder(file).title : (file as NSString).lastPathComponent }
    static func items(_ files: [String]) -> String {
        files.count == 1 ? "“\(name(files[0]))”" : "\(files.count) Items"
    }

    // MARK: Copying and moving

    func transfer(_ kind: FileWork.Kind, _ files: [String], into folder: String, on window: Window?, done: @escaping () -> Void = {}) {
        if Trash.shared.contains(folder) { return trash(files, on: window) }
        // Apps of the system cannot leave their place, but a link to them opens them from anywhere.
        let installed = files.filter(AppsFolder.isEntry), files = files.filter { !installed.contains($0) }
        if !installed.isEmpty { linkApps(installed, in: folder, on: window) }
        guard !files.isEmpty else { return done() }
        let wanted = folder, folder = AppsFolder.target(folder)
        if folder != wanted { try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true) }
        run(FileWork(kind, files, into: folder), files, to: folder, title: (kind == .copy ? "Copy of " : "Move of ") + Self.items(files), on: window, done: done)
    }
    func duplicate(_ files: [String], on window: Window?) {
        // Each one stays in its folder, which matters in unfolded lists.
        let items = files.map { FileWork.Item(from: $0, to: $0) }
        run(FileWork(.copy, items), files, to: "", title: "Duplicate of " + Self.items(files), on: window)
    }

    private func run(_ work: FileWork, _ files: [String], to folder: String, title: String, on window: Window?, done: @escaping () -> Void = {}) {
        let items = files.count == 1 ? Self.items(files) : "\(files.count) items"
        let trusted = KnownApps.trusted(files)
        let job = Job(work, (work.kind == .copy ? "Copying " : "Moving ") + items + (folder.isEmpty ? "" : " to “\(Place.folder(folder).title)”"), window: work.kind == .copy ? "Copy" : "Move")
        jobs.append(job)
        loop.inBackground({ [loop] in
            work.run { conflict, isLast in
                // This thread waits until the user has answered.
                let wait = DispatchSemaphore(value: 0)
                nonisolated(unsafe) var answer = (FileWork.Answer.stop, forAll: false)
                loop.post {
                    job.pause()
                    Self.ask(conflict, work.kind, isLast: isLast && files.count == 1, on: window) { answer = $0; job.resume(); wait.signal() }
                }
                wait.wait()
                return answer
            }
        }) { [self] result in
            let wasLong = job.end()
            jobs.removeAll { $0 === job }
            Trash.shared.update()
            KnownApps.keepTrust(trusted, result.items.map { ($0.from, $0.to) })
            let changes = result.replaced.map { Change.trashed($0.from, place: $0.to) }
                + result.items.map { work.kind == .move ? .moved(from: $0.from, to: $0.to) : .appeared($0.to) }
            record(title, changes)
            if !result.items.isEmpty { onArrival(result.items.map(\.to)) }
            if wasLong, !result.wasStopped, result.failures.isEmpty { Sound.complete.play() }
            Self.report(result.failures, "could not be \(work.kind == .move ? "moved" : "copied")", on: window)
            done()
        }
    }

    private static func ask(_ conflict: FileWork.Conflict, _ kind: FileWork.Kind, isLast: Bool, on window: Window?,
                            _ answered: @escaping ((FileWork.Answer, forAll: Bool)) -> Void) {
        let name = conflict.to.name, verb = kind == .move ? "moving" : "copying"
        let newer = conflict.from.modified == conflict.to.modified ? "An item" : conflict.from.modified < conflict.to.modified ? "A newer item" : "An older item"
        var forAll = false
        let alert = Alert("\(newer) named “\(name)” already exists in this location.",
                          message: conflict.canMerge ? "Do you want to merge both folders, or replace the one that is there with the one you’re \(verb)?"
                              : "Do you want to replace it with the one you’re \(verb)? The one that is there would go to the Trash.")
        alert.button("Keep Both") { answered((.keepBoth, forAll)) }
        if conflict.canMerge { alert.button("Merge") { answered((.merge, forAll)) } }
        alert.button("Replace", role: .destructive) { answered((.replace, forAll)) }
        if !isLast {
            alert.button("Skip") { answered((.skip, forAll)) }
            alert.extra = Checkbox("Apply to All") { forAll = $0 }
        }
        alert.button("Stop", role: .cancel) { answered((.stop, forAll)) }
        alert.show(on: usable(window))
    }
    /// A window that can still show a question.
    static func usable(_ window: Window?) -> Window? {
        window.flatMap { window in Application.shared.windows.contains { $0 === window } && !window.isBlocked ? window : nil }
    }

    static func report(_ failures: [(name: String, reason: String)], _ what: String, on window: Window?) {
        guard let first = failures.first else { return }
        let names = failures.prefix(4).map { "“\($0.name)”: \($0.reason)" } + (failures.count > 4 ? ["and \(failures.count - 4) more"] : [])
        Alert(failures.count == 1 ? "“\(first.name)” \(what)." : "\(failures.count) items \(what).",
              message: failures.count == 1 ? first.reason : names.joined(separator: "\n"), style: .warning).show(on: usable(window))
    }

    private func linkApps(_ files: [String], in folder: String, on window: Window?) {
        var made: [String] = [], failed: [(String, String)] = []
        for file in files {
            let name = (FileEntry(file)?.title ?? "App").replacingOccurrences(of: "/", with: "-") + ".desktop", wanted = folder + "/" + name
            let path = FileManager.default.fileExists(atPath: wanted) ? FileWork.free(wanted) : wanted
            if symlink(file, path) == 0 { made.append(path) } else { failed.append((name, String(cString: strerror(errno)) + ".")) }
        }
        record("Make Link", made.map { .appeared($0) })
        if !made.isEmpty { onArrival(made) }
        Self.report(failed, "could not be linked", on: window)
    }

    // MARK: Trash

    func trash(_ files: [String], on window: Window?) {
        // What came with the system is not just one file that can go.
        if let app = files.first(where: AppsFolder.isEntry) {
            let name = FileEntry(app)?.title ?? ""
            Alert("“\(name)” can’t be moved to the Trash.", message: "It is part of the system, or was installed as a package.", style: .warning).show(on: Self.usable(window))
            return
        }
        if files.contains(where: AppBundle.isBundle) {
            loop.inBackground({ files.filter { AppBundle.isBundle($0) && AppBundle.isRunning($0) } }) { [self] running in
                guard let first = running.first else { return reallyTrash(files, on: window) }
                Alert("“\(Place.folder(first).title)” can’t be moved to the Trash because it is open.", message: "Quit the app first, then try again.", style: .warning).show(on: Self.usable(window))
            }
            return
        }
        reallyTrash(files, on: window)
    }
    private func reallyTrash(_ files: [String], on window: Window?) {
        let trusted = KnownApps.trusted(files)
        loop.inBackground({ files.map { ($0, Trash.move($0)) } }) { [self] results in
            Trash.shared.update()
            KnownApps.keepTrust(trusted, results.compactMap { file, place in place.map { (file, $0) } })
            let gone = results.compactMap { file, place in place.map { Change.trashed(file, place: $0) } }
            if !gone.isEmpty { Sound.moveToTrash.play() }
            record("Move of \(Self.items(files)) to Trash", gone)
            let stayed = results.filter { $0.1 == nil }.map(\.0)
            guard !stayed.isEmpty else { return }
            // Some disks, such as those in the network, have no trash.
            Alert("\(Self.items(stayed)) can’t be moved to the Trash.", message: "Do you want to delete \(stayed.count == 1 ? "it" : "them") immediately? You can’t undo this action.", style: .warning)
                .button("Delete", role: .destructive) { [self] in erase(stayed, on: window) }
                .button("Cancel", role: .cancel).show(on: Self.usable(window))
        }
    }
    /// For good, after asking.
    func askToErase(_ files: [String], on window: Window?) {
        Alert("Are you sure you want to delete \(Self.items(files))?", message: "\(files.count == 1 ? "It" : "They") will be deleted immediately. You can’t undo this action.", style: .warning)
            .button("Delete", role: .destructive) { [self] in erase(files, on: window) }
            .button("Cancel", role: .cancel).show(on: Self.usable(window))
    }
    private func erase(_ files: [String], on window: Window?) {
        loop.inBackground({ files.filter { !FileWork.erase($0) } }) { failed in
            Trash.forget(files.filter { !failed.contains($0) })
            Trash.shared.update()
            if failed.count < files.count { Sound.remove.play() }
            Self.report(failed.map { (($0 as NSString).lastPathComponent, "You may not be allowed to delete it.") }, "could not be deleted", on: window)
        }
    }
    func putBack(_ files: [String], on window: Window?) {
        let trusted = KnownApps.trusted(files)
        loop.inBackground({ files.map { ($0, Trash.putBack($0)) } }) { [self] results in
            Trash.shared.update()
            KnownApps.keepTrust(trusted, results.compactMap { file, place in place.map { (file, $0) } })
            let back = results.compactMap(\.1)
            record("Put Back of \(Self.items(files))", back.map { .appeared($0) })
            Self.report(results.filter { $0.1 == nil }.map { (($0.0 as NSString).lastPathComponent, "Its folder may be gone, or not allow changes.") }, "could not be put back", on: window)
        }
    }

    // MARK: Small changes

    func rename(_ file: FileEntry, to name: String, on window: Window?) {
        // It would no longer be an app without its ending, which is not shown.
        let name = file.isApp && !file.isLink && !name.hasSuffix(".app") ? name + ".app" : name
        func problem(_ text: String) { Alert("The name “\(name)” can’t be used.", message: text, style: .warning).show(on: Self.usable(window)) }
        let folder = (file.path as NSString).deletingLastPathComponent, target = (folder == "/" ? "" : folder) + "/" + name
        if name.contains("/") { return problem("Names can’t contain “/”.") }
        if name == "." || name == ".." { return problem("This name is used by the system.") }
        if name.utf8.count > 255 { return problem("The name is too long.") }
        func go() {
            loop.inBackground({ FileWork(.move, [.init(from: file.path, to: target)]).run { _, _ in (.stop, false) } }) { [self] result in
                if result.wasStopped { return problem("Another item here has it already. Choose a different name.") }
                record("Rename of “\(file.name)”", result.items.map { .moved(from: $0.from, to: $0.to) })
                if !result.items.isEmpty { onArrival([target]) }
                Self.report(result.failures, "could not be renamed", on: window)
            }
        }
        let old = (file.name as NSString).pathExtension, new = (name as NSString).pathExtension
        // Another ending means that other apps open it.
        guard file.hasSize, !old.isEmpty, old.lowercased() != new.lowercased(), FileKinds.shared.kind(ofFileNamed: "a." + old) != nil else {
            if name.hasPrefix("."), !file.name.hasPrefix(".") {
                Alert("Are you sure you want to use a name that begins with a dot?", message: "Such items are hidden. Choose View > Show Hidden Files to see them.")
                    .button("Use “\(name)”") { go() }.button("Cancel", role: .cancel).show(on: Self.usable(window))
                return
            }
            return go()
        }
        let question = new.isEmpty ? "Are you sure you want to remove the extension “.\(old)”?" : "Are you sure you want to change the extension from “.\(old)” to “.\(new)”?"
        Alert(question, message: "If you make this change, your document may open in a different app.")
            .button("Keep .\(old)", role: .cancel)
            .button(new.isEmpty ? "Remove" : "Use .\(new)") { go() }
            .show(on: Self.usable(window))
    }

    /// Makes a folder with a name that is free. `made` gets its path.
    func newFolder(in folder: String, with files: [String] = [], on window: Window?, made: @escaping (String) -> Void) {
        let name = files.isEmpty ? "untitled folder" : "New Folder With Items", wanted = (folder == "/" ? "" : folder) + "/" + name
        let path = FileManager.default.fileExists(atPath: wanted) ? FileWork.free(wanted) : wanted
        guard mkdir(path, 0o755) == 0 else {
            return Self.report([(name, errno == EACCES || errno == EPERM || errno == EROFS ? "You are not allowed to change this folder." : String(cString: strerror(errno)) + ".")], "could not be made", on: window)
        }
        guard !files.isEmpty else {
            record("New Folder", [.appeared(path)])
            return made(path)
        }
        loop.inBackground({ FileWork(.move, files, into: path).run { _, _ in (.keepBoth, true) } }) { [self] result in
            record("New Folder With Items", [.appeared(path)] + result.items.map { .moved(from: $0.from, to: $0.to) })
            Self.report(result.failures, "could not be moved", on: window)
            made(path)
        }
    }

    func setTags(_ changes: [(path: String, tags: [String])], on window: Window?) {
        var done: [Change] = [], failed: [(String, String)] = []
        for (path, tags) in changes {
            let old = FileTags.read(path)
            guard old != tags else { continue }
            if FileTags.write(tags, to: path) { done.append(.tagged(path, old: old, new: tags)) }
            else { failed.append(((path as NSString).lastPathComponent, errno == ENOTSUP ? "This disk can’t keep tags." : "You are not allowed to change it.")) }
        }
        record("Change of Tags", done)
        Self.report(failed, "could not be tagged", on: window)
    }

    /// A link that opens the original.
    func makeLinks(_ files: [String], on window: Window?) {
        var made: [String] = [], failed: [(String, String)] = []
        for file in files {
            let ending = (file as NSString).pathExtension
            let base = ending.isEmpty ? file : (file as NSString).deletingPathExtension
            var path = base + " link" + (ending.isEmpty ? "" : "." + ending)
            if FileManager.default.fileExists(atPath: path) { path = FileWork.free(path) }
            if symlink(file, path) == 0 { made.append(path) } else { failed.append(((file as NSString).lastPathComponent, String(cString: strerror(errno)) + ".")) }
        }
        record("Make Link", made.map { .appeared($0) })
        if !made.isEmpty { onArrival(made) }
        Self.report(failed, "could not be linked", on: window)
    }

    // MARK: Archives

    /// Into a file beside them.
    func compress(_ files: [String], password: String? = nil, on window: Window?) {
        guard let first = files.first else { return }
        let folder = (first as NSString).deletingLastPathComponent, name = files.count == 1 ? (first as NSString).lastPathComponent : "Archive"
        archive(ArchiveWork(.pack(files, to: folder + "/" + name + ".zip"), password: password), "Compressing \(Self.items(files))", "Compress", "could not be compressed", files, on: window)
    }
    /// Asks for a password first, twice so that a mistake is seen.
    func compressWithPassword(_ files: [String], on window: Window?) {
        guard !files.isEmpty else { return }
        let fields = ["Password", "Password Again"].map { TextField(placeholder: $0, isSecure: true) }
        let alert = Alert(files.count == 1 ? "Compress “\((files[0] as NSString).lastPathComponent)” with a password." : "Compress \(Self.items(files)) with a password.",
                          message: "Whoever has the archive needs the password to open it. Without it, nobody can.")
        alert.extra = Stack(.vertical, spacing: 10, alignment: .fill, fields)
        let check = { [weak alert] in alert?.setReady(!fields[0].text.isEmpty && fields[0].text == fields[1].text) ?? () }
        fields.forEach { $0.onChange = { _ in check() } }
        alert.button("Compress") { [self] in compress(files, password: fields[0].text, on: window) }.button("Cancel", role: .cancel)
        _ = alert.show(on: window)
        check()
    }
    func unpack(_ files: [String], on window: Window?) {
        for file in files { unpack(file, password: nil, on: window) }
    }
    private func unpack(_ file: String, password: String?, on window: Window?) {
        archive(ArchiveWork(.unpack(file), password: password), "Expanding \(Self.items([file]))", "Expand", "could not be expanded", [file], on: window)
    }
    /// For an archive that is protected: asks, and tries again.
    private func askPassword(_ file: String, wasWrong: Bool, on window: Window?) {
        let field = TextField(placeholder: "Password", isSecure: true)
        let alert = Alert("“\((file as NSString).lastPathComponent)” is protected with a password.", message: wasWrong ? "That password is not right. Try again." : "Enter it to expand the archive.")
        alert.extra = field
        field.onChange = { [weak alert] in alert?.setReady(!$0.isEmpty) }
        alert.button("Expand") { [self] in unpack(file, password: field.text, on: window) }.button("Cancel", role: .cancel)
        _ = alert.show(on: window)
        alert.setReady(false)
    }
    private func archive(_ work: ArchiveWork, _ title: String, _ short: String, _ problem: String, _ files: [String], on window: Window?) {
        let job = Job(work, title, window: short)
        jobs.append(job)
        loop.inBackground({ work.run() }) { [self] outcome in
            let wasLong = job.end()
            jobs.removeAll { $0 === job }
            switch outcome {
            case .made(let path):
                record("\(short) \(Self.items(files))", [.appeared(path)])
                onArrival([path])
                if wasLong { Sound.complete.play() }
            case .failed(let reason): Self.report([(files.count == 1 ? (files[0] as NSString).lastPathComponent : Self.items(files), reason)], problem, on: window)
            case .needsPassword(let wasWrong): askPassword(files[0], wasWrong: wasWrong, on: window)
            case .stopped: break
            }
        }
    }

    // MARK: Undo

    var canUndo: Bool { !undoSteps.isEmpty && !isUndoing }
    var canRedo: Bool { !redoSteps.isEmpty && !isUndoing }
    func undo(on window: Window?) { guard canUndo else { return }; reverse(undoSteps.removeLast(), on: window) { self.redoSteps.append($0) } }
    func redo(on window: Window?) { guard canRedo else { return }; reverse(redoSteps.removeLast(), on: window) { self.undoSteps.append($0) } }

    /// Takes back a step. What that did is a step too, which brings it back.
    private func reverse(_ step: Step, on window: Window?, _ reversed: @escaping (Step) -> Void) {
        isUndoing = true
        let trusted = KnownApps.trusted(step.changes.map { change in
            switch change { case .moved(_, let to): to; case .appeared(let path): path; case .trashed(_, let place): place; case .tagged(let path, _, _): path }
        })
        loop.inBackground({ () -> ([Change], [(name: String, reason: String)], [(String, String)]) in
            var moves: [(String, String)] = []
            var done: [Change] = [], failed: [(name: String, reason: String)] = []
            func fail(_ path: String, _ reason: String = "It was changed or moved meanwhile.") { failed.append(((path as NSString).lastPathComponent, reason)) }
            for change in step.changes.reversed() {
                switch change {
                case .moved(let from, let to):
                    try? FileManager.default.createDirectory(atPath: (from as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                    let result = FileWork(.move, [.init(from: to, to: from)]).run { _, _ in (.keepBoth, false) }
                    done += result.items.map { .moved(from: $0.from, to: $0.to) }
                    moves += result.items.map { ($0.from, $0.to) }
                    failed += result.failures
                case .appeared(let path): if let place = Trash.move(path) { done.append(.trashed(path, place: place)); moves.append((path, place)) } else { fail(path) }
                case .trashed(let path, let place): if let now = Trash.putBack(place) { done.append(.appeared(now)); moves.append((place, now)) } else { fail(path, "It is no longer in the Trash.") }
                case .tagged(let path, let old, let new): if FileTags.write(old, to: path) { done.append(.tagged(path, old: new, new: old)) } else { fail(path) }
                }
            }
            return (done, failed, moves)
        }) { [self] done, failed, moves in
            isUndoing = false
            KnownApps.keepTrust(trusted, moves)
            Trash.shared.update()
            if !done.isEmpty { reversed(Step(title: step.title, changes: done)) }
            let here = done.compactMap { change -> String? in
                switch change { case .moved(_, let to): to; case .appeared(let path): path; case .tagged(let path, _, _): path; case .trashed: nil }
            }
            if !here.isEmpty { onArrival(here) }
            Self.report(failed, "could not be brought back", on: window)
        }
    }

    // MARK: Clipboard

    private var cut: Set<String> = [] { didSet { if cut != oldValue { for browser in Browser.all { browser.redraw() }; Desktop.shared?.redraw() } } }
    func isCut(_ path: String) -> Bool { cut.contains(path) }
    func copy(_ files: [String], isCut: Bool = false) {
        guard !files.isEmpty else { return }
        Clipboard.shared.copy(files: files, isCut: isCut)
        cut = isCut ? Set(files) : []
    }
    func paste(into folder: String, moving: Bool = false, on window: Window?) {
        Clipboard.shared.readFiles { [self] found in
            guard let (files, wasCut) = found, !files.isEmpty else { return }
            transfer(moving || wasCut ? .move : .copy, files, into: folder, on: window)
            // What was cut can only be put down once.
            if moving || wasCut { cut = []; Clipboard.shared.clear() }
        }
    }
}

/// Work that goes on, with a window that tells how far it is if it takes long.
private final class Job {
    private let work: Worker, title: String, windowTitle: String
    private var window: Window?, timer: EventLoop.Timer?
    private let bar = ProgressBar(), detail = Label("Preparing…", font: Font(size: 11), isSecondary: true)
    private var started = EventLoop.now, samples: [(time: Double, done: Int64)] = [], isPaused = false

    init(_ work: Worker, _ title: String, window: String) {
        (self.work, self.title, windowTitle) = (work, title, window)
        timer = Application.shared.loop.schedule(after: 0.8, every: 0.2) { [weak self] in self?.update() }
    }
    func pause() { isPaused = true }
    func resume() { (isPaused, samples) = (false, []) }
    /// Returns whether its window was open.
    func end() -> Bool {
        timer?.cancel()
        window?.close()
        return window != nil
    }

    private func update() {
        guard !isPaused else { return }
        let now = work.progress
        if window == nil { open() }
        guard !now.isPreparing else { return }
        bar.value = now.total > 0 ? Double(now.done) / Double(now.total) : nil
        samples.append((EventLoop.now, now.done))
        samples.removeAll { $0.time < EventLoop.now - 8 }
        var text = now.total > 0 ? "\(FileSize.text(now.done)) of \(FileSize.text(now.total))" : now.current
        if let first = samples.first, EventLoop.now - first.time > 2, now.done > first.done {
            text += " — " + Self.time(Double(now.total - now.done) * (EventLoop.now - first.time) / Double(now.done - first.done))
        }
        detail.text = text
    }
    private static func time(_ seconds: Double) -> String {
        seconds < 8 ? "a few seconds" : seconds < 55 ? "about \(Int((seconds / 5).rounded(.up)) * 5) seconds" : seconds < 90 ? "about a minute"
            : seconds < 3600 ? "about \(Int((seconds / 60).rounded())) minutes" : "about \(Int((seconds / 3600).rounded())) hour\(seconds < 5400 ? "" : "s")"
    }
    private func open() {
        let stop = Button("Stop") { [weak self] in self?.work.stop(); self?.detail.text = "Stopping…" }
        stop.isCancel = true
        let heading = Label(title, font: Font(size: 13, weight: 600))
        let row = Stack(.horizontal, spacing: 12, [bar, stop]).stretching(bar)
        let stack = Stack(.vertical, spacing: 8, insets: Insets(top: 14, left: 20, bottom: 16, right: 20), alignment: .fill, [heading, row, detail])
        let size = Size(440, stack.naturalSize(forWidth: 440).height.rounded(.up))
        let new = Window(title: windowTitle, size: size, minimumSize: size)
        stack.frame = Rect(size: size)
        new.content.addSubview(stack)
        new.shouldClose = { [weak self] in self?.work.stop(); return false }
        window = new
    }
}

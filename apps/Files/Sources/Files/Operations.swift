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
        files.count == 1 ? "“\(name(files[0]))”" : tr("\(files.count) Items")
    }
    /// A text about one file, with its name, or about several, with how many.
    static func about(_ files: [String], _ one: (String) -> String, _ many: (Int) -> String) -> String {
        files.count == 1 ? one(name(files[0])) : many(files.count)
    }

    /// What could not be done to some files.
    enum Failure {
        case copied, moved, linked, deleted, putBack, renamed, made, tagged, compressed, expanded, broughtBack
        func title(_ name: String) -> String {
            switch self {
            case .copied: tr("“\(name)” could not be copied.")
            case .moved: tr("“\(name)” could not be moved.")
            case .linked: tr("“\(name)” could not be linked.")
            case .deleted: tr("“\(name)” could not be deleted.")
            case .putBack: tr("“\(name)” could not be put back.")
            case .renamed: tr("“\(name)” could not be renamed.")
            case .made: tr("“\(name)” could not be made.")
            case .tagged: tr("“\(name)” could not be tagged.")
            case .compressed: tr("“\(name)” could not be compressed.")
            case .expanded: tr("“\(name)” could not be expanded.")
            case .broughtBack: tr("“\(name)” could not be brought back.")
            }
        }
        func title(count: Int) -> String {
            switch self {
            case .copied: tr("\(count) items could not be copied.")
            case .moved: tr("\(count) items could not be moved.")
            case .linked: tr("\(count) items could not be linked.")
            case .deleted: tr("\(count) items could not be deleted.")
            case .putBack: tr("\(count) items could not be put back.")
            case .renamed: tr("\(count) items could not be renamed.")
            case .made: tr("\(count) items could not be made.")
            case .tagged: tr("\(count) items could not be tagged.")
            case .compressed: tr("\(count) items could not be compressed.")
            case .expanded: tr("\(count) items could not be expanded.")
            case .broughtBack: tr("\(count) items could not be brought back.")
            }
        }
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
        let title = kind == .copy ? Self.about(files, { tr("Copy of “\($0)”", context: "undo") }, { tr("Copy of \($0) Items", context: "undo") })
            : Self.about(files, { tr("Move of “\($0)”", context: "undo") }, { tr("Move of \($0) Items", context: "undo") })
        run(FileWork(kind, files, into: folder), files, to: folder, title: title, on: window, done: done)
    }
    func duplicate(_ files: [String], on window: Window?) {
        // Each one stays in its folder, which matters in unfolded lists.
        let items = files.map { FileWork.Item(from: $0, to: $0) }
        run(FileWork(.copy, items), files, to: "", title: Self.about(files, { tr("Duplicate of “\($0)”", context: "undo") }, { tr("Duplicate of \($0) Items", context: "undo") }), on: window)
    }

    private func run(_ work: FileWork, _ files: [String], to folder: String, title: String, on window: Window?, done: @escaping () -> Void = {}) {
        let trusted = KnownApps.trusted(files), place = folder.isEmpty ? "" : Place.folder(folder).title
        let heading = switch (work.kind == .copy, folder.isEmpty) {
        case (true, true): Self.about(files, { tr("Copying “\($0)”") }, { tr("Copying \($0) items") })
        case (true, false): Self.about(files, { tr("Copying “\($0)” to “\(place)”") }, { tr("Copying \($0) items to “\(place)”") })
        case (false, true): Self.about(files, { tr("Moving “\($0)”") }, { tr("Moving \($0) items") })
        case (false, false): Self.about(files, { tr("Moving “\($0)” to “\(place)”") }, { tr("Moving \($0) items to “\(place)”") })
        }
        let job = Job(work, heading, window: work.kind == .copy ? tr("Copy", context: "window") : tr("Move", context: "window"))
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
            Self.report(result.failures, work.kind == .move ? .moved : .copied, on: window)
            done()
        }
    }

    private static func ask(_ conflict: FileWork.Conflict, _ kind: FileWork.Kind, isLast: Bool, on window: Window?,
                            _ answered: @escaping ((FileWork.Answer, forAll: Bool)) -> Void) {
        let name = conflict.to.name
        let title = conflict.from.modified == conflict.to.modified ? tr("An item named “\(name)” already exists in this location.")
            : conflict.from.modified < conflict.to.modified ? tr("A newer item named “\(name)” already exists in this location.")
            : tr("An older item named “\(name)” already exists in this location.")
        let message = switch (conflict.canMerge, kind == .move) {
        case (true, true): tr("Do you want to merge both folders, or replace the one that is there with the one you’re moving?")
        case (true, false): tr("Do you want to merge both folders, or replace the one that is there with the one you’re copying?")
        case (false, true): tr("Do you want to replace it with the one you’re moving? The one that is there would go to the Trash.")
        case (false, false): tr("Do you want to replace it with the one you’re copying? The one that is there would go to the Trash.")
        }
        var forAll = false
        let alert = Alert(title, message: message)
        alert.button(tr("Keep Both")) { answered((.keepBoth, forAll)) }
        if conflict.canMerge { alert.button(tr("Merge")) { answered((.merge, forAll)) } }
        alert.button(tr("Replace"), role: .destructive) { answered((.replace, forAll)) }
        if !isLast {
            alert.button(tr("Skip")) { answered((.skip, forAll)) }
            alert.extra = Checkbox(tr("Apply to All")) { forAll = $0 }
        }
        alert.button(tr("Stop"), role: .cancel) { answered((.stop, forAll)) }
        alert.show(on: usable(window))
    }
    /// A window that can still show a question.
    static func usable(_ window: Window?) -> Window? {
        window.flatMap { window in Application.shared.windows.contains { $0 === window } && !window.isBlocked ? window : nil }
    }

    static func report(_ failures: [(name: String, reason: String)], _ what: Failure, on window: Window?) {
        guard let first = failures.first else { return }
        let more = failures.count - 4
        let names = failures.prefix(4).map { tr("“\($0.name)”: \($0.reason)") } + (more > 0 ? [tr("and \(more) more", context: "items")] : [])
        Alert(failures.count == 1 ? what.title(first.name) : what.title(count: failures.count),
              message: failures.count == 1 ? first.reason : names.joined(separator: "\n"), style: .warning).show(on: usable(window))
    }

    private func linkApps(_ files: [String], in folder: String, on window: Window?) {
        var made: [String] = [], failed: [(String, String)] = []
        for file in files {
            let name = (FileEntry(file)?.title ?? tr("App")).replacingOccurrences(of: "/", with: "-") + ".desktop", wanted = folder + "/" + name
            let path = FileManager.default.fileExists(atPath: wanted) ? FileWork.free(wanted) : wanted
            if symlink(file, path) == 0 { made.append(path) } else { failed.append((name, String(cString: strerror(errno)) + ".")) }
        }
        record(tr("Make Link", context: "undo"), made.map { .appeared($0) })
        if !made.isEmpty { onArrival(made) }
        Self.report(failed, .linked, on: window)
    }

    // MARK: Trash

    func trash(_ files: [String], on window: Window?) {
        // What came with the system is not just one file that can go.
        if let app = files.first(where: AppsFolder.isEntry) {
            let name = FileEntry(app)?.title ?? ""
            Alert(tr("“\(name)” can’t be moved to the Trash."), message: tr("It is part of the system, or was installed as a package."), style: .warning).show(on: Self.usable(window))
            return
        }
        if files.contains(where: AppBundle.isBundle) {
            loop.inBackground({ files.filter { AppBundle.isBundle($0) && AppBundle.isRunning($0) } }) { [self] running in
                guard let first = running.first else { return reallyTrash(files, on: window) }
                Alert(tr("“\(Place.folder(first).title)” can’t be moved to the Trash because it is open."), message: tr("Quit the app first, then try again."), style: .warning).show(on: Self.usable(window))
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
            record(Self.about(files, { tr("Move of “\($0)” to the Trash", context: "undo") }, { tr("Move of \($0) Items to the Trash", context: "undo") }), gone)
            let stayed = results.filter { $0.1 == nil }.map(\.0)
            guard !stayed.isEmpty else { return }
            // Some disks, such as those in the network, have no trash.
            Alert(Self.about(stayed, { tr("“\($0)” can’t be moved to the Trash.") }, { tr("\($0) items can’t be moved to the Trash.") }),
                  message: stayed.count == 1 ? tr("Do you want to delete it immediately? You can’t undo this action.") : tr("Do you want to delete them immediately? You can’t undo this action."), style: .warning)
                .button(tr("Delete"), role: .destructive) { [self] in erase(stayed, on: window) }
                .button(tr("Cancel"), role: .cancel).show(on: Self.usable(window))
        }
    }
    /// For good, after asking.
    func askToErase(_ files: [String], on window: Window?) {
        Alert(Self.about(files, { tr("Are you sure you want to delete “\($0)”?") }, { tr("Are you sure you want to delete \($0) items?") }),
              message: files.count == 1 ? tr("It will be deleted immediately. You can’t undo this action.") : tr("They will be deleted immediately. You can’t undo this action."), style: .warning)
            .button(tr("Delete"), role: .destructive) { [self] in erase(files, on: window) }
            .button(tr("Cancel"), role: .cancel).show(on: Self.usable(window))
    }
    private func erase(_ files: [String], on window: Window?) {
        loop.inBackground({ files.filter { !FileWork.erase($0) } }) { failed in
            Trash.forget(files.filter { !failed.contains($0) })
            Trash.shared.update()
            if failed.count < files.count { Sound.remove.play() }
            Self.report(failed.map { (($0 as NSString).lastPathComponent, tr("You may not be allowed to delete it.")) }, .deleted, on: window)
        }
    }
    func putBack(_ files: [String], on window: Window?) {
        let trusted = KnownApps.trusted(files)
        loop.inBackground({ files.map { ($0, Trash.putBack($0)) } }) { [self] results in
            Trash.shared.update()
            KnownApps.keepTrust(trusted, results.compactMap { file, place in place.map { (file, $0) } })
            let back = results.compactMap(\.1)
            record(Self.about(files, { tr("Put Back of “\($0)”", context: "undo") }, { tr("Put Back of \($0) Items", context: "undo") }), back.map { .appeared($0) })
            Self.report(results.filter { $0.1 == nil }.map { (($0.0 as NSString).lastPathComponent, tr("Its folder may be gone, or not allow changes.")) }, .putBack, on: window)
        }
    }

    // MARK: Small changes

    func rename(_ file: FileEntry, to name: String, on window: Window?) {
        // It would no longer be an app without its ending, which is not shown.
        let name = file.isApp && !file.isLink && !name.hasSuffix(".app") ? name + ".app" : name
        func problem(_ text: String) { Alert(tr("The name “\(name)” can’t be used."), message: text, style: .warning).show(on: Self.usable(window)) }
        let folder = (file.path as NSString).deletingLastPathComponent, target = (folder == "/" ? "" : folder) + "/" + name
        if name.contains("/") { return problem(tr("Names can’t contain “/”.")) }
        if name == "." || name == ".." { return problem(tr("This name is used by the system.")) }
        if name.utf8.count > 255 { return problem(tr("The name is too long.")) }
        func go() {
            loop.inBackground({ FileWork(.move, [.init(from: file.path, to: target)]).run { _, _ in (.stop, false) } }) { [self] result in
                if result.wasStopped { return problem(tr("Another item here has it already. Choose a different name.")) }
                record(tr("Rename of “\(file.name)”", context: "undo"), result.items.map { .moved(from: $0.from, to: $0.to) })
                if !result.items.isEmpty { onArrival([target]) }
                Self.report(result.failures, .renamed, on: window)
            }
        }
        let old = (file.name as NSString).pathExtension, new = (name as NSString).pathExtension
        // Another ending means that other apps open it.
        guard file.hasSize, !old.isEmpty, old.lowercased() != new.lowercased(), FileKinds.shared.kind(ofFileNamed: "a." + old) != nil else {
            if name.hasPrefix("."), !file.name.hasPrefix(".") {
                Alert(tr("Are you sure you want to use a name that begins with a dot?"), message: tr("Such items are hidden. Choose View > Show Hidden Files to see them."))
                    .button(tr("Use “\(name)”")) { go() }.button(tr("Cancel"), role: .cancel).show(on: Self.usable(window))
                return
            }
            return go()
        }
        let question = new.isEmpty ? tr("Are you sure you want to remove the extension “.\(old)”?") : tr("Are you sure you want to change the extension from “.\(old)” to “.\(new)”?")
        Alert(question, message: tr("If you make this change, your document may open in a different app."))
            .button(tr("Keep .\(old)"), role: .cancel)
            .button(new.isEmpty ? tr("Remove") : tr("Use .\(new)")) { go() }
            .show(on: Self.usable(window))
    }

    /// Makes a folder with a name that is free. `made` gets its path.
    func newFolder(in folder: String, with files: [String] = [], on window: Window?, made: @escaping (String) -> Void) {
        let name = files.isEmpty ? tr("untitled folder") : tr("New Folder With Items", context: "file name"), wanted = (folder == "/" ? "" : folder) + "/" + name
        let path = FileManager.default.fileExists(atPath: wanted) ? FileWork.free(wanted) : wanted
        guard mkdir(path, 0o755) == 0 else {
            return Self.report([(name, errno == EACCES || errno == EPERM || errno == EROFS ? tr("You are not allowed to change this folder.") : String(cString: strerror(errno)) + ".")], .made, on: window)
        }
        guard !files.isEmpty else {
            record(tr("New Folder", context: "undo"), [.appeared(path)])
            return made(path)
        }
        loop.inBackground({ FileWork(.move, files, into: path).run { _, _ in (.keepBoth, true) } }) { [self] result in
            record(tr("New Folder With Items", context: "undo"), [.appeared(path)] + result.items.map { .moved(from: $0.from, to: $0.to) })
            Self.report(result.failures, .moved, on: window)
            made(path)
        }
    }

    func setTags(_ changes: [(path: String, tags: [String])], on window: Window?) {
        var done: [Change] = [], failed: [(String, String)] = []
        for (path, tags) in changes {
            let old = FileTags.read(path)
            guard old != tags else { continue }
            if FileTags.write(tags, to: path) { done.append(.tagged(path, old: old, new: tags)) }
            else { failed.append(((path as NSString).lastPathComponent, errno == ENOTSUP ? tr("This disk can’t keep tags.") : tr("You are not allowed to change it."))) }
        }
        record(tr("Change of Tags", context: "undo"), done)
        Self.report(failed, .tagged, on: window)
    }

    /// A link that opens the original.
    func makeLinks(_ files: [String], on window: Window?) {
        var made: [String] = [], failed: [(String, String)] = []
        for file in files {
            let ending = (file as NSString).pathExtension
            let base = ending.isEmpty ? file : (file as NSString).deletingPathExtension
            var path = tr("\(base) link", context: "file name") + (ending.isEmpty ? "" : "." + ending)
            if FileManager.default.fileExists(atPath: path) { path = FileWork.free(path) }
            if symlink(file, path) == 0 { made.append(path) } else { failed.append(((file as NSString).lastPathComponent, String(cString: strerror(errno)) + ".")) }
        }
        record(tr("Make Link", context: "undo"), made.map { .appeared($0) })
        if !made.isEmpty { onArrival(made) }
        Self.report(failed, .linked, on: window)
    }

    // MARK: Archives

    /// Into a file beside them.
    func compress(_ files: [String], password: String? = nil, on window: Window?) {
        guard let first = files.first else { return }
        let folder = (first as NSString).deletingLastPathComponent, name = files.count == 1 ? (first as NSString).lastPathComponent : tr("Archive", context: "file name")
        archive(ArchiveWork(.pack(files, to: folder + "/" + name + ".zip"), password: password), Self.about(files, { tr("Compressing “\($0)”") }, { tr("Compressing \($0) items") }),
                tr("Compress", context: "window"), Self.about(files, { tr("Compress “\($0)”", context: "undo") }, { tr("Compress \($0) Items", context: "undo") }), .compressed, files, on: window)
    }
    /// Asks for a password first, twice so that a mistake is seen.
    func compressWithPassword(_ files: [String], on window: Window?) {
        guard !files.isEmpty else { return }
        let fields = [tr("Password"), tr("Password Again")].map { TextField(placeholder: $0, isSecure: true) }
        let alert = Alert(Self.about(files, { tr("Compress “\($0)” with a password.") }, { tr("Compress \($0) items with a password.") }),
                          message: tr("Whoever has the archive needs the password to open it. Without it, nobody can."))
        alert.extra = Stack(.vertical, spacing: 10, alignment: .fill, fields)
        let check = { [weak alert] in alert?.setReady(!fields[0].text.isEmpty && fields[0].text == fields[1].text) ?? () }
        fields.forEach { $0.onChange = { _ in check() } }
        alert.button(tr("Compress")) { [self] in compress(files, password: fields[0].text, on: window) }.button(tr("Cancel"), role: .cancel)
        _ = alert.show(on: window)
        check()
    }
    func unpack(_ files: [String], on window: Window?) {
        for file in files { unpack(file, password: nil, on: window) }
    }
    private func unpack(_ file: String, password: String?, on window: Window?) {
        archive(ArchiveWork(.unpack(file), password: password), tr("Expanding “\(Self.name(file))”"), tr("Expand", context: "window"), tr("Expand “\(Self.name(file))”", context: "undo"), .expanded, [file], on: window)
    }
    /// For an archive that is protected: asks, and tries again.
    private func askPassword(_ file: String, wasWrong: Bool, on window: Window?) {
        let field = TextField(placeholder: tr("Password"), isSecure: true)
        let alert = Alert(tr("“\((file as NSString).lastPathComponent)” is protected with a password."), message: wasWrong ? tr("That password is not right. Try again.") : tr("Enter it to expand the archive."))
        alert.extra = field
        field.onChange = { [weak alert] in alert?.setReady(!$0.isEmpty) }
        alert.button(tr("Expand")) { [self] in unpack(file, password: field.text, on: window) }.button(tr("Cancel"), role: .cancel)
        _ = alert.show(on: window)
        alert.setReady(false)
    }
    private func archive(_ work: ArchiveWork, _ title: String, _ short: String, _ step: String, _ problem: Failure, _ files: [String], on window: Window?) {
        let job = Job(work, title, window: short)
        jobs.append(job)
        loop.inBackground({ work.run() }) { [self] outcome in
            let wasLong = job.end()
            jobs.removeAll { $0 === job }
            switch outcome {
            case .made(let path):
                record(step, [.appeared(path)])
                onArrival([path])
                if wasLong { Sound.complete.play() }
            case .failed(let reason):
                Alert(files.count == 1 ? problem.title((files[0] as NSString).lastPathComponent) : problem.title(count: files.count), message: reason, style: .warning).show(on: Self.usable(window))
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
            func fail(_ path: String, _ reason: String = tr("It was changed or moved meanwhile.")) { failed.append(((path as NSString).lastPathComponent, reason)) }
            for change in step.changes.reversed() {
                switch change {
                case .moved(let from, let to):
                    try? FileManager.default.createDirectory(atPath: (from as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                    let result = FileWork(.move, [.init(from: to, to: from)]).run { _, _ in (.keepBoth, false) }
                    done += result.items.map { .moved(from: $0.from, to: $0.to) }
                    moves += result.items.map { ($0.from, $0.to) }
                    failed += result.failures
                case .appeared(let path): if let place = Trash.move(path) { done.append(.trashed(path, place: place)); moves.append((path, place)) } else { fail(path) }
                case .trashed(let path, let place): if let now = Trash.putBack(place) { done.append(.appeared(now)); moves.append((place, now)) } else { fail(path, tr("It is no longer in the Trash.")) }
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
            Self.report(failed, .broughtBack, on: window)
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
    private let bar = ProgressBar(), detail = Label(tr("Preparing…"), font: Font(size: 11), isSecondary: true)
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
        let (done, total) = (FileSize.text(now.done), FileSize.text(now.total))
        var text = now.total > 0 ? tr("\(done) of \(total)", context: "size") : now.current
        if let first = samples.first, EventLoop.now - first.time > 2, now.done > first.done {
            text += " — " + Self.time(Double(now.total - now.done) * (EventLoop.now - first.time) / Double(now.done - first.done))
        }
        detail.text = text
    }
    private static func time(_ seconds: Double) -> String {
        let (fives, minutes, hours) = (Int((seconds / 5).rounded(.up)) * 5, Int((seconds / 60).rounded()), Int((seconds / 3600).rounded()))
        return seconds < 8 ? tr("a few seconds") : seconds < 55 ? tr("about \(fives) seconds") : seconds < 90 ? tr("about a minute")
            : seconds < 3600 ? tr("about \(minutes) minutes") : tr("about \(hours) hours", one: "about \(hours) hour", count: hours)
    }
    private func open() {
        let stop = Button(tr("Stop")) { [weak self] in self?.work.stop(); self?.detail.text = tr("Stopping…") }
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

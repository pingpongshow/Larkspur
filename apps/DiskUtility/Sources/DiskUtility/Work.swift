import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Changes disks with UDisks, which asks for an administrator where one is needed.
/// All steps of one task run after each other, and the first that fails ends it.
final class Work {
    typealias Values = [BusValue]
    static let shared = Work()
    /// What goes on, by disk.
    private(set) var now: [String: String] = [:]
    /// How far something is that this app does itself.
    private(set) var part: [String: Double] = [:]
    var onChange: () -> Void = {}
    private var tree: DiskTree { .shared }

    struct Failure: Error { var message: String; var isQuiet = false }
    typealias Step = (@escaping (Result<Values, Failure>) -> Void) -> Void

    func call(_ id: String, _ face: String, _ member: String, _ arguments: Values = [], _ options: [(String, BusValue)] = [], _ done: @escaping (Result<Values, Failure>) -> Void) {
        let words = BusValue.array("{sv}", options.map { .entry(.string($0.0), .variant($0.1)) })
        // Some of it takes hours.
        Bus.system.call(DiskTree.service, id, DiskTree.prefix + face, member, arguments + [words], timeout: 200_000, canAsk: true) { result in
            done(result.mapError { error in
                if error.name.hasSuffix("DeviceBusy") { return Failure(message: tr("It is in use. Quit the apps that have files of it open, and try again.")) }
                return Failure(message: Self.plain(error.message), isQuiet: error.name.hasSuffix("NotAuthorizedDismissed"))
            })
        }
    }
    /// Without the names of programs and devices before what was wrong.
    static func plain(_ text: String) -> String {
        if text.localizedCaseInsensitiveContains("not authorized") { return tr("Only an administrator can do this.") }
        if text.contains("No key available") || text.contains("Operation not permitted") && text.localizedCaseInsensitiveContains("luks") || text.localizedCaseInsensitiveContains("failed to activate device: incorrect passphrase") { return tr("The password is not right.") }
        return text.split(separator: "\n").first.map(String.init) ?? text
    }
    private func begin(_ disk: String, _ title: String) { now[disk] = title; onChange() }
    private func end(_ disk: String) { (now[disk], part[disk]) = (nil, nil); tree.update { [self] in onChange() } }
    /// Runs a task that has the disk for itself.
    func run(_ node: DiskNode, _ title: String, _ task: @escaping (Job) -> Void, then done: @escaping (Failure?) -> Void) {
        let disk = tree.whole(of: node.id)?.id ?? node.id
        guard now[disk] == nil else { return done(Failure(message: tr("Something else is being done with this disk. Wait until it is finished."))) }
        begin(disk, title)
        task(Job(disk: disk) { [self] failure in end(disk); done(failure) })
    }
    /// One task while it runs.
    final class Job {
        let disk: String
        private let finish: (Failure?) -> Void
        fileprivate init(disk: String, _ finish: @escaping (Failure?) -> Void) { (self.disk, self.finish) = (disk, finish) }
        func end(_ failure: Failure? = nil) { finish(failure) }
        func say(_ title: String) { Work.shared.now[disk] = title; Work.shared.onChange() }
        func show(_ part: Double) { Work.shared.part[disk] = part; Work.shared.onChange() }
        func call(_ id: String, _ face: String, _ member: String, _ arguments: Values = [], _ options: [(String, BusValue)] = [], _ next: @escaping (Values) -> Void) {
            Work.shared.call(id, face, member, arguments, options) { result in
                switch result { case .success(let values): next(values); case .failure(let failure): self.end(failure) }
            }
        }
        /// Nothing of it is in use afterwards.
        func release(_ node: DiskNode, _ next: @escaping () -> Void) {
            var steps: [(String, String, String)] = []
            // From the inside out.
            for one in node.all.reversed() {
                if one.hasFiles, !one.mounts.isEmpty { steps += one.mounts.map { _ in (one.id, "Filesystem", "Unmount") } }
                if one.isEncrypted, !one.children.isEmpty { steps.append((one.id, "Encrypted", "Lock")) }  // Names on the bus, never shown.
            }
            func go(_ rest: ArraySlice<(String, String, String)>) {
                guard let (id, face, member) = rest.first else { return next() }
                call(id, face, member) { _ in go(rest.dropFirst()) }
            }
            go(steps[...])
        }
    }

    // MARK: Formatting

    struct Recipe {
        var name = "", format = Format.exfat, password = "", table = "gpt", isThorough = false
        fileprivate func options() -> [(String, BusValue)] {
            var out: [(String, BusValue)] = [("label", .string(format.label(name))), ("update-partition-type", .bool(true))]
            if format.hasOwners { out.append(("take-ownership", .bool(true))) }
            if !password.isEmpty { out += [("encrypt.passphrase", .string(password)), ("encrypt.type", .string("luks2"))] }
            return out
        }
    }
    func erase(_ node: DiskNode, _ recipe: Recipe, _ done: @escaping (Failure?) -> Void) {
        guard !node.isProtected else { return done(Failure(message: tr("Larkspur runs from this disk."))) }
        run(node, "Erasing “\(node.name)”…") { [self] job in
            job.release(node) {
                let thorough: [(String, BusValue)] = recipe.isThorough ? [("erase", .string("zero"))] : []
                guard node.isWhole else {
                    return job.call(node.id, "Block", "Format", [.string(recipe.format.rawValue)], recipe.options() + thorough) { values in
                        self.mount(node.id) { job.end() }
                    }
                }
                job.call(node.id, "Block", "Format", [.string(recipe.table)], thorough) { _ in self.add(to: node.id, at: 1 << 20, size: 0, recipe, job) { job.end() } }
            }
        } then: { done($0) }
    }
    private func add(to disk: String, at offset: Int64, size: Int64, _ recipe: Recipe, _ job: Job, _ next: @escaping () -> Void) {
        let name = recipe.table == "gpt" ? String(recipe.name.prefix(36)) : "", options = recipe.options().filter { $0.0 != "update-partition-type" }
        job.call(disk, "PartitionTable", "CreatePartitionAndFormat", [.uint64(UInt64(offset)), .uint64(UInt64(size)), .string(recipe.format.partType(recipe.table)), .string(name), .array("{sv}", []),
                                                                     .string(recipe.format.rawValue)], options) { values in
            if let id = values.first?.string { self.mount(id, next) } else { next() }
        }
    }
    /// A new disk can be used at once. That it cannot be opened now is no failure.
    private func mount(_ id: String, _ next: @escaping () -> Void) {
        tree.update { [self] in
            guard let node = tree.find(id) else { return next() }
            guard let files = node.all.first(where: \.hasFiles), files.mounts.isEmpty else { return next() }
            call(files.id, "Filesystem", "Mount") { _ in next() }
        }
    }
    func addPart(_ disk: DiskNode, at offset: Int64, size: Int64, _ recipe: Recipe, _ done: @escaping (Failure?) -> Void) {
        var recipe = recipe
        recipe.table = disk.table
        run(disk, "Adding “\(recipe.name)”…") { [self] job in add(to: disk.id, at: offset, size: size, recipe, job) { job.end() } } then: { done($0) }
    }
    func delete(_ node: DiskNode, _ done: @escaping (Failure?) -> Void) {
        guard !node.isProtected else { return done(Failure(message: tr("Larkspur needs this part."))) }
        run(node, "Deleting “\(node.name)”…") { job in job.release(node) { job.call(node.id, "Partition", "Delete") { _ in job.end() } } } then: { done($0) }
    }
    func rename(_ node: DiskNode, _ name: String, _ done: @escaping (Failure?) -> Void) {
        run(node, "Renaming…") { [self] job in
            func set(_ next: @escaping () -> Void) { job.call(node.id, "Filesystem", "SetLabel", [.string(name)]) { _ in next() } }
            // Not all can change it while they are in use.
            call(node.id, "Filesystem", "SetLabel", [.string(name)]) { [self] result in
                if case .success = result { return job.end() }
                guard !node.mounts.isEmpty, !node.isProtected else { if case .failure(let failure) = result { job.end(failure) }; return }
                job.release(node) { set { self.mount(node.id) { job.end() } } }
            }
        } then: { done($0) }
    }

    // MARK: Use

    func open(_ node: DiskNode, _ done: @escaping (Failure?) -> Void) { run(node, "Opening “\(node.name)”…") { job in job.call(node.id, "Filesystem", "Mount") { _ in job.end() } } then: { done($0) } }
    func close(_ node: DiskNode, _ done: @escaping (Failure?) -> Void) { run(node, "Closing “\(node.name)”…") { job in job.release(node) { job.end() } } then: { done($0) } }
    func unlock(_ node: DiskNode, _ password: String, _ done: @escaping (Failure?) -> Void) {
        run(node, "Unlocking “\(node.name)”…") { [self] job in job.call(node.id, "Encrypted", "Unlock", [.string(password)]) { [self] values in mount(values.first?.string ?? node.id) { job.end() } } } then: { done($0) }
    }
    func changePassword(_ node: DiskNode, _ old: String, _ new: String, _ done: @escaping (Failure?) -> Void) {
        run(node, "Changing the password…") { job in job.call(node.id, "Encrypted", "ChangePassphrase", [.string(old), .string(new)]) { _ in job.end() } } then: { done($0) }
    }
    func eject(_ node: DiskNode, _ done: @escaping (Failure?) -> Void) {
        guard !node.isProtected else { return done(Failure(message: tr("Larkspur runs from this disk."))) }
        run(node, "Ejecting “\(node.name)”…") { [self] job in
            job.release(node) { [self] in
                if node.kind == .image { return job.call(node.id, "Loop", "Delete") { _ in job.end() } }
                // Not every disk can do either, and it is safe to pull out already.
                call(node.drive, "Drive", "Eject") { [self] _ in call(node.drive, "Drive", "PowerOff") { _ in job.end() } }  // Names on the bus, never shown.
            }
        } then: { done($0) }
    }

    // MARK: Checking

    enum Health { case good, damaged, repaired, unknown }
    /// Looks whether everything fits together, and puts it right if wanted.
    func check(_ node: DiskNode, repairs: Bool, _ done: @escaping (Result<[(String, Health)], Failure>) -> Void) {
        var found: [(String, Health)] = []
        let all = node.all.filter(\.hasFiles)
        run(node, "Checking “\(node.name)”…") { [self] job in
            func next(_ rest: ArraySlice<DiskNode>) {
                guard let one = rest.first else { return job.end() }
                guard !one.isProtected else { found.append((one.name, .unknown)); return next(rest.dropFirst()) }
                let wasOpen = !one.mounts.isEmpty
                job.say("Checking “\(one.name)”…")
                func finish(_ health: Health) {
                    found.append((one.name, health))
                    if wasOpen { mount(one.id) { next(rest.dropFirst()) } } else { next(rest.dropFirst()) }
                }
                job.release(one) { [self] in
                    call(one.id, "Filesystem", "Check") { [self] result in  // Names on the bus, never shown.
                        guard case .success(let values) = result else {
                            // There is no program that knows this format.
                            if case .failure(let failure) = result, failure.isQuiet { return job.end(failure) }
                            return finish(.unknown)
                        }
                        if values.first?.bool == true { return finish(.good) }
                        guard repairs else { return finish(.damaged) }
                        job.say("Repairing “\(one.name)”…")
                        call(one.id, "Filesystem", "Repair") { result in if case .success(let values) = result, values.first?.bool == true { finish(.repaired) } else { finish(.damaged) } }  // Names on the bus, never shown.
                    }
                }
            }
            next(all[...])
        } then: { failure in done(failure.map(Result.failure) ?? .success(found)) }
    }

    // MARK: Size

    /// How small and how large a part can become, or why it cannot change.
    func limits(_ node: DiskNode, _ done: @escaping (Result<ClosedRange<Int64>, Failure>) -> Void) {
        guard let disk = tree.whole(of: node.id), node.kind == .part, node.hasFiles, !node.isProtected else { return done(.failure(Failure(message: tr("The size of this part can’t be changed.")))) }
        Bus.system.call(DiskTree.service, "/org/freedesktop/UDisks2/Manager", DiskTree.prefix + "Manager", "CanResize", [.string(node.format)]) { [self] result in
            guard case .success(let values) = result, let answer = values.first?.items, answer.count == 3, answer[0].bool == true, let ways = answer[1].int else {
                return done(.failure(Failure(message: tr("The size of a part with \(Format.title(node.format)) can’t be changed. Copy what is on it, delete it and add a new one."))))
            }
            let after = disk.gaps.first { $0.offset >= node.offset + node.size && $0.offset - node.offset - node.size <= 2 << 20 }.map { $0.offset + $0.size - node.offset } ?? node.size
            // 2 and 8: smaller while closed or open; 4 and 16: larger.
            let most = ways & (4 | 16) != 0 ? max(node.size, after) : node.size
            guard ways & (2 | 8) != 0 else { return done(most > node.size ? .success(node.size...most) : .failure(Failure(message: tr("There is no free space behind this part.")))) }
            func measure(_ place: String) {
                var info = statvfs()
                guard statvfs(place, &info) == 0 else { return done(.success(node.size...most)) }
                let used = Int64(info.f_blocks - info.f_bfree) * Int64(info.f_frsize)
                // It needs some room to work in.
                done(.success(min(node.size, max(used + used / 5 + (64 << 20), Format(rawValue: node.format)?.smallest ?? (16 << 20)))...most))
            }
            if let place = node.mounts.first { return measure(place) }
            call(node.id, "Filesystem", "Mount") { result in
                switch result { case .success(let values): measure(values.first?.string ?? ""); case .failure(let failure): done(.failure(failure)) }
            }
        }
    }
    func resize(_ node: DiskNode, to size: Int64, _ done: @escaping (Failure?) -> Void) {
        let size = size / (1 << 20) * (1 << 20), wasOpen = !node.mounts.isEmpty
        run(node, "Changing the size of “\(node.name)”…") { [self] job in
            let finish = { [self] in if wasOpen { mount(node.id) { job.end() } } else { job.end() } }
            job.release(node) {
                // What is damaged must not be moved around.
                job.call(node.id, "Filesystem", "Check") { values in
                    guard values.first?.bool == true else { return job.end(Failure(message: tr("The part is damaged. Check and repair it first."))) }
                    if size < node.size {
                        // First what is in it, and a little smaller, then itself.
                        job.call(node.id, "Filesystem", "Resize", [.uint64(UInt64(size - (2 << 20)))]) { _ in
                            job.call(node.id, "Partition", "Resize", [.uint64(UInt64(size))]) { _ in job.call(node.id, "Filesystem", "Resize", [.uint64(0)]) { _ in finish() } }
                        }
                    } else {
                        job.call(node.id, "Partition", "Resize", [.uint64(UInt64(size))]) { _ in job.call(node.id, "Filesystem", "Resize", [.uint64(0)]) { _ in finish() } }
                    }
                }
            }
        } then: { done($0) }
    }

    // MARK: Images

    /// Opens a file as if it was a disk, and tells what it is called then.
    func openImage(_ path: String, isReadOnly: Bool = false, _ done: @escaping (Result<String, Failure>) -> Void) {
        let readOnly = isReadOnly || access(path, W_OK) != 0, file = Foundation.open(path, (readOnly ? O_RDONLY : O_RDWR) | O_CLOEXEC)
        guard file >= 0 else { return done(.failure(Failure(message: String(cString: strerror(errno))))) }
        call("/org/freedesktop/UDisks2/Manager", "Manager", "LoopSetup", [.handle(file)], readOnly ? [("read-only", .bool(true))] : []) { [self] result in
            Foundation.close(file)
            switch result {
            case .failure(let failure): done(.failure(failure))
            case .success(let values):
                let id = values.first?.string ?? ""
                // Its parts are found a moment later.
                Application.shared.loop.schedule(after: 0.6) { [self] in
                    tree.update { [self] in
                        let parts = tree.find(id)?.all.filter { $0.hasFiles && $0.mounts.isEmpty } ?? []
                        func next(_ rest: ArraySlice<DiskNode>) {
                            guard let one = rest.first else { return tree.update { done(.success(id)) } }
                            call(one.id, "Filesystem", "Mount") { _ in next(rest.dropFirst()) }
                        }
                        next(parts[...])
                    }
                }
            }
        }
    }
    func newImage(_ path: String, size: Int64, _ recipe: Recipe, _ done: @escaping (Result<String, Failure>) -> Void) {
        let file = Foundation.open(path, O_RDWR | O_CREAT | O_TRUNC | O_CLOEXEC, 0o600)
        // It only takes up what is put into it.
        guard file >= 0, ftruncate(file, off_t(size)) == 0 else {
            let problem = String(cString: strerror(errno))
            if file >= 0 { Foundation.close(file); unlink(path) }
            return done(.failure(Failure(message: problem)))
        }
        Foundation.close(file)
        openImage(path) { [self] result in
            guard case .success(let id) = result, let node = tree.find(id) else { if case .failure = result { unlink(path); done(result) } else { done(.failure(Failure(message: tr("The new image can’t be opened.")))) }; return }
            erase(node, recipe) { failure in done(failure.map(Result.failure) ?? .success(id)) }
        }
    }

    /// Everything on a disk into a file, or the other way round.
    func copy(_ node: DiskNode, file path: String, isRestoring: Bool, _ done: @escaping (Failure?) -> Void) {
        guard !isRestoring || !node.isProtected else { return done(Failure(message: tr("Larkspur runs from this disk."))) }
        run(node, isRestoring ? "Writing to “\(node.name)”…" : "Making an image of “\(node.name)”…") { job in
            let start = {
                job.call(node.id, "Block", isRestoring ? "OpenForRestore" : "OpenForBackup") { values in
                    guard case .handle(let device)? = values.first?.plain else { return job.end(Failure(message: tr("The disk can’t be read."))) }
                    let file = Foundation.open(path, isRestoring ? O_RDONLY | O_CLOEXEC : O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0o600), loop = Application.shared.loop
                    var info = stat()
                    guard file >= 0, fstat(file, &info) == 0 else { let problem = String(cString: strerror(errno)); Foundation.close(device); return job.end(Failure(message: problem)) }
                    let size = isRestoring ? Int64(info.st_size) : node.size
                    guard size <= node.size else { Foundation.close(device); Foundation.close(file); return job.end(Failure(message: tr("The image is larger than the disk."))) }
                    loop.inBackground({ Self.copy(from: isRestoring ? file : device, to: isRestoring ? device : file, size: size, skipsEmpty: !isRestoring) { part in loop.post { job.show(part) } } }) { problem in
                        Foundation.close(device)
                        Foundation.close(file)
                        if problem != nil, !isRestoring { unlink(path) }
                        if isRestoring { return Work.shared.call(node.id, "Block", "Rescan") { _ in job.end(problem.map { Failure(message: $0) }) } }
                        job.end(problem.map { Failure(message: $0) })
                    }
                }
            }
            // A copy of something that changes meanwhile would be of no use.
            if node.isProtected { start() } else { job.release(node, start) }
        } then: { done($0) }
    }
    static func copy(from: Int32, to: Int32, size: Int64, skipsEmpty: Bool, _ tell: @escaping (Double) -> Void) -> String? {
        let length = 4 << 20, memory = UnsafeMutableRawPointer.allocate(byteCount: length, alignment: 4096), zero = UnsafeMutableRawPointer.allocate(byteCount: length, alignment: 4096)
        memset(zero, 0, length)
        defer { memory.deallocate(); zero.deallocate() }
        var done: Int64 = 0, told = 0.0
        while done < size {
            let n = pread(from, memory, min(length, Int(size - done)), off_t(done))
            if n < 0 { if errno == EINTR { continue }; return String(cString: strerror(errno)) }
            if n == 0 { return tr("The end came too early.") }
            if !(skipsEmpty && memcmp(memory, zero, n) == 0) {
                var written = 0
                while written < n {
                    let m = pwrite(to, memory + written, n - written, off_t(done) + off_t(written))
                    if m < 0 { if errno == EINTR { continue }; return String(cString: strerror(errno)) }
                    written += m
                }
            }
            done += Int64(n)
            let part = Double(done) / Double(size)
            if part - told > 0.005 { told = part; tell(part) }
        }
        // Holes at the end belong to it too.
        if skipsEmpty, ftruncate(to, off_t(size)) != 0 { return String(cString: strerror(errno)) }
        return fsync(to) == 0 ? nil : String(cString: strerror(errno))
    }
}

import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem
import SoftwareWork

struct SoftwareSettings: Codable, Equatable {
    var keepsCurrent = true
    static let store = SettingsStore<SoftwareSettings>("software", initial: .init())
    init() {}
    init(from decoder: Decoder) throws { keepsCurrent = (try? decoder.container(keyedBy: CodingKeys.self).decode(Bool.self, forKey: .keepsCurrent)) ?? true }
}

/// All there is, what of it is here, and what is being done.
final class Store {
    static let shared = Store()
    struct Installed: Equatable { var id: String, version: String, size: Int64, ref: String, name: String }
    final class Job {
        enum Kind { case install, remove, update }
        let kind: Kind, id: String, ref: String
        /// Without a value it has not begun.
        fileprivate(set) var progress: Double?
        fileprivate(set) var isStopping = false
        fileprivate var process: Process?
        init(_ kind: Kind, _ id: String, _ ref: String) { (self.kind, self.id, self.ref) = (kind, id, ref) }
        var isRunning: Bool { process != nil }
    }
    private(set) var offers: [Offer] = [], byID: [String: Offer] = [:], installed: [String: Installed] = [:], updates: Set<String> = [], jobs: [Job] = []
    private(set) var folder = "", isLoading = true, isLooking = false, hasList = false
    /// Why there is no catalogue, or only an old one.
    private(set) var trouble = ""
    var onProblem: (_ title: String, _ message: String) -> Void = { _, _ in }
    private let observers = Observers()
    func observe(_ change: @escaping () -> Void) -> Observation { observers.add(change) }
    private func tell() { observers.tell() }
    private var loop: EventLoop { Application.shared.loop }
    private static let machine: String = { var u = utsname(); uname(&u); return withUnsafeBytes(of: &u.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) } }()
    private static var data: String { ProcessInfo.processInfo.environment["XDG_DATA_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory() + "/.local/share" }

    func start() {
        folder = "\(Self.data)/flatpak/appstream/flathub/\(Self.machine)/active"
        load { [self] in
            let age = (try? FileManager.default.attributesOfItem(atPath: "\(Self.data)/flatpak/appstream/flathub/\(Self.machine)/.timestamp")[.modificationDate] as? Date).map { -$0.timeIntervalSinceNow } ?? .infinity
            if offers.isEmpty || age > 86400 { look() } else { findUpdates() }
        }
        findInstalled()
    }

    // MARK: The catalogue

    private func load(then: @escaping () -> Void = {}) {
        let folder = folder
        loop.inBackground({ () -> [Offer] in
            let file = folder + "/appstream.xml"
            guard let facts = try? FileManager.default.attributesOfItem(atPath: file), let size = facts[.size] as? Int64 else { return [] }
            // Its folder is named after its content, and `active` leads there.
            let stamp = "\((try? FileManager.default.destinationOfSymbolicLink(atPath: folder)) ?? "") \(size)"
            let cache = NSHomeDirectory() + "/.cache/larkspur/software"
            if let data = FileManager.default.contents(atPath: cache), let known = CatalogueCache.read(data, stamp: stamp) { return known }
            guard let new = CatalogueReader.read(file) else { return [] }
            try? FileManager.default.createDirectory(atPath: (cache as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try? CatalogueCache.write(new, stamp: stamp).write(to: URL(fileURLWithPath: cache), options: .atomic)
            return new
        }) { [self] all in
            (offers, byID) = (all, Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }))
            isLoading = false
            tell()
            then()
        }
    }
    /// Asks Flathub for the newest list.
    func look() {
        guard !isLooking else { return }
        (isLooking, trouble) = (true, "")
        tell()
        Self.run(["look"]) { [self] line in
            if line.first == "catalogue", line.count > 1 { folder = line[1] }
        } ended: { [self] problem in
            isLooking = false
            trouble = problem.map(Self.words) ?? ""
            load { [self] in if problem == nil { findUpdates() } }
        }
    }
    func icon(_ id: String) -> String? {
        for size in ["128x128", "64x64"] { for name in [id, id + ".desktop"] { let path = "\(folder)/icons/\(size)/\(name).png"; if FileManager.default.fileExists(atPath: path) { return path } } }
        return nil
    }

    // MARK: What is here

    func findInstalled(then: @escaping () -> Void = {}) {
        var all: [String: Installed] = [:]
        Self.run(["installed"]) { line in
            if line.first == "app", line.count == 6 { all[line[1]] = Installed(id: line[1], version: line[2], size: Int64(line[3]) ?? 0, ref: line[4], name: line[5].isEmpty ? line[1] : line[5]) }
        } ended: { [self] problem in
            if problem == nil { installed = all; updates.formIntersection(all.keys) }
            hasList = true
            tell()
            then()
        }
    }
    func findUpdates() {
        var all: Set<String> = []
        Self.run(["updates"]) { if $0.first == "update", $0.count > 1 { all.insert($0[1]) } } ended: { [self] problem in if problem == nil { updates = all; tell() } }
    }
    /// How large it is, and what it may reach.
    func facts(_ offer: Offer, _ done: @escaping (_ download: Int64, _ size: Int64, _ rights: [Right])-> Void) {
        var lines: [String] = [], sizes: (Int64, Int64) = (0, 0)
        Self.run(["facts", offer.ref]) { line in
            if line.first == "size", line.count > 2 { sizes = (Int64(line[1]) ?? 0, Int64(line[2]) ?? 0) }
            if line.first == "right", line.count > 1 { lines.append(line[1]) }
        } ended: { problem in if problem == nil { done(sizes.0, sizes.1, Right.all(lines)) } }
    }

    // MARK: Changing it

    func job(_ id: String) -> Job? { jobs.first { $0.id == id } }
    func install(_ offer: Offer) { add(Job(.install, offer.id, offer.ref)) }
    func update(_ ids: [String]) { for id in ids.sorted() { if let app = installed[id] { add(Job(.update, id, app.ref)) } } }
    func remove(_ id: String) { if let app = installed[id] { add(Job(.remove, id, app.ref)) } }
    func stop(_ id: String) {
        guard let job = job(id) else { return }
        if let process = job.process { job.isStopping = true; process.terminate() } else { jobs.removeAll { $0 === job } }
        tell()
    }
    private func add(_ job: Job) {
        guard self.job(job.id) == nil else { return }
        jobs.append(job)
        tell()
        next()
    }
    /// One after the other, as they share parts.
    private func next() {
        guard let job = jobs.first, job.process == nil else { return }
        let word = switch job.kind { case .install: "install"; case .remove: "remove"; case .update: "update" }
        job.process = Self.run([word, job.ref]) { [self] line in
            if line.first == "progress", line.count > 1, let n = Double(line[1]) { job.progress = n / 100; tell() }
        } ended: { [self] problem in
            findInstalled { [self] in
                jobs.removeAll { $0 === job }
                if problem == nil { updates.remove(job.id) }
                tell()
                next()
                guard let problem, problem.kind != "stopped" else { return }
                let name = byID[job.id]?.name ?? installed[job.id]?.name ?? job.id
                let title = switch job.kind { case .install: tr("“\(name)” can’t be installed."); case .remove: tr("“\(name)” can’t be removed."); case .update: tr("“\(name)” can’t be updated.") }
                onProblem(title, Self.words(problem))
            }
        }
    }

    // MARK: The program that does it

    struct Problem { var kind: String, text: String }
    static func words(_ p: Problem) -> String {
        switch p.kind {
        case "network": tr("Flathub can’t be reached. Check the connection to the internet.")
        case "full": tr("There is not enough space on the disk.")
        default: p.text
        }
    }
    static var tool: String {
        if let test = ProcessInfo.processInfo.environment["LARKSPUR_APPS_TOOL"], !test.isEmpty { return test }
        let beside = ((try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/self/exe")) ?? "") as NSString
        let near = beside.deletingLastPathComponent + "/larkspur-apps"
        return FileManager.default.isExecutableFile(atPath: near) ? near : "/usr/lib/larkspur/bin/larkspur-apps"
    }
    @discardableResult
    private static func run(_ words: [String], _ line: @escaping ([String]) -> Void, ended: @escaping (Problem?) -> Void) -> Process? {
        let process = Process(), output = Pipe(), loop = Application.shared.loop
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = words
        (process.standardOutput, process.standardInput) = (output, FileHandle.nullDevice)
        do { try process.run() } catch { loop.post { ended(Problem(kind: "other", text: tr("A part of Larkspur is missing."))) }; return nil }
        Thread.detachNewThread {
            var rest = Data(), problem: Problem?, isDone = false
            while true {
                let new = output.fileHandleForReading.availableData
                if new.isEmpty { break }
                rest += new
                while let end = rest.firstIndex(of: 10) {
                    let parts = String(decoding: rest[rest.startIndex..<end], as: UTF8.self).split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
                    rest = Data(rest[(end + 1)...])
                    if parts.first == "error" { problem = Problem(kind: parts.count > 1 ? parts[1] : "other", text: parts.count > 2 ? parts[2] : "") } else if parts.first == "done" { isDone = true } else { loop.post { line(parts) } }
                }
            }
            process.waitUntilExit()
            let last = problem ?? (isDone ? nil : Problem(kind: "other", text: tr("It ended before it was done.")))
            loop.post { ended(last) }
        }
        return process
    }
}

/// The small pictures of apps, read once.
final class Icons {
    static let shared = Icons()
    private var known: [String: Image?] = [:]
    func of(_ id: String, then: @escaping () -> Void) -> Image? {
        if let image = known[id] { return image }
        known[id] = .some(nil)
        guard let path = Store.shared.icon(id) ?? DesktopEntry.find(id).flatMap({ $0.icon.hasPrefix("/") ? $0.icon : nil }) else { return nil }
        Application.shared.loop.inBackground({ Image(path: path, fitting: 256, 256) }) { [self] image in if let image { known[id] = image; then() } }
        return nil
    }
    func forget() { known = known.filter { $0.value != nil } }
}

func sizeText(_ n: Int64) -> String { n >= 1_000_000_000 ? String(format: "%.1f GB", Double(n) / 1e9) : "\(max(1, n / 1_000_000)) MB" }

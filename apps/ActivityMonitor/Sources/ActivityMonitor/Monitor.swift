import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Looks at everything that runs, again and again, for all windows.
final class Monitor {
    static let shared = Monitor()
    /// Looks that the graphs remember.
    static let depth = 240

    private(set) var entries: [Entry] = []
    private(set) var load = ComputerLoad()
    /// The latest one last. The first look has no rates and is not in it.
    private(set) var history: [ComputerLoad] = []
    /// Of all processes together.
    private(set) var energy: [Double] = []
    private(set) var isReady = false
    private let observers = Observers()
    func observe(_ action: @escaping () -> Void) -> Observation { observers.add(action) }

    private let watcher = ProcessWatcher(), connections = ConnectionWatcher(), me = getuid()
    private var timer: EventLoop.Timer?, isLooking = false, looks = 0
    private var users: [UInt32: String] = [:]
    private var awake: Set<Int32> = []
    private var averages: [RunningProcess.Key: (sum: Double, count: Double)] = [:]
    /// Apps by the program that they start.
    private var apps: [String: DesktopEntry] = [:]

    func start() {
        guard timer == nil else { return }
        look()
        // The second look soon, as only that one has rates.
        timer = Application.shared.loop.schedule(after: 1) { [unowned self] in look(); schedule() }
        Application.shared.loop.inBackground({ FileApps.all() }) { [self] all in
            for app in all { if let program = Self.program(of: app), apps[program] == nil { apps[program] = app } }
            entries = entries.map(named)
            observers.tell()
        }
    }
    private var interval = MonitorSettings.now.interval
    func settingsChanged() { if timer != nil, interval != MonitorSettings.now.interval { schedule() } }
    private func schedule() {
        timer?.cancel()
        interval = MonitorSettings.now.interval
        timer = Application.shared.loop.schedule(after: interval, every: interval) { [unowned self] in look() }
    }

    /// The program that an app starts, unless many others are started with it too.
    static func program(of app: DesktopEntry) -> String? {
        var words = app.command.split(separator: " ").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"'")) }[...]
        if words.first?.hasSuffix("env") == true { words = words.dropFirst() }
        while let first = words.first, first.contains("="), !first.hasPrefix("/") { words = words.dropFirst() }
        guard let first = words.first, !app.needsTerminal else { return nil }
        let name = (first as NSString).lastPathComponent
        return ["sh", "bash", "flatpak", "snap", "gjs", "xdg-open", "gapplication", "gtk-launch", "pkexec", "sudo"].contains(name) || name.hasPrefix("python") ? nil : name
    }
    private func app(of process: RunningProcess) -> DesktopEntry? {
        guard !process.isKernel, process.user == me else { return nil }
        for path in [process.words.first ?? "", process.program] { if let found = apps[(path as NSString).lastPathComponent] { return found } }
        return nil
    }
    private func named(_ entry: Entry) -> Entry {
        var entry = entry
        entry.app = app(of: entry.process)
        entry.name = entry.process.pid == 2 ? tr("Kernel") : entry.app?.name ?? entry.process.name
        return entry
    }
    private func user(_ id: UInt32) -> String {
        if let known = users[id] { return known }
        let name = getpwuid(id).map { String(cString: $0.pointee.pw_name) } ?? String(id)
        users[id] = name
        return name
    }

    private func look() {
        guard !isLooking else { return }
        isLooking = true
        if looks % 4 == 0 { askWhoIsAwake() }
        looks += 1
        let watcher = watcher, connections = connections
        Application.shared.loop.inBackground({ () -> (ProcessWatcher.Picture, [RunningProcess.Key: ConnectionWatcher.Traffic]) in
            let picture = watcher.look([.disk, .wakeUps, .gpu, .memory, .files])
            return (picture, connections.look(picture.processes))
        }) { [self] picture, traffic in
            isLooking = false
            take(picture, traffic)
        }
    }
    private func take(_ picture: ProcessWatcher.Picture, _ traffic: [RunningProcess.Key: ConnectionWatcher.Traffic]) {
        load = picture.load
        let all = Self.joined(picture.processes)
        if picture.span != nil {
            isReady = true
            history = Array((history + [load]).suffix(Self.depth))
            energy = Array((energy + [all.reduce(0) { $0 + $1.energy }]).suffix(Self.depth))
            var new: [RunningProcess.Key: (sum: Double, count: Double)] = [:]
            for process in all { let old = averages[process.key] ?? (0, 0); new[process.key] = (old.sum + process.energy, old.count + 1) }
            averages = new
        }
        entries = all.map { process in
            let average = averages[process.key].map { $0.count > 0 ? $0.sum / $0.count : 0 } ?? 0
            var entry = named(Entry(process: process, name: "", user: user(process.user), traffic: traffic[process.key], averageEnergy: average, keepsAwake: awake.contains(process.pid)))
            if let baseline { entry.since = baseline[process.key] ?? Entry.Since() }
            return entry
        }
        observers.tell()
    }

    // MARK: Deltas and history

    /// What each process had done when deltas were asked for. Nil while they are not shown.
    private var baseline: [RunningProcess.Key: Entry.Since]?
    var showsDeltas: Bool { baseline != nil }
    /// Columns that add up show what was done from now on, or again all of it.
    func toggleDeltas() {
        if baseline != nil { baseline = nil } else {
            baseline = Dictionary(entries.map { entry in
                let p = entry.process
                return (p.key, Entry.Since(time: p.time, gpuTime: p.gpuTime ?? 0, read: p.bytesRead ?? 0, written: p.bytesWritten ?? 0,
                                           sent: entry.traffic?.sent ?? 0, received: entry.traffic?.received ?? 0))
            }) { a, _ in a }
        }
        entries = entries.map { var entry = $0; entry.since = baseline.map { $0[entry.process.key] ?? Entry.Since() }; return entry }
        observers.tell()
    }
    /// The graphs of the processors start afresh.
    func clearHistory() {
        history = []
        observers.tell()
    }

    /// The many threads of the kernel as one.
    static func joined(_ all: [RunningProcess]) -> [RunningProcess] {
        guard var kernel = all.first(where: { $0.pid == 2 }) else { return all }
        var out: [RunningProcess] = []
        for process in all where process.pid != 2 {
            guard process.isKernel else { out.append(process); continue }
            kernel.load += process.load
            kernel.time += process.time
            kernel.threads += process.threads
        }
        return [kernel] + out
    }

    private func askWhoIsAwake() {
        Bus.system.call("org.freedesktop.login1", "/org/freedesktop/login1", "org.freedesktop.login1.Manager", "ListInhibitors") { [weak self] result in
            guard let self, case .success(let values) = result else { return }
            awake = Set((values.first?.items ?? []).compactMap { one in
                let fields = one.items
                // Others only want to know of it before it happens.
                guard fields.count >= 6, fields[3].string == "block", let what = fields[0].string, what.contains("sleep") || what.contains("idle") else { return nil }
                return fields[5].int.map(Int32.init)
            })
        }
    }

    func entry(_ key: RunningProcess.Key) -> Entry? { entries.first { $0.process.key == key } }
    var processCount: Int { entries.count }

    // MARK: Ending

    enum Outcome { case done, gone, forbidden, failed(String) }
    /// Asks a process to end, or ends it. It might not be the same one any more,
    /// as numbers are used again.
    func end(_ process: RunningProcess, force: Bool) -> Outcome { signal(process, force ? SIGKILL : SIGTERM) }
    func signal(_ process: RunningProcess, _ number: Int32) -> Outcome {
        guard Self.start(of: process.pid) == process.start else { return .gone }
        if kill(process.pid, number) == 0 { return .done }
        return errno == ESRCH ? .gone : errno == EPERM ? .forbidden : .failed(String(cString: strerror(errno)))
    }
    private static func start(of pid: Int32) -> UInt64? {
        guard let bytes = FileManager.default.contents(atPath: "/proc/\(pid)/stat") else { return nil } // never shown
        return Array(bytes).withUnsafeBufferPointer { RunningProcess.parse(stat: $0, page: 1)?.start }
    }
}

/// Which lines a list has, and in which order.
struct Listing {
    var tab: Tab, filter: Filter, search: String, field: Field, ascending: Bool
    /// For `Filter.selected`: those that were chosen when it was.
    var pinned: Set<RunningProcess.Key> = []
    /// Of a tree, those that are folded; of apps, those that are not.
    var folded: Set<RunningProcess.Key> = [], unfolded: Set<RunningProcess.Key> = []
    var me = getuid()
    /// In a tree, and among apps that have several processes, lines are indented.
    var isOutline: Bool { filter == .tree || tab == .energy && filter == .all }

    private func isWanted(_ entry: Entry) -> Bool {
        let p = entry.process
        return switch filter {
        case .all, .tree: true
        case .mine: p.user == me
        case .system: p.user < 1000 || p.user == 65534
        case .others: p.user != me && p.user >= 1000 && p.user != 65534
        case .active: p.load > 0.0005
        case .inactive: p.load <= 0.0005
        case .gpu: p.gpuTime != nil
        case .apps: entry.app != nil
        case .selected: pinned.contains(p.key)
        }
    }
    private func isFound(_ entry: Entry) -> Bool {
        let text = search.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return true }
        func has(_ words: String) -> Bool { words.range(of: text, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        return has(entry.name) || has(entry.process.name) || String(entry.process.pid) == text || has(entry.user)
    }
    private func sorted(_ entries: [Entry]) -> [Entry] { entries.sorted { field.isBefore($0, $1, ascending: ascending) } }

    func rows(_ all: [Entry]) -> [Entry] {
        if filter == .tree { return tree(all) }
        if tab == .energy, filter == .all { return grouped(all) }
        return sorted(all.filter { isWanted($0) && isFound($0) })
    }
    private func tree(_ all: [Entry]) -> [Entry] {
        let byNumber = Dictionary(all.map { ($0.process.pid, $0) }) { a, _ in a }
        // With what is found also comes what it belongs to.
        var wanted: Set<Int32> = []
        for entry in all where isFound(entry) {
            var at: Entry? = entry
            while let now = at, wanted.insert(now.process.pid).inserted { at = now.process.parent == now.process.pid ? nil : byNumber[now.process.parent] }
        }
        let isSearch = !search.trimmingCharacters(in: .whitespaces).isEmpty
        let shown = all.filter { wanted.contains($0.process.pid) }
        let children = Dictionary(grouping: shown) { wanted.contains($0.process.parent) && $0.process.parent != $0.process.pid ? $0.process.parent : 0 }
        var out: [Entry] = []
        func add(_ entries: [Entry], _ level: Int) {
            for var entry in sorted(entries) {
                let below = entry.process.pid == 0 || level > 60 ? [] : children[entry.process.pid] ?? []
                let isOpen = isSearch || !folded.contains(entry.process.key)
                (entry.level, entry.isExpanded) = (level, below.isEmpty ? nil : isOpen)
                out.append(entry)
                if isOpen, !below.isEmpty { add(below, level + 1) }
            }
        }
        add(children[0] ?? [], 0)
        return out
    }
    /// Each app as one, with the processes that work for it.
    private func grouped(_ all: [Entry]) -> [Entry] {
        let byNumber = Dictionary(all.map { ($0.process.pid, $0) }) { a, _ in a }
        let groups = ProcessGroups.gather(all.map(\.process)) { process in
            // An app's own helpers may be started with the same program.
            guard let app = byNumber[process.pid]?.app else { return false }
            return byNumber[process.parent]?.app?.id != app.id
        }
        let members = Set(groups.values.flatMap { $0 }.map(\.pid))
        var heads: [Entry] = [], below: [Int32: [Entry]] = [:]
        for entry in all {
            guard let group = groups[entry.process.pid] else { if !members.contains(entry.process.pid) { heads.append(entry) }; continue }
            let parts = group.compactMap { byNumber[$0.pid] }
            var head = entry
            (head.averageEnergy, head.keepsAwake) = (parts.reduce(0) { $0 + $1.averageEnergy }, parts.contains(where: \.keepsAwake))
            head.process = Self.sum(entry.process, group)
            if parts.count > 1 {
                head.isExpanded = unfolded.contains(entry.process.key)
                below[entry.process.pid] = parts
            }
            heads.append(head)
        }
        var out: [Entry] = []
        for head in sorted(heads.filter { head in isFound(head) || below[head.process.pid]?.contains(where: isFound) == true }) {
            out.append(head)
            guard head.isExpanded == true else { continue }
            for var part in sorted(below[head.process.pid] ?? []) where part.process.pid != head.process.pid {
                part.level = 1
                out.append(part)
            }
        }
        return out
    }
    /// What decides about energy, for all of an app.
    private static func sum(_ first: RunningProcess, _ all: [RunningProcess]) -> RunningProcess {
        var out = first
        (out.load, out.wakeRate, out.readRate, out.writeRate) = (0, 0, 0, 0)
        for process in all {
            out.load += process.load
            out.wakeRate += process.wakeRate
            out.readRate += process.readRate
            out.writeRate += process.writeRate
        }
        return out
    }
}

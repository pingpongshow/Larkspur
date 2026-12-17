import Foundation

/// A program that runs, as the kernel tells it.
public struct RunningProcess: Sendable, Equatable {
    public enum State: Character, Sendable {
        case running = "R", sleeping = "S", waiting = "D", stopped = "T", traced = "t", ended = "Z", idle = "I"
    }
    public var pid: Int32, parent: Int32, user: UInt32 = 0
    /// The kernel keeps only 15 characters; `words` have more.
    public var shortName = "", words: [String] = [], program = ""
    public var state = State.sleeping, threads = 0
    /// In clock ticks since the computer started. With the pid it names a process for good.
    public var start: UInt64 = 0
    /// In clock ticks.
    public var time: UInt64 = 0
    /// In bytes: what it has for itself, and what others use too.
    public var memory: Int64 = 0, shared: Int64 = 0
    /// Since it started, if known. Those of other users are not.
    public var bytesRead: Int64?, bytesWritten: Int64?
    /// How often it left the processor by itself, which keeps it from resting.
    public var wakeUps: Int64?
    /// Part of one processor since the time before, 1 for all of it.
    public var load = 0.0
    public var readRate = 0.0, writeRate = 0.0, wakeRate = 0.0
    /// How long the graphics card worked for it, in nanoseconds, if it uses one.
    public var gpuTime: Int64?
    /// Part of the graphics card since the time before, 1 for all of it.
    public var gpu = 0.0
    /// What the kernel counts for each engine of the graphics card.
    var engines: [String: GPUEngine] = [:]
    /// The group it belongs to, as a shell starts a pipeline in one.
    public var group: Int32 = 0
    /// How often it waited for memory: found elsewhere, or read from the disk.
    public var minorFaults: Int64 = 0, majorFaults: Int64 = 0
    /// -20 for the most important, 19 for the least.
    public var nice = 0
    /// In bytes, with `Detail.memory`: what lies in swap, all that it has
    /// claimed, and the most that it ever used.
    public var swapped: Int64?, virtual: Int64?, peak: Int64?
    /// How often the kernel took the processor from it.
    public var involuntary: Int64?
    /// With `Detail.files`, of one's own processes.
    public var openFiles: Int?
    /// What its program was made for, if it can be read.
    public var kind: Kind?
    public enum Kind: String, Sendable { case x86_64, x86, arm64, arm, riscv64, other, kernel }
    /// From the start of an ELF file.
    public static func kind(header bytes: UnsafeBufferPointer<UInt8>) -> Kind? {
        guard bytes.count >= 20, bytes[0] == 0x7F, bytes[1] == 0x45, bytes[2] == 0x4C, bytes[3] == 0x46 else { return nil }
        let machine = bytes[5] == 2 ? UInt16(bytes[18]) << 8 | UInt16(bytes[19]) : UInt16(bytes[19]) << 8 | UInt16(bytes[18])
        switch machine {
        case 0x3E: return .x86_64
        case 0x03: return .x86
        case 0xB7: return .arm64
        case 0x28: return .arm
        case 0xF3: return bytes[4] == 2 ? .riscv64 : .other
        default: return .other
        }
    }

    public init(pid: Int32, parent: Int32) { (self.pid, self.parent) = (pid, parent) }

    public struct Key: Hashable, Sendable { public var pid: Int32, start: UInt64 }
    public var key: Key { Key(pid: pid, start: start) }
    /// A thread of the kernel, which has no program.
    public var isKernel: Bool { pid == 2 || parent == 2 }
    /// How much it wears the battery: what it computes, and how often it wakes
    /// the processor for little.
    public var energy: Double { load * 100 + min(wakeRate, 2000) * 0.02 + (readRate + writeRate) / 4_000_000 }

    /// What people call it: of a script its own name, not that of what runs it.
    public var name: String {
        guard let first = words.first, !first.isEmpty else { return shortName }
        func last(_ path: String) -> String { (path as NSString).lastPathComponent }
        let own = last(program.isEmpty ? first.split(separator: " ").first.map { String($0.hasSuffix(":") ? $0.dropLast() : $0) } ?? "" : program)
        if Self.isInterpreter(own), let script = words.dropFirst().first(where: { !$0.hasPrefix("-") }), script.contains("/") || script.contains(".") { return last(script) }
        // It may have given itself a title, such as `sshd: someone`.
        if !shortName.isEmpty, !own.hasPrefix(shortName) { return shortName }
        return own.isEmpty ? shortName : own
    }
    static func isInterpreter(_ name: String) -> Bool {
        let plain = name.prefix { !$0.isNumber && $0 != "." }
        return ["python", "perl", "ruby", "node", "bash", "sh", "dash", "zsh", "gjs", "gjs-console", "lua", "php"].contains(String(plain))
    }

    /// Of a line of `/proc/PID/stat`. The name in it may hold spaces and brackets.
    public static func parse(stat bytes: UnsafeBufferPointer<UInt8>, page: Int64) -> RunningProcess? {
        guard let open = bytes.firstIndex(of: UInt8(ascii: "(")), let close = bytes.lastIndex(of: UInt8(ascii: ")")), close > open else { return nil }
        var at = 0
        guard let pid = number(bytes, &at) else { return nil }
        var out = RunningProcess(pid: Int32(truncatingIfNeeded: pid), parent: 0)
        out.shortName = String(decoding: UnsafeBufferPointer(rebasing: bytes[(open + 1)..<close]), as: UTF8.self)
        at = close + 2
        guard at < bytes.count else { return nil }
        out.state = State(rawValue: Character(UnicodeScalar(bytes[at]))) ?? .sleeping
        at += 1
        // The fields after the state, the parent first.
        var field = 4
        while field <= 24, let value = number(bytes, &at) {
            switch field {
            case 4: out.parent = Int32(truncatingIfNeeded: value)
            case 5: out.group = Int32(truncatingIfNeeded: value)
            case 10: out.minorFaults = value
            case 12: out.majorFaults = value
            case 19: out.nice = Int(value)
            case 14, 15: out.time += UInt64(max(0, value))
            case 20: out.threads = Int(value)
            case 22: out.start = UInt64(max(0, value))
            case 24: out.memory = value * page
            default: break
            }
            field += 1
        }
        return field > 24 ? out : nil
    }
    /// The next number, after any spaces.
    static func number(_ bytes: UnsafeBufferPointer<UInt8>, _ at: inout Int) -> Int64? {
        while at < bytes.count, bytes[at] == 32 || bytes[at] == 10 { at += 1 }
        var out: Int64 = 0, isNegative = false, digits = 0
        if at < bytes.count, bytes[at] == UInt8(ascii: "-") { isNegative = true; at += 1 }
        while at < bytes.count, bytes[at] >= 48, bytes[at] <= 57 { out = out &* 10 &+ Int64(bytes[at] - 48); at += 1; digits += 1 }
        return digits == 0 ? nil : isNegative ? -out : out
    }
    /// The number after a word such as `read_bytes:`.
    static func number(after word: StaticString, in bytes: UnsafeBufferPointer<UInt8>) -> Int64? {
        let count = word.utf8CodeUnitCount
        var line = 0
        while line + count <= bytes.count {
            if memcmp(bytes.baseAddress! + line, word.utf8Start, count) == 0 {
                var at = line + count
                while at < bytes.count, bytes[at] == 9 { at += 1 }
                return number(bytes, &at)
            }
            guard let end = bytes[line...].firstIndex(of: 10) else { return nil }
            line = end + 1
        }
        return nil
    }
}

/// How the whole computer does.
/// Work of one engine of a graphics card, as a program's open card tells it:
/// nanoseconds busy, or cycles busy out of all cycles.
struct GPUEngine: Sendable, Equatable {
    var busy: UInt64, total: UInt64? = nil

    /// The engines of one open card, and who has it open, from a file of
    /// /proc/PID/fdinfo. Nil for any other file.
    static func parse(fdinfo text: String) -> (client: String, engines: [String: GPUEngine])? {
        var client: Substring?, device: Substring = "", engines: [String: GPUEngine] = [:]
        var cycles: [Substring: UInt64] = [:], totals: [Substring: UInt64] = [:], speeds: [Substring: Double] = [:]
        for line in text.split(separator: "\n") {
            guard line.hasPrefix("drm-"), let colon = line.firstIndex(of: ":") else { continue }
            let key = line[line.index(line.startIndex, offsetBy: 4)..<colon]
            let words = line[line.index(after: colon)...].split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard let first = words.first else { continue }
            func name(after prefix: String) -> Substring? { key.hasPrefix(prefix) ? key.dropFirst(prefix.count) : nil }
            if key == "client-id" { client = first }
            else if key == "pdev" { device = first }
            else if let engine = name(after: "engine-"), !engine.hasPrefix("capacity"), let n = UInt64(first) { engines[String(engine)] = GPUEngine(busy: n) }
            else if let engine = name(after: "total-cycles-"), let n = UInt64(first) { totals[engine] = n }
            else if let engine = name(after: "cycles-"), let n = UInt64(first) { cycles[engine] = n }
            else if let engine = name(after: "maxfreq-"), let n = Double(first) {
                let unit = words.dropFirst().first?.lowercased()
                speeds[engine] = n * (unit == "khz" ? 1e3 : unit == "mhz" ? 1e6 : unit == "ghz" ? 1e9 : 1)
            }
        }
        guard let client else { return nil }
        for (engine, n) in cycles where engines[String(engine)] == nil {
            if let total = totals[engine] { engines[String(engine)] = GPUEngine(busy: n, total: total) }
            // Without all cycles, the fastest the engine runs gives at least the time.
            else if let speed = speeds[engine], speed > 0 { engines[String(engine)] = GPUEngine(busy: UInt64(Double(n) / speed * 1e9)) }
        }
        return (device + "/" + client, engines)
    }
}

public struct ComputerLoad: Sendable, Equatable {
    /// Parts of all processors together, from 0 to 1.
    public var user = 0.0, system = 0.0, idle = 1.0
    /// Of each processor.
    public var processors: [Double] = []
    public var memory = Memory()
    /// In bytes each second, and in all since the start.
    public var read = Flow(), written = Flow(), received = Flow(), sent = Flow()
    public var threads = 0
    /// How busy the graphics card is, from 0 to 1. Nil where that is not known.
    public var gpu: Double?

    public struct Flow: Sendable, Equatable { public var rate = 0.0, total: Int64 = 0, count: Int64 = 0, countRate = 0.0; public init() {} }
    public struct Memory: Sendable, Equatable {
        public var total: Int64 = 0, free: Int64 = 0, available: Int64 = 0, cached: Int64 = 0, kernel: Int64 = 0, compressed: Int64 = 0
        public var swapTotal: Int64 = 0, swapUsed: Int64 = 0
        /// How much of the time programs wait for memory, from 0 to 1.
        public var pressure = 0.0
        public var used: Int64 { max(0, total - available) }
        /// What programs have, without what the kernel needs.
        public var apps: Int64 { max(0, total - free - cached - kernel - compressed) }
        public init() {}

        public static func parse(_ text: String) -> Memory {
            var out = Memory(), values: [Substring: Int64] = [:]
            for line in text.split(separator: "\n") {
                let parts = line.split(separator: ":")
                if parts.count == 2, let number = parts[1].split(separator: " ").first.flatMap({ Int64($0) }) { values[parts[0]] = number * 1024 }
            }
            func get(_ name: Substring) -> Int64 { values[name] ?? 0 }
            (out.total, out.free, out.available) = (get("MemTotal"), get("MemFree"), get("MemAvailable"))
            out.cached = max(0, get("Cached") + get("Buffers") + get("SReclaimable") - get("Shmem"))
            out.kernel = get("SUnreclaim") + get("KernelStack") + get("PageTables")
            (out.swapTotal, out.swapUsed) = (get("SwapTotal"), get("SwapTotal") - get("SwapFree"))
            out.compressed = get("Zswap")
            return out
        }
    }
    public init() {}
}

/// Looks at all programs again and again. Not for the main thread, and only
/// for one at a time.
public final class ProcessWatcher: @unchecked Sendable {
    /// What costs more to find out.
    public struct Detail: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let disk = Detail(rawValue: 1), wakeUps = Detail(rawValue: 2)
        /// What graphics cards do for each program.
        public static let gpu = Detail(rawValue: 4)
        /// Swap, virtual memory and the most used, and how often it was interrupted.
        public static let memory = Detail(rawValue: 8)
        /// How many files and connections it has open.
        public static let files = Detail(rawValue: 16)
    }
    public struct Picture: Sendable {
        public var processes: [RunningProcess], load: ComputerLoad
        /// How long ago the one before was. Nil for the first, which has no rates.
        public var span: Double?
    }
    private struct Known { var process: RunningProcess, seen = 0 }

    private let folder: String, cards: String, ticks = Double(sysconf(Int32(_SC_CLK_TCK))), page = Int64(sysconf(Int32(_SC_PAGESIZE)))
    private var known: [Int32: Known] = [:], round = 0, last: Double?
    private var buffer = [UInt8](repeating: 0, count: 65536)
    private var processors: [(busy: UInt64, all: UInt64)] = [], whole: (user: UInt64, system: UInt64, all: UInt64) = (0, 0, 0), before: ComputerLoad?

    /// Of each process, the open files that were graphics cards.
    private var cardFiles: [Int32: [String]] = [:]
    /// Cards that more than one process has open count once in a look.
    private var clientsSeen: Set<String> = []

    public init(_ folder: String = "/proc", cards: String = "/sys/class/drm") { (self.folder, self.cards) = (folder, cards) }

    private static func now() -> Double { var t = timespec(); clock_gettime(CLOCK_MONOTONIC, &t); return Double(t.tv_sec) + Double(t.tv_nsec) / 1e9 }

    /// What is in a file, until the next one is read.
    private func read<T>(_ path: String, _ use: (UnsafeBufferPointer<UInt8>) -> T?) -> T? {
        let file = open(path, O_RDONLY | O_CLOEXEC)
        guard file >= 0 else { return nil }
        defer { close(file) }
        return buffer.withUnsafeMutableBytes { raw -> T? in
            var count = 0
            while count < raw.count {
                let n = Glibc.read(file, raw.baseAddress! + count, raw.count - count)
                guard n > 0 else { break }
                count += n
            }
            return use(UnsafeBufferPointer(start: raw.bindMemory(to: UInt8.self).baseAddress!, count: count))
        }
    }
    private func text(_ path: String) -> String { read(path) { String(decoding: $0, as: UTF8.self) } ?? "" }

    public func look(_ detail: Detail = []) -> Picture {
        let now = Self.now(), span = last.map { max(0.01, now - $0) }
        last = now
        round += 1
        clientsSeen = []
        var out: [RunningProcess] = []
        out.reserveCapacity(known.count + 16)
        var pids: [Int32] = []
        if let stream = opendir(folder) {
            while let entry = readdir(stream) {
                let first = withUnsafeBytes(of: &entry.pointee.d_name) { $0[0] }
                guard first >= 49, first <= 57 else { continue }
                pids.append(withUnsafePointer(to: &entry.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: 12) { atoi($0) } })
            }
            closedir(stream)
        }
        // In order, so that a card shared with a child counts for the parent.
        for pid in pids.sorted() { if let process = look(at: pid, detail, span) { out.append(process) } }
        known = known.filter { $0.value.seen == round }
        cardFiles = cardFiles.filter { known[$0.key] != nil }
        var load = whole(span)
        load.threads = out.reduce(0) { $0 + $1.threads }
        if detail.contains(.gpu) {
            // AMD cards tell how busy they are; for others the programs together.
            let busy = ((try? FileManager.default.contentsOfDirectory(atPath: cards)) ?? []).filter { $0.hasPrefix("card") && !$0.contains("-") }.compactMap { card in
                Double(text("\(cards)/\(card)/device/gpu_busy_percent").trimmingCharacters(in: .whitespacesAndNewlines)).map { $0 / 100 }
            }
            load.gpu = busy.max() ?? (out.contains { $0.gpuTime != nil } ? min(1, out.reduce(0) { $0 + $1.gpu }) : nil)
        }
        before = load
        return Picture(processes: out, load: load, span: span)
    }

    private func look(at pid: Int32, _ detail: Detail, _ span: Double?) -> RunningProcess? {
        let base = "\(folder)/\(pid)"
        guard var process = read(base + "/stat", { RunningProcess.parse(stat: $0, page: page) }) else { return nil }
        let old = known[pid].flatMap { $0.process.start == process.start ? $0.process : nil }
        // Who it is changes only if it becomes another program.
        if let old, old.shortName == process.shortName {
            (process.user, process.words, process.program, process.kind) = (old.user, old.words, old.program, old.kind)
        } else {
            var info = stat()
            if stat(base, &info) == 0 { process.user = info.st_uid }
            if !process.isKernel {
                process.words = read(base + "/cmdline") { bytes in bytes.prefix(8192).split(separator: 0).map { String(decoding: $0, as: UTF8.self) } } ?? []
                process.program = (try? FileManager.default.destinationOfSymbolicLink(atPath: base + "/exe"))?.replacingOccurrences(of: " (deleted)", with: "") ?? ""
                process.kind = header(base + "/exe").flatMap { $0 }
            } else { process.kind = .kernel }
        }
        // Both from one reading: what is in memory, and how much of it is shared with others.
        if let (resident, shared) = read(base + "/statm", { bytes -> (Int64, Int64)? in
            var at = 0
            _ = RunningProcess.number(bytes, &at)
            guard let resident = RunningProcess.number(bytes, &at), let shared = RunningProcess.number(bytes, &at) else { return nil }
            return (resident, shared)
        }) {
            process.shared = min(resident, shared) * page
            process.memory = max(0, resident - shared) * page
        }
        if detail.contains(.disk), !process.isKernel {
            let values = read(base + "/io") { (RunningProcess.number(after: "read_bytes: ", in: $0), RunningProcess.number(after: "write_bytes: ", in: $0)) }
            (process.bytesRead, process.bytesWritten) = values ?? (nil, nil)
        }
        if !detail.isDisjoint(with: [.wakeUps, .memory]), !process.isKernel {
            let wants = detail.contains(.memory)
            _ = read(base + "/status") { bytes -> Bool? in
                if detail.contains(.wakeUps) { process.wakeUps = RunningProcess.number(after: "voluntary_ctxt_switches:", in: bytes) }
                guard wants else { return nil }
                func kilobytes(_ word: StaticString) -> Int64? { RunningProcess.number(after: word, in: bytes).map { $0 * 1024 } }
                (process.swapped, process.virtual, process.peak) = (kilobytes("VmSwap:"), kilobytes("VmSize:"), kilobytes("VmHWM:"))
                process.involuntary = RunningProcess.number(after: "nonvoluntary_ctxt_switches:", in: bytes)
                return nil
            }
        }
        if detail.contains(.files), !process.isKernel { process.openFiles = count(base + "/fd") }
        if detail.contains(.gpu) { process.engines = engines(of: pid, at: base) }
        if let span {
            // One that is new has done all of it since then.
            let time = process.time - min(process.time, old?.time ?? (round > 1 ? 0 : process.time))
            process.load = Double(time) / ticks / span
            func rate(_ now: Int64?, _ then: Int64?) -> Double { now.flatMap { now in then.map { Double(max(0, now - $0)) / span } } ?? 0 }
            process.readRate = rate(process.bytesRead, old?.bytesRead)
            process.writeRate = rate(process.bytesWritten, old?.bytesWritten)
            process.wakeRate = rate(process.wakeUps, old?.wakeUps)
            if !process.engines.isEmpty {
                // The busiest engine, of all that it used since then.
                var busiest = 0.0
                for (name, now) in process.engines {
                    let then = old?.engines[name] ?? (round > 1 && old == nil ? GPUEngine(busy: 0, total: now.total.map { _ in 0 }) : now)
                    let busy = Double(now.busy &- min(now.busy, then.busy))
                    if let total = now.total { let all = Double(total &- min(total, then.total ?? total)); if all > 0 { busiest = max(busiest, busy / all) } }
                    else { busiest = max(busiest, busy / 1e9 / span) }
                }
                process.gpu = min(1, busiest)
            }
        }
        if !process.engines.isEmpty {
            process.gpuTime = (old?.gpuTime ?? 0) + Int64(process.gpu * (span ?? 0) * 1e9)
        }
        known[pid] = Known(process: process, seen: round)
        return process
    }

    /// The first bytes of a program, which say what it was made for. Not
    /// with `read`, which takes the whole file. Nil if it can't be read.
    private func header(_ path: String) -> RunningProcess.Kind?? {
        let file = open(path, O_RDONLY | O_CLOEXEC)
        guard file >= 0 else { return nil }
        defer { close(file) }
        var bytes = [UInt8](repeating: 0, count: 20)
        let n = bytes.withUnsafeMutableBytes { Glibc.read(file, $0.baseAddress, 20) }
        guard n == 20 else { return .some(nil) }
        return .some(bytes.withUnsafeBufferPointer { RunningProcess.kind(header: $0) })
    }
    /// How many entries a folder has, nil if it can't be read.
    private func count(_ path: String) -> Int? {
        guard let stream = opendir(path) else { return nil }
        defer { closedir(stream) }
        var n = 0
        while let entry = readdir(stream) { if withUnsafeBytes(of: &entry.pointee.d_name, { $0[0] }) != 46 { n += 1 } }
        return n
    }

    /// What the graphics cards that a process has open did for it. The open
    /// files are looked for again now and then, and when one is gone.
    private func engines(of pid: Int32, at base: String) -> [String: GPUEngine] {
        var files = cardFiles[pid]
        if files == nil || round % 5 == 1 {
            let all = (try? FileManager.default.contentsOfDirectory(atPath: base + "/fd")) ?? []
            files = all.filter { (try? FileManager.default.destinationOfSymbolicLink(atPath: base + "/fd/" + $0))?.hasPrefix("/dev/dri/") == true }
        }
        var out: [String: GPUEngine] = [:], kept: [String] = []
        for file in files ?? [] {
            guard let (client, engines) = read(base + "/fdinfo/" + file, { GPUEngine.parse(fdinfo: String(decoding: $0, as: UTF8.self)) }) else { continue }
            kept.append(file)
            // The same card opened twice, or shared with a child, counts once.
            guard clientsSeen.insert(client).inserted else { continue }
            for (name, engine) in engines {
                let sum = out[name]
                out[name] = GPUEngine(busy: (sum?.busy ?? 0) &+ engine.busy, total: engine.total.map { max($0, sum?.total ?? 0) })
            }
        }
        cardFiles[pid] = kept.count == files?.count ? kept : nil
        return out
    }

    private func whole(_ span: Double?) -> ComputerLoad {
        var out = ComputerLoad(), number = 0
        for line in text(folder + "/stat").split(separator: "\n") {
            guard line.hasPrefix("cpu") else { break }
            let values = line.split(separator: " ").dropFirst().compactMap { UInt64($0) }
            guard values.count >= 8 else { continue }
            // Guests are counted as user already.
            let all = values.prefix(8).reduce(0, +), idle = values[3] + values[4]
            if line.hasPrefix("cpu ") {
                let user = values[0] + values[1], system = all - idle - user, part = Double(all - min(all, whole.all))
                if span != nil, part > 0 {
                    out.user = Double(user - min(user, whole.user)) / part
                    out.system = Double(system - min(system, whole.system)) / part
                    out.idle = max(0, 1 - out.user - out.system)
                }
                whole = (user, system, all)
            } else {
                if processors.count <= number { processors.append((0, 0)) }
                let old = processors[number], part = Double(all - min(all, old.all))
                out.processors.append(span != nil && part > 0 ? Double(all - idle - min(all - idle, old.busy)) / part : 0)
                processors[number] = (all - idle, all)
                number += 1
            }
        }
        out.memory = .parse(text(folder + "/meminfo"))
        if let part = text(folder + "/pressure/memory").split(separator: " ").first(where: { $0.hasPrefix("avg10=") }) { out.memory.pressure = (Double(part.dropFirst(6)) ?? 0) / 100 }
        for line in text(folder + "/diskstats").split(separator: "\n") {
            let f = line.split(separator: " ")
            guard f.count >= 10, Self.isWholeDisk(f[2]) else { continue }
            out.read.count += Int64(f[3]) ?? 0; out.read.total += (Int64(f[5]) ?? 0) * 512
            out.written.count += Int64(f[7]) ?? 0; out.written.total += (Int64(f[9]) ?? 0) * 512
        }
        for line in text(folder + "/net/dev").split(separator: "\n").dropFirst(2) {
            let parts = line.split(separator: ":"), f = parts.last?.split(separator: " ") ?? []
            let name = parts.first?.trimmingCharacters(in: .whitespaces) ?? ""
            // What goes through a bridge or a tunnel also goes through a real one.
            guard f.count >= 10, name != "lo", !["veth", "br-", "docker", "virbr", "tun", "tap", "wg"].contains(where: name.hasPrefix) else { continue }
            out.received.total += Int64(f[0]) ?? 0; out.received.count += Int64(f[1]) ?? 0
            out.sent.total += Int64(f[8]) ?? 0; out.sent.count += Int64(f[9]) ?? 0
        }
        if let span, let before {
            func rate(_ now: inout ComputerLoad.Flow, _ then: ComputerLoad.Flow) {
                now.rate = Double(max(0, now.total - then.total)) / span
                now.countRate = Double(max(0, now.count - then.count)) / span
            }
            rate(&out.read, before.read); rate(&out.written, before.written); rate(&out.received, before.received); rate(&out.sent, before.sent)
        }
        return out
    }

    /// Not a part of a disk, and nothing that only leads to one.
    static func isWholeDisk(_ name: Substring) -> Bool {
        if name.hasPrefix("nvme") || name.hasPrefix("mmcblk") { return !name.contains("p") && !name.contains("boot") }
        guard ["sd", "vd", "hd", "xvd"].contains(where: name.hasPrefix) else { return false }
        return name.last?.isNumber == false
    }
}

/// Programs that belong to one app, such as a browser and those that show its pages.
public enum ProcessGroups {
    /// Puts each with the closest one above it that `isApp` knows. Not for the
    /// kernel, and not for what belongs to no app.
    public static func gather(_ processes: [RunningProcess], isApp: (RunningProcess) -> Bool) -> [Int32: [RunningProcess]] {
        let all = Dictionary(processes.map { ($0.pid, $0) }) { a, _ in a }
        var heads: [Int32: Int32?] = [:], out: [Int32: [RunningProcess]] = [:]
        func head(_ process: RunningProcess, _ depth: Int) -> Int32? {
            if let found = heads[process.pid] { return found }
            let found: Int32? = isApp(process) ? process.pid : depth > 60 ? nil : all[process.parent].flatMap { $0.pid == process.pid ? nil : head($0, depth + 1) }
            heads[process.pid] = .some(found)
            return found
        }
        for process in processes { if let head = head(process, 0) { out[head, default: []].append(process) } }
        return out
    }
}

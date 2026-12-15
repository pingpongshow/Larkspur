import Foundation
import LarkspurLanguage

/// What a newer system consists of. The list is signed; everything else is checked against it.
public struct UpdateList: Codable, Equatable, Sendable {
    public struct File: Codable, Equatable, Sendable {
        public enum Role: String, Codable, Sendable { case usr, sums, linux, initrd }
        public var role: Role, name: String, size: Int64, sha256: String
    }
    public var format = 1, arch: String, version: String, date: String
    /// What is new, for people.
    public var notes: String
    /// The root of all checksums of the system.
    public var hash: String
    /// For the line that the kernel is started with; nil for the usual one.
    public var options: String?
    public var files: [File]
    public var size: Int64 { files.reduce(0) { $0 + $1.size } }

    /// Nothing in here may lead out of its folder, or say something else to a shell or the start menu.
    public var trouble: String? {
        func plain(_ s: String, _ more: String) -> Bool { !s.isEmpty && s.utf8.count < 200 && !s.hasPrefix(".") && !s.hasPrefix("-") && s.unicodeScalars.allSatisfy { $0.isASCII && ($0.properties.isAlphabetic || ("0"..."9").contains($0) || more.unicodeScalars.contains($0)) } }
        func hex(_ s: String) -> Bool { s.utf8.count == 64 && s.allSatisfy { "0123456789abcdef".contains($0) } }
        guard format == 1 else { return tr("This update needs a newer Larkspur first.") }
        guard plain(version, "."), hex(hash), files.count < 12, files.allSatisfy({ plain($0.name, ".-_") && hex($0.sha256) && $0.size > 0 && $0.size < 16 << 30 }), options?.allSatisfy({ !$0.isNewline && $0.isASCII }) ?? true,
              files.filter({ $0.role == .usr }).count == 1, files.filter({ $0.role == .sums }).count == 1, files.filter({ $0.role == .linux }).count == 1, files.contains(where: { $0.role == .initrd }) else { return tr("The update is not complete.") }
        return nil
    }
    /// 0.1.202612140159 is newer than 0.1.202612130000.
    public static func isNewer(_ a: String, than b: String) -> Bool {
        let a = a.split(separator: ".").map { Int($0) ?? 0 }, b = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(a.count, b.count) { let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0; if x != y { return x > y } }
        return false
    }
}

/// Where updates come from, and what happens by itself.
public struct UpdateSettings: Codable, Equatable, Sendable {
    /// A folder on the net with the lists. Empty if this Larkspur was built without one.
    public var address = "", checks = true, installs = false
    public init() {}
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        address = (try? c.decode(String.self, forKey: .address)) ?? ""
        checks = (try? c.decode(Bool.self, forKey: .checks)) ?? true
        installs = (try? c.decode(Bool.self, forKey: .installs)) ?? false
    }
    static let theirs = "/usr/lib/larkspur/updates.json", own = "/etc/larkspur/updates.json"
    public static var now: UpdateSettings { for path in [own, theirs] { if let d = FileManager.default.contents(atPath: path), let s = try? JSONDecoder().decode(Self.self, from: d) { return s } }; return UpdateSettings() }
    /// Only over a line that nobody can change or watch, or from a disk.
    public var isSafe: Bool { address.isEmpty || address.hasPrefix("https://") || address.hasPrefix("file:///") }
}

/// How it stands with updates. Everybody can read it.
public struct UpdateState: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// Nothing newer is known, or a newer one is there, is being fetched, or waits for the next start.
        case current, available, working, ready
    }
    public var kind = Kind.current, version = "", notes = "", size: Int64 = 0, part = 0.0
    /// When somebody looked last, in seconds since 1970.
    public var checked = 0.0
    /// What went wrong the last time, in words.
    public var problem = ""
    /// A version that did not start, so the one before came back.
    public var returned = ""
    /// The version in the other place, which can be started instead.
    public var other = ""
    public init() {}
    public static let path = "/var/lib/larkspur/update.json", working = "/run/larkspur/update.json"
    public static func read(_ path: String = path) -> UpdateState? { FileManager.default.contents(atPath: path).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } }
    public static var now: UpdateState { read(working) ?? read() ?? UpdateState() }
}

/// What Settings asks for, with the rights of an administrator.
public enum UpdateRequest: Codable, Equatable, Sendable { case install(folder: String?), settings(UpdateSettings), goBack, recover }

/// Puts a newer system into the place that is not in use, and looks after the start of it.
public final class Updater {
    private let fm = FileManager.default, folder = "/run/larkspur/updating", key = "/usr/lib/larkspur/update-key.pem"
    private let start = "/run/larkspur/start"
    private let tell: (Double) -> Void
    private var isMounted = false
    public init(_ tell: @escaping (Double) -> Void = { _ in }) { self.tell = tell }

    /// What runs. The start entry that was chosen says it best, as updates put it there.
    public static var version: String {
        if let chosen = content("/sys/firmware/efi/efivars/LoaderEntrySelected-4a67b082-0a4c-41cf-b6c7-440b29bb8c4f").flatMap(version(ofEntry:)) { return chosen }
        let text = (try? String(contentsOfFile: "/usr/lib/os-release", encoding: .utf8)) ?? ""
        return text.split(separator: "\n").first { $0.hasPrefix("IMAGE_VERSION=") }.map { $0.dropFirst("IMAGE_VERSION=".count).trimmingCharacters(in: CharacterSet(charactersIn: "\"'")) } ?? ""
    }
    private static func content(_ path: String) -> Data? { FileManager.default.contents(atPath: path) }
    /// Out of a variable of the firmware: four bytes about it, and then the name of the entry in UTF-16.
    static func version(ofEntry data: Data) -> String? {
        let units = [UInt8](data.dropFirst(4)), text = String(decoding: stride(from: 0, to: units.count - units.count % 2, by: 2).map { UInt16(units[$0]) | UInt16(units[$0 + 1]) << 8 }.prefix { $0 != 0 }, as: UTF16.self)
        guard text.hasPrefix("larkspur_"), text.hasSuffix(".conf") else { return nil }
        let version = text.dropFirst(9).dropLast(5).prefix { $0 != "+" }
        return version.isEmpty || version.contains(where: { !$0.isASCII || !($0.isNumber || $0.isLetter || $0 == ".") }) ? nil : String(version)
    }
    /// Not from a stick, and not a Larkspur that is only a package on another system.
    public static var isPossible: Bool {
        let words = ((try? String(contentsOfFile: "/proc/cmdline", encoding: .utf8)) ?? "").split(whereSeparator: \.isWhitespace)
        return !version.isEmpty && !words.contains("larkspur.live") && words.contains { $0.hasPrefix("usrhash=") }
    }
    static var arch: String {
        #if arch(arm64)
        "arm64"
        #else
        "x86-64"
        #endif
    }

    // MARK: Looking

    private func address(_ base: String, _ name: String) -> String { (base.hasPrefix("/") ? "file://" + (base.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? base) : base) + (base.hasSuffix("/") ? "" : "/") + name }
    /// Only for tests, by somebody who is the administrator already.
    private static let allowsHTTP = getuid() == 0 && ProcessInfo.processInfo.environment["LARKSPUR_UPDATE_HTTP"] == "1" && ProcessInfo.processInfo.environment["PKEXEC_UID"] == nil
    private static let curl = ["curl", "--silent", "--show-error", "--fail", "--location", "--max-redirs", "5", "--proto", allowsHTTP ? "=https,file,http" : "=https,file", "--proto-redir", "=https", "--connect-timeout", "20", "--user-agent", "Larkspur"]
    /// The list of the newest version there, if it is genuine. `base` is a folder: an address, or a path.
    public func look(_ base: String) throws -> UpdateList {
        guard !base.isEmpty else { throw Trouble(tr("This Larkspur was built without an address for updates.")) }
        try fm.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let list = folder + "/list", signature = folder + "/signature", name = "larkspur-\(Self.arch).json"
        for (file, from, most) in [(list, name, "1000000"), (signature, name + ".sig", "1000")] {
            try? fm.removeItem(atPath: file)
            do { try Tool.run(Self.curl + ["--max-time", "60", "--max-filesize", most, "--output", file, address(base, from)]) } catch { throw Trouble(base.hasPrefix("http") ? tr("The server for updates can’t be reached.") : tr("There is no update for this kind of computer.")) }
        }
        // Who signed it decides, not where it came from.
        do { try Tool.run(["openssl", "pkeyutl", "-verify", "-pubin", "-inkey", key, "-rawin", "-in", list, "-sigfile", signature]) } catch { throw Trouble(tr("The update is not signed by Larkspur, so it was not used.")) }
        guard let d = fm.contents(atPath: list), let out = try? JSONDecoder().decode(UpdateList.self, from: d) else { throw Trouble(tr("The update can’t be read.")) }
        if let trouble = out.trouble { throw Trouble(trouble) }
        guard out.arch == Self.arch else { throw Trouble(tr("The update is for another kind of computer.")) }
        return out
    }

    // MARK: Installing

    struct Slots { var disk: String, system: Disk.Part, sums: Disk.Part, now: Disk.Part, start: Disk.Part }
    /// The place that is not in use.
    func slots() throws -> Slots {
        let said = String(decoding: try Tool.run(["veritysetup", "status", "usr"]), as: UTF8.self)
        func device(_ name: String) -> String? { said.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.first { $0.hasPrefix(name + ":") }.map { $0.dropFirst(name.count + 1).trimmingCharacters(in: .whitespaces) } }
        guard let data = device("data device"), let sums = device("hash device") else { throw Trouble(tr("It is not clear where the running system lies.")) }
        for disk in try Disk.all() {
            guard let now = disk.parts.first(where: { $0.path == data }), let nowSums = disk.parts.first(where: { $0.path == sums }) else { continue }
            let free = disk.parts.filter { $0.type == now.type && $0.path != data && $0.isOfLarkspur }, freeSums = disk.parts.filter { $0.type == nowSums.type && $0.path != sums && $0.isOfLarkspur }
            guard free.count == 1, freeSums.count == 1, let start = disk.parts.first(where: { $0.name == "larkspur-start" }) else { throw Trouble(tr("This disk has no second place for a system.")) }
            guard free[0].mounts.isEmpty, freeSums[0].mounts.isEmpty else { throw Trouble(tr("The second place for a system is in use.")) }
            return Slots(disk: disk.path, system: free[0], sums: freeSums[0], now: now, start: start)
        }
        throw Trouble(tr("The disk of the running system was not found."))
    }
    private func openStart(_ part: Disk.Part) throws {
        guard !isMounted else { return }
        try fm.createDirectory(atPath: start, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try Tool.run(["mount", "-o", "umask=0077", part.path, start])
        isMounted = true
    }
    public func close() {
        if isMounted { _ = try? Tool.run(["sync", "--file-system", start]); _ = try? Tool.run(["umount", start]); isMounted = false }
        try? fm.removeItem(atPath: folder)
    }
    deinit { close() }

    private func set(_ part: Disk.Part, _ disk: String, name: String, id: String) throws {
        let digits = String(part.path.reversed().prefix { $0.isNumber }.reversed())
        guard !digits.isEmpty else { throw Trouble(tr("A partition has no number.")) }
        try Tool.run(["sfdisk", "--no-reread", "--no-tell-kernel", "--part-label", disk, digits, name])
        try Tool.run(["sfdisk", "--no-reread", "--no-tell-kernel", "--part-uuid", disk, digits, id])
        // Others on the disk are in use, so the kernel is told of this one only.
        _ = try? Tool.run(["partx", "--update", "--nr", digits, disk])
    }
    /// The start looks for the two halves of the checksum's root.
    static func ids(_ hash: String) -> (system: String, sums: String) {
        func id(_ s: Substring) -> String { let c = Array(s); return [0..<8, 8..<12, 12..<16, 16..<20, 20..<32].map { String(c[$0]) }.joined(separator: "-") }
        return (id(hash.prefix(32)), id(hash.suffix(32)))
    }

    public func install(_ list: UpdateList, from base: String) throws {
        guard UpdateList.isNewer(list.version, than: Self.version) else { throw Trouble(tr("Larkspur \(Self.version) is newer than this update.")) }
        let slots = try slots(), files = Dictionary(grouping: list.files, by: \.role), usr = files[.usr]![0], sums = files[.sums]![0]
        guard usr.size <= slots.system.size, sums.size <= slots.sums.size else { throw Trouble(tr("The update is larger than its place on the disk.")) }
        try openStart(slots.start)
        // What was there before is gone first, so that nobody starts half of something.
        let old = Set(entries().map(\.version)).subtracting([Self.version]), usual = start + "/loader/entries"
        for e in entries() where old.contains(e.version) { try fm.removeItem(atPath: usual + "/" + e.file) }
        for name in (try? fm.contentsOfDirectory(atPath: start + "/larkspur")) ?? [] where name != Self.version && name != "settings.initrd" { try? fm.removeItem(atPath: start + "/larkspur/" + name) }
        try Tool.run(["sync", "--file-system", start])
        func random() -> String { UUID().uuidString.lowercased() }
        try set(slots.system, slots.disk, name: "_empty", id: random())
        try set(slots.sums, slots.disk, name: "_empty", id: random())

        // The small ones first: without them the large ones are of no use.
        let kernels = "\(start)/larkspur/\(list.version)", total = Double(list.size)
        var done = 0.0
        try fm.createDirectory(atPath: kernels, withIntermediateDirectories: true)
        for (f, name) in [(files[.linux]![0], "vmlinuz")] + files[.initrd]!.enumerated().map({ ($1, "initrd-\($0)") }) {
            try fetch(address(base, f.name), to: kernels + "/" + name, size: f.size) { [tell] in tell((done + Double($0)) / total * 0.9) }
            try Tool.run(["sync", "--file-system", start])
            guard String(decoding: try Tool.run(["sha256sum", kernels + "/" + name]), as: UTF8.self).hasPrefix(f.sha256) else { throw Trouble(tr("The update was damaged on its way.")) }
            done += Double(f.size)
        }
        for (f, part) in [(sums, slots.sums), (usr, slots.system)] {
            try fetch(address(base, f.name), to: part.path, size: f.size) { [tell] in tell((done + Double($0)) / total * 0.9) }
            done += Double(f.size)
            try Tool.run(["blockdev", "--flushbufs", part.path])
        }
        tell(0.91)
        // Read back from the disk, every block against the signed root.
        do { try Tool.run(["veritysetup", "verify", slots.system.path, slots.sums.path, list.hash]) } catch { throw Trouble(tr("The update did not arrive on the disk as it should.")) }
        tell(0.98)
        let ids = Self.ids(list.hash), name = "larkspur_" + list.version
        guard name.utf16.count <= 36 else { throw Trouble(tr("The update has too long a name.")) }
        try set(slots.system, slots.disk, name: name, id: ids.system)
        try set(slots.sums, slots.disk, name: name, id: ids.sums)
        let entry = Work.Entry(linux: "", initrds: files[.initrd]!.map(\.name))
        // It has three tries. Then the start menu goes back to the one that worked.
        try Work.entryText(entry, hash: list.hash, version: list.version, options: list.options).write(toFile: "\(usual)/\(name)+3.conf.new", atomically: false, encoding: .utf8)
        try Tool.run(["sync", "--file-system", start])
        try fm.moveItem(atPath: "\(usual)/\(name)+3.conf.new", toPath: "\(usual)/\(name)+3.conf")
        try Tool.run(["sync", "--file-system", start])
        // An older one may have been chosen by hand before.
        _ = try? Tool.run(["bootctl", "set-default", ""])
        tell(1)
    }
    /// Goes on where it was if the line breaks.
    private func fetch(_ address: String, to path: String, size: Int64, _ tell: @escaping (Int64) -> Void) throws {
        if !path.hasPrefix("/dev/") { _ = fm.createFile(atPath: path, contents: nil, attributes: [.posixPermissions: 0o600]) }
        guard let out = FileHandle(forWritingAtPath: path) else { throw Trouble(tr("The disk can’t be written to.")) }
        defer { try? out.close() }
        var at: Int64 = 0, misses = 0, shown = Date.distantPast
        while at < size {
            let before = at, process = Process(), pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = Self.curl + ["--speed-limit", "200", "--speed-time", "60", "--range", "\(at)-\(size - 1)", address]
            process.environment = ["PATH": "/usr/bin:/bin", "LC_ALL": "C.UTF-8"]
            (process.standardOutput, process.standardError, process.standardInput) = (pipe, FileHandle.nullDevice, FileHandle.nullDevice)
            try process.run()
            while let d = try pipe.fileHandleForReading.read(upToCount: 1 << 20), !d.isEmpty {
                // More than was said is not taken, whatever the server sends.
                let some = d.prefix(Int(min(Int64(d.count), size - at)))
                do { try out.write(contentsOf: some) } catch { process.terminate(); throw Trouble(tr("The disk can’t be written to.")) }
                at += Int64(some.count)
                if shown.timeIntervalSinceNow < -0.4 { shown = Date(); tell(at) }
                if some.count < d.count { process.terminate(); break }
            }
            process.waitUntilExit()
            if at == before { misses += 1 } else { misses = 0 }
            if at < size { if misses > 5 { throw Trouble(tr("The connection to the server broke off.")) }; sleep(UInt32(2 * misses + 1)) }
        }
        fsync(out.fileDescriptor)
        tell(at)
    }

    // MARK: Starting

    /// `larkspur_0.1.5+2-1.conf`: two tries left, and one used.
    struct Entry: Equatable { var file: String, version: String, left: Int?, used: Int }
    static func entry(_ file: String) -> Entry? {
        guard file.hasPrefix("larkspur_"), file.hasSuffix(".conf") else { return nil }
        let parts = file.dropFirst("larkspur_".count).dropLast(".conf".count).split(separator: "+", maxSplits: 1)
        guard let version = parts.first, !version.isEmpty else { return nil }
        guard parts.count == 2 else { return Entry(file: file, version: String(version), left: nil, used: 0) }
        let tries = parts[1].split(separator: "-").map { Int($0) }
        guard let left = tries.first ?? nil else { return nil }
        return Entry(file: file, version: String(version), left: left, used: tries.count > 1 ? tries[1] ?? 0 : 0)
    }
    func entries() -> [Entry] { ((try? fm.contentsOfDirectory(atPath: start + "/loader/entries")) ?? []).sorted().compactMap(Self.entry) }

    public struct Started: Equatable { public var isFirst = false, returned = "", other = "", waiting = "" }
    /// Looks at what was started. With `isGood`, this version needs no more tries.
    public func started(isGood: Bool) throws -> Started {
        try openStart(try slots().start)
        var out = Started()
        let all = entries(), now = Self.version
        if let e = all.first(where: { $0.version == now && $0.left != nil }) {
            out.isFirst = true
            if isGood { try fm.moveItem(atPath: "\(start)/loader/entries/\(e.file)", toPath: "\(start)/loader/entries/larkspur_\(now).conf") }
        }
        // Recovery is always the version that is known to work.
        if isGood || !out.isFirst { try keepRecovery() }
        for e in all where e.version != now {
            if e.left == 0 { out.returned = e.version } else if e.left == nil { out.other = e.version } else { out.waiting = e.version }
        }
        return out
    }
    private func keepRecovery() throws {
        let line = (try? String(contentsOfFile: "/proc/cmdline", encoding: .utf8)) ?? "", now = Self.version, file = "\(start)/loader/entries/\(Work.recoveryFile)"
        guard let hash = Work.option("usrhash", in: line) else { return }
        let count = ((try? fm.contentsOfDirectory(atPath: "\(start)/larkspur/\(now)")) ?? []).filter { $0.hasPrefix("initrd-") }.count
        guard count > 0 else { return }
        let text = Work.recoveryText(.init(linux: "", initrds: Array(repeating: "", count: count)), hash: hash, version: now)
        guard fm.contents(atPath: file) != Data(text.utf8) else { return }
        try text.write(toFile: file + ".new", atomically: false, encoding: .utf8)
        guard rename(file + ".new", file) == 0 else { throw Trouble(tr("The start partition can’t be written to.")) }
    }
    /// Only the next start is recovery.
    public func recover() throws {
        try openStart(try slots().start)
        guard fm.fileExists(atPath: "\(start)/loader/entries/\(Work.recoveryFile)") else { throw Trouble(tr("This computer has no recovery system yet.")) }
        try Tool.run(["bootctl", "set-oneshot", Work.recoveryFile])
    }
    /// The next start takes the other version, and those after it too.
    public func goBack() throws -> String {
        let s = try started(isGood: false)
        guard !s.other.isEmpty else { throw Trouble(tr("There is no other version on this disk.")) }
        try Tool.run(["bootctl", "set-default", "larkspur_\(s.other).conf"])
        return s.other
    }
}

import Foundation
import LarkspurLanguage
import InstallWork

/// Takes snapshots, throws old ones away, and brings them to a backup disk. With the administrator's rights.
public final class Keeper {
    private let fm = FileManager.default
    /// Tests have folders of their own.
    public struct Places { public var home = "/home", here = SnapshotPlace.here, disk = SnapshotPlace.disk, state = SnapshotPlace.state, settings = SnapshotPlace.settings, key = "/etc/larkspur/backup.key"; public init() {} }
    private let at: Places
    private static let volume = "larkspur-backup"
    private var backup: String { at.disk + "/home" }
    public init(_ places: Places = Places()) { at = places }

    private func write(_ data: Data, _ path: String, _ rights: Int) throws {
        try fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        unlink(path + ".new")
        guard fm.createFile(atPath: path + ".new", contents: data, attributes: [.posixPermissions: rights]), rename(path + ".new", path) == 0 else { throw Trouble(tr("The settings can’t be written.")) }
    }
    private func note(_ change: (inout SnapshotState) -> Void) { var s = SnapshotState.read(at.state); change(&s); if let d = try? JSONEncoder().encode(s) { try? write(d, at.state, 0o644) } }
    private var settings: SnapshotSettings { SnapshotSettings.read(at.settings) }
    private func keep(_ change: (inout SnapshotSettings) throws -> Void) throws { var s = settings; try change(&s); try write(try JSONEncoder().encode(s), at.settings, 0o644) }

    // MARK: Every hour

    private var isPossible: Bool { (try? Tool.run(["btrfs", "subvolume", "show", at.home])) != nil }
    /// Two at once would get in each other's way.
    private func alone<T>(_ work: () throws -> T) throws -> T {
        try fm.createDirectory(atPath: "/run/larkspur", withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        let file = open("/run/larkspur/snapshots.lock", O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard file >= 0 else { throw Trouble(tr("Snapshots are busy.")) }
        defer { close(file) }
        flock(file, LOCK_EX)
        return try work()
    }
    /// `isAsked`: somebody wants one now, also if the hourly ones are off.
    public func run(isAsked: Bool = false) throws {
        guard isAsked || settings.isOn else { return }
        guard isPossible else { throw Trouble(tr("The home folders are not on a disk that can take snapshots.")) }
        try alone {
            note { $0.isWorking = true }
            do {
                try take()
                tidy()
                if settings.disk != nil, try openDisk() { try backUp() }
                note { ($0.isWorking, $0.problem) = (false, "") }
            } catch {
                note { ($0.isWorking, $0.problem) = (false, (error as? Trouble)?.message ?? error.localizedDescription) }
                throw error
            }
        }
    }
    private func take() throws {
        try fm.createDirectory(atPath: at.here, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        let new = Snapshot(at: Date())
        guard !fm.fileExists(atPath: at.here + "/" + new.name) else { return }
        // The full disk is the last moment to make it fuller.
        while Self.free(at.here) < 0.05, let last = Snapshot.all(in: at.here).last { try delete(at.here + "/" + last.name) }
        do { try Tool.run(["btrfs", "subvolume", "snapshot", "-r", at.home, at.here + "/" + new.name]) } catch { throw Trouble(tr("The snapshot could not be taken. The disk may be full.")) }
        note { $0.taken = new.date.timeIntervalSince1970 }
    }
    private func delete(_ path: String) throws { try Tool.run(["btrfs", "subvolume", "delete", path]) }
    private static func free(_ folder: String) -> Double {
        var info = statvfs()
        guard statvfs(folder, &info) == 0, info.f_blocks > 0 else { return 1 }
        return Double(info.f_bavail) / Double(info.f_blocks)
    }
    private func tidy() {
        let both = Snapshot.all(in: backup).map(\.name), all = Snapshot.all(in: at.here)
        // The next backup only brings what changed since this one.
        let last = all.first { both.contains($0.name) }
        for s in Snapshot.old(all, now: Date(), weeks: 8) where s != last { try? delete(at.here + "/" + s.name) }
        var rest = Array(Snapshot.all(in: at.here).dropFirst())
        while Self.free(at.here) < 0.1, let s = rest.popLast() { if s != last { try? delete(at.here + "/" + s.name) } }
    }

    // MARK: The backup disk

    /// False if it is not plugged in.
    @discardableResult public func openDisk() throws -> Bool {
        if isMounted { return true }
        guard let disk = settings.disk else { throw Trouble(tr("There is no backup disk yet.")) }
        guard var path = try part(disk.id) else { return false }
        if disk.isEncrypted {
            if !fm.fileExists(atPath: "/dev/mapper/" + Self.volume) {
                do { try Tool.run(["cryptsetup", "open", "--key-file=\(at.key)", path, Self.volume]) } catch { throw Trouble(tr("The key of the backup disk does not fit any more. Choose the disk again.")) }
            }
            path = "/dev/mapper/" + Self.volume
        }
        try mountDisk(path)
        return true
    }
    private var isMounted: Bool { (try? Tool.run(["mountpoint", "--quiet", at.disk])) != nil }
    private func mountDisk(_ path: String) throws {
        try fm.createDirectory(atPath: at.disk, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        try Tool.run(["mount", "-t", "btrfs", "-o", "noatime,nosuid,nodev,noexec,compress=zstd:3", path, at.disk])
        try fm.createDirectory(atPath: backup, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
    }
    private func part(_ id: String) throws -> String? {
        // By the number that mkfs or cryptsetup gave it, and only where our name is on it.
        let path = "/dev/disk/by-uuid/" + id
        guard !id.isEmpty, !id.contains("/"), fm.fileExists(atPath: path) else { return nil }
        return URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }
    public func closeDisk() throws { try alone { try shut() } }
    private func shut() throws {
        if isMounted { do { try Tool.run(["umount", at.disk]) } catch { throw Trouble(tr("The backup disk is still in use.")) } }
        if fm.fileExists(atPath: "/dev/mapper/" + Self.volume) { _ = try? Tool.run(["cryptsetup", "close", Self.volume]) }
    }
    private func backUp() throws {
        guard let new = Snapshot.all(in: at.here).first else { return }
        // What broke off in the middle has no time that is finished, and is of no use.
        for s in Snapshot.all(in: backup) where !isWhole(backup + "/" + s.name) { try? delete(backup + "/" + s.name) }
        var there = Snapshot.all(in: backup)
        guard !there.contains(where: { $0.name == new.name }) else { return }
        let mine = Set(Snapshot.all(in: at.here).map(\.name)), parent = there.first { mine.contains($0.name) }
        for s in Snapshot.old(there, now: Date(), weeks: nil) where s != parent { try? delete(backup + "/" + s.name) }
        there = Snapshot.all(in: backup)
        var rest = there.filter { $0 != parent }
        while Self.free(at.disk) < 0.1, let s = rest.popLast() { try? delete(backup + "/" + s.name); _ = try? Tool.run(["btrfs", "subvolume", "sync", at.disk]) }
        do { try send(at.here + "/" + new.name, since: parent.map { at.here + "/" + $0.name }) } catch {
            try? delete(backup + "/" + new.name)
            throw Trouble(Self.free(at.disk) < 0.05 ? tr("The backup disk is full.") : tr("The backup could not be finished. The disk may have been unplugged."))
        }
        _ = try? Tool.run(["btrfs", "filesystem", "sync", at.disk])
        note { $0.backedUp = Date().timeIntervalSince1970 }
    }
    private func isWhole(_ path: String) -> Bool {
        guard let said = try? Tool.run(["btrfs", "subvolume", "show", path]) else { return false }
        return String(decoding: said, as: UTF8.self).split(separator: "\n").contains { $0.contains("Received UUID:") && !$0.hasSuffix("-") }
    }
    private func send(_ path: String, since parent: String?) throws {
        let from = Process(), to = Process(), pipe = Pipe()
        for (p, words) in [(from, ["btrfs", "send", "--quiet"] + (parent.map { ["-p", $0] } ?? []) + [path]), (to, ["btrfs", "receive", "--quiet", backup])] {
            (p.executableURL, p.arguments, p.environment) = (URL(fileURLWithPath: "/usr/bin/env"), words, ["PATH": "/usr/sbin:/usr/bin:/sbin:/bin", "LC_ALL": "C.UTF-8"])
            p.standardError = FileHandle.standardError
        }
        (from.standardInput, from.standardOutput, to.standardInput, to.standardOutput) = (FileHandle.nullDevice, pipe, pipe, FileHandle.nullDevice)
        try to.run()
        do { try from.run() } catch { to.terminate(); throw error }
        try? pipe.fileHandleForReading.close()
        try? pipe.fileHandleForWriting.close()
        from.waitUntilExit()
        to.waitUntilExit()
        guard from.terminationStatus == 0, to.terminationStatus == 0 else { throw Trouble(tr("The backup broke off.")) }
    }

    // MARK: What people want

    public func answer(_ request: SnapshotRequest) throws {
        switch request {
        case .take: try run(isAsked: true)
        case .openDisk: guard try alone({ try openDisk() }) else { throw Trouble(tr("The backup disk is not plugged in.")) }
        case .closeDisk: try closeDisk()
        case .turn(let on): try keep { $0.isOn = on }
        case .delete(let name):
            guard let s = Snapshot(name) else { throw Trouble(tr("There is no such snapshot.")) }
            try alone {
                var found = false
                for folder in [at.here, backup] where fm.fileExists(atPath: folder + "/" + s.name) { try delete(folder + "/" + s.name); found = true }
                if !found { throw Trouble(tr("There is no such snapshot.")) }
            }
        case .forgetDisk: try alone { try? shut(); unlink(at.key); try keep { $0.disk = nil }; note { ($0.backedUp, $0.problem) = (0, "") } }
        case .useDisk(let path, let fingerprint, let password): try alone { try useDisk(path, fingerprint, password) }
        case .adoptDisk(let path, let password): try alone { try adopt(path, password) }
        }
    }
    /// Everything on it is erased.
    private func useDisk(_ path: String, _ fingerprint: String, _ password: String?) throws {
        guard let disk = try Disk.all().first(where: { $0.path == path }), disk.fingerprint == fingerprint else { throw Trouble(tr("The disk is not the one that was chosen, or it has changed meanwhile.")) }
        guard !disk.isOurs, !disk.isReadOnly, disk.parts.allSatisfy({ $0.mounts.allSatisfy { $0.hasPrefix("/media/") || $0.hasPrefix("/run/media/") || $0 == at.disk } }) else { throw Trouble(tr("This disk is in use, or it can’t be changed.")) }
        guard disk.size > 8_000_000_000 else { throw Trouble(tr("This disk is too small for backups.")) }
        try shut()
        for part in disk.parts { for place in part.mounts where place != at.disk { try Tool.run(["umount", place]) } }
        try Tool.run(["wipefs", "--all", "--quiet", path])
        try Tool.run(["sfdisk", "--quiet", "--wipe=always", "--wipe-partitions=always", path], secret: Data("label: gpt\ntype=linux, name=\"\(SnapshotPlace.partition)\"\n".utf8))
        try Tool.run(["udevadm", "settle", "--timeout=20"])
        guard var part = try Disk.all().first(where: { $0.path == path })?.parts.first?.path else { throw Trouble(tr("The disk could not be prepared.")) }
        let outer = part
        if let password {
            try write(Data(password.utf8), at.key, 0o600)
            try Tool.run(["cryptsetup", "luksFormat", "--type=luks2", "--batch-mode", "--key-file=\(at.key)", part])
            try Tool.run(["cryptsetup", "open", "--key-file=\(at.key)", part, Self.volume])
            part = "/dev/mapper/" + Self.volume
        } else { unlink(at.key) }
        try Tool.run(["mkfs.btrfs", "--quiet", "--force", "--label", "Larkspur Backup", part])
        try Tool.run(["udevadm", "settle", "--timeout=20"])
        try mountDisk(part)
        try keep { $0.disk = .init(id: try id(of: outer), title: disk.title, isEncrypted: password != nil) }
        note { ($0.backedUp, $0.problem) = (0, "") }
    }
    private func id(of part: String) throws -> String { String(decoding: try Tool.run(["blkid", "--probe", "--match-tag=UUID", "--output=value", part]), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
    /// One that has backups already, perhaps of another computer. Nothing on it is erased.
    private func adopt(_ path: String, _ password: String?) throws {
        guard let disk = try Disk.all().first(where: { $0.path == path }), let part = disk.parts.first(where: { $0.name == SnapshotPlace.partition }) else { throw Trouble(tr("This is not a backup disk of Larkspur.")) }
        let isEncrypted = part.fileSystem == "crypto_LUKS"
        try shut()
        if isEncrypted {
            guard let password, !password.isEmpty else { throw Trouble(tr("This disk needs its password.")) }
            try write(Data(password.utf8), at.key + ".try", 0o600)
            defer { unlink(at.key + ".try") }
            do { try Tool.run(["cryptsetup", "open", "--key-file=\(at.key).try", part.path, Self.volume]) } catch { throw Trouble(tr("That is not the password of this disk.")) }
            try write(Data(password.utf8), at.key, 0o600)
        }
        try mountDisk(isEncrypted ? "/dev/mapper/" + Self.volume : part.path)
        try keep { $0.disk = .init(id: try id(of: part.path), title: disk.title, isEncrypted: isEncrypted) }
    }
}

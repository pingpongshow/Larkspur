import Foundation
import LarkspurLanguage

/// What the recovery system asks of the Larkspur on a disk.
public struct RepairRequest: Codable, Equatable, Sendable {
    public enum Command: String, Codable, Sendable { case state, setPassword, startOther }
    public var command: Command
    /// What opens the disk, if it is encrypted: the password or the recovery key.
    public var key: String?
    public var user: String?, password: String?, version: String?
    public init(_ command: Command, key: String? = nil, user: String? = nil, password: String? = nil, version: String? = nil) { (self.command, self.key, self.user, self.password, self.version) = (command, key, user, password, version) }
}
public struct RepairState: Codable, Equatable, Sendable {
    public struct User: Codable, Equatable, Sendable { public var name: String, fullName: String }
    /// A Larkspur is on a disk of this computer.
    public var isThere = false
    public var isEncrypted = false, usesChip = false
    /// Empty as long as the disk is locked.
    public var users: [User] = []
    /// Whose password opens the disk.
    public var owner = ""
    /// What can be started, the newest first.
    public var versions: [String] = []
    /// The one that starts now.
    public var current = ""
    public var trouble: String?
    public init() {}
}

/// Looks after a Larkspur that does not run: from the stick, or from the recovery entry of the start menu.
public final class Repair {
    private let fm = FileManager.default, folder = "/run/larkspur-repair"
    private static let volume = "larkspur-repair"
    private var target: String { folder + "/target" }
    private var start: String { folder + "/start" }
    private var mounts: [String] = [], isOpen = false
    public init() {}

    public static func isOne(_ name: String) -> Bool { !name.isEmpty && name.utf8.count <= 32 && !name.hasPrefix("-") && name.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-" || $0 == "_" } }

    public func answer(_ request: RepairRequest) -> RepairState {
        var out = RepairState()
        defer { tidy() }
        do {
            guard getuid() == 0 else { throw Trouble(tr("This needs the administrator’s rights.")) }
            let words = ((try? String(contentsOfFile: "/proc/cmdline", encoding: .utf8)) ?? "").split(whereSeparator: \.isWhitespace)
            guard words.contains("larkspur.live") else { throw Trouble(tr("This only works in Larkspur Recovery, or from the USB stick.")) }
            let disks = try Disk.all().sorted { $0.isOurs && !$1.isOurs }
            guard let disk = disks.first(where: { d in d.parts.contains { $0.name == "larkspur" } }), let home = disk.parts.first(where: { $0.name == "larkspur" }) else { return out }
            out.isThere = true
            try fm.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            if let part = disk.parts.first(where: { $0.name == "larkspur-start" }) {
                try mount(part.path, start, ["-o", "ro"])
                let entries = ((try? fm.contentsOfDirectory(atPath: start + "/loader/entries")) ?? []).compactMap(Updater.entry).filter { $0.left != 0 }
                out.versions = entries.map(\.version).sorted { UpdateList.isNewer($0, than: $1) }
                out.current = chosen().flatMap { out.versions.contains($0) ? $0 : nil } ?? out.versions.first ?? ""
                if request.command == .startOther {
                    guard let entry = entries.first(where: { $0.version == request.version }) else { throw Trouble(tr("This version is not on the disk.")) }
                    // The start menu takes the newest by itself.
                    try Tool.run(["bootctl", "set-default", entry.version == out.versions.first ? "" : entry.file])
                    out.current = entry.version
                    return out
                }
            }
            let lock = try DiskLock(home.path, folder: folder + "/lock"), kinds = try lock.kinds()
            (out.isEncrypted, out.usesChip) = (!kinds.isOpen, kinds.usesChip)
            if out.isEncrypted, request.key == nil { return out }
            try lock.with(out.isEncrypted ? request.key : nil) { master in
                try Tool.run(["cryptsetup", "open", "--key-file=\(master)", "--allow-discards", home.path, Self.volume])
                isOpen = true
                try mount("/dev/mapper/" + Self.volume, target, ["-o", "noatime,compress=zstd:1"])
                try fm.createDirectory(atPath: target + "/usr", withIntermediateDirectories: true)
                try mount("/usr", target + "/usr", ["--bind"])
                for part in ["dev", "proc"] { try mount("/" + part, "\(target)/\(part)", ["--bind"]) }
                try openSettings()
                out.users = Self.users((try? String(contentsOfFile: target + "/etc/passwd", encoding: .utf8)) ?? "")
                let owner = ((try? String(contentsOfFile: target + "/etc/larkspur/automatic-login", encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                out.owner = out.isEncrypted ? owner : ""
                if request.command == .setPassword {
                    guard let name = request.user, out.users.contains(where: { $0.name == name }) else { throw Trouble(tr("There is no such user.")) }
                    guard let password = request.password, !password.isEmpty, !password.contains(where: \.isNewline) else { throw Trouble(tr("The password can’t be used.")) }
                    // The same password logs in and opens the disk.
                    if name == out.owner {
                        guard password.count >= DiskKeys.shortest(usesChip: DiskKeys.hasChip) else { throw Trouble(tr("The password is too short for the disk.")) }
                        let old = try lock.facts().tokens.filter { [DiskLock.chip, DiskLock.password].contains($0.type) }
                        try lock.addPassword(password, master: master, usesChip: DiskKeys.hasChip)
                        try lock.remove(old, master: master)
                    }
                    try Tool.run(["chroot", target, "chpasswd"], secret: Data("\(name):\(password)\n".utf8))
                }
                tidy()
            }
        } catch { out.trouble = (error as? Trouble)?.message ?? error.localizedDescription }
        return out
    }
    static func users(_ text: String) -> [RepairState.User] {
        text.split(separator: "\n").compactMap { line in
            let f = line.split(separator: ":", omittingEmptySubsequences: false)
            guard f.count == 7, let id = Int(f[2]), (1000..<60000).contains(id), isOne(String(f[0])) else { return nil }
            let full = f[4].split(separator: ",", omittingEmptySubsequences: false).first.map(String.init) ?? ""
            return RepairState.User(name: String(f[0]), fullName: full.isEmpty ? String(f[0]) : full)
        }
    }
    /// What the user chose before, as the start menu keeps it.
    private func chosen() -> String? {
        guard let d = fm.contents(atPath: "/sys/firmware/efi/efivars/LoaderEntryDefault-4a67b082-0a4c-41cf-b6c7-440b29bb8c4f"), d.count > 6 else { return nil }
        let text = String(decoding: d.dropFirst(4).enumerated().filter { $0.offset % 2 == 0 && $0.element != 0 }.map(\.element), as: UTF8.self)
        return Updater.entry(text)?.version
    }
    /// The settings of the system with those of the user over them, as larkspur-root does it. Nothing else of the
    /// disk is touched: it belongs to the version that runs there, not to this one.
    private func openSettings() throws {
        let own = "/usr/lib/larkspur/system/etc", changes = target + "/var/lib/larkspur/settings"
        guard fm.fileExists(atPath: changes + "/changed"), fm.fileExists(atPath: changes + "/work") else { throw Trouble(tr("The settings of this Larkspur were not found.")) }
        try Tool.run(["mount", "-t", "overlay", "overlay", "-o", "lowerdir=\(own),upperdir=\(changes)/changed,workdir=\(changes)/work", target + "/etc"])
        mounts.append(target + "/etc")
    }
    private func mount(_ what: String, _ place: String, _ options: [String] = []) throws {
        try fm.createDirectory(atPath: place, withIntermediateDirectories: true)
        try Tool.run(["mount"] + options + [what, place])
        mounts.append(place)
    }
    private func tidy() {
        for place in mounts.reversed() { if (try? Tool.run(["umount", place])) == nil { _ = try? Tool.run(["umount", "--lazy", place]) } }
        mounts = []
        if isOpen { _ = try? Tool.run(["cryptsetup", "close", Self.volume]); isOpen = false }
    }
}

import Foundation
import LarkspurLanguage

/// What somebody asks of the disk that the system runs from.
public struct DiskRequest: Codable, Equatable {
    public enum Command: String, Codable { case state, turnOn, turnOff, changePassword, newRecoveryKey, addDrive, removeDrives }
    public var command: Command
    /// What opens the disk now: the password or the recovery key. Without it a
    /// recovery drive has to be plugged in. Not needed to turn it on.
    public var key: String?
    public var password: String?, recoveryKey: String?, drive: RecoveryDrive?
    public init(_ command: Command, key: String? = nil, password: String? = nil, recoveryKey: String? = nil, drive: RecoveryDrive? = nil) {
        (self.command, self.key, self.password, self.recoveryKey, self.drive) = (command, key, password, recoveryKey, drive)
    }
}

public struct DiskState: Codable, Equatable {
    /// Other systems, or old ones, have no such disk at all.
    public var canBeEncrypted = false, isEncrypted = false
    public var hasChip = false, usesChip = false, hasDrive = false
    /// "password", "recovery-key", "recovery-drive", or "open".
    public var openedWith = ""
    /// Whose password it is.
    public var user = ""
    public var drives: [RecoveryDrive] = []
    public var trouble: String?
    public init() {}
}

/// The keys of an encrypted volume. If encryption is off, the volume is still
/// in that form, but its key lies open next to it. So it can be turned on and
/// off at once, and nothing has to be moved.
public final class DiskLock {
    static let open = "larkspur-open", drive = "larkspur-drive", password = "larkspur-password", chip = "systemd-tpm2", recovery = "systemd-recovery"
    let part: String, folder: String
    private let fm = FileManager.default

    /// `folder` is in memory, and only for the administrator.
    public init(_ part: String, folder: String) throws {
        (self.part, self.folder) = (part, folder)
        try fm.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    // MARK: What is there

    struct Token { var id: String, type: String, slots: [String], key: String? }
    struct Facts { var slots: Set<Int>, tokens: [Token] }
    static func read(_ json: Data) -> Facts? {
        guard let all = try? JSONSerialization.jsonObject(with: json) as? [String: Any], let slots = all["keyslots"] as? [String: Any] else { return nil }
        let tokens = (all["tokens"] as? [String: [String: Any]] ?? [:]).map { Token(id: $0, type: $1["type"] as? String ?? "", slots: $1["keyslots"] as? [String] ?? [], key: $1["larkspur-key"] as? String) }
        return Facts(slots: Set(slots.keys.compactMap { Int($0) }), tokens: tokens.sorted { $0.id < $1.id })
    }
    func facts() throws -> Facts {
        guard let facts = Self.read(try Tool.run(["cryptsetup", "luksDump", "--dump-json-metadata", part])) else { throw Trouble(tr("The keys of the disk can’t be read.")) }
        return facts
    }
    public func kinds() throws -> (isOpen: Bool, usesChip: Bool, hasDrive: Bool) {
        let kinds = Set(try facts().tokens.map(\.type))
        return (kinds.contains(Self.open), kinds.contains(Self.chip), kinds.contains(Self.drive))
    }

    // MARK: Adding and removing

    /// `master` is a file with something that opens it already. Random keys need no slow arithmetic against guessing.
    func add(_ secret: Data, _ type: String, master: String, isRandom: Bool, more: String = "") throws {
        let taken = try facts().slots
        guard let slot = (1..<32).first(where: { !taken.contains($0) }) else { throw Trouble(tr("The disk has no room for another key.")) }
        try Tool.run(["cryptsetup", "luksAddKey", "--batch-mode", "--key-file=\(master)", "--new-key-slot=\(slot)"] + (isRandom ? ["--pbkdf=pbkdf2", "--pbkdf-force-iterations=1000"] : []) + [part, "-"], secret: secret)
        try Tool.run(["cryptsetup", "token", "import", "--json-file=-", part], secret: Data(#"{"type":"\#(type)","keyslots":["\#(slot)"]\#(more)}"#.utf8))
    }
    /// The key that everybody may know.
    @discardableResult func leaveOpen(master: String) throws -> String {
        let key = Self.random(32).base64EncodedString()
        try add(Data(key.utf8), Self.open, master: master, isRandom: true, more: #","larkspur-key":"\#(key)""#)
        return key
    }
    func addPassword(_ password: String, master: String, usesChip: Bool) throws {
        guard usesChip else { return try add(Data(password.utf8), Self.password, master: master, isRandom: false) }
        // Bound to no measurements: they would not notice a changed start system
        // yet, and the recovery key would be needed after each firmware update.
        try Tool.run(["systemd-cryptenroll", "--unlock-key-file=\(master)", "--tpm2-device=auto", "--tpm2-with-pin=yes", "--tpm2-pcrs=", part], more: ["NEWPIN": password])
    }
    func addDrive(_ drive: RecoveryDrive, computer: String, master: String) throws {
        let place = folder + "/drive", secret = Self.random(64)
        let id = String(decoding: try Tool.run(["cryptsetup", "luksUUID", part]), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let file = "\(place)/\(RecoveryDrive.file(for: id))"
        do {
            try fm.createDirectory(atPath: place, withIntermediateDirectories: true)
            try Tool.run(["mount", "-o", "nosuid,nodev,noexec", drive.path, place])
            defer { _ = try? Tool.run(["umount", place]) }
            try fm.createDirectory(atPath: "\(place)/\(RecoveryDrive.folder)", withIntermediateDirectories: true)
            try secret.write(to: URL(fileURLWithPath: file))
            try RecoveryDrive.note(computer).write(toFile: "\(place)/\(RecoveryDrive.folder)/Read Me.txt", atomically: false, encoding: .utf8)
            try Tool.run(["sync", "--file-system", place])
            guard fm.contents(atPath: file) == secret else { throw Trouble("") }
        } catch { throw Trouble(tr("The recovery drive could not be written. It may be full or protected.")) }
        try add(secret, Self.drive, master: master, isRandom: true)
    }
    /// Everything of some kinds that was there before.
    func remove(_ old: [Token], master: String) throws {
        for token in old {
            for slot in token.slots { try Tool.run(["cryptsetup", "luksKillSlot", "--batch-mode", "--key-file=\(master)", part, slot]) }
            try Tool.run(["cryptsetup", "token", "remove", "--token-id=\(token.id)", part])
        }
    }
    static func random(_ count: Int) -> Data {
        var random = SystemRandomNumberGenerator()
        return Data((0..<count).map { _ in UInt8.random(in: 0...255, using: &random) })
    }

    // MARK: Opening

    /// Does something with a key that exists only meanwhile. `key` is nil if a recovery drive is plugged in.
    func with<T>(_ key: String?, _ work: (String) throws -> T) throws -> T {
        let master = folder + "/master", given = folder + "/given", facts = try facts(), temporary = Self.random(32).map { String(format: "%02x", $0) }.joined()
        defer { for file in [master, given] { unlink(file) } }
        func put(_ data: Data, _ file: String) throws { guard fm.createFile(atPath: file, contents: data, attributes: [.posixPermissions: 0o600]) else { throw Trouble(tr("There is no memory left.")) } }
        try put(Data(temporary.utf8), master)
        func adding(_ secret: Data) throws {
            try put(secret, given)
            try Tool.run(["cryptsetup", "luksAddKey", "--batch-mode", "--key-file=\(given)", "--pbkdf=pbkdf2", "--pbkdf-force-iterations=1000", part, master])
        }
        if let open = facts.tokens.first(where: { $0.type == Self.open })?.key { try adding(Data(open.utf8)) }
        else if let key {
            let plain = key.lowercased().filter { $0 != " " && $0 != "-" }
            let recovery = stride(from: 0, to: plain.count, by: 8).map { String(plain.dropFirst($0).prefix(8)) }.joined(separator: "-")
            do {
                if RecoveryKey.isOne(recovery) { try adding(Data(recovery.utf8)) }
                else if facts.tokens.contains(where: { $0.type == Self.chip }) {
                    try Tool.run(["systemd-cryptenroll", "--unlock-tpm2-device=auto", "--password", part], more: ["PIN": key, "NEWPASSWORD": temporary])
                } else { try adding(Data(key.utf8)) }
            } catch { throw Trouble(RecoveryKey.isOne(recovery) ? tr("That is not the recovery key of this disk.") : tr("That is not the password of this disk.")) }
        } else {
            guard let secret = findDrive() else { throw Trouble(tr("The recovery drive is not plugged in.")) }
            do { try adding(secret) } catch { throw Trouble(tr("This drive does not open the disk any more.")) }
        }
        defer { _ = try? Tool.run(["cryptsetup", "luksRemoveKey", "--batch-mode", part, master]) }
        return try work(master)
    }
    private func findDrive() -> Data? {
        guard let id = try? String(decoding: Tool.run(["cryptsetup", "luksUUID", part]), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines), let disks = try? Disk.all() else { return nil }
        let place = folder + "/drive"
        try? fm.createDirectory(atPath: place, withIntermediateDirectories: true)
        for drive in RecoveryDrive.all(in: disks, except: nil) {
            guard (try? Tool.run(["mount", "-o", "nosuid,nodev,noexec", drive.path, place])) != nil else { continue }
            defer { _ = try? Tool.run(["umount", place]) }
            if let data = fm.contents(atPath: "\(place)/\(RecoveryDrive.file(for: id))"), data.count == 64 { return data }
        }
        return nil
    }

    // MARK: What people want

    /// New keys come first, and the old ones go when those work.
    public func turnOn(password: String, recoveryKey: String, drive: RecoveryDrive?, usesChip: Bool, computer: String) throws {
        let old = try facts().tokens
        guard old.contains(where: { $0.type == Self.open }) else { throw Trouble(tr("The disk is encrypted already.")) }
        try with(nil) { master in
            try add(Data(recoveryKey.utf8), Self.recovery, master: master, isRandom: true)
            if let drive { try addDrive(drive, computer: computer, master: master) }
            try addPassword(password, master: master, usesChip: usesChip)
            try remove(old, master: master)
        }
    }
    public func turnOff(key: String?) throws {
        let old = try facts().tokens
        try with(key) { master in
            try leaveOpen(master: master)
            try remove(old, master: master)
        }
    }
    public func change(password: String, key: String?, usesChip: Bool) throws {
        let old = try facts().tokens.filter { [Self.chip, Self.password].contains($0.type) }
        try with(key) { master in
            try addPassword(password, master: master, usesChip: usesChip)
            try remove(old, master: master)
        }
    }
    public func change(recoveryKey: String, key: String?) throws {
        let old = try facts().tokens.filter { $0.type == Self.recovery }
        try with(key) { master in
            try add(Data(recoveryKey.utf8), Self.recovery, master: master, isRandom: true)
            try remove(old, master: master)
        }
    }
    /// One replaces the other, so that a lost one is shut out.
    public func change(drive: RecoveryDrive?, key: String?, computer: String) throws {
        let old = try facts().tokens.filter { $0.type == Self.drive }
        try with(key) { master in
            if let drive { try addDrive(drive, computer: computer, master: master) }
            try remove(old, master: master)
        }
    }
}

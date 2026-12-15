import Foundation
import LarkspurLanguage
import InstallWork

// Turns the encryption of the disk on and off, and changes its keys. Settings
// starts it with the administrator's rights (image/session/login/org.larkspur.disk.policy),
// writes one request to its input as JSON, and reads what is so afterwards.
//   larkspur-disk      whoever asks has to know what opens the disk
//   larkspur-disk-on   the same program, to turn it on. Nobody has to know
//                      anything for that, so the system asks for an administrator.
signal(SIGPIPE, SIG_IGN)
// The app that shows what this says translates it (Trouble.translated).
Language.use("en")
umask(0o077)
let given = ProcessInfo.processInfo.environment, files = FileManager.default
func text(_ path: String) -> String { ((try? String(contentsOfFile: path, encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
func lines(_ data: Data) -> [String] { String(decoding: data, as: UTF8.self).split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) } }
// For tests, on a file. pkexec lets nobody else set this.
let test = getuid() == 0 && given["PKEXEC_UID"] == nil ? given["LARKSPUR_DISK"] : nil
let automatic = test.map { $0 + ".user" } ?? "/etc/larkspur/automatic-login"

/// What the volume with everything that is not the system lies on.
func part() -> String? {
    if let test { return test }
    guard let source = (try? Tool.run(["findmnt", "--noheadings", "--nofsroot", "--output=SOURCE", "/"])).flatMap({ lines($0).first }), source.hasPrefix("/dev/mapper/"),
          let device = (try? Tool.run(["cryptsetup", "status", source])).flatMap({ lines($0).first { $0.hasPrefix("device:") } }) else { return nil }
    let path = device.dropFirst("device:".count).trimmingCharacters(in: .whitespaces)
    return (try? Tool.run(["cryptsetup", "isLuks", "--type=luks2", path])) == nil ? nil : path
}
func state(_ lock: DiskLock?) throws -> DiskState {
    var out = DiskState()
    (out.hasChip, out.openedWith, out.user) = (DiskKeys.hasChip, text("/run/larkspur-opened-with"), text(automatic))
    guard let lock else { return out }
    let kinds = try lock.kinds()
    (out.canBeEncrypted, out.isEncrypted, out.usesChip, out.hasDrive) = (true, !kinds.isOpen, kinds.usesChip, kinds.hasDrive)
    out.drives = RecoveryDrive.all(in: (try? Disk.all()) ?? [], except: nil)
    return out
}
/// Whose password becomes that of the disk: who asks, unless it is the disk's already.
func user() throws -> String {
    if test != nil { return "tester" }
    let known = text(automatic)
    if !known.isEmpty { return known }
    guard let id = given["PKEXEC_UID"].flatMap({ UInt32($0) }), id >= 1000, let entry = getpwuid(id) else { throw Trouble(tr("It is not clear whose password this is.")) }
    return String(cString: entry.pointee.pw_name)
}
/// The same password logs in and opens the disk.
func setLogin(_ name: String, _ password: String) throws {
    guard test == nil else { return }
    try Tool.run(["chpasswd"], secret: Data("\(name):\(password)\n".utf8))
}
func logInByItself(_ name: String?) throws {
    if let name {
        try files.createDirectory(atPath: (automatic as NSString).deletingLastPathComponent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        try Data((name + "\n").utf8).write(to: URL(fileURLWithPath: automatic))
        try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: automatic)
    } else { try? files.removeItem(atPath: automatic) }
}

var lock: DiskLock?
do {
    guard getuid() == 0 else { throw Trouble(tr("This needs the administrator’s rights.")) }
    guard let request = try? JSONDecoder().decode(DiskRequest.self, from: FileHandle.standardInput.readDataToEndOfFile()) else { throw Trouble(tr("The request could not be read.")) }
    let folder = "/run/larkspur-disk", mayTurnOn = CommandLine.arguments[0].hasSuffix("/larkspur-disk-on")
    // One at a time.
    try files.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let alone = open(folder + "/lock", O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
    guard alone >= 0, flock(alone, LOCK_EX) == 0 else { throw Trouble(tr("The keys of the disk are being changed already.")) }
    lock = try part().map { try DiskLock($0, folder: folder) }
    if request.command != .state {
        guard let lock else { throw Trouble(tr("The disk of this computer can’t be encrypted.")) }
        let computer = text("/etc/hostname"), chip = DiskKeys.hasChip
        func password() throws -> String {
            guard let password = request.password, password.count >= DiskKeys.shortest(usesChip: chip), password.utf8.count <= 500, !password.contains(where: \.isNewline) else { throw Trouble(tr("The password is too short to protect the disk.")) }
            if chip { try DiskKeys.tryChip(in: folder) }
            return password
        }
        func recoveryKey() throws -> String {
            guard let key = request.recoveryKey, RecoveryKey.isOne(key) else { throw Trouble(tr("The recovery key can’t be used.")) }
            return key
        }
        func drive() throws -> RecoveryDrive? {
            guard let drive = request.drive else { return nil }
            guard RecoveryDrive.all(in: try Disk.all(), except: nil).contains(where: { $0.path == drive.path && $0.id == drive.id }) else { throw Trouble(tr("The recovery drive is no longer there.")) }
            return drive
        }
        // While the disk is open, its key proves nothing about who asks.
        guard try lock.kinds().isOpen == (request.command == .turnOn) else { throw Trouble(request.command == .turnOn ? tr("The disk is encrypted already.") : tr("The disk is not encrypted.")) }
        switch request.command {
        case .state: break
        case .turnOn:
            guard mayTurnOn else { throw Trouble(tr("This needs the administrator’s rights.")) }
            let name = try user(), new = try password()
            try lock.turnOn(password: new, recoveryKey: recoveryKey(), drive: drive(), usesChip: chip, computer: computer)
            try setLogin(name, new)
            try logInByItself(name)
        case .turnOff:
            try lock.turnOff(key: request.key)
            // Nobody types a password any more when it starts, so the login screen has to ask.
            try logInByItself(nil)
        case .changePassword:
            let name = try user(), new = try password()
            try lock.change(password: new, key: request.key, usesChip: chip)
            try setLogin(name, new)
        case .newRecoveryKey: try lock.change(recoveryKey: recoveryKey(), key: request.key)
        case .addDrive:
            guard let drive = try drive() else { throw Trouble(tr("No recovery drive was chosen.")) }
            try lock.change(drive: drive, key: request.key, computer: computer)
        case .removeDrives: try lock.change(drive: nil, key: request.key, computer: computer)
        }
    }
    print(String(decoding: try JSONEncoder().encode(try state(lock)), as: UTF8.self))
} catch {
    var out = (try? state(lock)) ?? DiskState()
    out.trouble = (error as? Trouble)?.message ?? error.localizedDescription
    print(String(decoding: (try? JSONEncoder().encode(out)) ?? Data(), as: UTF8.self))
    exit(1)
}

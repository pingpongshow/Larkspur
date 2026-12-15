import Foundation
import LarkspurLanguage

/// What opens an encrypted disk: the password, through the security chip if
/// there is one; the recovery key; and a USB drive, if somebody wants that.
public enum DiskKeys {
    /// A chip of the second kind (TPM 2.0), which lets nobody guess quickly.
    public static var hasChip: Bool {
        (try? String(contentsOfFile: "/sys/class/tpm/tpm0/tpm_version_major", encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) == "2" && FileManager.default.fileExists(atPath: "/dev/tpmrm0")
    }
    /// With the chip, somebody who has the computer gets a few dozen tries and
    /// then one every few minutes. Without it they can copy the disk, and try
    /// millions at home.
    public static let shortestWithChip = 6, shortestWithoutChip = 12
    public static func shortest(usesChip: Bool) -> Int { usesChip ? shortestWithChip : shortestWithoutChip }

    /// Opens it the way the start system does.
    static func open(_ part: String, as volume: String, password: String, usesChip: Bool) throws {
        if usesChip {
            try Tool.run(["systemd-cryptsetup", "attach", volume, part, "-", "luks,discard,headless=1,token-timeout=5,tries=1,tpm2-device=auto"], more: ["PIN": password])
        } else {
            try Tool.run(["cryptsetup", "open", "--key-file=-", "--allow-discards", part, volume], secret: Data(password.utf8))
        }
    }
    /// Before anything is changed on a disk: whether the chip really does it.
    public static func tryChip(in folder: String) throws {
        let file = folder + "/try", key = folder + "/try-key", password = "try-this", volume = "larkspur-try"
        defer { for path in [file, key] { unlink(path) } }
        guard FileManager.default.createFile(atPath: key, contents: Data("only for this".utf8), attributes: [.posixPermissions: 0o600]) else { throw Trouble(tr("There is no memory left.")) }
        do {
            try Tool.run(["truncate", "--size=32M", file])
            try Tool.run(["cryptsetup", "luksFormat", "--type=luks2", "--batch-mode", "--pbkdf=pbkdf2", "--pbkdf-force-iterations=1000", "--key-file=\(key)", file])
            try DiskLock(file, folder: folder).addPassword(password, master: key, usesChip: true)
            try open(file, as: volume, password: password, usesChip: true)
            try Tool.run(["cryptsetup", "close", volume])
        } catch {
            _ = try? Tool.run(["cryptsetup", "close", volume])
            throw Trouble(tr("The security chip of this computer does not work as it should, so it can’t protect a short password. Use one with at least \(shortestWithoutChip) characters."))
        }
    }
}

/// A USB drive that opens the disk when it is plugged in as the computer starts.
public struct RecoveryDrive: Codable, Equatable {
    /// The volume that the file goes on, and what it was when it was chosen.
    public var path: String, id: String
    public var title: String, size: Int64
    static let folder = "Larkspur Recovery"

    /// Drives that can take the file as they are. Nothing on them is erased.
    public static func all(in disks: [Disk], except target: Disk?) -> [RecoveryDrive] {
        disks.filter { !$0.isOurs && !$0.isReadOnly && $0.path != target?.path && ($0.connection == "usb" || $0.isRemovable) }.flatMap { disk in
            disk.parts.filter { ["vfat", "exfat"].contains($0.fileSystem) && $0.type != Disk.startType }
                .map { RecoveryDrive(path: $0.path, id: disk.serial + "/" + $0.id, title: $0.label.isEmpty ? disk.title : $0.label, size: $0.size) }
        }
    }
    /// The file that the start system looks for, named after the disk it opens.
    static func file(for disk: String) -> String { "\(folder)/\(disk.lowercased()).key" }
    static func note(_ computer: String) -> String {
        "This USB drive opens the encrypted disk of “\(computer)”.\r\n\r\nPlug it in before you turn the computer on, and it starts without the password.\r\n\r\nAnybody who has this drive can do that, so keep it like the key of your home,\r\nand away from the computer. The other files on this drive do not matter.\r\n"
    }
}

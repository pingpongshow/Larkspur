import Foundation
import LarkspurLanguage

/// Everything the installer has to know. It goes to the work through a pipe,
/// because there are passwords in it.
public struct Order: Codable, Equatable {
    /// `replaceOld` is for a Larkspur that lies next to another system: only what
    /// belongs to it goes.
    public enum Place: String, Codable { case wholeDisk, freeSpace, replaceOld }
    public struct User: Codable, Equatable {
        public var name: String, fullName: String, password: String
        public init(name: String, fullName: String, password: String) { (self.name, self.fullName, self.password) = (name, fullName, password) }
    }
    public var disk: String
    /// What the disk looked like when the user agreed. If it is another one now,
    /// nothing is done.
    public var fingerprint: String
    public var place: Place
    /// The disk opens with the user's password, and with this.
    public var recoveryKey: String?
    /// The password goes through the security chip, so it may be short.
    public var usesChip = false
    public var recoveryDrive: RecoveryDrive?
    public var user: User
    public var computer: String
    public var language: String, keyboard: String, keyboardVariant: String, timeZone: String
    /// Networks that are known already.
    public var keepsNetworks = true
    public init(disk: String, fingerprint: String, place: Place = .wholeDisk, recoveryKey: String?, usesChip: Bool = false, recoveryDrive: RecoveryDrive? = nil, user: User, computer: String,
                language: String = "en_US.UTF-8", keyboard: String = "us", keyboardVariant: String = "", timeZone: String = "UTC") {
        (self.disk, self.fingerprint, self.place, self.recoveryKey, self.user, self.computer) = (disk, fingerprint, place, recoveryKey, user, computer)
        (self.usesChip, self.recoveryDrive) = (usesChip, recoveryDrive)
        (self.language, self.keyboard, self.keyboardVariant, self.timeZone) = (language, keyboard, keyboardVariant, timeZone)
    }

    /// Why this cannot be done, in words. The work does not trust the window.
    public var trouble: String? {
        func fits(_ text: String, _ expression: String) -> Bool { text.range(of: "^(?:\(expression))$", options: .regularExpression) != nil && !text.contains("\n") }
        if !fits(disk, "/dev/[A-Za-z0-9_-]+") { return tr("This is not a disk.") }
        if !fits(user.name, "[a-z_][a-z0-9_-]{0,30}") { return tr("The account name can’t be used.") }
        if user.fullName.contains(where: { $0 == ":" || $0 == "," || $0.isNewline }) || user.fullName.utf8.count > 200 { return tr("The full name can’t be used.") }
        if user.password.isEmpty || user.password.utf8.count > 500 || user.password.contains(where: \.isNewline) { return tr("The password can’t be used.") }
        if !fits(computer, "[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?") { return tr("The computer’s name can’t be used.") }
        if !fits(language, "[A-Za-z_]+(\\.[A-Za-z0-9-]+)?(@[a-z]+)?") { return tr("The language can’t be used.") }
        if !fits(keyboard, "[a-z0-9_]+") || !fits(keyboardVariant, "[A-Za-z0-9_-]*") { return tr("The keyboard can’t be used.") }
        if !fits(timeZone, "[A-Za-z0-9_+-]+(/[A-Za-z0-9_+-]+)*") { return tr("The time zone can’t be used.") }
        if let recoveryKey, !RecoveryKey.isOne(recoveryKey) { return tr("The recovery key can’t be used.") }
        if recoveryKey != nil, user.password.count < DiskKeys.shortest(usesChip: usesChip) { return tr("The password is too short to protect the disk.") }
        if recoveryKey == nil, usesChip || recoveryDrive != nil { return tr("There is nothing to open on a disk that is not encrypted.") }
        if let recoveryDrive, !fits(recoveryDrive.path, "/dev/[A-Za-z0-9_-]+") { return tr("The recovery drive can’t be used.") }
        return nil
    }
}

/// What the work tells while it goes on, one line of JSON each.
public struct News: Codable, Equatable {
    public enum Step: String, Codable, CaseIterable { case checking, partitioning, copying, encrypting, settingUp, starting, finishing }
    public var step: Step?
    /// From 0 to 1, of everything.
    public var part: Double?
    public var isDone = false
    public var trouble: String?
    /// Whether the disk was already changed when it failed.
    public var hasChangedDisk = false
    public init(step: Step? = nil, part: Double? = nil, isDone: Bool = false, trouble: String? = nil, hasChangedDisk: Bool = false) {
        (self.step, self.part, self.isDone, self.trouble, self.hasChangedDisk) = (step, part, isDone, trouble, hasChangedDisk)
    }
}

/// A long key to write down, in the form that systemd knows: 256 random bits in
/// letters that are in the same place on most keyboards.
public enum RecoveryKey {
    private static let letters = Array("cbdefghijklnrtuv")
    public static func make() -> String {
        var random = SystemRandomNumberGenerator()
        return (0..<8).map { _ in String((0..<8).map { _ in letters[Int(random.next(upperBound: UInt(16)))] }) }.joined(separator: "-")
    }
    public static func isOne(_ text: String) -> Bool {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        return parts.count == 8 && parts.allSatisfy { $0.count == 8 && $0.allSatisfy(letters.contains) }
    }
}

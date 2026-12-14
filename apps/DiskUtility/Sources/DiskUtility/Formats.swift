import Foundation

/// What a disk can be made into.
enum Format: String, CaseIterable {
    case exfat, btrfs, ext4, ntfs, vfat
    var title: String { switch self { case .exfat: "exFAT"; case .btrfs: "Btrfs"; case .ext4: "Ext4"; case .ntfs: "NTFS"; case .vfat: "FAT32" } }
    var use: String {
        switch self {
        case .exfat: "For sticks and disks that other computers read too: Larkspur, Mac and Windows."
        case .btrfs: "For disks that stay with Larkspur. It notices damaged files and packs them smaller."
        case .ext4: "For disks that all Linux systems read."
        case .ntfs: "For disks that stay with Windows. A Mac only reads them."
        case .vfat: "For old devices. A file can be no larger than 4 GB."
        }
    }
    /// How long a name may be.
    var longest: Int { switch self { case .exfat: 15; case .btrfs: 120; case .ext4: 16; case .ntfs: 32; case .vfat: 11 } }
    /// Keeps the rights of each user, so somebody has to own what is on it.
    var hasOwners: Bool { self == .btrfs || self == .ext4 }
    var smallest: Int64 { switch self { case .btrfs: 115 << 20; case .vfat: 34 << 20; default: 8 << 20 } }
    func partType(_ table: String) -> String {
        table == "dos" ? hasOwners ? "0x83" : self == .vfat ? "0x0c" : "0x07" : hasOwners ? "0fc63daf-8483-4772-8e79-3d69d8477de4" : "ebd0a0a2-b9e5-4433-87c0-68b6b72699c7"
    }
    /// What is wrong with a name, if anything is.
    func problem(_ name: String) -> String? {
        let length = self == .ext4 || self == .btrfs ? name.utf8.count : name.utf16.count
        if length > longest { return "A name for \(title) has at most \(longest) letters." }
        if name.contains("/") || name.contains("\0") { return "A name can’t have “/” in it." }
        if self == .vfat || self == .exfat || self == .ntfs, name.contains(where: { "\"*:<>?\\|".contains($0) }) { return "A name can’t have \" * : < > ? \\ | in it." }
        if self == .vfat, !name.allSatisfy(\.isASCII) { return "A name for FAT32 has only plain letters and digits." }
        return nil
    }
    /// As it is stored.
    func label(_ name: String) -> String { self == .vfat ? name.uppercased() : name }

    /// What a format is called that is on a disk.
    static func title(_ type: String, _ version: String = "") -> String {
        switch type {
        case "": "Not formatted"
        case "vfat": version == "FAT16" || version == "FAT12" ? version : "FAT32"
        case "crypto_LUKS": "Encrypted (LUKS\(version))"
        case "swap": "Swap"
        case "iso9660": "ISO 9660"
        case "udf": "UDF"
        case "erofs": "EROFS, can only be read"
        case "squashfs": "SquashFS, can only be read"
        case "DM_verity_hash": "Checksums"
        case "apfs": "APFS"
        case "hfsplus": "Mac OS Extended"
        case "BitLocker": "Encrypted (BitLocker)"
        case "xfs": "XFS"
        default: Format(rawValue: type)?.title ?? type
        }
    }
}

/// Sizes that people type, such as "20 GB" or "500m".
enum SizeText {
    static func read(_ text: String) -> Int64? {
        let text = text.trimmingCharacters(in: .whitespaces).lowercased(), digits = text.prefix { $0.isNumber || $0 == "." || $0 == "," }
        guard let number = Double(digits.replacingOccurrences(of: ",", with: ".")), number > 0 else { return nil }
        let unit = text.dropFirst(digits.count).trimmingCharacters(in: .whitespaces)
        let scale: Double? = switch unit { case "m", "mb": 1e6; case "", "g", "gb": 1e9; case "t", "tb": 1e12; default: nil }
        return scale.flatMap { number * $0 < 1e18 ? Int64(number * $0) : nil }
    }
}

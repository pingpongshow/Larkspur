import Foundation
import LarkspurLanguage

/// A disk of this computer, and what is on it.
public struct Disk: Codable, Equatable {
    public struct Part: Codable, Equatable {
        public var path: String, start: Int64 = 0, size: Int64, type: String, name: String, fileSystem: String, label: String, mounts: [String], id: String
        /// Made by our installer.
        public var isOfLarkspur: Bool { name == "larkspur" || name == "larkspur-start" || name.hasPrefix("larkspur_") || name == "_empty" && Disk.ownTypes.contains(type) }
        /// What people call it.
        public var title: String {
            switch type {
            case Disk.startType: return tr("Start partition")
            case "e3c9e316-0b5c-4db8-817d-f92df00215ae": return tr("Reserved by Windows")
            case "de94bba4-06d1-4d40-a16a-bfd50179d6ac": return tr("Windows recovery")
            case "7c3457ef-0000-11aa-aa11-00306543ecac": return label.isEmpty ? tr("APFS volume") : tr("“\(label)” (APFS)")
            default: break
            }
            if fileSystem == "BitLocker" { return tr("Windows, encrypted") }
            if !label.isEmpty { return "“\(label)”" }
            if fileSystem == "crypto_LUKS" { return tr("Encrypted volume") }
            if fileSystem == "ntfs" { return tr("Windows volume") }
            if fileSystem == "swap" { return tr("Swap space") }
            return name.isEmpty ? tr("Volume without a name") : "“\(name)”"
        }
    }
    public var path: String, size: Int64, model: String, connection: String, isRemovable: Bool, isReadOnly: Bool, serial: String, table: String
    public var parts: [Part]
    /// Larkspur is running from it.
    public var isOurs: Bool

    /// The least that makes sense: two systems of 8 GB, and room for the user.
    public static let least: Int64 = 32_000_000_000
    static let startType = "c12a7328-f81f-11d2-ba4b-00a0c93ec93b"
    /// What we make, on both kinds of PC: root, /usr, its checksums, and our own
    /// start partition. A system finds its parts by these, so there can be one
    /// such system on a disk.
    static let ownTypes: Set<String> = ["4f68bce3-e8cd-4db1-96e7-fbcaf984b709", "b921b045-1df0-41c3-af44-4c6f280d3fae", "8484680c-9521-48c6-9c11-b0720656f69e", "b0e01050-ee5f-4390-949a-9101b17104e9",
                                        "77ff5f63-e7b6-4633-acf4-1565b864c0e6", "6e11a4e7-fbca-4ded-b9e9-e1a512bb664e", "bc13c2ff-59e6-4262-a352-b275fd6f7172"]

    public var title: String { model.isEmpty ? connection == "usb" ? tr("USB disk") : tr("Disk") : model }
    public var systems: [String] {
        var found: [String] = []
        if parts.contains(where: { $0.type == "e3c9e316-0b5c-4db8-817d-f92df00215ae" || $0.fileSystem == "BitLocker" || $0.type == "de94bba4-06d1-4d40-a16a-bfd50179d6ac" }) { found.append("Windows") }
        if parts.contains(where: { $0.type == "7c3457ef-0000-11aa-aa11-00306543ecac" }) { found.append(tr("APFS volumes")) }
        if parts.contains(where: \.isOfLarkspur) { found.append("Larkspur") }
        if parts.contains(where: { !$0.isOfLarkspur && ["ext4", "btrfs", "xfs", "crypto_LUKS", "LVM2_member"].contains($0.fileSystem) }) { found.append("Linux") }
        return found
    }
    /// Why Larkspur cannot go there, in words.
    public var trouble: String? {
        if isOurs { return tr("Larkspur is running from this disk.") }
        if isReadOnly { return tr("This disk cannot be changed.") }
        if size < Self.least { return tr("This disk is too small.") }
        if let part = parts.first(where: { !$0.mounts.isEmpty }) { return "\(part.title) on this disk is in use." }
        return nil
    }
    public var otherSystems: [String] { systems.filter { $0 != "Larkspur" } }
    /// The largest piece that nothing lies on, if some parts are not counted.
    func gap(without gone: [Part] = []) -> Int64 {
        // The first and the last megabyte belong to the table.
        var end: Int64 = 1 << 20, most: Int64 = 0
        for part in parts.filter({ !gone.contains($0) }).sorted(by: { $0.start < $1.start }) {
            most = max(most, part.start - end)
            end = max(end, part.start + part.size)
        }
        return max(most, size - (1 << 20) - end)
    }
    /// How much room Larkspur gets in a place, or nil if it cannot go there.
    public func room(_ place: Order.Place) -> Int64? {
        guard trouble == nil else { return nil }
        if place == .wholeDisk { return size }
        let ours = parts.filter(\.isOfLarkspur), others = parts.filter { !$0.isOfLarkspur }
        guard table == "gpt", others.contains(where: { $0.type == Self.startType }), !others.contains(where: { Self.ownTypes.contains($0.type) }), ours.isEmpty == (place == .freeSpace) else { return nil }
        let room = gap(without: ours)
        return room >= Self.least ? room : nil
    }
    /// Changes when the disk, or anything that the user was told about it, does.
    public var fingerprint: String {
        ([path, String(size), model, serial] + parts.map { "\($0.path)/\($0.start)/\($0.size)/\($0.id)/\($0.type)/\($0.fileSystem)/\($0.label)" }).joined(separator: "|")
    }

    private struct List: Decodable { var blockdevices: [Device] }
    private struct Device: Decodable {
        var path: String, type: String, size: Int64, start: Int64?
        var model: String?, serial: String?, tran: String?, rm: Bool?, ro: Bool?, pttype: String?
        var parttype: String?, partlabel: String?, partuuid: String?, fstype: String?, label: String?, mountpoints: [String?]?
        var children: [Device]?
        var all: [Device] { [self] + (children ?? []).flatMap(\.all) }
    }
    // Without the name the list is flat, and no part belongs to a disk.
    public static let question = ["lsblk", "-J", "-b", "-o", "NAME,PATH,TYPE,START,SIZE,MODEL,SERIAL,TRAN,RM,RO,PTTYPE,PARTTYPE,PARTLABEL,PARTUUID,FSTYPE,LABEL,MOUNTPOINTS"]
    /// From what `lsblk` says.
    public static func read(_ json: Data) -> [Disk] {
        let trim = { (text: String?) in (text ?? "").trimmingCharacters(in: .whitespaces) }
        return ((try? JSONDecoder().decode(List.self, from: json))?.blockdevices ?? []).compactMap { disk in
            guard disk.type == "disk", disk.size > 0, !["/dev/zram", "/dev/ram", "/dev/nbd", "/dev/loop", "/dev/fd"].contains(where: disk.path.hasPrefix) else { return nil }
            let parts = (disk.children ?? []).filter { $0.type == "part" }.map { part in
                // Also when it is mounted through something that lies on it.
                Part(path: part.path, start: (part.start ?? 0) * 512, size: part.size, type: trim(part.parttype).lowercased(), name: trim(part.partlabel), fileSystem: trim(part.fstype), label: trim(part.label),
                     mounts: part.all.flatMap { ($0.mountpoints ?? []).compactMap { $0 } }, id: trim(part.partuuid))
            }
            let uses = parts.flatMap(\.mounts)
            return Disk(path: disk.path, size: disk.size, model: trim(disk.model).replacingOccurrences(of: "_", with: " "), connection: trim(disk.tran), isRemovable: disk.rm ?? false, isReadOnly: disk.ro ?? false,
                        serial: trim(disk.serial), table: trim(disk.pttype), parts: parts, isOurs: uses.contains("/usr") || uses.contains("/"))
        }
    }
    public static func all() throws -> [Disk] { read(try Tool.run(question)) }
}

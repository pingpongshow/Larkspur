import Foundation
@_spi(Shell) import LarkspurKit

/// A disk or a part of one, as UDisks knows it.
public struct DiskNode: Equatable {
    public enum Kind: Equatable { case drive, image, part, /** What is inside an encrypted part. */ unlocked }
    public var id: String, kind: Kind, device: String, name: String, size: Int64, offset: Int64 = 0
    /// Such as "ext4"; empty if there is none that is known.
    public var format = "", version = "", uuid = "", label = ""
    public var mounts: [String] = [], isReadOnly = false, hasFiles = false, isEncrypted = false, canEject = false, isExternal = false
    /// The system runs from it, so it must stay as it is.
    public var isProtected = false
    /// "gpt" or "dos" for one that is divided.
    public var table = "", number = 0, partType = "", isContainer = false
    /// The drive it is on, and the file behind an image.
    public var drive = "", file = ""
    public var facts: [(String, String)] = []
    public var children: [DiskNode] = []
    public init(id: String, kind: Kind, device: String, name: String, size: Int64) { (self.id, self.kind, self.device, self.name, self.size) = (id, kind, device, name, size) }
    public static func == (a: DiskNode, b: DiskNode) -> Bool {
        a.id == b.id && a.kind == b.kind && a.device == b.device && a.name == b.name && a.size == b.size && a.offset == b.offset && a.format == b.format && a.version == b.version && a.uuid == b.uuid && a.label == b.label && a.mounts == b.mounts
            && a.isReadOnly == b.isReadOnly && a.hasFiles == b.hasFiles && a.isEncrypted == b.isEncrypted && a.canEject == b.canEject && a.isExternal == b.isExternal && a.isProtected == b.isProtected && a.table == b.table && a.partType == b.partType
            && a.file == b.file && a.children == b.children && a.facts.elementsEqual(b.facts, by: ==)
    }
    public var isWhole: Bool { kind == .drive || kind == .image }
    public var all: [DiskNode] { [self] + children.flatMap(\.all) }
    public func find(_ id: String) -> DiskNode? { all.first { $0.id == id } }

    /// Room in which a part could be made.
    public var gaps: [(offset: Int64, size: Int64)] {
        guard isWhole, !table.isEmpty else { return [] }
        // The table itself is at the start, and for "gpt" at the end too.
        let step: Int64 = 1 << 20, end = size - (table == "gpt" ? step : 0)
        var out: [(Int64, Int64)] = [], at = step
        for part in children.filter({ $0.number > 0 }).sorted(by: { $0.offset < $1.offset }) {
            if part.offset - at >= 4 * step { out.append((at, part.offset - at)) }
            at = max(at, (part.offset + part.size + step - 1) / step * step)
        }
        if end - at >= 4 * step { out.append((at, end - at)) }
        return out
    }
}

/// All disks of the computer.
public final class DiskTree {
    public static let shared = DiskTree()
    public static let service = "org.freedesktop.UDisks2", prefix = "org.freedesktop.UDisks2."
    /// Something that takes a while, and how far it is.
    public struct Job: Equatable { public var objects: [String], operation: String, progress: Double? }
    public private(set) var all: [DiskNode] = [], jobs: [Job] = []
    public private(set) var hasLooked = false, exists = true
    private let observers = Observers()
    private var subscriptions: [Bus.Subscription] = [], timer: EventLoop.Timer?
    private init() {}
    public func observe(_ action: @escaping () -> Void) -> Observation { start(); return observers.add(action) }
    public func find(_ id: String) -> DiskNode? { all.lazy.compactMap { $0.find(id) }.first }
    /// The disk that something is part of.
    public func whole(of id: String) -> DiskNode? { all.first { $0.find(id) != nil } }

    private func start() {
        guard subscriptions.isEmpty else { return }
        for (interface, signal) in [("org.freedesktop.DBus.ObjectManager", "InterfacesAdded"), ("org.freedesktop.DBus.ObjectManager", "InterfacesRemoved"), ("org.freedesktop.DBus.Properties", "PropertiesChanged")] {
            subscriptions.append(Bus.system.subscribe(Self.service, nil, interface, signal) { [weak self] _ in self?.updateSoon() })
        }
        update()
    }
    private func updateSoon() {
        guard timer == nil else { return }
        timer = Application.shared.loop.schedule(after: 0.15) { [weak self] in self?.timer = nil; self?.update() }
    }
    public func update(_ done: @escaping () -> Void = {}) {
        Bus.system.call(Self.service, "/org/freedesktop/UDisks2", "org.freedesktop.DBus.ObjectManager", "GetManagedObjects", timeout: 10) { [self] result in
            let old = (all, jobs, hasLooked, exists)
            if case .success(let values) = result, let objects = values.first?.dictionary { (all, jobs, exists) = (Self.read(objects), Self.jobs(objects), true) } else { (all, jobs, exists) = ([], [], false) }
            hasLooked = true
            if old != (all, jobs, hasLooked, exists) { observers.tell() }
            done()
        }
    }

    // MARK: Reading

    private static func bytes(_ value: BusValue?) -> String {
        if let data = value?.data { return String(decoding: data.prefix { $0 != 0 }, as: UTF8.self) }
        return String(decoding: (value?.items ?? []).compactMap(\.int).prefix { $0 != 0 }.map { UInt8(truncatingIfNeeded: $0) }, as: UTF8.self)
    }
    static func jobs(_ objects: [String: BusValue]) -> [Job] {
        objects.values.compactMap { $0.dictionary[prefix + "Job"]?.dictionary }.map { job in
            Job(objects: job["Objects"]?.items.compactMap(\.string) ?? [], operation: job["Operation"]?.string ?? "", progress: job["ProgressValid"]?.bool == true ? job["Progress"]?.number : nil)
        }
    }
    /// Where the system itself has its files.
    static func isSystem(_ mount: String) -> Bool { mount == "/" || ["/usr", "/boot", "/efi", "/var", "/home", "/etc"].contains { mount == $0 || mount.hasPrefix($0 + "/") } }
    /// Parts that belong to a system: for starting it, and its read-only halves.
    private static let systemTypes: Set = ["c12a7328-f81f-11d2-ba4b-00a0c93ec93b", "21686148-6449-6e6f-744e-656564454649", "bc13c2ff-59e6-4262-a352-b275fd6f7172",
                                           "8484680c-9521-48c6-9c11-b0720656f69e", "77ff5f63-e7b6-4633-acf4-1565b864c0e6", "b0e01050-ee5f-4390-949a-9101b17104e9", "6e11a4e7-fbca-4ded-b9e9-e1a512bb664e"]

    /// Parts that hold nothing of a person: what starts a computer, and systems that come as a picture.
    public static func isForSystem(type: String, format: String) -> Bool {
        systemTypes.contains(type.lowercased()) || ["0xef", "de94bba4-06d1-4d40-a16a-bfd50179d6ac", "e3c9e316-0b5c-4db8-817d-f92df00215ae"].contains(type.lowercased()) || ["erofs", "squashfs"].contains(format)
    }

    public static func read(_ objects: [String: BusValue]) -> [DiskNode] {
        let blocks = objects.filter { $0.value.dictionary[prefix + "Block"] != nil }.mapValues(\.dictionary)
        func drive(_ path: String) -> [String: BusValue] { objects[path]?.dictionary[prefix + "Drive"]?.dictionary ?? [:] }

        func node(_ path: String, _ kind: DiskNode.Kind) -> DiskNode? {
            guard let faces = blocks[path], let block = faces[prefix + "Block"]?.dictionary else { return nil }
            let device = bytes(block["PreferredDevice"]), label = block["IdLabel"]?.string ?? "", part = faces[prefix + "Partition"]?.dictionary, system = faces[prefix + "Filesystem"]?.dictionary
            var out = DiskNode(id: path, kind: kind, device: device, name: "", size: Int64(block["Size"]?.int ?? 0))
            (out.format, out.version, out.uuid, out.label) = (block["IdType"]?.string ?? "", block["IdVersion"]?.string ?? "", block["IdUUID"]?.string ?? "", label)
            (out.isReadOnly, out.hasFiles, out.isEncrypted) = (block["ReadOnly"]?.bool == true, system != nil, faces[prefix + "Encrypted"] != nil)
            out.mounts = (system?["MountPoints"]?.items ?? []).map { bytes($0) }
            out.drive = block["Drive"]?.string.flatMap { $0 == "/" ? nil : $0 } ?? ""
            out.isProtected = out.mounts.contains(where: isSystem) || faces[prefix + "Swapspace"]?.dictionary["Active"]?.bool == true
            if let part {
                (out.offset, out.number, out.partType, out.isContainer) = (Int64(part["Offset"]?.int ?? 0), part["Number"]?.int ?? 0, part["Type"]?.string ?? "", part["IsContainer"]?.bool == true)
                if out.number == 0 { out.number = 1 }
            }
            let partName = part?["Name"]?.string ?? ""
            out.name = !label.isEmpty ? label : !partName.isEmpty ? partName : kind == .part ? tr("Part \(out.number)") : kind == .unlocked ? tr("Unlocked Disk") : tr("Disk")
            // Inside of an encrypted one.
            if out.isEncrypted {
                let open = faces[prefix + "Encrypted"]?.dictionary["CleartextDevice"]?.string ?? "/"
                if let inner = open == "/" ? nil : node(open, .unlocked) { out.children = [inner]; if label.isEmpty, inner.name != "Unlocked Disk" { out.name = inner.name } }
            }
            if out.kind != .part, out.kind != .unlocked, let table = faces[prefix + "PartitionTable"]?.dictionary {
                out.table = table["Type"]?.string ?? ""
                out.children += blocks.keys.filter { blocks[$0]?[prefix + "Partition"]?.dictionary["Table"]?.string == path }.compactMap { node($0, .part) }.sorted { ($0.offset, $0.number) < ($1.offset, $1.number) }
            }
            if out.children.contains(where: \.isProtected) {
                out.isProtected = true
                for i in out.children.indices where systemTypes.contains(out.children[i].partType.lowercased()) { out.children[i].isProtected = true }
            }
            return out
        }

        var all: [DiskNode] = []
        for (path, faces) in blocks {
            guard let block = faces[prefix + "Block"]?.dictionary, (block["Size"]?.int ?? 0) > 0, faces[prefix + "Partition"] == nil, (block["CryptoBackingDevice"]?.string ?? "/") == "/" else { continue }
            let drivePath = block["Drive"]?.string ?? "/", facts = drive(drivePath)
            if let loop = faces[prefix + "Loop"]?.dictionary {
                let file = bytes(loop["BackingFile"])
                guard !file.isEmpty, var out = node(path, .image) else { continue }
                (out.file, out.canEject, out.isExternal) = (file, true, true)
                out.name = (file as NSString).lastPathComponent
                out.facts = [(tr("File"), file)]
                all.append(out)
            } else if !facts.isEmpty, var out = node(path, .drive) {
                let bus = facts["ConnectionBus"]?.string ?? "", model = facts["Model"]?.string ?? "", vendor = facts["Vendor"]?.string ?? "", removable = facts["Removable"]?.bool == true
                out.isExternal = ["usb", "sdio", "ieee1394"].contains(bus) || removable
                out.canEject = facts["Ejectable"]?.bool == true || facts["CanPowerOff"]?.bool == true || removable
                let title = model.isEmpty || model.lowercased().hasPrefix(vendor.lowercased()) ? model : vendor + " " + model
                out.name = title.trimmingCharacters(in: .whitespaces).isEmpty ? tr("\(FileSize.text(out.size)) Disk") : title.trimmingCharacters(in: .whitespaces)
                let turns = facts["RotationRate"]?.int ?? -1
                out.facts = [(tr("Connected by"), ["usb": "USB", "sdio": tr("SD card"), "ieee1394": "FireWire"][bus] ?? (path.contains("nvme") ? "NVMe" : objects[drivePath]?.dictionary[prefix + "Drive.Ata"] != nil ? "SATA" : tr("Inside"))),
                             (tr("Kind"), turns > 0 ? tr("Hard disk, \(turns) turns a minute") : facts["Optical"]?.bool == true ? tr("Disc") : turns == 0 ? tr("Solid state") : ""), (tr("Serial number"), facts["Serial"]?.string ?? ""), (tr("Firmware"), facts["Revision"]?.string ?? "")].filter { !$0.1.isEmpty }
                if let ata = objects[drivePath]?.dictionary[prefix + "Drive.Ata"]?.dictionary, ata["SmartSupported"]?.bool == true, (ata["SmartUpdated"]?.int ?? 0) > 0 {
                    out.facts.append((tr("Health"), ata["SmartFailing"]?.bool == true ? tr("About to fail. Copy what is on it.") : tr("Good")))
                } else if let nvme = objects[drivePath]?.dictionary[prefix + "NVMe.Controller"]?.dictionary, (nvme["SmartUpdated"]?.int ?? 0) > 0 {
                    out.facts.append((tr("Health"), nvme["SmartCriticalWarning"]?.items.isEmpty == false ? tr("About to fail. Copy what is on it.") : tr("Good")))
                }
                all.append(out)
            }
        }
        return all.sorted { ($0.isExternal ? 1 : 0, $0.kind == .image ? 1 : 0, $0.device) < ($1.isExternal ? 1 : 0, $1.kind == .image ? 1 : 0, $1.device) }
    }
}

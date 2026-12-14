import Foundation
import Testing
@testable import DiskUtility
import LarkspurSystem

struct DiskTests {
    @Test func names() {
        #expect(Format.exfat.problem("Holiday") == nil && Format.exfat.problem("A name that is too long") != nil && Format.exfat.problem("a/b") != nil && Format.ntfs.problem("What?") != nil)
        #expect(Format.vfat.problem("Über") != nil && Format.ext4.problem("ÜÜÜÜÜÜÜÜÜ") != nil && Format.btrfs.problem("ÜÜÜÜÜÜÜÜÜ") == nil && Format.vfat.label("Stick") == "STICK")
        #expect(Format.title("crypto_LUKS", "2") == "Encrypted (LUKS2)" && Format.title("") == "Not formatted" && Format.title("jfs") == "jfs")
    }
    @Test func sizes() {
        #expect(SizeText.read("20 GB") == 20_000_000_000 && SizeText.read(" 1,5tb") == 1_500_000_000_000 && SizeText.read("500m") == 500_000_000 && SizeText.read("7") == 7_000_000_000)
        #expect(SizeText.read("") == nil && SizeText.read("-3") == nil && SizeText.read("3 parsecs") == nil && SizeText.read("0") == nil)
    }
    private func object(_ faces: [String: [String: BusValue]]) -> BusValue {
        .array("{sa{sv}}", faces.map { face, values in .entry(.string("org.freedesktop.UDisks2." + face), .array("{sv}", values.map { .entry(.string($0), .variant($1)) })) })
    }
    private func bytes(_ text: String) -> BusValue { .bytes(Data(text.utf8) + [0]) }
    private var computer: [String: BusValue] {
        func part(_ offset: UInt64, _ number: UInt32, _ type: String) -> [String: BusValue] { ["Table": .path("/b/sda"), "Offset": .uint64(offset), "Number": .uint32(number), "Type": .string(type)] }
        return [
            "/d/one": object(["Drive": ["Model": .string("Fast 1"), "Vendor": .string("Acme"), "ConnectionBus": .string("")]]),
            "/d/two": object(["Drive": ["Model": .string("Stick"), "ConnectionBus": .string("usb"), "Removable": .bool(true)]]),
            "/b/sda": object(["Block": ["Size": .uint64(100 << 30), "Drive": .path("/d/one"), "PreferredDevice": bytes("/dev/sda")], "PartitionTable": ["Type": .string("gpt")]]),
            "/b/sda1": object(["Block": ["Size": .uint64(1 << 30), "Drive": .path("/d/one"), "IdType": .string("vfat"), "IdLabel": .string("ESP")], "Partition": part(1 << 20, 1, "c12a7328-f81f-11d2-ba4b-00a0c93ec93b"), "Filesystem": ["MountPoints": .array("ay", [])]]),
            "/b/sda2": object(["Block": ["Size": .uint64(50 << 30), "Drive": .path("/d/one"), "IdType": .string("crypto_LUKS"), "IdVersion": .string("2")], "Partition": part((1 << 30) + (1 << 20), 2, "4f68bce3-e8cd-4db1-96e7-fbcaf984b709"), "Encrypted": ["CleartextDevice": .path("/b/dm0")]]),
            "/b/dm0": object(["Block": ["Size": .uint64(50 << 30), "CryptoBackingDevice": .path("/b/sda2"), "IdType": .string("btrfs"), "IdLabel": .string("Larkspur")], "Filesystem": ["MountPoints": .array("ay", [bytes("/")])]]),
            "/b/sda3": object(["Block": ["Size": .uint64(10 << 30), "Drive": .path("/d/one"), "IdType": .string("ext4"), "IdLabel": .string("Data")], "Partition": part(60 << 30, 3, "0fc63daf-8483-4772-8e79-3d69d8477de4"), "Filesystem": ["MountPoints": .array("ay", [])]]),
            "/b/sdb": object(["Block": ["Size": .uint64(8 << 30), "Drive": .path("/d/two"), "IdType": .string("exfat"), "IdLabel": .string("Trip"), "PreferredDevice": bytes("/dev/sdb")], "Filesystem": ["MountPoints": .array("ay", [bytes("/media/me/Trip")])]]),
            "/b/loop0": object(["Block": ["Size": .uint64(0), "Drive": .path("/")], "Loop": ["BackingFile": bytes("")]]),
        ]
    }
    @Test func tree() throws {
        let all = DiskTree.read(computer)
        try #require(all.count == 2)
        #expect(all.map(\.name) == ["Acme Fast 1", "Stick"] && all.map(\.isExternal) == [false, true] && all[1].mounts == ["/media/me/Trip"] && all[1].canEject)
        let parts = all[0].children
        #expect(parts.map(\.name) == ["ESP", "Larkspur", "Data"] && parts[1].children.first?.kind == .unlocked)
    }
    /// The disk that the system is on, all that leads to it and what starts it stay.
    @Test func protection() throws {
        let disk = try #require(DiskTree.read(computer).first)
        #expect(disk.isProtected && disk.children.map(\.isProtected) == [true, true, false] && disk.children[1].children[0].isProtected)
        #expect(DiskTree.read(computer)[1].isProtected == false)
    }
    @Test func gaps() throws {
        let gaps = try #require(DiskTree.read(computer).first).gaps
        #expect(gaps.count == 2 && gaps[0].offset == (51 << 30) + (1 << 20) && gaps[0].size == (9 << 30) - (1 << 20) && gaps[1].offset == 70 << 30 && gaps[1].size == (30 << 30) - (1 << 20))
    }
    @Test func copies() throws {
        let folder = NSTemporaryDirectory() + "disks-\(getpid())", a = folder + "/a", b = folder + "/b"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: folder) }
        var data = Data(count: 9 << 20); data[5] = 7; data[(6 << 20) + 3] = 9
        try data.write(to: URL(fileURLWithPath: a))
        let from = open(a, O_RDONLY), to = open(b, O_WRONLY | O_CREAT, 0o600)
        #expect(Work.copy(from: from, to: to, size: Int64(data.count), skipsEmpty: true) { _ in } == nil)
        #expect(Work.copy(from: from, to: to, size: Int64(data.count) + 1, skipsEmpty: true) { _ in } != nil)
        close(from); close(to)
        #expect(try Data(contentsOf: URL(fileURLWithPath: b)).prefix(data.count) == data)
    }
}

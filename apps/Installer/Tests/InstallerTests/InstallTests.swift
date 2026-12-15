import Foundation
import Testing
@testable import InstallWork

@Suite struct InstallTests {
    func order(_ change: (inout Order) -> Void = { _ in }) -> Order {
        var order = Order(disk: "/dev/nvme0n1", fingerprint: "x", recoveryKey: RecoveryKey.make(), user: .init(name: "sam", fullName: "Sam Miller", password: "a b:c'\"$ and more"), computer: "sams-pc", timeZone: "America/Argentina/Buenos_Aires")
        change(&order)
        return order
    }

    @Test func refusesStrangeOrders() {
        #expect(order().trouble == nil)
        for change: (inout Order) -> Void in [
            { $0.disk = "/dev/../etc/passwd" }, { $0.disk = "--help" }, { $0.user.name = "Sam" }, { $0.user.name = "-r" }, { $0.user.name = "sam\nroot" }, { $0.user.fullName = "a:0:0" },
            { $0.user.password = "one\nroot:two" }, { $0.user.password = "" }, { $0.computer = "-x" }, { $0.computer = "a b" }, { $0.language = "$(id)" }, { $0.keyboard = "us\"\nX=1" },
            { $0.timeZone = "../../etc/shadow" }, { $0.timeZone = "/etc" }, { $0.recoveryKey = "short" },
            // Short ones need the chip, and the chip needs something to protect.
            { $0.user.password = "elevenchars" }, { $0.usesChip = true; $0.user.password = "five5" }, { $0.recoveryKey = nil; $0.usesChip = true }, { $0.recoveryDrive = RecoveryDrive(path: "/dev/../x", id: "", title: "", size: 0) },
        ] { #expect(order(change).trouble != nil) }
    }

    @Test func shortPasswordsWithTheChip() {
        #expect(order { $0.usesChip = true; $0.user.password = "lark42" }.trouble == nil && order { $0.recoveryKey = nil; $0.user.password = "lark42" }.trouble == nil)
    }

    @Test func recoveryKeys() {
        let keys = Set((0..<100).map { _ in RecoveryKey.make() })
        #expect(keys.count == 100 && keys.allSatisfy { RecoveryKey.isOne($0) && $0.count == 71 })
        #expect(!RecoveryKey.isOne("") && !RecoveryKey.isOne(RecoveryKey.make() + "-") && !RecoveryKey.isOne(String(repeating: "a", count: 71)))
    }

    let json = Data(#"""
    {"blockdevices":[
      {"path":"/dev/sda","type":"disk","size":16000000000,"model":"USB_Stick","serial":"1","tran":"usb","rm":true,"ro":false,"pttype":"gpt","mountpoints":[null],"children":[
        {"path":"/dev/sda1","type":"part","size":1000,"model":null,"parttype":"C12A7328-F81F-11D2-BA4B-00A0C93EC93B","partlabel":"esp","partuuid":"a","fstype":"vfat","label":"ESP","mountpoints":[null]},
        {"path":"/dev/sda2","type":"part","size":1000,"parttype":"x","partlabel":"larkspur_1","partuuid":"b","fstype":"erofs","mountpoints":[null],"children":[{"path":"/dev/mapper/usr","type":"crypt","size":1000,"mountpoints":["/usr"]}]}]},
      {"path":"/dev/nvme0n1","type":"disk","size":512000000000,"model":"Fast SSD","serial":"2","tran":"nvme","rm":false,"ro":false,"pttype":"gpt","mountpoints":[null],"children":[
        {"path":"/dev/nvme0n1p1","type":"part","size":1000,"parttype":"c12a7328-f81f-11d2-ba4b-00a0c93ec93b","partlabel":"EFI","partuuid":"c","fstype":"vfat","mountpoints":[null]},
        {"path":"/dev/nvme0n1p3","type":"part","size":1000,"parttype":"ebd0a0a2-b9e5-4433-87c0-68b6b72699c7","partlabel":"Basic data partition","partuuid":"d","fstype":"BitLocker","mountpoints":[null]}]},
      {"path":"/dev/sdb","type":"disk","size":2000000000,"model":null,"rm":true,"ro":false,"mountpoints":[null]},
      {"path":"/dev/loop0","type":"loop","size":100,"mountpoints":["/x"]},{"path":"/dev/sr0","type":"rom","size":100,"mountpoints":[null]}]}
    """#.utf8)

    @Test func readsDisks() {
        let disks = Disk.read(json)
        #expect(disks.map(\.path) == ["/dev/sda", "/dev/nvme0n1", "/dev/sdb"])
        #expect(disks[0].isOurs && disks[0].trouble != nil && disks[0].title == "USB Stick" && disks[0].systems == ["Larkspur"])
        #expect(!disks[1].isOurs && disks[1].trouble == nil && disks[1].systems == ["Windows"] && disks[1].parts.map(\.title) == ["Start partition", "Windows, encrypted"])
        #expect(disks[2].trouble == "This disk is too small." && disks[2].parts.isEmpty)
        var changed = disks[1]; changed.parts[1].label = "New"
        #expect(changed.fingerprint != disks[1].fingerprint)
        #expect(Disk.read(Data("no".utf8)).isEmpty)
    }

    @Test func knowsWhereItFits() {
        func part(_ n: Int, _ start: Int64, _ size: Int64, _ type: String = "ebd0a0a2-b9e5-4433-87c0-68b6b72699c7", _ name: String = "") -> Disk.Part {
            .init(path: "/dev/a\(n)", start: start * 1_000_000_000, size: size * 1_000_000_000, type: type, name: name, fileSystem: "", label: "", mounts: [], id: "\(n)")
        }
        let root = "4f68bce3-e8cd-4db1-96e7-fbcaf984b709"
        func disk(_ parts: [Disk.Part], table: String = "gpt") -> Disk { Disk(path: "/dev/a", size: 500_000_000_000, model: "", connection: "", isRemovable: false, isReadOnly: false, serial: "", table: table, parts: parts, isOurs: false) }
        let start = part(1, 0, 1, Disk.startType), windows = part(2, 1, 300), end = part(3, 490, 10)
        #expect(disk([start, windows, end]).room(.freeSpace) == 189_000_000_000 && disk([start, windows, end]).room(.replaceOld) == nil && disk([]).room(.wholeDisk) == 500_000_000_000)
        // No room, no start partition, an old table, or a Linux whose parts could be mistaken for ours.
        #expect(disk([start, part(2, 1, 480)]).room(.freeSpace) == nil && disk([windows]).room(.freeSpace) == nil && disk([start, windows], table: "dos").room(.freeSpace) == nil && disk([start, part(2, 1, 50, root, "fedora")]).room(.freeSpace) == nil)
        let old = disk([start, windows, part(4, 301, 10, root, "larkspur"), part(5, 311, 100, "8484680c-9521-48c6-9c11-b0720656f69e", "_empty"), end])
        #expect(old.room(.freeSpace) == nil && old.room(.replaceOld) == 189_000_000_000 && old.parts.filter(\.isOfLarkspur).count == 2)
        var moved = old; moved.parts[1].start += 1
        #expect(moved.fingerprint != old.fingerprint)
    }

    @Test func findsWhatWasMade() throws {
        let made = try Work.made(Data(#"[{"type":"esp","label":"larkspur-start","node":"/dev/a1","x":1},{"type":"usr-arm64","label":"larkspur_1","node":"/dev/a2"},{"type":"usr-arm64-verity","label":"larkspur_1","node":"/dev/a3"},{"type":"usr-arm64","label":"_empty","node":"/dev/a4"},{"type":"root-arm64","label":"larkspur","node":"/dev/a6"}]"#.utf8))
        #expect(made["larkspur-start", "esp"] == "/dev/a1" && made["larkspur_1", "usr"] == "/dev/a2" && made["larkspur_1", "usr-verity"] == "/dev/a3" && made["larkspur", "root"] == "/dev/a6" && made["larkspur-start", "xbootldr"] == nil)
        #expect(throws: Trouble.self) { try Work.made(Data("{}".utf8)) }
    }

    @Test func startsTheRightSystem() {
        #expect(Work.option("usrhash", in: "quiet usrhash=abc root=tmpfs\n") == "abc" && Work.option("usrhash", in: "xusrhash=abc") == nil)
        let text = Work.entryText(.init(linux: "/x/vmlinuz", initrds: ["/a", "/b"]), hash: "abc", version: "1")
        #expect(text.contains("initrd /larkspur/1/initrd-0\ninitrd /larkspur/1/initrd-1\ninitrd /larkspur/settings.initrd\noptions usrhash=abc rw ") && !text.contains("larkspur.live") && !text.contains("tmpfs"))
    }

    @Test func smallArchivesAreReadByOthers() throws {
        let archive = Work.archive(["etc/vconsole.conf": Data("XKBLAYOUT=de\n".utf8), "etc/x": Data()])
        #expect(try String(decoding: Tool.run(["bsdtar", "-tf", "-"], secret: archive), as: UTF8.self) == "etc\netc/vconsole.conf\netc/x\n")
        #expect(try String(decoding: Tool.run(["bsdtar", "-xOf", "-", "etc/vconsole.conf"], secret: archive), as: UTF8.self) == "XKBLAYOUT=de\n")
    }

    @Test func secretsGoThroughAPipe() throws {
        #expect(try Tool.run(["cat"], secret: Data("hidden".utf8)) == Data("hidden".utf8))
        #expect(throws: Trouble.self) { try Tool.run(["false"]) }
        let large = try Tool.run(["head", "-c", "3000000", "/dev/zero"])
        #expect(large.count == 3_000_000)
    }
    /// The setting for an encrypted Windows stops the firmware of some ARM computers, so it is only there with Windows.
    @Test func startMenuSettings() {
        #expect(Work.loaderSettings(.wholeDisk, hasWindows: true) == "timeout 0\ndefault larkspur_*\neditor no\n")
        #expect(Work.loaderSettings(.freeSpace, hasWindows: false) == "timeout 5\ndefault larkspur_*\neditor no\n")
        #expect(Work.loaderSettings(.freeSpace, hasWindows: true).hasSuffix("reboot-for-bitlocker yes\n"))
    }
}

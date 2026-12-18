import Foundation
import LarkspurLanguage

/// Puts the system that is running on a disk of this computer. Needs the
/// administrator's rights, and runs where nothing but this is done.
public final class Work {
    private let order: Order, tell: (News) -> Void, fm = FileManager.default
    private let folder: String
    private var target: String { folder + "/target" }
    private var start: String { folder + "/start" }
    private var stick: String { folder + "/stick" }
    private static let volume = "larkspur-target"
    /// On a disk that something else keeps its place on: which parts were there.
    private var before: (disk: String, ids: Set<String>)?
    private var hasChangedDisk = false, isOpen = false, mounts: [String] = []

    public init(_ order: Order, folder: String = "/run/larkspur-install", tell: @escaping (News) -> Void) { (self.order, self.folder, self.tell) = (order, folder, tell) }

    public func run() {
        do {
            defer { tidy() }
            try go()
        } catch {
            // So that the space is free again for another try.
            if let before, let disk = (try? Disk.all())?.first(where: { $0.path == before.disk }) { _ = try? remove(disk.parts.filter { !before.ids.contains($0.id) && $0.isOfLarkspur }, from: disk) }
            tell(News(trouble: (error as? Trouble)?.message ?? error.localizedDescription, hasChangedDisk: hasChangedDisk))
            return
        }
        tell(News(step: .finishing, part: 1, isDone: true))
    }

    private func go() throws {
        // --- Nothing is changed here.
        tell(News(step: .checking, part: 0))
        if let trouble = order.trouble { throw Trouble(trouble) }
        guard getuid() == 0 else { throw Trouble(tr("Installing needs the administrator’s rights.")) }
        let words = ((try? String(contentsOfFile: "/proc/cmdline", encoding: .utf8)) ?? "").split(whereSeparator: \.isWhitespace)
        guard words.contains("larkspur.live") else { throw Trouble(tr("Larkspur can only be installed from its USB stick.")) }
        guard fm.fileExists(atPath: "/sys/firmware/efi") else { throw Trouble(tr("This computer was not started with UEFI. Choose the entry for the USB stick that begins with “UEFI” in its start menu.")) }
        let disks = try Disk.all()
        guard let disk = disks.first(where: { $0.path == order.disk }) else { throw Trouble(tr("The disk is no longer there.")) }
        guard disk.fingerprint == order.fingerprint else { throw Trouble(tr("The disk is not the one that was chosen, or it has changed meanwhile.")) }
        if let trouble = disk.trouble { throw Trouble(trouble) }
        guard disk.room(order.place) != nil else { throw Trouble(tr("There is not enough free space for Larkspur on this disk.")) }
        guard let ours = disks.first(where: \.isOurs), let source = ours.parts.first(where: { $0.type == Disk.startType }) else { throw Trouble(tr("The disk that Larkspur was started from was not found.")) }
        let users = (try? String(contentsOfFile: "/usr/lib/larkspur/system/etc/passwd", encoding: .utf8)) ?? ""
        if users.split(separator: "\n").contains(where: { $0.hasPrefix(order.user.name + ":") }) { throw Trouble(tr("The system itself uses the account name “\(order.user.name)”. Choose another one.")) }
        guard let hash = Self.option("usrhash", in: (try? String(contentsOfFile: "/proc/cmdline", encoding: .utf8)) ?? "") else { throw Trouble(tr("This system cannot tell whether it is complete.")) }
        try? fm.removeItem(atPath: folder)
        try fm.createDirectory(atPath: folder + "/parts", withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // The system may have opened it itself.
        if let place = source.mounts.first { try mount(place, stick, ["--bind"]) } else { try mount(source.path, stick, ["-o", "ro"]) }
        let entry = try Self.entry(in: stick + "/loader/entries")
        let version = try Self.version()
        if order.place != .wholeDisk { try lookAtTheirStart(disk) }
        if order.usesChip { try DiskKeys.tryChip(in: folder) }
        if let drive = order.recoveryDrive {
            guard RecoveryDrive.all(in: disks, except: disk).contains(where: { $0.path == drive.path && $0.id == drive.id }) else { throw Trouble(tr("The recovery drive is no longer there.")) }
        }

        // --- From here on the disk is another one.
        tell(News(step: .partitioning, part: 0.02))
        // This one only opens the disk until the real ones are in.
        let key = folder + "/key"
        var random = SystemRandomNumberGenerator()
        let temporary = Data((0..<64).map { _ in UInt8.random(in: 0...255, using: &random) })
        guard fm.createFile(atPath: key, contents: temporary, attributes: [.posixPermissions: 0o600]) else { throw Trouble(tr("There is no memory left.")) }
        for (name, text) in Self.parts(version: version, isAlone: order.place == .wholeDisk) {
            try text.write(toFile: "\(folder)/parts/\(name).conf", atomically: true, encoding: .utf8)
        }
        let copied = Self.size(of: "/usr") ?? 4 << 30, written = Self.written(to: disk.path)
        if order.place != .wholeDisk { before = (disk.path, Set(disk.parts.filter { !$0.isOfLarkspur }.map(\.id))) }
        hasChangedDisk = true
        if order.place == .replaceOld { try remove(disk.parts.filter(\.isOfLarkspur), from: disk) }
        let said = try Tool.run(["systemd-repart", "--dry-run=no", "--empty=\(order.place == .wholeDisk ? "force" : "refuse")", "--definitions=\(folder)/parts", "--key-file=\(key)", "--json=short", "--no-pager", disk.path]) { [self] in
            let part = min(1, Double(Self.written(to: disk.path) - written) / Double(copied))
            tell(News(step: part > 0.01 ? .copying : .partitioning, part: 0.02 + 0.6 * part))
        }
        let made = try Self.made(said)
        guard let system = made["larkspur_\(version)", "usr"], let sums = made["larkspur_\(version)", "usr-verity"], let home = made["larkspur", "root"] else { throw Trouble(tr("The disk was divided, but not as it should be.")) }
        guard let boot = made["larkspur-start", "esp"] ?? made["larkspur-start", "xbootldr"] else { throw Trouble(tr("The start partition is missing.")) }
        try Tool.run(["udevadm", "settle", "--timeout=30"])
        // Sticks go bad, and so do disks.
        tell(News(step: .copying, part: 0.64))
        do { try Tool.run(["veritysetup", "verify", system, sums, hash]) } catch { throw Trouble(tr("The system did not arrive on the disk as it should. The disk or the USB stick may be damaged.")) }

        // The volume is always in the form of an encrypted one. If nobody wants
        // that, its key lies open next to it, and it can be locked later at once.
        let lock = try DiskLock(home, folder: folder + "/lock")
        if let recovery = order.recoveryKey {
            tell(News(step: .encrypting, part: 0.78))
            try lock.add(Data(recovery.utf8), DiskLock.recovery, master: key, isRandom: true)
            if let drive = order.recoveryDrive { try lock.addDrive(drive, computer: order.computer, master: key) }
            try lock.addPassword(order.user.password, master: key, usesChip: order.usesChip)
            try DiskKeys.open(home, as: Self.volume, password: order.user.password, usesChip: order.usesChip)
        } else { try DiskKeys.open(home, as: Self.volume, password: try lock.leaveOpen(master: key), usesChip: false) }
        isOpen = true
        // Another one works, so the first key can go.
        try Tool.run(["cryptsetup", "luksRemoveKey", "--batch-mode", home, key])
        unlink(key)

        tell(News(step: .settingUp, part: 0.84))
        try mount("/dev/mapper/" + Self.volume, target, ["-o", "noatime,compress=zstd:1"])
        try fm.createDirectory(atPath: target + "/usr", withIntermediateDirectories: true)
        try mount("/usr", target + "/usr", ["--bind"])
        try Tool.run(["/usr/lib/larkspur/bin/larkspur-root", target])
        mounts.append(target + "/etc")
        for part in ["dev", "proc"] { try mount("/" + part, "\(target)/\(part)", ["--bind"]) }
        try setUp()

        tell(News(step: .starting, part: 0.92))
        try mount(boot, start)
        try makeStartable(entry, hash: hash, version: version, disk: disk, boot: boot)
        tell(News(step: .finishing, part: 0.97))
    }

    // MARK: Next to another system

    private var theirs: String { folder + "/programs" }
    private func start(of disk: Disk) throws -> Disk.Part {
        guard let part = disk.parts.first(where: { $0.type == Disk.startType }) else { throw Trouble(tr("The start partition of the other system was not found.")) }
        return part
    }
    /// Before anything is changed: our programs have to fit in there.
    private func lookAtTheirStart(_ disk: Disk) throws {
        let part = try start(of: disk), needed = Self.size(ofFolder: stick + "/EFI/BOOT") + (1 << 20)
        try mount(part.path, theirs, ["-o", "ro"])
        var info = statvfs()
        guard statvfs(theirs, &info) == 0 else { throw Trouble(tr("The start partition of the other system can’t be read.")) }
        let free = Int64(UInt64(info.f_bavail) * UInt64(info.f_frsize)) + Self.size(ofFolder: theirs + "/EFI/larkspur")
        guard free >= needed else { throw Trouble(tr("The start partition of the other system is full.")) }
        try Tool.run(["umount", theirs])
        mounts.removeAll { $0 == theirs }
    }
    private static func size(ofFolder folder: String) -> Int64 {
        let files = FileManager.default.enumerator(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: [.fileSizeKey])?.allObjects as? [URL] ?? []
        return files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }
    private func remove(_ parts: [Disk.Part], from disk: Disk) throws {
        guard !parts.isEmpty else { return }
        let numbers = try parts.map { try Self.number(of: $0.path) }
        try Tool.run(["sfdisk", "--quiet", "--no-tell-kernel", "--delete", disk.path] + numbers)
        for number in numbers { _ = try? Tool.run(["partx", "--delete", "--nr", number, disk.path]) }
        try Tool.run(["udevadm", "settle", "--timeout=30"])
    }
    private static func number(of part: String) throws -> String {
        try String(contentsOfFile: "/sys/class/block/\((part as NSString).lastPathComponent)/partition", encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// Our start menu knows Windows by itself, and others by a file for each.
    static func otherEntries(in folder: String) -> [String: String] {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).sorted(), ours = ["larkspur", "boot", "microsoft", "systemd", "linux", "apple", "tools"]
        var out: [String: String] = [:]
        for name in names where !ours.contains(name.lowercased()) && name.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil {
            let files = (try? FileManager.default.contentsOfDirectory(atPath: folder + "/" + name)) ?? []
            guard let file = ["shim", "grub"].lazy.compactMap({ start in files.first { $0.lowercased().hasPrefix(start) && $0.lowercased().hasSuffix(".efi") } }).first else { continue }
            out["other-\(name.lowercased()).conf"] = "title \(name.prefix(1).uppercased() + name.dropFirst())\nsort-key zz-\(name.lowercased())\nefi /EFI/\(name)/\(file)\n"
        }
        return out
    }

    // MARK: Parts of the disk

    static func parts(version: String, isAlone: Bool) -> [(String, String)] {
        let system = "SizeMinBytes=8G\nSizeMaxBytes=8G\n", sums = "SizeMinBytes=128M\nSizeMaxBytes=128M\n"
        // Another system's start partition is often too small for our kernels, so there they have one of their own.
        return [("00-start", "[Partition]\nType=\(isAlone ? "esp" : "xbootldr")\nLabel=larkspur-start\nFormat=vfat\nSizeMinBytes=1G\nSizeMaxBytes=1G\n"),
                ("10-a", "[Partition]\nType=usr\nLabel=larkspur_\(version)\nCopyBlocks=auto\nReadOnly=yes\n" + system),
                ("11-a-sums", "[Partition]\nType=usr-verity\nLabel=larkspur_\(version)\nCopyBlocks=auto\nReadOnly=yes\n" + sums),
                ("20-b", "[Partition]\nType=usr\nLabel=_empty\n" + system),
                ("21-b-sums", "[Partition]\nType=usr-verity\nLabel=_empty\n" + sums),
                ("30-larkspur", "[Partition]\nType=root\nLabel=larkspur\nFormat=btrfs\nMakeDirectories=/home /.snapshots\nSubvolumes=/home /.snapshots\nSizeMinBytes=10G\nEncrypt=key-file\n")]
    }
    fileprivate struct Made: Decodable { var type: String, label: String, node: String }
    struct MadeParts {
        fileprivate var all: [Made]
        subscript(label: String, type: String) -> String? { all.first { $0.label == label && ($0.type == type || $0.type.hasPrefix(type + "-") && !$0.type.hasSuffix("-verity") || type.hasSuffix("-verity") && $0.type.hasPrefix("usr-") && $0.type.hasSuffix("-verity")) }?.node }
    }
    static func made(_ json: Data) throws -> MadeParts {
        guard let parts = try? JSONDecoder().decode([Made].self, from: json) else { throw Trouble(tr("It is not clear how the disk was divided.")) }
        return MadeParts(all: parts)
    }

    // MARK: The user's settings

    private func setUp() throws {
        func put(_ text: String, _ path: String, _ rights: Int = 0o644) throws {
            let file = target + path
            try fm.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try Data(text.utf8).write(to: URL(fileURLWithPath: file))
            try fm.setAttributes([.posixPermissions: rights], ofItemAtPath: file)
        }
        try put(order.computer + "\n", "/etc/hostname")
        try put("127.0.0.1 localhost\n127.0.1.1 \(order.computer)\n::1 localhost ip6-localhost ip6-loopback\n", "/etc/hosts")
        try put("LANG=\(order.language)\n", "/etc/locale.conf")
        try put("LANG=\(order.language)\n", "/etc/default/locale")
        try put("XKBMODEL=\"pc105\"\nXKBLAYOUT=\"\(order.keyboard)\"\nXKBVARIANT=\"\(order.keyboardVariant)\"\nXKBOPTIONS=\"\"\nBACKSPACE=\"guess\"\n", "/etc/default/keyboard")
        // Also for typing the password of the disk, before this file can be read.
        try put("KEYMAP=\(order.keyboard)\nXKBLAYOUT=\(order.keyboard)\nXKBVARIANT=\(order.keyboardVariant)\n", "/etc/vconsole.conf")
        guard fm.fileExists(atPath: "/usr/share/zoneinfo/" + order.timeZone) else { throw Trouble(tr("The time zone can’t be used.")) }
        try? fm.removeItem(atPath: target + "/etc/localtime")
        try fm.createSymbolicLink(atPath: target + "/etc/localtime", withDestinationPath: "/usr/share/zoneinfo/" + order.timeZone)
        try put(order.timeZone + "\n", "/etc/timezone")

        try Tool.run(["chroot", target, "useradd", "--create-home", "--user-group", "--shell", "/bin/bash", "--comment", order.user.fullName, "--groups", "sudo,lpadmin,netdev", order.user.name])
        try Tool.run(["chroot", target, "chpasswd"], secret: Data("\(order.user.name):\(order.user.password)\n".utf8))
        // Who opens the disk has typed this password already.
        if order.recoveryKey != nil { try put(order.user.name + "\n", "/etc/larkspur/automatic-login") }

        let networks = "/etc/NetworkManager/system-connections"
        if order.keepsNetworks {
            for name in (try? fm.contentsOfDirectory(atPath: networks)) ?? [] {
                guard let text = try? String(contentsOfFile: "\(networks)/\(name)", encoding: .utf8) else { continue }
                try put(text, "\(networks)/\(name)", 0o600)
            }
        }
    }

    // MARK: Starting

    struct Entry { var linux: String, initrds: [String] }
    static func entry(in folder: String) throws -> Entry {
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".conf") }.sorted()
        guard let file = files.last, let text = try? String(contentsOfFile: folder + "/" + file, encoding: .utf8) else { throw Trouble(tr("The USB stick has no system to start.")) }
        func values(_ key: String) -> [String] {
            text.split(separator: "\n").compactMap { line in
                let words = line.split(separator: " ", maxSplits: 1)
                return words.count == 2 && words[0] == key ? words[1].trimmingCharacters(in: .whitespaces) : nil
            }
        }
        guard let linux = values("linux").first, !values("initrd").isEmpty else { throw Trouble(tr("The USB stick has no system to start.")) }
        return Entry(linux: linux, initrds: values("initrd"))
    }
    static var usualOptions: String {
        "rw rootflags=noatime,compress=zstd:1 quiet splash plymouth.ignore-serial-consoles fbcon=map:9 loglevel=3 systemd.show_status=no systemd.tpm2_wait=false systemd.default_device_timeout_sec=infinity panic=15"
            + (hasTouchController ? " intremap=nosid" : "")
    }

    /// Intel's touch controller of the Surface Pro 7+ and 8 and others of their time sends its interrupts
    /// under another device's name, and the kernel refuses them unless it is told not to check that. On
    /// the USB stick the driver asks the controller instead, which is slower.
    static var hasTouchController: Bool {
        let ids: Set<String> = ["0x98d0", "0x98d1", "0xa0d0", "0xa0d1", "0x43d0", "0x43d1", "0x7ad8", "0x7ad9",
                                "0x51d0", "0x51d1", "0x54d0", "0x54d1", "0x7a58", "0x7a59"]
        let devices = (try? FileManager.default.contentsOfDirectory(atPath: "/sys/bus/pci/devices")) ?? []
        return devices.contains { name in
            let folder = URL(fileURLWithPath: "/sys/bus/pci/devices").appendingPathComponent(name)
            let read = { (file: String) in (try? String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) }
            return read("vendor") == "0x8086" && read("device").map(ids.contains) == true
        }
    }
    /// The same system, but the way it runs from the stick: in memory, without anything from the disk.
    static let recoveryFile = "larkspur-recovery.conf"
    static func recoveryText(_ entry: Entry, hash: String, version: String) -> String {
        entryText(entry, hash: hash, version: version, options: "root=tmpfs rootflags=size=75% larkspur.live larkspur.recovery systemd.swap=no systemd.tpm2_wait=false quiet splash plymouth.ignore-serial-consoles fbcon=map:9 loglevel=3 systemd.show_status=no")
            .replacingOccurrences(of: "title Larkspur\n", with: "title Larkspur Recovery\n").replacingOccurrences(of: "sort-key larkspur\n", with: "sort-key larkspur-recovery\n")
    }
    static func entryText(_ entry: Entry, hash: String, version: String, options: String? = nil) -> String {
        "title Larkspur\nversion \(version)\nsort-key larkspur\nlinux /larkspur/\(version)/vmlinuz\n"
            + entry.initrds.indices.map { "initrd /larkspur/\(version)/initrd-\($0)\n" }.joined()
            // Last, so that it wins: what only this computer knows before its disk is open.
            + "initrd /larkspur/settings.initrd\n"
            // Somebody may come back to the password after lunch.
            + "options usrhash=\(hash) \(options ?? usualOptions)\n"
    }

    /// A small archive as the kernel reads them (cpio, "newc").
    static func archive(_ files: [String: Data]) -> Data {
        var out = Data(), number = 0x4C61
        func add(_ name: String, _ mode: Int, _ data: Data) {
            number += 1
            let fields = [number, mode, 0, 0, 1, 0, data.count, 0, 0, 0, 0, name.utf8.count + 1, 0]
            out.append(Data(("070701" + fields.map { String(format: "%08X", $0) }.joined() + name + "\0").utf8))
            while out.count % 4 != 0 { out.append(0) }
            out.append(data)
            while out.count % 4 != 0 { out.append(0) }
        }
        for folder in Set(files.keys.map { ($0 as NSString).deletingLastPathComponent }).sorted() where !folder.isEmpty { add(folder, 0o040755, Data()) }
        for (name, data) in files.sorted(by: { $0.key < $1.key }) { add(name, 0o100644, data) }
        add("TRAILER!!!", 0, Data())
        return out
    }

    private func makeStartable(_ entry: Entry, hash: String, version: String, disk: Disk, boot: String) throws {
        let kernels = "\(start)/larkspur/\(version)"
        for folder in [kernels, start + "/loader/entries"] { try fm.createDirectory(atPath: folder, withIntermediateDirectories: true) }
        try fm.copyItem(atPath: stick + entry.linux, toPath: kernels + "/vmlinuz")
        for (n, initrd) in entry.initrds.enumerated() { try fm.copyItem(atPath: stick + initrd, toPath: "\(kernels)/initrd-\(n)") }
        try Self.archive(["etc/vconsole.conf": Data(contentsOf: URL(fileURLWithPath: target + "/etc/vconsole.conf"))]).write(to: URL(fileURLWithPath: start + "/larkspur/settings.initrd"))
        try Self.entryText(entry, hash: hash, version: version).write(toFile: "\(start)/loader/entries/larkspur_\(version).conf", atomically: true, encoding: .utf8)
        try Self.recoveryText(entry, hash: hash, version: version).write(toFile: "\(start)/loader/entries/\(Self.recoveryFile)", atomically: true, encoding: .utf8)

        // The programs that start it belong on the disk's start partition.
        var programs = start, part = boot
        if order.place != .wholeDisk {
            (programs, part) = (theirs, try self.start(of: disk).path)
            try mount(part, programs)
            try fm.createDirectory(atPath: programs + "/loader/entries", withIntermediateDirectories: true)
            for (name, text) in Self.otherEntries(in: programs + "/EFI") { try text.write(toFile: "\(programs)/loader/entries/\(name)", atomically: true, encoding: .utf8) }
        }
        let own = programs + "/EFI/larkspur", usual = programs + "/EFI/BOOT"
        try? fm.removeItem(atPath: own)
        try fm.createDirectory(atPath: programs + "/EFI", withIntermediateDirectories: true)
        try fm.copyItem(atPath: stick + "/EFI/BOOT", toPath: own)
        // Where computers look if they know of nothing. Another system keeps its own.
        if !fm.fileExists(atPath: usual) { try fm.copyItem(atPath: own, toPath: usual) }
        if order.place == .wholeDisk || !fm.fileExists(atPath: programs + "/loader/loader.conf") {
            try Self.loaderSettings(order.place, hasWindows: fm.fileExists(atPath: programs + "/EFI/Microsoft/Boot/bootmgfw.efi")).write(toFile: programs + "/loader/loader.conf", atomically: true, encoding: .utf8)
        }
        guard let first = try fm.contentsOfDirectory(atPath: own).first(where: { $0.uppercased().hasPrefix("BOOT") && $0.uppercased().hasSuffix(".EFI") }) else { throw Trouble(tr("The USB stick has no program to start the system with.")) }
        let number = try Self.number(of: part)
        forgetOld()
        do { try Tool.run(["efibootmgr", "--quiet", "--create", "--disk", disk.path, "--part", number, "--label", "Larkspur", "--loader", "\\EFI\\larkspur\\\(first)"]) }
        // Some computers cannot remember. They find it in the usual place, unless another system has that.
        catch {
            guard order.place != .wholeDisk else { return }
            try? fm.removeItem(atPath: own)
            throw Trouble(tr("This computer’s firmware did not take the entry for Larkspur. The other system is unchanged."))
        }
    }
    /// The start menu: shown for a moment only when there is another system to choose. An encrypted
    /// Windows only opens if the firmware starts it itself. That is asked for only where Windows is:
    /// the firmware of some ARM computers stops at the setting.
    static func loaderSettings(_ place: Order.Place, hasWindows: Bool) -> String {
        "timeout \(place == .wholeDisk ? 0 : 5)\ndefault larkspur_*\neditor no\n" + (place != .wholeDisk && hasWindows ? "reboot-for-bitlocker yes\n" : "")
    }
    /// Entries of the firmware that lead to a Larkspur which is gone.
    private func forgetOld() {
        guard let text = try? String(decoding: Tool.run(["efibootmgr"]), as: UTF8.self) else { return }
        for line in text.split(separator: "\n") {
            guard let match = line.range(of: "^Boot[0-9A-Fa-f]{4}\\*? Larkspur\\t", options: .regularExpression), let id = line.range(of: "GPT,[0-9A-Fa-f-]{36}", options: .regularExpression) else { continue }
            let part = line[id].dropFirst(4).lowercased()
            if !fm.fileExists(atPath: "/dev/disk/by-partuuid/" + part) { _ = try? Tool.run(["efibootmgr", "--quiet", "--bootnum", String(line[match].dropFirst(4).prefix(4)), "--delete-bootnum"]) }
        }
    }

    // MARK: Small things

    private func mount(_ what: String, _ place: String, _ options: [String] = []) throws {
        try fm.createDirectory(atPath: place, withIntermediateDirectories: true)
        try Tool.run(["mount"] + options + [what, place])
        mounts.append(place)
    }
    private func tidy() {
        sync()
        for place in mounts.reversed() { if (try? Tool.run(["umount", place])) == nil { _ = try? Tool.run(["umount", "--lazy", place]) } }
        mounts = []
        if isOpen { _ = try? Tool.run(["cryptsetup", "close", Self.volume]) }
        isOpen = false
        try? fm.removeItem(atPath: folder)
        sync()
    }
    static func option(_ name: String, in line: String) -> String? {
        line.split(whereSeparator: \.isWhitespace).last { $0.hasPrefix(name + "=") }.map { String($0.dropFirst(name.count + 1)) }
    }
    private static func version() throws -> String {
        let text = (try? String(contentsOfFile: "/usr/lib/os-release", encoding: .utf8)) ?? ""
        guard let line = text.split(separator: "\n").first(where: { $0.hasPrefix("IMAGE_VERSION=") }) else { throw Trouble(tr("This system has no version.")) }
        return line.dropFirst("IMAGE_VERSION=".count).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
    }
    private static func size(of folder: String) -> Int64? {
        var info = statvfs()
        guard statvfs(folder, &info) == 0, info.f_blocks > 0 else { return nil }
        return Int64(UInt64(info.f_blocks) * UInt64(info.f_frsize))
    }
    /// How much was written to a disk since the computer started.
    private static func written(to disk: String) -> Int64 {
        let text = (try? String(contentsOfFile: "/sys/class/block/\((disk as NSString).lastPathComponent)/stat", encoding: .utf8)) ?? ""
        let numbers = text.split(whereSeparator: \.isWhitespace).compactMap { Int64($0) }
        return numbers.count > 6 ? numbers[6] * 512 : 0
    }
}

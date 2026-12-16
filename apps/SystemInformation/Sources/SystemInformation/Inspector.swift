import Foundation
import LarkspurKit
import LarkspurSystem

/// Looks at what the kernel tells about the computer. It needs no rights that
/// others do not have, and changes nothing.
struct Inspector: Sendable {
    /// For tests: where `sys`, `proc` and `usr` are.
    var root = ""
    var screen = "", renderer = ""

    // MARK: Reading

    func read(_ path: String) -> String? {
        guard let text = SafeFile.whole(root + path) else { return nil }
        let trimmed = text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0")))
        return trimmed.isEmpty ? nil : trimmed
    }
    func list(_ path: String) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: root + path)) ?? []).sorted { $0.localizedStandardCompare($1) == .orderedAscending } }
    func link(_ path: String) -> String? { (try? FileManager.default.destinationOfSymbolicLink(atPath: root + path)).map { ($0 as NSString).lastPathComponent } }
    func run(_ program: String, _ words: [String]) -> String {
        guard root.isEmpty, let path = Launcher.find(program) else { return "" }
        let process = Process(), output = Pipe()
        (process.executableURL, process.arguments, process.standardOutput, process.standardError, process.standardInput) = (URL(fileURLWithPath: path), words, output, FileHandle.nullDevice, FileHandle.nullDevice)
        process.environment = ProcessInfo.processInfo.environment.merging(["LC_ALL": "C.UTF-8"]) { $1 }
        guard (try? process.run()) != nil else { return "" }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
    static func pairs(_ text: String, _ separator: Character) -> [String: String] {
        var out: [String: String] = [:]
        for line in text.split(separator: "\n") { if let at = line.firstIndex(of: separator) { out[line[..<at].trimmingCharacters(in: .whitespaces)] = line[line.index(after: at)...].trimmingCharacters(in: CharacterSet(charactersIn: " \t\"")) } }
        return out
    }
    static func size(_ bytes: Double, binary: Bool = false) -> String {
        let step = binary ? 1024.0 : 1000, units = ["bytes", "KB", "MB", "GB", "TB", "PB"]
        var value = bytes, i = 0
        while value >= step * 0.9995, i < units.count - 1 { value /= step; i += 1 }
        return value.formatted(.number.precision(.fractionLength(0...(value < 10 && i > 1 ? 2 : value < 100 && i > 1 ? 1 : 0)))) + " " + units[i]
    }

    func read(_ chapter: Chapter) -> Content {
        switch chapter {
        case .overview: .items(overview())
        case .processor: .items(processor())
        case .memory: .items(memory())
        case .graphics: .items(graphics())
        case .storage: .items(storage())
        case .usb: .items(usb())
        case .cards: .items(cards())
        case .sound: .items(sound())
        case .power: .items(power())
        case .sensors: .items(sensors())
        case .network: .items(network())
        case .system: .items(system())
        case .apps: .table(apps())
        case .drivers: .table(drivers())
        }
    }

    // MARK: Hardware

    private func dmi(_ name: String) -> String? {
        // What makers leave in when they forget to fill it out.
        read("/sys/class/dmi/id/" + name).flatMap { text in ["to be filled", "default string", "system product name", "system manufacturer", "not specified", "none", "o.e.m", "oem"].contains { text.lowercased().hasPrefix($0) } ? nil : text }
    }
    private var cpuinfo: [[String: String]] { (read("/proc/cpuinfo") ?? "").components(separatedBy: "\n\n").map { Self.pairs($0, ":") }.filter { $0["processor"] != nil } }
    private static let arm: [String: String] = ["0x41": "ARM", "0x42": "Broadcom", "0x48": "HiSilicon", "0x4e": "NVIDIA", "0x51": "Qualcomm", "0x53": "Samsung", "0x61": "Apple", "0xc0": "Ampere"]  // Names of makers, the same in every language.
    var processorName: String {
        let first = cpuinfo.first ?? [:]
        return first["model name"]?.replacingOccurrences(of: "(R)", with: "").replacingOccurrences(of: "(TM)", with: "").split(separator: " ").joined(separator: " ")
            ?? read("/sys/firmware/devicetree/base/model") ?? first["CPU implementer"].map { tr("\(Self.arm[$0] ?? "ARM") processor") } ?? tr("Unknown")
    }
    private var cores: (real: Int, threads: Int) {
        let all = cpuinfo, real = Set(all.compactMap { cpu in cpu["core id"].map { (cpu["physical id"] ?? "") + "/" + $0 } }).count
        return (real > 0 ? real : all.count, all.count)
    }
    /// What the maker says it is. Some small PCs call themselves a notebook, so one of those has to have a battery or a lid.
    var kind: String? {
        guard let type = read("/sys/class/dmi/id/chassis_type").flatMap({ Int($0) }) else { return nil }
        if [8, 9, 10, 14].contains(type) {
            let devices = list("/sys/bus/acpi/devices")
            // PNP0C0A is a battery, PNP0C0D a lid.
            if !devices.isEmpty, !devices.contains(where: { $0.hasPrefix("PNP0C0A") || $0.hasPrefix("PNP0C0D") }) { return tr("Desktop") }
        }
        return [3: tr("Desktop"), 4: tr("Desktop"), 6: tr("Tower"), 7: tr("Tower"), 8: tr("Portable"), 9: tr("Laptop"), 10: tr("Notebook"), 13: tr("All in one"), 14: tr("Notebook"), 23: tr("Server"), 30: tr("Tablet"), 31: tr("Convertible"), 32: tr("Detachable"), 35: tr("Mini PC"), 36: tr("Stick PC")][type]
    }
    private func overview() -> [Item] {
        var item = Item(title: [dmi("sys_vendor"), dmi("product_name")].compactMap { $0 }.reduce("") { $1.hasPrefix($0) ? $1 : $0 + " " + $1 }.trimmingCharacters(in: .whitespaces))
        if item.title.isEmpty { item.title = read("/sys/firmware/devicetree/base/model") ?? tr("This Computer") }
        item.add(tr("Model version"), dmi("product_version"))
        item.add(tr("Kind"), kind)
        item.add(tr("Processor"), processorName)
        let (real, threads) = cores
        item.add(tr("Cores"), real == threads ? "\(real)" : tr("\(real), running \(threads) threads"))
        item.add(tr("Memory"), installed ?? total)
        item.add(tr("Graphics"), renderer)
        item.add(tr("Main board"), [dmi("board_vendor"), dmi("board_name")].compactMap { $0 }.joined(separator: " "))
        item.add(tr("Firmware"), [dmi("bios_vendor"), dmi("bios_version"), dmi("bios_date")].compactMap { $0 }.joined(separator: ", "))
        item.add(tr("Starts with"), FileManager.default.fileExists(atPath: root + "/sys/firmware/efi") ? "UEFI" : "BIOS")
        if let version = read("/sys/class/tpm/tpm0/tpm_version_major") { item.add(tr("Security chip"), tr("TPM \(version).0")) } else { item.add(tr("Security chip"), tr("None")) }
        return [item]
    }
    private func processor() -> [Item] {
        let first = cpuinfo.first ?? [:], (real, threads) = cores, base = "/sys/devices/system/cpu/cpu0/"
        var item = Item(title: processorName)
        item.add(tr("Cores"), "\(real)")
        if threads != real { item.add(tr("Threads"), "\(threads)") }
        item.add(tr("Kind"), run("uname", ["-m"]).trimmingCharacters(in: .whitespacesAndNewlines))
        func speed(_ name: String) -> String? { read(base + "cpufreq/" + name).flatMap { Double($0) }.map { "\(($0 / 1e6).formatted(.number.precision(.fractionLength(2)))) GHz" } }
        item.add(tr("Highest speed"), speed("cpuinfo_max_freq"))
        item.add(tr("Lowest speed"), speed("cpuinfo_min_freq"))
        if let family = first["cpu family"], let model = first["model"] { item.add(tr("Family, model, stepping"), "\(family), \(model), \(first["stepping"] ?? "0")") }
        item.add(tr("Microcode"), first["microcode"])
        for cache in list(base + "cache") where cache.hasPrefix("index") {
            let at = base + "cache/" + cache + "/"
            guard let level = read(at + "level"), let size = read(at + "size") else { continue }
            let type = read(at + "type"), name = type == "Data" ? tr("Cache \(level) for data") : type == "Instruction" ? tr("Cache \(level) for programs") : tr("Cache \(level)")
            item.add(name, size.hasSuffix("K") ? Int(size.dropLast()).map { Self.size(Double($0) * 1024, binary: true) } : size)
        }
        let flags = Set((first["flags"] ?? first["Features"] ?? "").split(separator: " ").map(String.init))
        item.add(tr("Can run virtual machines"), flags.contains("vmx") || flags.contains("svm") ? tr("Yes") : nil)
        item.add(tr("Encrypts by itself"), flags.contains("aes") ? tr("Yes") : tr("No"))
        var known = Item(title: tr("Known Weaknesses"))
        for name in list("/sys/devices/system/cpu/vulnerabilities") {
            guard let state = read("/sys/devices/system/cpu/vulnerabilities/" + name), state != "Not affected" else { continue }
            known.add(name.replacingOccurrences(of: "_", with: " ").capitalized, state.replacingOccurrences(of: "Mitigation: ", with: "Protected: "))
        }
        return [item] + (known.facts.isEmpty ? [] : [known])
    }

    private var memoryFacts: [String: String] { Self.pairs(run("udevadm", ["info", "-q", "property", "-p", "/sys/class/dmi/id"]), "=") }
    private var total: String { Self.pairs(read("/proc/meminfo") ?? "", ":")["MemTotal"]?.split(separator: " ").first.flatMap { Double($0) }.map { Self.size($0 * 1024, binary: true) } ?? "" }
    private var installed: String? { Self.modules(memoryFacts).map(\.1).reduce(0, +).nonzero.map { Self.size($0, binary: true) } }
    /// The memory modules as udev read them from the firmware: an item for each, and its size.
    static func modules(_ facts: [String: String]) -> [(Item, Double)] {
        (0..<64).compactMap { i in
            func fact(_ name: String) -> String? { facts["MEMORY_DEVICE_\(i)_\(name)"].flatMap { ["", "Unknown", "Not Specified", "None", "Other"].contains($0) ? nil : $0 } }  // What makers leave in, never shown.
            guard let size = fact("SIZE").flatMap(Double.init), size > 0 else { return nil }
            var item = Item(title: fact("LOCATOR") ?? tr("Module \(i + 1)"))
            item.add(tr("Size"), Self.size(size, binary: true))
            item.add(tr("Kind"), [fact("TYPE"), fact("FORM_FACTOR")].compactMap { $0 }.joined(separator: ", "))
            item.add(tr("Speed"), (fact("CONFIGURED_SPEED_MTS") ?? fact("SPEED_MTS")).map { "\($0) MT/s" })
            item.add(tr("Maker"), fact("MANUFACTURER"))
            item.add(tr("Part number"), fact("PART_NUMBER"))
            return (item, size)
        }
    }
    private func memory() -> [Item] {
        var item = Item(title: tr("Memory"))
        let facts = memoryFacts, modules = Self.modules(facts), now = Self.pairs(read("/proc/meminfo") ?? "", ":")
        func amount(_ name: String) -> String? { now[name]?.split(separator: " ").first.flatMap { Double($0) }.flatMap { $0 > 0 ? Self.size($0 * 1024, binary: true) : nil } }
        item.add(tr("Installed"), installed)
        item.add(tr("For programs"), amount("MemTotal"))
        item.add(tr("Swap"), amount("SwapTotal"))
        item.add(tr("Most that fits"), facts["MEMORY_ARRAY_MAX_CAPACITY"].flatMap(Double.init).map { Self.size($0, binary: true) })
        item.add(tr("Slots"), facts["MEMORY_ARRAY_NUM_DEVICES"].map { tr("\($0), \(modules.count) in use") })
        return [item] + modules.map(\.0)
    }

    // MARK: Devices

    /// Names of makers and devices, from the lists that the whole Linux world shares.
    static func name(_ ids: String, vendor: String, device: String) -> (vendor: String?, device: String?) {
        let vendor = vendor.lowercased(), device = device.lowercased()
        guard let start = ids.hasPrefix(vendor + "  ") ? ids.startIndex : ids.range(of: "\n" + vendor + "  ").map({ ids.index(after: $0.lowerBound) }) else { return (nil, nil) }
        var maker: String?
        for line in ids[start...].split(separator: "\n", maxSplits: 6000) {
            if maker == nil { maker = String(line.dropFirst(6)); continue }
            if line.hasPrefix("#") { continue }
            guard line.hasPrefix("\t") else { break }
            if line.hasPrefix("\t" + device + "  ") { return (maker, String(line.dropFirst(7))) }
        }
        return (maker, nil)
    }
    private func ids(_ kind: String) -> String { read("/usr/share/misc/\(kind).ids") ?? "" }
    private static let classes: [String: String] = ["01": tr("Storage"), "02": tr("Network"), "03": tr("Graphics"), "04": tr("Sound and video"), "05": tr("Memory"), "06": tr("Bridge"), "07": tr("Communication"), "08": tr("System"), "09": tr("Input"), "0b": tr("Processor"), "0c": tr("Serial bus"), "0d": tr("Wireless"), "10": tr("Encryption"), "11": tr("Signals"), "12": tr("Accelerator")]
    private func card(_ id: String, _ ids: String) -> Item {
        let at = "/sys/bus/pci/devices/" + id + "/", vendor = String((read(at + "vendor") ?? "0x").dropFirst(2)), device = String((read(at + "device") ?? "0x").dropFirst(2))
        let name = Self.name(ids, vendor: vendor, device: device)
        var item = Item(title: name.device ?? tr("Device \(device)"))
        item.add(tr("Maker"), name.vendor ?? vendor)
        item.add(tr("Kind"), read(at + "class").flatMap { Self.classes[String($0.dropFirst(2).prefix(2))] })
        item.add(tr("Driver"), link(at + "driver") ?? tr("None"))
        if let width = read(at + "current_link_width"), width != "0", width != "255", let speed = read(at + "current_link_speed"), !speed.hasPrefix("Unknown") { item.add(tr("Link"), "\(width) × \(speed.replacingOccurrences(of: " PCIe", with: ""))") }
        item.add(tr("Numbers"), tr("\(vendor):\(device), at \(id)"))
        return item
    }
    private func cards() -> [Item] { let ids = ids("pci"); return list("/sys/bus/pci/devices").map { card($0, ids) } }
    private func usb() -> [Item] {
        let ids = ids("usb")
        return list("/sys/bus/usb/devices").filter { !$0.contains(":") }.compactMap { id in
            let at = "/sys/bus/usb/devices/" + id + "/"
            guard let vendor = read(at + "idVendor"), let device = read(at + "idProduct") else { return nil }
            let name = Self.name(ids, vendor: vendor, device: device), isRoot = id.hasPrefix("usb")
            var item = Item(title: isRoot ? tr("Bus \(id.dropFirst(3))") : read(at + "product") ?? name.device ?? tr("Device \(device)"))
            if !isRoot { item.add(tr("Maker"), read(at + "manufacturer") ?? name.vendor) }
            item.add(tr("Speed"), read(at + "speed").flatMap { Double($0) }.map { $0 >= 1000 ? "\(($0 / 1000).formatted()) Gbit/s" : "\($0.formatted()) Mbit/s" })
            item.add(tr("USB version"), read(at + "version"))
            if !isRoot {
                item.add(tr("Takes up to"), read(at + "bMaxPower").flatMap { $0 == "0mA" ? nil : $0.replacingOccurrences(of: "mA", with: " mA") })
                item.add(tr("Driver"), Set(list(at).filter { $0.contains(":") }.compactMap { link(at + $0 + "/driver") }).sorted().joined(separator: ", "))
                item.add(tr("Serial number"), read(at + "serial"))
            }
            item.add(tr("Numbers"), tr("\(vendor):\(device), at \(id)"))
            return item
        }
    }

    /// What a display tells about itself.
    static func display(_ edid: [UInt8]) -> Item? {
        guard edid.count >= 128, edid.prefix(8).elementsEqual([0, 255, 255, 255, 255, 255, 255, 0]) else { return nil }
        let letters = Int(edid[8]) << 8 | Int(edid[9]), maker = String([10, 5, 0].map { Character(Unicode.Scalar(UInt8(64 + (letters >> $0 & 31)))) })
        var item = Item(title: tr("Display"))
        for at in [54, 72, 90, 108] where edid[at] == 0 && edid[at + 1] == 0 && [0xFC, 0xFF].contains(edid[at + 3]) {
            let text = String(decoding: edid[(at + 5)..<(at + 18)].prefix { $0 != 10 }, as: UTF8.self).trimmingCharacters(in: .whitespaces)
            if edid[at + 3] == 0xFC, !text.isEmpty { item.title = text } else { item.add(tr("Serial number"), text) }
        }
        item.facts.insert((tr("Maker"), maker), at: 0)
        if edid[54] != 0 || edid[55] != 0 { item.add(tr("Best resolution"), "\(Int(edid[56]) | Int(edid[58] & 0xF0) << 4) × \(Int(edid[59]) | Int(edid[61] & 0xF0) << 4)") }
        if edid[21] > 0, edid[22] > 0 { item.add(tr("Size"), tr("\(edid[21]) × \(edid[22]) cm, \((sqrt(Double(edid[21]) * Double(edid[21]) + Double(edid[22]) * Double(edid[22])) / 2.54).formatted(.number.precision(.fractionLength(1))))″")) }
        if edid[17] > 0 { item.add(tr("Made in"), "\(1990 + Int(edid[17]))") }
        return item
    }
    private func graphics() -> [Item] {
        let ids = ids("pci")
        var out: [Item] = []
        for card in list("/sys/class/drm") where card.hasPrefix("card") && !card.contains("-") {
            let at = "/sys/class/drm/\(card)/device/"
            var item: Item
            if let id = link("/sys/class/drm/\(card)/device"), read(at + "vendor") != nil, id.contains(":") { item = self.card(id, ids) } else { item = Item(title: tr("Graphics")); item.add(tr("Driver"), link(at + "driver")) }
            item.add(tr("Draws with"), renderer)
            item.add(tr("Own memory"), read(at + "mem_info_vram_total").flatMap(Double.init).map { Self.size($0, binary: true) })
            out.append(item)
        }
        for port in list("/sys/class/drm") where port.contains("-") && read("/sys/class/drm/\(port)/status") == "connected" {
            let edid = (try? Data(contentsOf: URL(fileURLWithPath: root + "/sys/class/drm/\(port)/edid"))).map { [UInt8]($0) } ?? []
            var item = Self.display(edid) ?? Item(title: tr("Display"))
            item.add(tr("Connected at"), String(port.drop { $0 != "-" }.dropFirst()))
            if item.facts.first(where: { $0.0 == "Best resolution" }) == nil { item.add(tr("Best resolution"), read("/sys/class/drm/\(port)/modes")?.split(separator: "\n").first?.replacingOccurrences(of: "x", with: " × ")) }
            out.append(item)
        }
        if !screen.isEmpty, !out.isEmpty { out[0].add(tr("Shows now"), screen) }
        return out
    }

    private func storage() -> [Item] {
        struct Answer: Decodable { var blockdevices: [Disk] }
        struct Disk: Decodable { var name: String, type: String?, size: Int64?, model: String?, vendor: String?, serial: String?, tran: String?, rota: Bool?, rm: Bool?, ro: Bool?, fstype: String?, label: String?, mountpoints: [String?]?, children: [Disk]?, rev: String?, fssize: Int64?, fsused: Int64? }
        func facts(_ disk: Disk, _ depth: Int, _ item: inout Item) {
            for part in disk.children ?? [] {
                let place = (part.mountpoints ?? []).compactMap { $0 }.filter { $0 != "[SWAP]" }
                let kind = part.fstype == "crypto_LUKS" ? tr("encrypted") : part.fstype
                item.add(String(repeating: "  ", count: depth) + (part.label ?? part.name), [part.size.map { Self.size(Double($0)) }, kind, place.first.map { tr("at \($0)") }].compactMap { $0 }.joined(separator: ", "))
                facts(part, depth + 1, &item)
            }
        }
        guard let data = run("lsblk", ["-J", "-b", "-o", "NAME,TYPE,SIZE,MODEL,VENDOR,SERIAL,TRAN,ROTA,RM,RO,FSTYPE,LABEL,MOUNTPOINTS,REV"]).data(using: .utf8), let all = try? JSONDecoder().decode(Answer.self, from: data) else { return [] }
        return all.blockdevices.filter { $0.type == "disk" && ($0.size ?? 0) > 0 && !$0.name.hasPrefix("zram") }.map { disk in
            var item = Item(title: disk.model?.trimmingCharacters(in: .whitespaces) ?? disk.name)
            item.add(tr("Size"), disk.size.map { Self.size(Double($0)) })
            item.add(tr("Kind"), disk.rota == true ? tr("Hard disk") : tr("Solid state"))
            item.add(tr("Connected by"), disk.tran.map { ["nvme": "NVMe", "sata": "SATA", "usb": "USB", "virtio": "Virtio", "mmc": tr("SD or eMMC"), "ata": "ATA", "sas": "SAS"][$0] ?? $0 })
            item.add(tr("Can be removed"), disk.rm == true ? tr("Yes") : tr("No"))
            item.add(tr("Firmware"), disk.rev)
            item.add(tr("Serial number"), disk.serial)
            item.add(tr("Name"), "/dev/\(disk.name)")
            facts(disk, 0, &item)
            return item
        }
    }
    private func sound() -> [Item] {
        (read("/proc/asound/cards") ?? "").split(separator: "\n").filter { $0.contains("]: ") }.map { line in
            let parts = line.components(separatedBy: "]: "), number = line.split(separator: " ").first.map(String.init) ?? ""
            let names = parts.last?.components(separatedBy: " - ") ?? []
            var item = Item(title: names.last ?? tr("Sound"))
            item.add(tr("Driver"), link("/sys/class/sound/card\(number)/device/driver") ?? names.first)
            for codec in list("/proc/asound/card\(number)") where codec.hasPrefix("codec#") { item.add(tr("Chip"), read("/proc/asound/card\(number)/\(codec)")?.split(separator: "\n").first.map { $0.replacingOccurrences(of: "Codec: ", with: "") }) }
            return item
        }
    }
    private func power() -> [Item] {
        list("/sys/class/power_supply").compactMap { name in
            let at = "/sys/class/power_supply/" + name + "/"
            func number(_ file: String) -> Double? { read(at + file).flatMap(Double.init) }
            guard read(at + "type") == "Battery", read(at + "scope") != "Device" else { return nil }
            var item = Item(title: tr("Battery"))
            item.add(tr("Charge"), read(at + "capacity").map { $0 + "%" })
            item.add(tr("State"), read(at + "status"))
            let full = number("energy_full") ?? number("charge_full"), new = number("energy_full_design") ?? number("charge_full_design")
            if let full, let new, new > 0 { item.add(tr("Health"), tr("\(Int((full / new * 100).rounded()))% of what it held when it was new")) }
            if let full = number("energy_full") { item.add(tr("Holds"), tr("\((full / 1e6).formatted(.number.precision(.fractionLength(1)))) Wh")) }
            item.add(tr("Times charged"), read(at + "cycle_count").flatMap { $0 == "0" ? nil : $0 })
            item.add(tr("Voltage"), number("voltage_now").map { "\(($0 / 1e6).formatted(.number.precision(.fractionLength(2)))) V" })
            item.add(tr("Chemistry"), read(at + "technology").flatMap { $0 == "Unknown" ? nil : $0 })
            item.add(tr("Maker"), read(at + "manufacturer")); item.add(tr("Model"), read(at + "model_name")); item.add(tr("Serial number"), read(at + "serial_number"))
            return item
        }
    }
    private func sensors() -> [Item] {
        list("/sys/class/hwmon").compactMap { chip in
            let at = "/sys/class/hwmon/" + chip + "/", name = read(at + "name") ?? chip
            var item = Item(title: ["coretemp": tr("Processor"), "k10temp": tr("Processor"), "zenpower": tr("Processor"), "amdgpu": tr("Graphics"), "nouveau": tr("Graphics"), "i915": tr("Graphics"), "nvme": tr("NVMe Disk"), "drivetemp": tr("Disk"), "acpitz": tr("Computer")][name] ?? name)
            for file in list(at) where file.hasSuffix("_input") {
                let sensor = String(file.dropLast(6)), label = read(at + sensor + "_label")
                guard let value = read(at + file).flatMap(Double.init) else { continue }
                if sensor.hasPrefix("temp") { item.add(label ?? tr("Temperature \(sensor.dropFirst(4))"), tr("\((value / 1000).formatted(.number.precision(.fractionLength(0)))) °C")) }
                if sensor.hasPrefix("fan") { item.add(label ?? tr("Fan \(sensor.dropFirst(3))"), tr("\(value.formatted()) turns a minute")) }
            }
            return item.facts.isEmpty ? nil : item
        }
    }
    private func network() -> [Item] {
        struct Link: Decodable { var ifname: String, address: String?, addr_info: [Address]?, mtu: Int?; struct Address: Decodable { var local: String?, prefixlen: Int?, scope: String? } }
        let links = run("ip", ["-j", "address"]).data(using: .utf8).flatMap { try? JSONDecoder().decode([Link].self, from: $0) } ?? [], ids = ids("pci")
        return list("/sys/class/net").filter { $0 != "lo" }.map { name in
            let at = "/sys/class/net/" + name + "/", device = link(at + "device"), isWireless = FileManager.default.fileExists(atPath: root + at + "wireless") || FileManager.default.fileExists(atPath: root + at + "phy80211"), known = links.first { $0.ifname == name }
            var item = Item(title: isWireless ? tr("Wi-Fi") : device == nil ? tr("Virtual Connection") : tr("Ethernet"))
            item.add(tr("Name"), name)
            if let device, device.contains(":"), read("/sys/bus/pci/devices/\(device)/vendor") != nil { let card = card(device, ids); item.add(tr("Device"), card.title) }
            item.add(tr("Driver"), link(at + "device/driver"))
            item.add(tr("State"), read(at + "operstate").map { $0 == "up" ? tr("Connected") : $0 == "down" ? tr("Not connected") : $0.capitalized })
            item.add(tr("Speed"), read(at + "speed").flatMap(Int.init).flatMap { $0 > 0 ? $0 >= 1000 ? "\((Double($0) / 1000).formatted()) Gbit/s" : "\($0) Mbit/s" : nil })
            item.add(tr("Hardware address"), read(at + "address"))
            for address in known?.addr_info ?? [] { item.add(address.local?.contains(":") == true ? tr("IPv6 address") : tr("IPv4 address"), address.local) }
            return item
        }
    }

    // MARK: Software

    private func system() -> [Item] {
        var item = Item(title: tr("System")), os = Self.pairs(read("/etc/os-release") ?? "", "=")
        os = os.filter { !$0.value.isEmpty }
        item.add(tr("System"), os["ID"] == "larkspur" ? os["PRETTY_NAME"] : tr("Larkspur, based on \(os["PRETTY_NAME"] ?? "Linux")"))
        item.add(tr("Build"), os["IMAGE_VERSION"])
        item.add(tr("Kernel"), run("uname", ["-sr"]))
        item.add(tr("Computer name"), read("/etc/hostname"))
        if let seconds = read("/proc/uptime")?.split(separator: " ").first.flatMap({ Double($0) }) {
            let days = Int(seconds) / 86400, hours = Int(seconds) / 3600 % 24, minutes = Int(seconds) / 60 % 60
            item.add(tr("Running for"), ((days > 0 ? [tr("\(days) d")] : []) + (days > 0 || hours > 0 ? [tr("\(hours) h")] : []) + [tr("\(minutes) min")]).joined(separator: " "))
        }
        item.add(tr("Started with"), read("/proc/cmdline"))
        let boot = (try? FileManager.default.contentsOfDirectory(atPath: root + "/sys/firmware/efi/efivars"))?.first { $0.hasPrefix("SecureBoot-") }
        if let boot, let data = try? Data(contentsOf: URL(fileURLWithPath: root + "/sys/firmware/efi/efivars/" + boot)), let last = data.last { item.add(tr("Secure Boot"), last == 1 ? tr("On") : tr("Off")) }
        return [item]
    }
    private func apps() -> Table {
        Table(columns: [tr("Name"), tr("What it does"), tr("Where")], rows: FileApps.all().sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }.map { app in [app.name, app.comment, Self.origin(app)] })
    }
    static func origin(_ app: DesktopEntry) -> String { app.id.hasPrefix("org.larkspur.") ? "Larkspur" : app.path.contains("/flatpak/") ? "Flatpak" : app.path.contains(".app/") ? tr("Application folder") : app.path.hasPrefix(NSHomeDirectory()) ? tr("Added by you") : tr("Package") }
    private func drivers() -> Table {
        let rows = (read("/proc/modules") ?? "").split(separator: "\n").compactMap { line -> [String]? in
            let parts = line.split(separator: " ").map(String.init)
            guard parts.count > 3, let bytes = Double(parts[1]) else { return nil }
            return [parts[0], Self.size(bytes), parts[3] == "-" ? "" : parts[3].split(separator: ",").joined(separator: ", ")]
        }
        return Table(columns: [tr("Name"), tr("Size"), tr("Used by")], rows: rows.sorted { $0[0] < $1[0] })
    }
}
extension Double { var nonzero: Double? { self == 0 ? nil : self } }

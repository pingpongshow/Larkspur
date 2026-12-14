import Foundation
import Testing
@testable import SystemInformation

struct InspectorTests {
    @Test func names() {
        let ids = "# list\n8086  Intel Corporation\n\t1234  First Chip\n\t\t8086 0001  Board\n\t5678  Second Chip\n10de  NVIDIA\n\t5678  Other\nC 03  Display controller\n"
        #expect(Inspector.name(ids, vendor: "8086", device: "5678") == ("Intel Corporation", "Second Chip"))
        #expect(Inspector.name(ids, vendor: "10DE", device: "1234") == ("NVIDIA", nil))
        #expect(Inspector.name(ids, vendor: "ffff", device: "1234") == (nil, nil))
    }
    @Test func sizes() {
        #expect(Inspector.size(512_110_190_592) == "512 GB" && Inspector.size(16 * 1_073_741_824, binary: true) == "16 GB" && Inspector.size(1_999_000_000) == "2 GB" && Inspector.size(500) == "500 bytes")
    }
    @Test func modules() {
        let all = Inspector.modules(["MEMORY_DEVICE_0_SIZE": "8589934592", "MEMORY_DEVICE_0_LOCATOR": "DIMM 0", "MEMORY_DEVICE_0_TYPE": "DDR4", "MEMORY_DEVICE_0_FORM_FACTOR": "SODIMM", "MEMORY_DEVICE_0_SPEED_MTS": "2400", "MEMORY_DEVICE_0_MANUFACTURER": "Unknown", "MEMORY_DEVICE_2_SIZE": "8589934592"])
        #expect(all.count == 2 && all[0].0.title == "DIMM 0" && all[1].0.title == "Module 3" && all.map(\.1).reduce(0, +) == 17179869184)
        #expect(all[0].0.facts.map(\.1) == ["8 GB", "DDR4, SODIMM", "2400 MT/s"])
    }
    @Test func display() throws {
        var edid = [UInt8](repeating: 0, count: 128)
        edid.replaceSubrange(0..<8, with: [0, 255, 255, 255, 255, 255, 255, 0])
        (edid[8], edid[9], edid[17], edid[21], edid[22]) = (0x10, 0xAC, 30, 60, 34)
        (edid[54], edid[56], edid[58], edid[59], edid[61]) = (1, 0x00, 0xF0, 0x70, 0x80)
        edid.replaceSubrange(72..<90, with: [0, 0, 0, 0xFC, 0] + Array("DELL U2720Q\n ".utf8))
        let item = try #require(Inspector.display(edid))
        #expect(item.title == "DELL U2720Q" && item.facts.map(\.1) == ["DEL", "3840 × 2160", "60 × 34 cm, \((sqrt(60.0 * 60 + 34 * 34) / 2.54).formatted(.number.precision(.fractionLength(1))))″", "2020"])
        #expect(Inspector.display([1, 2, 3]) == nil)
    }
    /// With nothing at all to read, nothing goes wrong.
    @Test func nothing() {
        var empty = Inspector(); empty.root = "/nowhere"
        let text = report { chapter in chapter == .apps ? .table(Table(columns: [], rows: [])) : empty.read(chapter) }
        #expect(text.contains("This computer has no battery.") && text.contains("This Computer"))
    }
    /// A small PC whose maker calls it a notebook is none.
    @Test func kinds() throws {
        let root = NSTemporaryDirectory() + "kinds-\(UUID().uuidString)", files = FileManager.default
        defer { try? files.removeItem(atPath: root) }
        try files.createDirectory(atPath: root + "/sys/class/dmi/id", withIntermediateDirectories: true)
        try files.createDirectory(atPath: root + "/sys/bus/acpi/devices/PNP0C0C:00", withIntermediateDirectories: true)
        try "10\n".write(toFile: root + "/sys/class/dmi/id/chassis_type", atomically: true, encoding: .utf8)
        var inspector = Inspector(); inspector.root = root
        #expect(inspector.kind == "Desktop")
        try files.createDirectory(atPath: root + "/sys/bus/acpi/devices/PNP0C0A:00", withIntermediateDirectories: true)
        #expect(inspector.kind == "Notebook")
    }
}

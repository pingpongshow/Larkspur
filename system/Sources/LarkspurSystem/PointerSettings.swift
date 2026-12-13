import Foundation
@_spi(Shell) import LarkspurKit

/// How mice and trackpads behave. The window server reads this.
public struct PointerSettings: Codable, Equatable {
    public struct Mouse: Codable, Equatable {
        /// From -1 to 1.
        public var speed = 0.0
        public var accelerates = true, naturalScrolling = true, leftHanded = false
        public init() {}
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) { if let new = try? c.decode(T.self, forKey: key) { value = new } }
            read(.speed, &speed); read(.accelerates, &accelerates); read(.naturalScrolling, &naturalScrolling); read(.leftHanded, &leftHanded)
        }
    }
    public struct Trackpad: Codable, Equatable {
        public enum SecondaryClick: String, Codable, CaseIterable { case fingers, corner }
        public var speed = 0.0
        public var naturalScrolling = true, tapToClick = true, tapToDrag = true, secondaryClick = SecondaryClick.fingers
        public var ignoredWhileTyping = true, ignoredWithMouse = false
        public init() {}
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) { if let new = try? c.decode(T.self, forKey: key) { value = new } }
            read(.speed, &speed); read(.naturalScrolling, &naturalScrolling); read(.tapToClick, &tapToClick); read(.tapToDrag, &tapToDrag)
            read(.secondaryClick, &secondaryClick); read(.ignoredWhileTyping, &ignoredWhileTyping); read(.ignoredWithMouse, &ignoredWithMouse)
        }
    }
    public var mouse = Mouse(), trackpad = Trackpad()

    public static let store = SettingsStore<PointerSettings>("pointer", initial: .init())

    public init() {}
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mouse = (try? c.decode(Mouse.self, forKey: .mouse)) ?? .init()
        trackpad = (try? c.decode(Trackpad.self, forKey: .trackpad)) ?? .init()
    }

    /// What is plugged in, as the kernel lists it.
    public static var devices: (hasMouse: Bool, hasTrackpad: Bool) {
        let text = (try? String(contentsOfFile: "/proc/bus/input/devices", encoding: .utf8)) ?? ""
        var found = (false, false)
        for device in text.components(separatedBy: "\n\n") {
            func bits(_ key: String) -> [UInt64] {
                let line = device.split(separator: "\n").first { $0.hasPrefix("B: \(key)=") }
                return (line?.split(separator: "=").last?.split(separator: " ") ?? []).compactMap { UInt64($0, radix: 16) }.reversed()
            }
            func has(_ bits: [UInt64], _ bit: Int) -> Bool { bit / 64 < bits.count && bits[bit / 64] >> (bit % 64) & 1 == 1 }
            let keys = bits("KEY")
            // A finger on it is a button of its own; a mouse has a left one and moves.
            if has(keys, 0x145), !has(keys, 0x140) { found.1 = true } else if has(keys, 0x110), has(bits("REL"), 0) { found.0 = true }
        }
        return found
    }
}

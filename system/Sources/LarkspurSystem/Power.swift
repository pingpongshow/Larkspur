import Foundation
@_spi(Shell) import LarkspurKit

/// The battery, as UPower knows it.
public final class Battery {
    public static let shared = Battery()
    public enum State { case charging, discharging, full, waiting }
    private let observers = Observers()
    private var object: BusObject!
    public func observe(_ change: @escaping () -> Void) -> Observation { observers.add(change) }

    private init() {
        object = BusObject(.system, "org.freedesktop.UPower", "/org/freedesktop/UPower/devices/DisplayDevice", "org.freedesktop.UPower.Device", starts: true) { [unowned self] in
            observers.tell()
        }
    }

    public var exists: Bool { object["IsPresent"]?.bool == true && object["Type"]?.int == 2 }
    /// From 0 to 1.
    public var level: Double { min(1, max(0, (object["Percentage"]?.number ?? 0) / 100)) }
    public var state: State {
        switch object["State"]?.int {
        case 1: .charging
        case 4: .full
        case 5: .waiting
        default: .discharging
        }
    }
    public var isPluggedIn: Bool { state != .discharging }
    /// In seconds until it is full or empty, once that is known.
    public var remaining: Double? {
        let time = object[state == .charging ? "TimeToFull" : "TimeToEmpty"]?.number ?? 0
        return time > 0 && state != .full ? time : nil
    }
    public var percent: String { tr("\(Int((level * 100).rounded()))%") }
    public var summary: String {
        switch state {
        case .full: tr("Fully Charged")
        case .waiting: tr("Plugged in, not charging")
        case .charging: remaining.map { tr("\(Self.describe($0)) until full") } ?? tr("Charging")
        case .discharging: remaining.map { tr("\(Self.describe($0)) left") } ?? tr("On battery")
        }
    }
    static func describe(_ seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded())
        return minutes < 60 ? tr("\(minutes) min") : tr("\(minutes / 60) h \(minutes % 60) min")
    }
}

/// The light of a built-in screen.
public final class Backlight {
    public static let shared = Backlight()
    private let observers = Observers()
    public func observe(_ change: @escaping () -> Void) -> Observation { observers.add(change) }
    private static let folder = ProcessInfo.processInfo.environment["LARKSPUR_BACKLIGHT"] ?? "/sys/class/backlight"
    /// A folder for tests, which can be written to.
    private static let isPretended = ProcessInfo.processInfo.environment["LARKSPUR_BACKLIGHT"] != nil
    private var name = "", most = 0.0
    private var wanted: Int?, isSending = false
    /// As people see it: half is half as bright.
    public private(set) var level = 1.0

    private init() { look() }
    public var exists: Bool { most > 0 }

    /// Its keys may be handled by the computer itself, which tells nobody.
    public func look() {
        func read(_ name: String, _ file: String) -> String? {
            FileManager.default.contents(atPath: "\(Self.folder)/\(name)/\(file)").map { String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        if name.isEmpty || read(name, "max_brightness") == nil {
            let all = (try? FileManager.default.contentsOfDirectory(atPath: Self.folder)) ?? []
            // The kernel's advice for when there are several ways to the same light.
            let order = ["firmware", "platform", "raw"]
            name = all.sorted().min { order.firstIndex(of: read($0, "type") ?? "") ?? 9 < order.firstIndex(of: read($1, "type") ?? "") ?? 9 } ?? ""
            most = name.isEmpty ? 0 : read(name, "max_brightness").flatMap(Double.init) ?? 0
        }
        guard exists, wanted == nil, let now = read(name, "brightness").flatMap(Double.init) else { return }
        let new = (now / most).squareRoot()
        if abs(new - level) > 0.002 { level = new; observers.tell() }
    }

    /// Never quite dark, or nobody would find the way back.
    public func set(_ new: Double) {
        guard exists else { return }
        level = min(1, max(0.06, new))
        wanted = max(1, Int((level * level * most).rounded()))
        observers.tell()
        send()
    }
    /// One at a time, as the keys and the slider are faster than some screens.
    private func send() {
        guard !isSending, let value = wanted else { return }
        wanted = nil
        if Self.isPretended { try? "\(value)\n".write(toFile: "\(Self.folder)/\(name)/brightness", atomically: false, encoding: .utf8); return }
        isSending = true
        Bus.system.call("org.freedesktop.login1", "/org/freedesktop/login1/session/auto", "org.freedesktop.login1.Session", "SetBrightness",
                        [.string("backlight"), .string(name), .uint32(UInt32(value))]) { [self] _ in
            isSending = false
            send()
        }
    }
}

/// The light under the keys of a laptop, such as a MacBook's. It can be turned off.
public final class KeyboardLight {
    public static let shared = KeyboardLight()
    private let observers = Observers()
    public func observe(_ change: @escaping () -> Void) -> Observation { observers.add(change) }
    private static let folder = ProcessInfo.processInfo.environment["LARKSPUR_LEDS"] ?? "/sys/class/leds"
    private static let isPretended = ProcessInfo.processInfo.environment["LARKSPUR_LEDS"] != nil
    private var name = "", most = 0.0
    private var wanted: Int?, isSending = false
    public private(set) var level = 0.0

    private init() { look() }
    public var exists: Bool { most > 0 }

    /// The computer may change it by itself, as some do in the dark.
    public func look() {
        func read(_ name: String, _ file: String) -> String? {
            FileManager.default.contents(atPath: "\(Self.folder)/\(name)/\(file)").map { String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        if name.isEmpty || read(name, "max_brightness") == nil {
            // Such as smc::kbd_backlight on a Mac, or dell::kbd_backlight.
            name = ((try? FileManager.default.contentsOfDirectory(atPath: Self.folder)) ?? []).sorted().first { $0.hasSuffix("::kbd_backlight") } ?? ""
            most = name.isEmpty ? 0 : read(name, "max_brightness").flatMap(Double.init) ?? 0
        }
        guard exists, wanted == nil, let now = read(name, "brightness").flatMap(Double.init) else { return }
        let new = now / most
        if abs(new - level) > 0.002 { level = new; observers.tell() }
    }

    public func set(_ new: Double) {
        guard exists else { return }
        level = min(1, max(0, new))
        wanted = Int((level * most).rounded())
        observers.tell()
        send()
    }
    private func send() {
        guard !isSending, let value = wanted else { return }
        wanted = nil
        if Self.isPretended { try? "\(value)\n".write(toFile: "\(Self.folder)/\(name)/brightness", atomically: false, encoding: .utf8); return }
        isSending = true
        Bus.system.call("org.freedesktop.login1", "/org/freedesktop/login1/session/auto", "org.freedesktop.login1.Session", "SetBrightness",
                        [.string("leds"), .string(name), .uint32(UInt32(value))]) { [self] _ in
            isSending = false
            send()
        }
    }
}

/// Whether to be fast or to make the battery last, where the computer can choose.
public final class PowerModes {
    public static let shared = PowerModes()
    public enum Mode: String, CaseIterable {
        case saver = "power-saver", usual = "balanced", fast = "performance"
        public var title: String {
            switch self {
            case .saver: tr("Low Power")
            case .usual: tr("Automatic")
            case .fast: tr("High Power")
            }
        }
    }
    private let observers = Observers()
    private var object: BusObject!
    public func observe(_ change: @escaping () -> Void) -> Observation { observers.add(change) }
    private init() {
        object = BusObject(.system, "net.hadess.PowerProfiles", "/net/hadess/PowerProfiles", "net.hadess.PowerProfiles", starts: true) { [unowned self] in observers.tell() }
    }
    public var all: [Mode] {
        let names = Set(object["Profiles"]?.items.compactMap { $0.dictionary["Profile"]?.string } ?? [])
        return Mode.allCases.filter { names.contains($0.rawValue) }
    }
    public var current: Mode? { object["ActiveProfile"]?.string.flatMap(Mode.init) }
    public func use(_ mode: Mode) { object.set("ActiveProfile", .string(mode.rawValue)) }
}

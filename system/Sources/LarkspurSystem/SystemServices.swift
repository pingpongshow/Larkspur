import Foundation
@_spi(Shell) import LarkspurKit

/// One of systemd's small services, which keep a setting of the whole computer.
public class SystemService {
    let service: String, path: String, interface: String
    public private(set) var values: [String: BusValue] = [:]
    private let observers = Observers()
    private var watch: Bus.Subscription?

    init(_ name: String, _ path: String, interface: String? = nil) {
        (service, self.path, self.interface) = (name, path, interface ?? name)
        watch = Bus.system.subscribe(nil, path, "org.freedesktop.DBus.Properties", "PropertiesChanged") { [unowned self] in
            if $0.arguments.first?.string == self.interface { read() }
        }
        read()
    }
    public func read() {
        Bus.system.call(service, path, "org.freedesktop.DBus.Properties", "GetAll", [.string(interface)], timeout: 10) { [weak self] in
            guard let self, case .success(let all) = $0, let new = all.first?.dictionary, new != values else { return }
            values = new
            observers.tell()
        }
    }
    public func observe(_ action: @escaping () -> Void) -> Observation { observers.add(action) }
    /// The system may ask for a password first, and the user may take their time.
    /// `done` gets what went wrong, or nothing if the user changed their mind.
    func set(_ member: String, _ arguments: [BusValue], _ done: @escaping (String?) -> Void) {
        Bus.system.call(service, path, interface, member, arguments, timeout: 600, canAsk: true) { [weak self] in
            // Also after a failure, so that a switch goes back.
            self?.read()
            self?.observers.tell()
            done(Self.problem($0))
        }
    }
    static func problem(_ result: Result<[BusValue], BusError>) -> String? {
        guard case .failure(let error) = result else { return nil }
        if error.isRefusal { return "" }
        return error.message.isEmpty ? tr("The system did not answer.") : error.message
    }
}
extension BusError {
    /// The user cancelled, or may not do it.
    public var isRefusal: Bool { name.hasSuffix("InteractiveAuthorizationRequired") || name.hasSuffix("AccessDenied") || name.hasSuffix(".NotAuthorized") || name.hasSuffix("PermissionDenied") || name.hasSuffix(".Cancelled") }
}

/// The clock of the computer.
public final class SystemClock: SystemService {
    public static let shared = SystemClock()
    private init() { super.init("org.freedesktop.timedate1", "/org/freedesktop/timedate1") }
    public private(set) var zones: [String] = []

    public var zone: String { values["Timezone"]?.string ?? TimeZone.current.identifier }
    public var isAutomatic: Bool { values["NTP"]?.bool ?? false }
    /// It can get the time from the network.
    public var canBeAutomatic: Bool { values["CanNTP"]?.bool ?? false }

    public func loadZones(_ done: @escaping () -> Void) {
        guard zones.isEmpty else { return done() }
        Bus.system.call(service, path, interface, "ListTimezones", timeout: 10) { [self] in
            if case .success(let values) = $0 { zones = values.first?.items.compactMap(\.string).filter { $0.contains("/") && !$0.hasPrefix("Etc/") || $0 == "UTC" } ?? [] }
            done()
        }
    }
    public func setZone(_ zone: String, _ done: @escaping (String?) -> Void) { set("SetTimezone", [.string(zone), .bool(true)], done) }
    public func setAutomatic(_ on: Bool, _ done: @escaping (String?) -> Void) { set("SetNTP", [.bool(on), .bool(true)], done) }
    public func setTime(_ date: Date, _ done: @escaping (String?) -> Void) { set("SetTime", [.int64(Int64(date.timeIntervalSince1970 * 1e6)), .bool(false), .bool(true)], done) }

    /// "Buenos Aires" for "America/Argentina/Buenos_Aires".
    public static func city(_ zone: String) -> String { (zone.split(separator: "/").last.map(String.init) ?? zone).replacingOccurrences(of: "_", with: " ") }
    /// "Berlin, GMT+1".
    public static func title(_ zone: String, at date: Date = Date()) -> String {
        guard let seconds = TimeZone(identifier: zone)?.secondsFromGMT(for: date) else { return city(zone) }
        let minutes = abs(seconds) / 60, sign = seconds < 0 ? "−" : "+"
        return city(zone) + ", GMT" + (minutes == 0 ? "" : "\(sign)\(minutes / 60)" + (minutes % 60 == 0 ? "" : String(format: ":%02d", minutes % 60)))
    }
}

/// What the computer is called.
public final class ComputerName: SystemService {
    public static let shared = ComputerName()
    private init() { super.init("org.freedesktop.hostname1", "/org/freedesktop/hostname1") }

    public var name: String {
        for key in ["PrettyHostname", "Hostname"] { if let s = values[key]?.string, !s.isEmpty { return s } }
        return ProcessInfo.processInfo.hostName.replacingOccurrences(of: ".local", with: "")
    }
    /// The one that other computers in the network see.
    public var networkName: String { values["Hostname"]?.string ?? Self.networkName(for: name) }

    public func rename(_ name: String, _ done: @escaping (String?) -> Void) {
        set("SetPrettyHostname", [.string(name), .bool(true)]) { [self] problem in
            if problem != nil { return done(problem) }
            set("SetStaticHostname", [.string(Self.networkName(for: name)), .bool(true)], done)
        }
    }
    /// Only letters, digits and hyphens: "Anna's Büro" is "annas-buero" or close to it.
    public static func networkName(for name: String) -> String {
        let plain = (name.applyingTransform(.toLatin, reverse: false) ?? name).folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX")).lowercased()
        var out = ""
        for c in plain.replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "’", with: "").unicodeScalars {
            if ("a"..."z").contains(c) || ("0"..."9").contains(c) { out.unicodeScalars.append(c) } else if !out.isEmpty, !out.hasSuffix("-") { out += "-" }
        }
        out = String(out.prefix(63)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return out.isEmpty ? "larkspur" : out
    }
}

/// The language that apps start in.
public final class SystemLanguage: SystemService {
    public static let shared = SystemLanguage()
    private init() { super.init("org.freedesktop.locale1", "/org/freedesktop/locale1") }

    /// Such as "de_DE.UTF-8".
    public var current: String {
        let all = values["Locale"]?.items.compactMap(\.string) ?? []
        return all.first { $0.hasPrefix("LANG=") }.map { String($0.dropFirst(5)) } ?? ProcessInfo.processInfo.environment["LANG"] ?? "C.UTF-8"
    }
    /// All that the system can be set to: installed ones, and those it can make.
    public static let all: [String] = {
        let list = (try? String(contentsOfFile: "/usr/share/i18n/SUPPORTED", encoding: .utf8)) ?? ""
        let found = list.split(separator: "\n").compactMap { line -> String? in
            let parts = line.split(separator: " ")
            guard parts.count == 2, parts[1] == "UTF-8", let name = parts.first.map(String.init), name.contains("_"), !name.contains("@") else { return nil }
            return name.hasSuffix(".UTF-8") ? name : name + ".UTF-8"
        }
        return Array(Set(found.isEmpty ? installed : found)).sorted { title($0).localizedStandardCompare(title($1)) == .orderedAscending }
    }()
    /// Where there is no list, all languages may be there already.
    private static var installed: [String] {
        let process = Process(), pipe = Pipe()
        (process.executableURL, process.arguments, process.standardOutput, process.standardError) = (URL(fileURLWithPath: "/usr/bin/locale"), ["-a"], pipe, FileHandle.nullDevice)
        guard (try? process.run()) != nil else { return [] }
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return read(text)
    }
    static func read(_ text: String) -> [String] {
        text.split(separator: "\n").filter { $0.hasSuffix(".utf8") && $0.contains("_") && !$0.contains("@") }.map { $0.dropLast(5) + ".UTF-8" }
    }
    /// In the language itself, so that whoever needs it can read it: "Deutsch (Deutschland)".
    public static func title(_ name: String) -> String {
        let id = name.split(separator: ".").first.map(String.init) ?? name
        guard id != "C", id != "POSIX" else { return "English" }
        let text = Locale(identifier: id).localizedString(forIdentifier: id) ?? id
        return text.prefix(1).localizedUppercase + text.dropFirst()
    }
    public static func englishTitle(_ name: String) -> String { Locale(identifier: "en").localizedString(forIdentifier: name.split(separator: ".").first.map(String.init) ?? name) ?? name }
    public func set(_ name: String, _ done: @escaping (String?) -> Void) { set("SetLocale", [.array("s", [.string("LANG=" + name)]), .bool(true)], done) }
}

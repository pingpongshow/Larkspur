import Foundation
@_spi(Shell) import LarkspurKit

/// The connection to the network, as NetworkManager has it.
public final class Network {
    public static let shared = Network()

    /// All access points of one name.
    public struct WiFi: Equatable {
        public enum Security { case open, password, enterprise }
        public var name: String, security: Security
        /// From 0 to 1.
        public var strength: Double
        /// It has been used before, so it needs no password.
        public var isKnown: Bool, isCurrent: Bool
        fileprivate var ssid: Data, point: String
    }
    public enum State: Equatable { case none, connecting, connected }
    public enum Failure: Error { case password, other(String) }

    private static let name = "org.freedesktop.NetworkManager", root = "/org/freedesktop/NetworkManager"
    private let observers = Observers()
    public func observe(_ change: @escaping () -> Void) -> Observation { observers.add(change) }
    private var manager: BusObject!
    private var devices: [String: BusObject] = [:]
    private var radios: [String: BusObject] = [:], points: [String: BusObject] = [:]
    /// The networks that were used before: their names, and where they are kept.
    private var known: [Data: [String]] = [:]
    private var subscriptions: [Bus.Subscription] = []
    private var attempt: Attempt?
    private var isTelling = false

    private final class Attempt {
        let ssid: Data, isNew: Bool, done: (Failure?) -> Void
        var connection = "", timer: EventLoop.Timer?
        init(_ ssid: Data, _ isNew: Bool, _ done: @escaping (Failure?) -> Void) { (self.ssid, self.isNew, self.done) = (ssid, isNew, done) }
    }

    private init() {
        manager = BusObject(.system, Self.name, Self.root, Self.name) { [unowned self] in managerChanged() }
        for signal in ["NewConnection", "ConnectionRemoved"] {
            subscriptions.append(Bus.system.subscribe(Self.name, Self.root + "/Settings", Self.name + ".Settings", signal) { [unowned self] _ in readKnown() })
        }
        // Why a connection did not come about is only said as it happens.
        subscriptions.append(Bus.system.subscribe(Self.name, nil, Self.name + ".Device", "StateChanged") { [unowned self] message in
            let numbers = message.arguments.compactMap(\.int)
            if numbers.count == 3 { deviceChanged(numbers[0], why: numbers[2]) }
        })
    }

    /// Many changes come at once.
    private func tell() {
        guard !isTelling else { return }
        isTelling = true
        Application.shared.loop.schedule(after: 0.03) { [self] in isTelling = false; observers.tell() }
    }

    private func managerChanged() {
        let paths = Set(manager["Devices"]?.items.compactMap(\.string) ?? [])
        for path in devices.keys where !paths.contains(path) { (devices[path], radios[path]) = (nil, nil) }
        for path in paths where devices[path] == nil {
            devices[path] = BusObject(.system, Self.name, path, Self.name + ".Device", isWatched: false) { [unowned self] in
                if devices[path]?["DeviceType"]?.int == 2, radios[path] == nil {
                    radios[path] = BusObject(.system, Self.name, path, Self.name + ".Device.Wireless", isWatched: false) { [unowned self] in radioChanged() }
                }
                tell()
            }
        }
        if manager.exists, known.isEmpty { readKnown() }
        tell()
    }
    private func radioChanged() {
        let paths = Set(radios.values.flatMap { $0["AccessPoints"]?.items.compactMap(\.string) ?? [] })
        for path in points.keys where !paths.contains(path) { points[path] = nil }
        for path in paths where points[path] == nil {
            points[path] = BusObject(.system, Self.name, path, Self.name + ".AccessPoint", isWatched: false) { [unowned self] in tell() }
        }
        tell()
    }
    private func readKnown() {
        let settings = Self.name + ".Settings"
        Bus.system.call(Self.name, Self.root + "/Settings", settings, "ListConnections", starts: false) { [self] result in
            guard case .success(let values) = result else { return }
            var new: [Data: [String]] = [:], left = values.first?.items.compactMap(\.string) ?? []
            let count = left.count
            if count == 0 { known = [:]; return tell() }
            var answers = 0
            while let path = left.popLast() {
                Bus.system.call(Self.name, path, settings + ".Connection", "GetSettings", starts: false) { [self] result in
                    answers += 1
                    if case .success(let values) = result, let ssid = values.first?.dictionary["802-11-wireless"]?.dictionary["ssid"]?.data { new[ssid, default: []].append(path) }
                    if answers == count { known = new; tell() }
                }
            }
        }
    }

    // MARK: What there is

    public var exists: Bool { manager.exists }
    public var hasWiFi: Bool { !radios.isEmpty }
    public var isWiFiOn: Bool { manager["WirelessEnabled"]?.bool ?? false }
    /// A switch at the computer has turned it off.
    public var isWiFiBlocked: Bool { manager["WirelessHardwareEnabled"]?.bool == false }
    public func setWiFi(on: Bool) { manager.set("WirelessEnabled", .bool(on)) }
    /// 4 is the whole internet; 2 a page where one has to sign in first.
    public var needsSignIn: Bool { manager["Connectivity"]?.int == 2 }

    private func state(_ device: BusObject) -> State {
        switch device["State"]?.int ?? 0 {
        case 100: .connected
        case 40..<100: .connecting
        default: .none
        }
    }
    public var wiredState: State { devices.values.filter { $0["DeviceType"]?.int == 1 }.map(state).max { rank($0) < rank($1) } ?? .none }
    public var wiFiState: State { radios.keys.compactMap { devices[$0] }.map(state).max { rank($0) < rank($1) } ?? .none }
    private func rank(_ state: State) -> Int { state == .connected ? 2 : state == .connecting ? 1 : 0 }

    /// Those in reach, the one in use first, then the known ones, then by name.
    public var wiFis: [WiFi] {
        let current = Set(radios.filter { path, _ in devices[path].map { state($0) != .none } ?? false }.values.compactMap { $0["ActiveAccessPoint"]?.string })
        var found: [Data: WiFi] = [:]
        for (path, point) in points {
            guard let ssid = point["Ssid"]?.data, !ssid.isEmpty else { continue }
            let keys = (point["RsnFlags"]?.int ?? 0) | (point["WpaFlags"]?.int ?? 0), isPrivate = (point["Flags"]?.int ?? 0) & 1 != 0
            // 0x100 is WPA with a password, 0x400 WPA3, 0x200 a name and a password.
            let security: WiFi.Security = keys & 0x200 != 0 && keys & 0x500 == 0 ? .enterprise : keys & 0x500 != 0 || isPrivate ? .password : .open
            var new = WiFi(name: String(decoding: ssid, as: UTF8.self), security: security, strength: Double(point["Strength"]?.int ?? 0) / 100,
                           isKnown: known[ssid] != nil, isCurrent: current.contains(path), ssid: ssid, point: path)
            if let old = found[ssid] {
                new.isCurrent = new.isCurrent || old.isCurrent
                if old.strength > new.strength { (new.strength, new.point) = (old.strength, old.point) }
            }
            found[ssid] = new
        }
        return found.values.sorted {
            ($0.isCurrent ? 0 : $0.isKnown ? 1 : 2, $0.name.lowercased(), $0.name) < ($1.isCurrent ? 0 : $1.isKnown ? 1 : 2, $1.name.lowercased(), $1.name)
        }
    }
    public var currentWiFi: WiFi? { wiFis.first(where: \.isCurrent) }

    // MARK: What can be done

    /// Looks for networks. They come in one after the other.
    public func scan() {
        for radio in radios.values { radio.call("RequestScan", [.array("{sv}", [])], canAsk: true) }
    }

    /// `done` gets nil once it works.
    public func join(_ wiFi: WiFi, password: String? = nil, _ done: @escaping (Failure?) -> Void) {
        guard let device = radios.keys.sorted().first else { return done(.other("There is no Wi-Fi in this computer.")) }
        end(nil)
        let attempt = Attempt(wiFi.ssid, password != nil, done)
        self.attempt = attempt
        attempt.timer = Application.shared.loop.schedule(after: 45) { [unowned self] in end(.other("The network did not answer.")) }
        let started = { [unowned self, unowned attempt] (result: Result<[BusValue], BusError>) in
            switch result {
            case .success(let values): attempt.connection = values.first?.string ?? attempt.connection
            case .failure(let error): if self.attempt === attempt { end(.other(error.message)) }
            }
        }
        if password == nil, let path = known[wiFi.ssid]?.first {
            return manager.call("ActivateConnection", [.path(path), .path(device), .path("/")], timeout: 30, canAsk: true, started)
        }
        // One with a wrong password must not stay and be tried again.
        for path in known[wiFi.ssid] ?? [] { delete(path) }
        var settings: [BusValue] = []
        func group(_ name: String, _ values: [(String, BusValue)]) {
            settings.append(.entry(.string(name), .array("{sv}", values.map { .entry(.string($0.0), .variant($0.1)) })))
        }
        group("802-11-wireless", [("ssid", .bytes(wiFi.ssid))])
        if let password {
            let point = points[wiFi.point], isOnlyNew = ((point?["RsnFlags"]?.int ?? 0) & 0x500) == 0x400
            group("802-11-wireless-security", [("key-mgmt", .string(isOnlyNew ? "sae" : "wpa-psk")), ("psk", .string(password))])
        }
        manager.call("AddAndActivateConnection", [.array("{sa{sv}}", settings), .path(device), .path(wiFi.point)], timeout: 30, canAsk: true, started)
    }
    private func deviceChanged(_ state: Int, why: Int) {
        guard attempt != nil else { return }
        if state == 100 { end(nil, isDone: true) }
        // 60: it asks for a password, and nobody but us could give one.
        if state == 60, why == 7 || why == 8 { end(.password) }
        if state == 120 { end([7, 8, 9, 10, 11].contains(why) ? .password : .other("The connection could not be made.")) }
    }
    private func end(_ failure: Failure?, isDone: Bool = false) {
        guard let attempt else { return }
        self.attempt = nil
        attempt.timer?.cancel()
        if case .password? = failure, attempt.isNew, attempt.connection.contains("/Settings/") { delete(attempt.connection) }
        if failure != nil || isDone { attempt.done(failure) }
    }
    private func delete(_ path: String) { Bus.system.call(Self.name, path, Self.name + ".Settings.Connection", "Delete", canAsk: true, starts: false) }

    public func leave() {
        for path in radios.keys { devices[path]?.call("Disconnect", canAsk: true) }
    }
    public func forget(_ wiFi: WiFi) { for path in known[wiFi.ssid] ?? [] { delete(path) } }
}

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
    /// The connections that are in use, also those inside of others.
    private var actives: [String: BusObject] = [:]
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
        let active = Set(manager["ActiveConnections"]?.items.compactMap(\.string) ?? [])
        for path in actives.keys where !active.contains(path) { actives[path] = nil }
        for path in active where actives[path] == nil {
            actives[path] = BusObject(.system, Self.name, path, Self.name + ".Connection.Active", isWatched: false) { [unowned self] in tell() }
        }
        if !manager.exists { hasRead = false } else if !hasRead { hasRead = true; readKnown() }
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
    private var hasRead = false
    private func readKnown() {
        let settings = Self.name + ".Settings"
        Bus.system.call(Self.name, Self.root + "/Settings", settings, "ListConnections", starts: false) { [self] result in
            guard case .success(let values) = result else { return }
            var new: [Data: [String]] = [:], left = values.first?.items.compactMap(\.string) ?? []
            let count = left.count
            if count == 0 { (known, vpns) = ([:], []); return tell() }
            var answers = 0, tunnels: [VPN] = []
            while let path = left.popLast() {
                Bus.system.call(Self.name, path, settings + ".Connection", "GetSettings", starts: false) { [self] result in
                    answers += 1
                    if case .success(let values) = result, let groups = values.first?.dictionary {
                        if let ssid = groups["802-11-wireless"]?.dictionary["ssid"]?.data { new[ssid, default: []].append(path) }
                        let about = groups["connection"]?.dictionary ?? [:]
                        if let type = about["type"]?.string, type == "vpn" || type == "wireguard" {
                            tunnels.append(VPN(name: about["id"]?.string ?? "VPN", kind: type == "wireguard" ? "WireGuard" : Self.kind(groups["vpn"]?.dictionary["service-type"]?.string ?? ""), path: path))
                        }
                    }
                    if answers == count { (known, vpns) = (new, tunnels.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }); tell() }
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

    // MARK: Details

    /// A way out of this computer, as it is now.
    public struct Link: Equatable {
        public var title: String, isWiFi: Bool, state: State
        public var address = "", router = "", names: [String] = [], newAddress = "", hardware = "", speed = 0
        public var prefix = 0
        /// Its addresses are set by hand, not given by the network.
        public var isManual = false
        /// It has settings that can be changed: it is connected, or could be.
        public var canBeSet = false
        fileprivate var device = ""
    }
    /// Reads all of them. `done` runs once.
    public func readLinks(_ done: @escaping ([Link]) -> Void) {
        let all = devices.sorted { $0.key < $1.key }.filter { [1, 2].contains($0.value["DeviceType"]?.int) && ($0.value["State"]?.int ?? 0) > 10 }
        let wired = all.filter { $0.value["DeviceType"]?.int == 1 }.count
        var links: [Link] = [], left = 1
        func finish() { left -= 1; if left == 0 { done(links) } }
        for (i, (path, device)) in all.enumerated() {
            let isWiFi = device["DeviceType"]?.int == 2, port = device["Interface"]?.string ?? ""
            var link = Link(title: isWiFi ? tr("Wi-Fi") : wired > 1 ? "Ethernet (\(port))" : "Ethernet", isWiFi: isWiFi, state: state(device))
            link.hardware = device["HwAddress"]?.string ?? ""
            link.device = path
            links.append(link)
            left += 1
            connection(of: device) { connection in
                guard let connection else { return finish() }
                links[i].canBeSet = true
                Bus.system.call(Self.name, connection, Self.name + ".Settings.Connection", "GetSettings", starts: false) { result in
                    if case .success(let values) = result { links[i].isManual = values.first?.dictionary["ipv4"]?.dictionary["method"]?.string == "manual" }
                    finish()
                }
            }
            func read(_ path: String, _ interface: String, _ then: @escaping ([String: BusValue]) -> Void) {
                guard path.count > 1 else { return }
                left += 1
                Bus.system.call(Self.name, path, "org.freedesktop.DBus.Properties", "GetAll", [.string(Self.name + interface)], starts: false) { result in
                    if case .success(let values) = result { then(values.first?.dictionary ?? [:]) }
                    finish()
                }
            }
            guard link.state == .connected else { continue }
            read(device["Ip4Config"]?.string ?? "", ".IP4Config") { values in
                links[i].address = values["AddressData"]?.items.first?.dictionary["address"]?.string ?? ""
                links[i].prefix = values["AddressData"]?.items.first?.dictionary["prefix"]?.int ?? 0
                links[i].router = values["Gateway"]?.string ?? ""
                links[i].names = values["NameserverData"]?.items.compactMap { $0.dictionary["address"]?.string } ?? []
            }
            read(device["Ip6Config"]?.string ?? "", ".IP6Config") { values in
                // One that starts like this only reaches the next room.
                links[i].newAddress = values["AddressData"]?.items.compactMap { $0.dictionary["address"]?.string }.first { !$0.hasPrefix("fe80") } ?? ""
            }
            if !isWiFi { read(path, ".Device.Wired") { links[i].speed = $0["Speed"]?.int ?? 0 } }
        }
        finish()
    }

    // MARK: Addresses set by hand

    /// How a link gets its IPv4 address, and which servers it asks for names.
    public struct Addresses: Equatable {
        public var isManual = false
        public var address = "", mask = "255.255.255.0", router = ""
        /// When there are any, they are asked instead of those the network gives. IPv4 or IPv6.
        public var names: [String] = []
        public init() {}
    }
    /// The settings a device uses, or would use.
    private func connection(of device: BusObject, _ then: @escaping (String?) -> Void) {
        if let active = device["ActiveConnection"]?.string, active.count > 1 {
            if let path = actives[active]?["Connection"]?.string, path.count > 1 { return then(path) }
            Bus.system.call(Self.name, active, "org.freedesktop.DBus.Properties", "Get", [.string(Self.name + ".Connection.Active"), .string(tr("Connection"))], starts: false) { result in
                if case .success(let values) = result, let path = values.first?.string, path.count > 1 { then(path) } else { then(nil) }
            }
        } else { then(device["AvailableConnections"]?.items.first?.string) }
    }
    private func settings(of link: Link, _ then: @escaping (((path: String, groups: [BusValue]))?) -> Void) {
        guard let device = devices[link.device] else { return then(nil) }
        connection(of: device) { path in
            guard let path else { return then(nil) }
            Bus.system.call(Self.name, path, Self.name + ".Settings.Connection", "GetSettings", starts: false) { result in
                if case .success(let values) = result, let all = values.first { then((path, all.items)) } else { then(nil) }
            }
        }
    }
    /// What the link is set to now; nil if it has no settings.
    public func addresses(of link: Link, _ done: @escaping (Addresses?) -> Void) {
        settings(of: link) { found in
            guard let found else { return done(nil) }
            let groups = BusValue.array("{sa{sv}}", found.groups).dictionary
            done(Self.addresses(ipv4: groups["ipv4"]?.dictionary ?? [:], ipv6: groups["ipv6"]?.dictionary ?? [:]))
        }
    }
    static func addresses(ipv4: [String: BusValue], ipv6: [String: BusValue]) -> Addresses {
        var a = Addresses()
        a.isManual = ipv4["method"]?.string == "manual"
        if let first = ipv4["address-data"]?.items.first?.dictionary {
            a.address = first["address"]?.string ?? ""
            if let prefix = first["prefix"]?.int { a.mask = mask(prefix) }
        }
        a.router = ipv4["gateway"]?.string ?? ""
        a.names = (ipv4["dns"]?.items.compactMap(\.int).map { n in (0..<4).map { String((n >> ($0 * 8)) & 0xff) }.joined(separator: ".") } ?? [])
            + (ipv6["dns"]?.items.compactMap(\.data).compactMap(text(v6:)) ?? [])
        return a
    }
    /// Sets them, and uses them at once. `done` gets why not, or nil.
    public func set(_ addresses: Addresses, for link: Link, _ done: @escaping (String?) -> Void) {
        settings(of: link) { [self] found in
            guard let found, let device = devices[link.device] else { return done(tr("This connection has no settings that can be changed.")) }
            let groups = Self.change(found.groups, to: addresses)
            Bus.system.call(Self.name, found.path, Self.name + ".Settings.Connection", "Update", [.array("{sa{sv}}", groups)], timeout: 30, canAsk: true, starts: false) { [self] result in
                if case .failure(let error) = result { return done(error.message) }
                // Used at once, without letting go of the connection if it can be helped.
                device.call("Reapply", [.array("{sa{sv}}", []), .uint64(0), .uint32(0)], canAsk: true) { [self] result in
                    guard case .failure = result else { return done(nil) }
                    manager.call("ActivateConnection", [.path(found.path), .path(link.device), .path("/")], timeout: 30, canAsk: true) { result in
                        if case .failure(let error) = result { done(error.message) } else { done(nil) }
                    }
                }
            }
        }
    }
    /// The settings with these addresses, and the rest as they were.
    static func change(_ groups: [BusValue], to a: Addresses) -> [BusValue] {
        let v4 = a.names.filter(isIPv4), v6 = a.names.filter { !isIPv4($0) }.compactMap(bytes(v6:))
        func entries(_ values: [(String, BusValue)]) -> [BusValue] { values.map { .entry(.string($0.0), .variant($0.1)) } }
        var ipv4: [(String, BusValue)] = [("method", .string(a.isManual ? "manual" : "auto"))]
        if a.isManual {
            ipv4.append(("address-data", .array("a{sv}", [.array("{sv}", entries([("address", .string(a.address)), ("prefix", .uint32(UInt32(prefix(a.mask) ?? 24)))]))])))
            if !a.router.isEmpty { ipv4.append(("gateway", .string(a.router))) }
        }
        ipv4 += [("dns", .array("u", v4.compactMap(number(v4:)).map(BusValue.uint32))), ("ignore-auto-dns", .bool(!a.names.isEmpty))]
        let ipv6: [(String, BusValue)] = [("dns", .array("ay", v6.map(BusValue.bytes))), ("ignore-auto-dns", .bool(!a.names.isEmpty))]
        // The old way of giving addresses would win over the new one.
        let gone: [String: Set<String>] = ["ipv4": ["method", "address-data", "addresses", "gateway", "dns", "dns-data", "ignore-auto-dns"], "ipv6": ["dns", "dns-data", "ignore-auto-dns"]]
        var out: [BusValue] = [], seen: Set<String> = []
        for case .entry(let key, let value) in groups {
            guard let name = key.string else { continue }
            seen.insert(name)
            guard let drop = gone[name] else { out.append(.entry(key, value)); continue }
            var kept: [BusValue] = []
            for case .entry(let k, let v) in value.items where !drop.contains(k.string ?? "") { kept.append(.entry(k, v)) }
            out.append(.entry(key, .array("{sv}", kept + entries(name == "ipv4" ? ipv4 : ipv6))))
        }
        if !seen.contains("ipv4") { out.append(.entry(.string("ipv4"), .array("{sv}", entries(ipv4)))) }
        if !seen.contains("ipv6"), !v6.isEmpty { out.append(.entry(.string("ipv6"), .array("{sv}", entries([("method", .string("auto"))] + ipv6)))) }
        return out
    }

    public static func isIPv4(_ text: String) -> Bool { number(v4: text) != nil }
    public static func isAddress(_ text: String) -> Bool { isIPv4(text) || bytes(v6: text) != nil }
    /// As NetworkManager keeps it: the bytes in the order they are sent.
    static func number(v4 text: String) -> UInt32? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var n: UInt32 = 0
        for (i, part) in parts.enumerated() {
            guard (1...3).contains(part.count), part.allSatisfy(\.isASCII), let byte = UInt8(part), part == "0" || !part.hasPrefix("0") else { return nil }
            n |= UInt32(byte) << (8 * UInt32(i))
        }
        return n
    }
    static func bytes(v6 text: String) -> Data? {
        var raw = in6_addr()
        guard text.contains(":"), inet_pton(AF_INET6, text, &raw) == 1 else { return nil }
        return withUnsafeBytes(of: &raw) { Data($0) }
    }
    static func text(v6 data: Data) -> String? {
        guard data.count == 16 else { return nil }
        var raw = in6_addr(), out = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        _ = withUnsafeMutableBytes(of: &raw) { data.copyBytes(to: $0) }
        return inet_ntop(AF_INET6, &raw, &out, socklen_t(out.count)) == nil ? nil : String(cString: out)
    }
    /// A mask such as 255.255.255.0, or a prefix such as 24 or /24, as a prefix.
    public static func prefix(_ mask: String) -> Int? {
        let text = mask.hasPrefix("/") ? String(mask.dropFirst()) : mask
        if let n = Int(text), (0...32).contains(n), !text.contains(".") { return n }
        guard let n = number(v4: text)?.byteSwapped else { return nil }
        let ones = n.leadingZeroBitCount == 0 ? (~n).leadingZeroBitCount : 0
        return n == 0 ? 0 : n << ones == 0 ? ones : nil
    }
    public static func mask(_ prefix: Int) -> String {
        let n: UInt32 = prefix <= 0 ? 0 : UInt32.max << UInt32(32 - min(prefix, 32))
        return (0..<4).map { String((n >> (24 - $0 * 8)) & 0xff) }.joined(separator: ".")
    }

    // MARK: VPN

    public struct VPN: Equatable {
        public var name: String, kind: String
        fileprivate var path: String
    }
    public private(set) var vpns: [VPN] = []
    private static func kind(_ service: String) -> String {
        let name = service.split(separator: ".").last.map(String.init) ?? ""
        return ["openvpn": "OpenVPN", "vpnc": "Cisco", "openconnect": "AnyConnect", "strongswan": "IKEv2", "l2tp": "L2TP", "pptp": "PPTP"][name] ?? name
    }
    private func active(_ vpn: VPN) -> (path: String, object: BusObject)? { actives.first { $0.value["Connection"]?.string == vpn.path }.map { ($0.key, $0.value) } }
    public func state(of vpn: VPN) -> State {
        switch active(vpn)?.object["State"]?.int {
        case 1: .connecting
        case 2: .connected
        default: .none
        }
    }
    public func set(_ vpn: VPN, on: Bool, _ done: @escaping (String?) -> Void) {
        let told = { (result: Result<[BusValue], BusError>) in if case .failure(let error) = result { done(error.message) } else { done(nil) } }
        if on { manager.call("ActivateConnection", [.path(vpn.path), .path("/"), .path("/")], timeout: 40, canAsk: true, told) }
        else if let path = active(vpn)?.path { manager.call("DeactivateConnection", [.path(path)], canAsk: true, told) }
    }
    public func remove(_ vpn: VPN) { delete(vpn.path) }
    /// From a file that the administrator of a VPN gives out.
    public func addVPN(_ file: String, _ done: @escaping (String?) -> Void) {
        let kind = file.lowercased().hasSuffix(".conf") ? "wireguard" : "openvpn"
        Application.shared.loop.inBackground({ () -> String? in
            let process = Process(), output = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/nmcli")
            process.arguments = ["connection", "import", "type", kind, "file", file]
            (process.standardError, process.standardOutput) = (output, FileHandle.nullDevice)
            do { try process.run() } catch { return tr("This computer has no program for it.") }
            let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            return process.terminationStatus == 0 ? nil : text.replacingOccurrences(of: "Error: ", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        }) { done($0) }
    }

    // MARK: What can be done

    /// Looks for networks. They come in one after the other.
    public func scan() {
        for radio in radios.values { radio.call("RequestScan", [.array("{sv}", [])], canAsk: true) }
    }

    /// How one signs in to the network of a company or a school (WPA Enterprise, 802.1X).
    public struct SignIn: Equatable {
        public enum Method: String, CaseIterable, Sendable {
            case peap, ttls, tls
            public var title: String { switch self { case .peap: "PEAP"; case .ttls: "TTLS"; case .tls: tr("TLS (certificate)") } }
        }
        public var method = Method.peap
        public var name = "", password = ""
        /// Shown to the network before the real name is sent, safely. Some want "anonymous".
        public var outerName = ""
        /// The certificate that the network's own must come from, as a file. Without it, those that the
        /// system trusts are used, and then `domain` must say whose it is.
        public var authority: String?
        /// The end of the network's own name, such as "example.edu", which its certificate must have.
        public var domain = ""
        /// For TLS: one's own certificate and key, as a .p12 file or as two .pem files, and the key's password.
        public var certificate: String?, key: String?
        public var keyPassword = ""
        public init() {}

        /// What is missing, in words; nil when it can be tried.
        public var problem: String? {
            if name.trimmingCharacters(in: .whitespaces).isEmpty { return tr("A user name is needed.") }
            if method == .tls ? certificate == nil : password.isEmpty { return method == .tls ? tr("Your certificate is needed.") : tr("A password is needed.") }
            if authority == nil, domain.trimmingCharacters(in: .whitespaces).isEmpty { return tr("Choose the network’s certificate, or give its domain, so that no other network can pose as it.") }
            return nil
        }
        /// As NetworkManager wants them.
        var settings: [(String, BusValue)] {
            func file(_ path: String) -> BusValue { .bytes(Data(("file://" + path).utf8) + [0]) }
            var values: [(String, BusValue)] = [("eap", .array("s", [.string(method.rawValue)])), ("identity", .string(name.trimmingCharacters(in: .whitespaces)))]
            if !outerName.isEmpty, method != .tls { values.append(("anonymous-identity", .string(outerName))) }
            if let authority { values.append(("ca-cert", file(authority))) } else { values.append(("system-ca-certs", .bool(true))) }
            if !domain.isEmpty { values.append(("domain-suffix-match", .string(domain.trimmingCharacters(in: .whitespaces)))) }
            switch method {
            case .peap, .ttls: values += [("password", .string(password)), ("phase2-auth", .string("mschapv2"))]
            case .tls:
                if let certificate { values.append(("client-cert", file(certificate))); values.append(("private-key", file(key ?? certificate))) }
                values.append(("private-key-password", .string(keyPassword)))
            }
            return values
        }
    }

    /// `done` gets nil once it works.
    public func join(_ wiFi: WiFi, signIn: SignIn, _ done: @escaping (Failure?) -> Void) {
        connect(wiFi, isNew: true, [("802-11-wireless-security", [("key-mgmt", .string("wpa-eap"))]), ("802-1x", signIn.settings)], done)
    }

    /// `done` gets nil once it works.
    public func join(_ wiFi: WiFi, password: String? = nil, _ done: @escaping (Failure?) -> Void) {
        if password == nil, known[wiFi.ssid]?.first != nil { return connect(wiFi, isNew: false, [], done) }
        var security: [(String, [(String, BusValue)])] = []
        if let password {
            let point = points[wiFi.point], isOnlyNew = ((point?["RsnFlags"]?.int ?? 0) & 0x500) == 0x400
            security.append(("802-11-wireless-security", [("key-mgmt", .string(isOnlyNew ? "sae" : "wpa-psk")), ("psk", .string(password))]))
        }
        connect(wiFi, isNew: password != nil, security, done)
    }
    private func connect(_ wiFi: WiFi, isNew: Bool, _ security: [(String, [(String, BusValue)])], _ done: @escaping (Failure?) -> Void) {
        guard let device = radios.keys.sorted().first else { return done(.other(tr("There is no Wi-Fi in this computer."))) }
        end(nil)
        let attempt = Attempt(wiFi.ssid, isNew, done)
        self.attempt = attempt
        attempt.timer = Application.shared.loop.schedule(after: 45) { [unowned self] in end(.other(tr("The network did not answer."))) }
        let started = { [unowned self, unowned attempt] (result: Result<[BusValue], BusError>) in
            switch result {
            case .success(let values): attempt.connection = values.first?.string ?? attempt.connection
            case .failure(let error): if self.attempt === attempt { end(.other(error.message)) }
            }
        }
        if !isNew, let path = known[wiFi.ssid]?.first {
            return manager.call("ActivateConnection", [.path(path), .path(device), .path("/")], timeout: 30, canAsk: true, started)
        }
        // One with a wrong password must not stay and be tried again.
        for path in known[wiFi.ssid] ?? [] { delete(path) }
        var settings: [BusValue] = []
        func group(_ name: String, _ values: [(String, BusValue)]) {
            settings.append(.entry(.string(name), .array("{sv}", values.map { .entry(.string($0.0), .variant($0.1)) })))
        }
        group("802-11-wireless", [("ssid", .bytes(wiFi.ssid))])
        for (name, values) in security { group(name, values) }
        manager.call("AddAndActivateConnection", [.array("{sa{sv}}", settings), .path(device), .path(wiFi.point)], timeout: 30, canAsk: true, started)
    }
    /// One that does not tell its name.
    public func joinHidden(_ name: String, password: String?, _ done: @escaping (Failure?) -> Void) {
        guard let device = radios.keys.sorted().first else { return done(.other(tr("There is no Wi-Fi in this computer."))) }
        end(nil)
        let attempt = Attempt(Data(name.utf8), true, done)
        self.attempt = attempt
        attempt.timer = Application.shared.loop.schedule(after: 45) { [unowned self] in end(.other(tr("The network did not answer."))) }
        func group(_ name: String, _ values: [(String, BusValue)]) -> BusValue {
            .entry(.string(name), .array("{sv}", values.map { .entry(.string($0.0), .variant($0.1)) }))
        }
        var settings = [group("connection", [("id", .string(name)), ("type", .string("802-11-wireless"))]),
                        group("802-11-wireless", [("ssid", .bytes(attempt.ssid)), ("hidden", .bool(true))])]
        if let password { settings.append(group("802-11-wireless-security", [("key-mgmt", .string("wpa-psk")), ("psk", .string(password))])) }
        manager.call("AddAndActivateConnection", [.array("{sa{sv}}", settings), .path(device), .path("/")], timeout: 30, canAsk: true) { [unowned self, unowned attempt] result in
            switch result {
            case .success(let values): attempt.connection = values.first?.string ?? ""
            case .failure(let error): if self.attempt === attempt { end(.other(error.message)) }
            }
        }
    }
    private func deviceChanged(_ state: Int, why: Int) {
        guard attempt != nil else { return }
        if state == 100 { end(nil, isDone: true) }
        // 60: it asks for a password, and nobody but us could give one.
        if state == 60, why == 7 || why == 8 { end(.password) }
        if state == 120 { end([7, 8, 9, 10, 11].contains(why) ? .password : .other(tr("The connection could not be made."))) }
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

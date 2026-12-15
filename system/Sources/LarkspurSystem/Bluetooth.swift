import Foundation
@_spi(Shell) import LarkspurKit

/// Headphones, mice and keyboards without a cable, as BlueZ knows them.
public final class Bluetooth {
    public static let shared = Bluetooth()

    public struct Device: Equatable {
        public enum Kind { case headphones, speaker, mouse, keyboard, phone, computer, game, other }
        public var name: String, kind: Kind, isPaired: Bool, isConnected: Bool
        /// From 0 to 1, if it says so.
        public var battery: Double?
        fileprivate(set) public var path: String
    }
    private static let name = "org.bluez", manager = "org.freedesktop.DBus.ObjectManager"
    private let observers = Observers()
    public func observe(_ change: @escaping () -> Void) -> Observation { observers.add(change) }
    private var objects: [String: [String: [String: BusValue]]] = [:]
    private var subscriptions: [Bus.Subscription] = []
    private var isTelling = false
    /// Being connected or left now.
    public private(set) var busy: Set<String> = []

    private init() {
        subscriptions = [
            Bus.system.subscribe(Self.name, nil, Self.manager, "InterfacesAdded") { [unowned self] message in
                guard message.arguments.count == 2, let path = message.arguments[0].string else { return }
                objects[path, default: [:]].merge(message.arguments[1].dictionary.mapValues(\.dictionary)) { $1 }
                tell()
            },
            Bus.system.subscribe(Self.name, nil, Self.manager, "InterfacesRemoved") { [unowned self] message in
                guard message.arguments.count == 2, let path = message.arguments[0].string else { return }
                for interface in message.arguments[1].items.compactMap(\.string) { objects[path]?[interface] = nil }
                if objects[path]?.isEmpty == true { objects[path] = nil }
                tell()
            },
            Bus.system.subscribe(Self.name, nil, "org.freedesktop.DBus.Properties", "PropertiesChanged") { [unowned self] message in
                guard message.arguments.count == 3, let interface = message.arguments[0].string else { return }
                objects[message.path, default: [:]][interface, default: [:]].merge(message.arguments[1].dictionary) { $1 }
                for key in message.arguments[2].items.compactMap(\.string) { objects[message.path]?[interface]?[key] = nil }
                tell()
            },
            Bus.system.subscribe("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "NameOwnerChanged") { [unowned self] message in
                guard message.arguments.count == 3, message.arguments[0].string == Self.name else { return }
                if message.arguments[2].string?.isEmpty != false { objects = [:]; tell() } else { read() }
            },
        ]
        read()
    }
    private func read() {
        Bus.system.call(Self.name, "/", Self.manager, "GetManagedObjects", starts: false) { [self] result in
            guard case .success(let values) = result else { return }
            objects = (values.first?.dictionary ?? [:]).mapValues { $0.dictionary.mapValues(\.dictionary) }
            tell()
        }
    }
    private func tell() {
        guard !isTelling else { return }
        isTelling = true
        Application.shared.loop.schedule(after: 0.03) { [self] in isTelling = false; observers.tell() }
    }

    private var adapter: String? { objects.filter { $0.value["org.bluez.Adapter1"] != nil }.keys.sorted().first }
    public var exists: Bool { adapter != nil }
    public var isOn: Bool { adapter.flatMap { objects[$0]?["org.bluez.Adapter1"]?["Powered"]?.bool } ?? false }
    public func set(on: Bool) {
        guard let adapter else { return }
        Bus.system.call(Self.name, adapter, "org.freedesktop.DBus.Properties", "Set", [.string("org.bluez.Adapter1"), .string("Powered"), .variant(.bool(on))], timeout: 10, canAsk: true)
    }

    /// Those that are paired come first.
    public var devices: [Device] {
        objects.compactMap { path, interfaces -> Device? in
            guard let device = interfaces["org.bluez.Device1"] else { return nil }
            // One without a name of its own is of no use to anyone.
            guard let name = device["Name"]?.string, !name.isEmpty else { return nil }
            let icon = device["Icon"]?.string ?? ""
            let kind: Device.Kind = switch icon {
            case "audio-headset", "audio-headphones": .headphones
            case "audio-card": .speaker
            case "input-mouse", "input-tablet": .mouse
            case "input-keyboard": .keyboard
            case "input-gaming": .game
            case "phone": .phone
            case "computer": .computer
            default: .other
            }
            return Device(name: device["Alias"]?.string ?? name, kind: kind, isPaired: device["Paired"]?.bool ?? false, isConnected: device["Connected"]?.bool ?? false,
                          battery: interfaces["org.bluez.Battery1"]?["Percentage"]?.number.map { $0 / 100 }, path: path)
        }.sorted { ($0.isPaired ? 0 : 1, $0.name.lowercased(), $0.path) < ($1.isPaired ? 0 : 1, $1.name.lowercased(), $1.path) }
    }

    // MARK: New devices

    /// What has to be done to pair with a device.
    public enum Question {
        /// Both show the same number if nobody is in between.
        case compare(String)
        /// To be typed on the device.
        case type(String)
        /// The device has a code, which is to be entered here.
        case enter
        /// It wants to connect.
        case allow
    }
    /// Asks, and gets nil if the answer is no. For a question that needs no text
    /// any text means yes.
    public var onQuestion: ((_ device: String, Question, _ answer: @escaping (String?) -> Void) -> Void)?
    /// The question has settled itself, or was withdrawn.
    public var onQuestionEnd: () -> Void = {}
    public private(set) var isSearching = false
    private var hasAgent = false
    private static let agent = "/org/larkspur/BluetoothAgent"

    /// Looks for devices nearby, and answers their questions meanwhile.
    public func search(_ on: Bool) {
        guard let adapter, on != isSearching else { return }
        isSearching = on
        if on {
            if !hasAgent {
                hasAgent = true
                Bus.system.offer(Self.agent) { [unowned self] in ask($0, $1) }
            }
            Bus.system.call(Self.name, "/org/bluez", "org.bluez.AgentManager1", "RegisterAgent", [.path(Self.agent), .string("KeyboardDisplay")]) { _ in
                Bus.system.call(Self.name, "/org/bluez", "org.bluez.AgentManager1", "RequestDefaultAgent", [.path(Self.agent)])
            }
        } else {
            Bus.system.call(Self.name, "/org/bluez", "org.bluez.AgentManager1", "UnregisterAgent", [.path(Self.agent)])
        }
        Bus.system.call(Self.name, adapter, "org.bluez.Adapter1", on ? "StartDiscovery" : "StopDiscovery", timeout: 10)
        tell()
    }
    private func ask(_ call: BusMessage, _ reply: Bus.Reply) -> Bool {
        let refused = "org.bluez.Error.Rejected"
        func code(_ i: Int) -> String { call.arguments.indices.contains(i) ? call.arguments[i].string ?? String(format: "%06d", call.arguments[i].int ?? 0) : "" }
        func put(_ question: Question, _ answer: @escaping (String) -> [BusValue]?) {
            guard let onQuestion else { return reply.refuse(refused, "Nobody is there") }
            let path = call.arguments.first?.string ?? "", device = objects[path]?["org.bluez.Device1"]
            onQuestion(device?["Alias"]?.string ?? device?["Name"]?.string ?? tr("A device"), question) { text in
                if let text, let values = answer(text) { reply.answer(values) } else { reply.refuse(refused, "The user said no") }
            }
        }
        switch call.member {
        case "Release": reply.answer()
        case "Cancel": onQuestionEnd(); reply.answer()
        case "RequestPinCode": put(.enter) { [.string($0)] }
        case "RequestPasskey": put(.enter) { UInt32($0).map { [.uint32($0)] } }
        case "RequestConfirmation": put(.compare(code(1))) { _ in [] }
        case "RequestAuthorization": put(.allow) { _ in [] }
        // Whoever is paired may also be used.
        case "AuthorizeService":
            let isPaired = call.arguments.first?.string.flatMap { objects[$0]?["org.bluez.Device1"]?["Paired"]?.bool } ?? false
            if isPaired { reply.answer() } else { put(.allow) { _ in [] } }
        // These only tell. The second one comes again for every key that is typed.
        case "DisplayPinCode", "DisplayPasskey":
            reply.answer()
            if call.member == "DisplayPinCode" || call.arguments.last?.int == 0 {
                let path = call.arguments.first?.string ?? ""
                onQuestion?(objects[path]?["org.bluez.Device1"]?["Alias"]?.string ?? tr("A device"), .type(code(1))) { [self] answer in
                    if answer == nil { Bus.system.call(Self.name, path, "org.bluez.Device1", "CancelPairing") }
                }
            }
        default: return false
        }
        return true
    }
    /// From now on it connects by itself. `done` gets what went wrong, or nil.
    public func pair(_ device: Device, _ done: @escaping (String?) -> Void) {
        guard busy.insert(device.path).inserted else { return }
        tell()
        Bus.system.call(Self.name, device.path, "org.bluez.Device1", "Pair", timeout: 70) { [self] result in
            busy.remove(device.path)
            onQuestionEnd()
            tell()
            if case .failure(let error) = result, !error.name.hasSuffix("AlreadyExists") {
                return done(error.name.hasSuffix("AuthenticationFailed") ? tr("The code was not right.") : error.name.hasSuffix("AuthenticationCanceled") || error.name.hasSuffix("AuthenticationRejected") ? "" : tr("It did not answer. Make sure that it is near and ready to be paired."))
            }
            Bus.system.call(Self.name, device.path, "org.freedesktop.DBus.Properties", "Set", [.string("org.bluez.Device1"), .string("Trusted"), .variant(.bool(true))])
            setConnected(true, device) { _ in }
            done(nil)
        }
    }
    public func forget(_ device: Device) {
        guard let adapter else { return }
        Bus.system.call(Self.name, adapter, "org.bluez.Adapter1", "RemoveDevice", [.path(device.path)], timeout: 10)
    }

    /// `done` gets what went wrong, or nil.
    public func setConnected(_ connected: Bool, _ device: Device, _ done: @escaping (String?) -> Void = { _ in }) {
        guard busy.insert(device.path).inserted else { return }
        tell()
        Bus.system.call(Self.name, device.path, "org.bluez.Device1", connected ? "Connect" : "Disconnect", timeout: 40) { [self] result in
            busy.remove(device.path)
            tell()
            if case .failure(let error) = result { done(error.message) } else { done(nil) }
        }
    }
}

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

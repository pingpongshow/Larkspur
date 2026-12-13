import Foundation
@_spi(Shell) import LarkspurKit

/// The properties of an object on D-Bus, kept up to date, also when the
/// program that has it starts later or starts again.
public final class BusObject {
    public let bus: Bus, name: String, path: String, interface: String
    public private(set) var values: [String: BusValue] = [:]
    /// It has answered since it was there last.
    public private(set) var exists = false
    private let onChange: () -> Void
    private var subscriptions: [Bus.Subscription] = []
    private var attempt = 0

    /// `isWatched`: look out for its program. Not needed for one of many
    /// objects of the same one.
    public init(_ bus: Bus, _ name: String, _ path: String, _ interface: String, isWatched: Bool = true, starts: Bool = false, _ onChange: @escaping () -> Void) {
        (self.bus, self.name, self.path, self.interface, self.onChange) = (bus, name, path, interface, onChange)
        subscriptions.append(bus.subscribe(name, path, "org.freedesktop.DBus.Properties", "PropertiesChanged") { [weak self] message in
            guard let self, message.arguments.count == 3, message.arguments[0].string == interface else { return }
            let gone = message.arguments[2].items.compactMap(\.string)
            values.merge(message.arguments[1].dictionary) { $1 }
            exists = true
            if gone.isEmpty { onChange() } else { read(false) }
        })
        if isWatched {
            subscriptions.append(bus.subscribe("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "NameOwnerChanged") { [weak self] message in
                guard let self, message.arguments.count == 3, message.arguments[0].string == name else { return }
                if message.arguments[2].string?.isEmpty != false { forget() } else { read(false) }
            })
        }
        read(starts)
    }

    private func forget() {
        attempt += 1
        (values, exists) = ([:], false)
        onChange()
    }
    public func read(_ starts: Bool = false) {
        attempt += 1
        let mine = attempt
        bus.call(name, path, "org.freedesktop.DBus.Properties", "GetAll", [.string(interface)], timeout: 10, starts: starts) { [weak self] result in
            guard let self, attempt == mine else { return }
            guard case .success(let answer) = result, let first = answer.first else { if exists { forget() }; return }
            (values, exists) = (first.dictionary, true)
            onChange()
        }
    }

    public subscript(_ key: String) -> BusValue? { values[key] }

    public func call(_ member: String, _ arguments: [BusValue] = [], interface other: String? = nil, timeout: Double = 10, canAsk: Bool = false,
                     _ done: @escaping (Result<[BusValue], BusError>) -> Void = { _ in }) {
        bus.call(name, path, other ?? interface, member, arguments, timeout: timeout, canAsk: canAsk, starts: false, done)
    }
    /// The change is told once the other side has made it.
    public func set(_ key: String, _ value: BusValue, _ done: @escaping (Result<[BusValue], BusError>) -> Void = { _ in }) {
        call("Set", [.string(interface), .string(key), .variant(value)], interface: "org.freedesktop.DBus.Properties", canAsk: true, done)
    }
}

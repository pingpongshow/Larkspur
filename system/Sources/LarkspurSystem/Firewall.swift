import Foundation
@_spi(Shell) import LarkspurKit

/// The firewall of this computer, which the service larkspur-firewall keeps.
public final class Firewall {
    public static let shared = Firewall()
    public struct Choices: Equatable, Sendable {
        public var isOn = false
        /// Nothing comes in but answers to what this computer asked for.
        public var blocksAll = false
        /// It does not answer pings, nor say that nothing is there.
        public var isStealthy = false
        /// Others may log in with SSH, where that is turned on.
        public var allowsRemoteLogin = false
        public init() {}
    }
    private let observers = Observers()
    public func observe(_ change: @escaping () -> Void) -> Observation { observers.add(change) }
    private var service: BusObject!
    /// What was just set, until the service has told its new values.
    private var justSet: Choices?

    private init() {
        service = BusObject(.system, "org.larkspur.Firewall1", "/org/larkspur/Firewall1", "org.larkspur.Firewall1", starts: true) { [unowned self] in justSet = nil; observers.tell() }
    }
    /// The service is there.
    public var exists: Bool { service.exists }
    public var choices: Choices {
        if let justSet { return justSet }
        var c = Choices()
        (c.isOn, c.blocksAll, c.isStealthy, c.allowsRemoteLogin) = (service["On"]?.bool ?? false, service["BlockAll"]?.bool ?? false, service["Stealth"]?.bool ?? false, service["RemoteLogin"]?.bool ?? false)
        return c
    }
    /// An administrator is asked first. `done` gets why not, or nil.
    public func set(_ new: Choices, _ done: @escaping (String?) -> Void) {
        service.call("Set", [.bool(new.isOn), .bool(new.blocksAll), .bool(new.isStealthy), .bool(new.allowsRemoteLogin)], timeout: 300, canAsk: true) { [weak self] result in
            if case .failure(let error) = result { done(error.message) } else { self?.justSet = new; done(nil) }
            self?.service.read()
        }
    }
}

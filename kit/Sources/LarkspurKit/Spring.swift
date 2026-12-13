import Foundation

/// A damped spring that can be retargeted at any moment. Changing `target`
/// mid-flight keeps the current position and velocity, so motion never jumps.
public struct Spring: Sendable {
    public private(set) var value: Double
    public private(set) var velocity = 0.0
    public var target: Double
    private let frequency: Double
    private let damping: Double

    /// - Parameters:
    ///   - response: roughly how long one movement takes, in seconds.
    ///   - damping: 1 settles without overshoot; lower values bounce.
    public init(_ value: Double, response: Double = 0.35, damping: Double = 0.8) {
        precondition(response > 0 && damping > 0 && damping <= 1)
        self.value = value
        self.target = value
        self.frequency = 2 * .pi / response
        self.damping = damping
    }

    /// One that is already on its way and will not overshoot.
    init(_ value: Double, target: Double, velocity: Double, response: Double) {
        self.init(value, response: response, damping: 1)
        self.target = target
        self.velocity = velocity
    }

    public var isSettled: Bool { abs(value - target) < 0.001 && abs(velocity) < 0.01 }

    /// Moves forward using the exact solution, so the path does not depend on
    /// the frame rate.
    public mutating func advance(by dt: Double) {
        guard !isSettled else { value = target; velocity = 0; return }
        let x = value - target
        let w = frequency
        let decay = exp(-damping * w * dt)
        if damping < 1 {
            let wd = w * (1 - damping * damping).squareRoot()
            let c = (velocity + damping * w * x) / wd
            let (s, k) = (sin(wd * dt), cos(wd * dt))
            value = target + decay * (x * k + c * s)
            velocity = decay * (velocity * k - (damping * velocity + w * x) * w / wd * s)
        } else {
            let c = velocity + w * x
            value = target + decay * (x + c * dt)
            velocity = decay * (velocity - w * c * dt)
        }
    }
}

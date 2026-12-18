import Foundation
@_spi(Shell) import LarkspurKit

/// Which way up the computer is held, from its motion sensor, as iio-sensor-proxy
/// tells it. Tablets and convertibles have one; other computers do not.
public final class MotionSensor {
    public enum Way: String {
        /// As a laptop's screen stands.
        case normal
        /// Upside down.
        case bottomUp = "bottom-up"
        /// Turned to stand on its right edge, the left edge on top.
        case leftUp = "left-up"
        case rightUp = "right-up"

        /// How far the picture turns clockwise to stand upright.
        public var rotation: Int {
            switch self {
            case .normal: 0
            case .rightUp: 90
            case .bottomUp: 180
            case .leftUp: 270
            }
        }
    }

    public static let shared = MotionSensor()
    private static let name = "net.hadess.SensorProxy", path = "/net/hadess/SensorProxy"
    private var object: BusObject?
    private let observers = Observers()
    private var isClaimed = false

    /// It has a motion sensor.
    public var exists: Bool { object?["HasAccelerometer"]?.bool == true }
    /// Nil while it is unknown, as when the computer lies flat.
    public var way: Way? { object?["AccelerometerOrientation"]?.string.flatMap(Way.init) }

    /// The sensor only reads while somebody listens.
    public func observe(_ changed: @escaping () -> Void) -> Observation {
        if object == nil {
            object = BusObject(.system, Self.name, Self.path, Self.name) { [unowned self] in sensorChanged() }
        }
        return observers.add(changed)
    }

    private func sensorChanged() {
        guard let object else { return }
        if !object.exists { isClaimed = false }
        if object.exists, exists, !isClaimed {
            isClaimed = true
            object.call("ClaimAccelerometer") { [weak self] in if case .failure = $0 { self?.isClaimed = false } }
        }
        observers.tell()
    }
}

/// Whether the screen turns by itself when a tablet is held the other way.
public struct RotationSettings: Codable, Equatable {
    /// Nil until it was chosen: it does.
    public var automatic: Bool?
    public static let store = SettingsStore<RotationSettings>("rotation", initial: .init())
    public init() {}
}

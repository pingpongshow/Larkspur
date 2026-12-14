import Foundation

/// When displays go dark, and when the password is needed after that. The
/// window server reads this.
public struct LockSettings: Codable, Equatable {
    public static let store = SettingsStore<LockSettings>("lock", initial: .init())
    /// Minutes without any input; 0 for never.
    public var displayOff = 10.0, displayOffOnBattery = 4.0
    /// Seconds in the dark; less than 0 for never.
    public var askAfter = 5.0
    /// Minutes without any input until the computer sleeps, once displays are dark; 0 for never.
    public var sleep = 0.0, sleepOnBattery = 15.0

    public init() {}
    /// A file of an older or newer version may lack some.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read(_ key: CodingKeys, _ value: inout Double) { if let new = try? c.decode(Double.self, forKey: key), new.isFinite { value = new } }
        read(.displayOff, &displayOff); read(.displayOffOnBattery, &displayOffOnBattery); read(.askAfter, &askAfter); read(.sleep, &sleep); read(.sleepOnBattery, &sleepOnBattery)
    }
}

import Foundation
@_spi(Shell) import LarkspurKit

/// What can be opened from the end of the menu bar, besides the notifications.
public enum StatusPage: String, CaseIterable, Codable {
    case weather, sound, bluetooth, tailscale, battery, wiFi, control
    public var title: String {
        switch self {
        case .weather: tr("Weather")
        case .sound: tr("Sound")
        case .bluetooth: tr("Bluetooth")
        case .tailscale: tr("Tailscale")
        case .battery: tr("Battery")
        case .wiFi: tr("Wi-Fi")
        case .control: tr("Control Center")
        }
    }
}

/// What the menu bar shows at its end.
public struct StatusSettings: Codable, Equatable {
    /// Only those that differ from the usual.
    public var shown: [String: Bool] = [:]
    public var showsPercent = true
    /// The tiles of Control Center in their order; nil for the usual ones.
    public var controls: [String]?
    public static let store = SettingsStore<StatusSettings>("menu-bar", initial: .init())
    public init() {}
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        shown = (try? c.decode([String: Bool].self, forKey: .shown)) ?? [:]
        showsPercent = (try? c.decode(Bool.self, forKey: .showsPercent)) ?? true
        controls = try? c.decode([String].self, forKey: .controls)
    }
    /// Tailscale shows once it is turned on.
    public static func isUsual(_ page: StatusPage) -> Bool { page == .wiFi || page == .battery || page == .control || page == .tailscale }
    public func shows(_ page: StatusPage) -> Bool { page == .control || shown[page.rawValue] ?? Self.isUsual(page) }
}

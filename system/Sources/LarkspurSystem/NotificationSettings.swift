import Foundation
@_spi(Shell) import LarkspurKit

/// Which apps may say something, and how.
public struct NotificationSettings: Codable, Equatable {
    public enum Style: String, Codable { case banner, quiet, off }
    /// No banners and no sounds, until it is turned off or until a time.
    public var isFocused = false
    /// In seconds since 1970.
    public var focusEnds: Double?
    /// Only for apps that differ from the usual.
    public var apps: [String: Style] = [:]
    /// All that have ever said something, with their names.
    public var known: [String: String] = [:]

    public static let store = SettingsStore<NotificationSettings>("notifications", initial: .init())

    public init() {}
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isFocused = (try? c.decode(Bool.self, forKey: .isFocused)) ?? false
        focusEnds = try? c.decode(Double.self, forKey: .focusEnds)
        apps = ((try? c.decode([String: String].self, forKey: .apps)) ?? [:]).compactMapValues(Style.init)
        known = (try? c.decode([String: String].self, forKey: .known)) ?? [:]
    }
    public mutating func focus(_ on: Bool, until end: Date? = nil) { (isFocused, focusEnds) = (on, on ? end?.timeIntervalSince1970 : nil) }
    public var focusSummary: String {
        guard isFocused else { return tr("Off") }
        guard let end = focusEnds else { return tr("On") }
        let format = RegionSettings.format("jmm")
        let time = format.string(from: Date(timeIntervalSince1970: end))
        return tr("Until \(time)")
    }
    public func style(of app: String) -> Style { apps[app] ?? .banner }
}

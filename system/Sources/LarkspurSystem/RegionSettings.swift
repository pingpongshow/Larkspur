import Foundation
@_spi(Shell) import LarkspurKit

/// How dates, times and numbers are written, and what the clock shows.
public struct RegionSettings: Codable, Equatable {
    /// Such as "DE". Without it, it is that of the system's language.
    public var region: String?
    /// Without a choice it is as usual in the region.
    public var uses24Hours: Bool?
    /// As `Calendar` counts: 1 is Sunday.
    public var firstWeekday: Int?
    public var showsWeekday = true, showsDate = true, showsSeconds = false

    public static let store = SettingsStore<RegionSettings>("region", initial: .init())

    public init() {}
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        region = try? c.decode(String.self, forKey: .region)
        uses24Hours = try? c.decode(Bool.self, forKey: .uses24Hours)
        firstWeekday = (try? c.decode(Int.self, forKey: .firstWeekday)).flatMap { (1...7).contains($0) ? $0 : nil }
        showsWeekday = (try? c.decode(Bool.self, forKey: .showsWeekday)) ?? true
        showsDate = (try? c.decode(Bool.self, forKey: .showsDate)) ?? true
        showsSeconds = (try? c.decode(Bool.self, forKey: .showsSeconds)) ?? false
    }

    /// The language of the system with the habits of the region.
    public var locale: Locale { Self.locale(region: region, uses24Hours: uses24Hours, over: Language.locale) }
    static func locale(region: String?, uses24Hours: Bool?, over system: Locale) -> Locale {
        guard region != nil || uses24Hours != nil else { return system }
        let language = system.identifier.split(whereSeparator: { "_@-".contains($0) }).first.map(String.init) ?? "en"
        let place = region ?? system.region?.identifier
        return Locale(identifier: language + (place.map { "_" + $0 } ?? "") + (uses24Hours.map { $0 ? "@hours=h23" : "@hours=h12" } ?? ""))
    }
    public var calendar: Calendar {
        var out = locale.calendar
        (out.locale, out.timeZone) = (locale, .current)
        if let firstWeekday { out.firstWeekday = firstWeekday }
        return out
    }
    /// Whether the region writes 13:00, without a choice of the user.
    public var regionUses24Hours: Bool {
        let format = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: Self.locale(region: region, uses24Hours: nil, over: Language.locale)) ?? ""
        return format.contains("H") || format.contains("k")
    }
    /// A date as the user wants it, with what `template` names ("EEEdMMM").
    public static func format(_ template: String) -> DateFormatter {
        let out = DateFormatter(), now = store.settings
        (out.locale, out.calendar, out.timeZone) = (now.locale, now.calendar, .current)
        out.setLocalizedDateFormatFromTemplate(template)
        return out
    }
    /// What the clock in the menu bar says.
    public func clock(_ date: Date) -> String {
        func text(_ template: String) -> String {
            let out = DateFormatter()
            (out.locale, out.timeZone) = (locale, .current)
            out.setLocalizedDateFormatFromTemplate(template)
            return out.string(from: date)
        }
        // Short, without the comma that some languages put after the day.
        let day = (showsWeekday ? "EEE" : "") + (showsDate ? "dMMM" : ""), time = text(showsSeconds ? "jmmss" : "jmm")
        return day.isEmpty ? time : text(day).replacingOccurrences(of: ",", with: "") + "  " + time
    }
}

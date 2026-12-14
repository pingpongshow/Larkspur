import Foundation

/// A day, or a time on one, as calendars write it.
public struct Moment: Equatable, Hashable, Sendable {
    public enum Zone: Equatable, Hashable, Sendable {
        /// The same time of day wherever one is, such as for an alarm clock.
        case floating
        case utc, named(String)
    }
    public var year: Int, month: Int, day: Int, seconds = 0
    /// A whole day, without a time.
    public var isDay: Bool
    public var zone = Zone.floating

    public init(day date: Date, calendar: Calendar = .current) {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        (year, month, day, isDay) = (c.year!, c.month!, c.day!, true)
    }
    public init(_ date: Date, zone: TimeZone = .current) {
        let c = Zones.calendar(zone).dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        (year, month, day, seconds, isDay, self.zone) = (c.year!, c.month!, c.day!, c.hour! * 3600 + c.minute! * 60 + c.second!, false, zone.identifier == "GMT" || zone.identifier == "UTC" ? .utc : .named(zone.identifier))
    }
    public init?(_ property: Property) { self.init(property.value, zone: property.parameter("TZID")) }
    /// "20261224", "20261224T180000" or "20261224T180000Z".
    public init?(_ text: String, zone name: String? = nil) {
        let digits = text.trimmingCharacters(in: .whitespaces).utf8.map { $0 }
        func number(_ from: Int, _ count: Int) -> Int? { digits.count >= from + count ? digits[from..<(from + count)].reduce(Optional(0)) { sum, c in (48...57).contains(c) ? sum.map { $0 * 10 + Int(c) - 48 } : nil } : nil }
        guard let y = number(0, 4), let m = number(4, 2), let d = number(6, 2), (1...12).contains(m), (1...31).contains(d) else { return nil }
        (year, month, day, isDay) = (y, m, d, true)
        if digits.count == 8 { return }
        guard digits[8] == UInt8(ascii: "T"), let h = number(9, 2), let min = number(11, 2), h < 25, min < 60 else { return nil }
        (seconds, isDay) = (h * 3600 + min * 60 + (number(13, 2) ?? 0), false)
        zone = digits.last == UInt8(ascii: "Z") ? .utc : name.map { .named($0) } ?? .floating
    }
    public var value: String {
        let date = String(format: "%04d%02d%02d", year, month, day)
        return isDay ? date : date + String(format: "T%02d%02d%02d", seconds / 3600, seconds / 60 % 60, seconds % 60) + (zone == .utc ? "Z" : "")
    }
    public func property(_ name: String) -> Property {
        if isDay { return Property(name, value, [("VALUE", ["DATE"])]) }
        if case .named(let zone) = zone { return Property(name, value, [("TZID", [zone])]) }
        return Property(name, value)
    }
    /// The moment itself; a day starts at midnight here.
    public func date(_ zones: Zones = .none, here: TimeZone = .current) -> Date {
        let there = switch zone { case .floating: here; case .utc: TimeZone(secondsFromGMT: 0)!; case .named(let name): zones.zone(name) ?? here }
        var c = DateComponents()
        (c.year, c.month, c.day, c.hour, c.minute, c.second) = (year, month, day, seconds / 3600, seconds / 60 % 60, seconds % 60)
        return Zones.calendar(isDay ? here : there).date(from: c) ?? Date(timeIntervalSince1970: 0)
    }
}

/// Time zones by the names that calendars use for them.
public struct Zones: Sendable, Equatable {
    public static let none = Zones([])
    private var own: [String: Int] = [:]
    /// Those that a file describes itself, for names that nobody knows.
    public init(_ components: [Component]) {
        for zone in components where zone.name == "VTIMEZONE" {
            let rule = zone.children.last { $0.name == "STANDARD" } ?? zone.children.last
            guard let offset = rule?["TZOFFSETTO"]?.value, let seconds = Self.seconds(offset) else { continue }
            own[zone.text("TZID")] = seconds
        }
    }
    /// "+0130" or "-080000".
    static func seconds(_ text: String) -> Int? {
        let digits = text.drop { $0 == "+" || $0 == "-" }
        guard let n = Int(digits), digits.count == 4 || digits.count == 6 else { return nil }
        let full = digits.count == 4 ? n * 100 : n
        return (text.hasPrefix("-") ? -1 : 1) * (full / 10000 * 3600 + full / 100 % 100 * 60 + full % 100)
    }
    public func zone(_ name: String) -> TimeZone? {
        if let zone = TimeZone(identifier: name) { return zone }
        // "/freeassociation.sourceforge.net/Tzfile/Europe/Berlin"
        let parts = name.split(separator: "/")
        for n in [3, 2] where parts.count > n { if let zone = TimeZone(identifier: parts.suffix(n).joined(separator: "/")) { return zone } }
        if let known = Self.windows[name], let zone = TimeZone(identifier: known) { return zone }
        return own[name].flatMap { TimeZone(secondsFromGMT: $0) }
    }
    static func calendar(_ zone: TimeZone) -> Calendar { var out = Calendar(identifier: .gregorian); out.timeZone = zone; return out }
    /// What Outlook and Exchange call them.
    private static let windows = [
        "Hawaiian Standard Time": "Pacific/Honolulu", "Alaskan Standard Time": "America/Anchorage", "Pacific Standard Time": "America/Los_Angeles", "Mountain Standard Time": "America/Denver", "US Mountain Standard Time": "America/Phoenix",
        "Central Standard Time": "America/Chicago", "Eastern Standard Time": "America/New_York", "Atlantic Standard Time": "America/Halifax", "Newfoundland Standard Time": "America/St_Johns", "E. South America Standard Time": "America/Sao_Paulo",
        "Argentina Standard Time": "America/Buenos_Aires", "GMT Standard Time": "Europe/London", "Greenwich Standard Time": "Atlantic/Reykjavik", "W. Europe Standard Time": "Europe/Berlin", "Central Europe Standard Time": "Europe/Budapest",
        "Romance Standard Time": "Europe/Paris", "Central European Standard Time": "Europe/Warsaw", "E. Europe Standard Time": "Europe/Chisinau", "GTB Standard Time": "Europe/Bucharest", "FLE Standard Time": "Europe/Kiev",
        "Turkey Standard Time": "Europe/Istanbul", "Israel Standard Time": "Asia/Jerusalem", "Egypt Standard Time": "Africa/Cairo", "South Africa Standard Time": "Africa/Johannesburg", "Russian Standard Time": "Europe/Moscow",
        "Arab Standard Time": "Asia/Riyadh", "Arabian Standard Time": "Asia/Dubai", "Iran Standard Time": "Asia/Tehran", "Pakistan Standard Time": "Asia/Karachi", "India Standard Time": "Asia/Kolkata", "SE Asia Standard Time": "Asia/Bangkok",
        "China Standard Time": "Asia/Shanghai", "Singapore Standard Time": "Asia/Singapore", "W. Australia Standard Time": "Australia/Perth", "Taipei Standard Time": "Asia/Taipei", "Tokyo Standard Time": "Asia/Tokyo", "Korea Standard Time": "Asia/Seoul",
        "Cen. Australia Standard Time": "Australia/Adelaide", "AUS Eastern Standard Time": "Australia/Sydney", "E. Australia Standard Time": "Australia/Brisbane", "New Zealand Standard Time": "Pacific/Auckland", "UTC": "UTC",
    ]
}

/// How long something takes: "P1D", "PT1H30M", "-PT15M".
public struct Span: Equatable, Hashable, Sendable {
    /// Days are counted on the calendar, as one with a change of the clocks is longer or shorter.
    public var days = 0, seconds = 0
    public init(days: Int = 0, seconds: Int = 0) { (self.days, self.seconds) = (days, seconds) }
    public init?(_ text: String) {
        var sign = 1, number = "", isTime = false, isAny = false
        for (i, c) in text.enumerated() {
            switch c {
            case "+" where i == 0: break
            case "-" where i == 0: sign = -1
            case "P": break
            case "T": isTime = true
            case "0"..."9": number.append(c)
            default:
                guard let n = Int(number) else { return nil }
                (number, isAny) = ("", true)
                switch (c, isTime) {
                case ("W", _): days += 7 * n
                case ("D", _): days += n
                case ("H", true): seconds += 3600 * n
                case ("M", true): seconds += 60 * n
                case ("S", true): seconds += n
                default: return nil
                }
            }
        }
        guard isAny, number.isEmpty else { return nil }
        (days, seconds) = (sign * days, sign * seconds)
    }
    public var text: String {
        let isBack = days < 0 || days == 0 && seconds < 0, d = abs(days), s = abs(seconds)
        var time = ""
        if s / 3600 > 0 { time += "\(s / 3600)H" }
        if s / 60 % 60 > 0 { time += "\(s / 60 % 60)M" }
        if s % 60 > 0 { time += "\(s % 60)S" }
        return (isBack ? "-P" : "P") + (d > 0 ? "\(d)D" : "") + (time.isEmpty ? d > 0 ? "" : "T0S" : "T" + time)
    }
    public func after(_ date: Date, calendar: Calendar = .current) -> Date { (days == 0 ? date : calendar.date(byAdding: .day, value: days, to: date) ?? date).addingTimeInterval(Double(seconds)) }
}

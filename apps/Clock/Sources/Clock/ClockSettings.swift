import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

enum Tab: String, Codable, CaseIterable {
    case world, alarms, stopwatch, timers
    var title: String { switch self { case .world: tr("World Clock"); case .alarms: tr("Alarms"); case .stopwatch: tr("Stopwatch"); case .timers: tr("Timers") } }
}

struct City: Codable, Equatable { var name: String, zone: String }

struct Alarm: Codable, Equatable {
    var id = UUID().uuidString
    var hour = 7, minute = 0
    /// As `Calendar` counts: 1 is Sunday. None for once.
    var days: Set<Int> = []
    var label = "", sound = "", canSnooze = true, isOn = true
    /// When it rings again after Snooze.
    var snoozed: Date?
    /// Since when it waits: it was turned on then, or rang.
    var since = Date()

    /// When it rings next, or nil if it is off. In the night when the clocks go
    /// forward, 2:30 is 3:00.
    func next(after now: Date, _ calendar: Calendar) -> Date? {
        let time = DateComponents(hour: hour, minute: minute, second: 0)
        let usual: Date? = !isOn ? nil : days.isEmpty ? calendar.nextDate(after: now, matching: time, matchingPolicy: .nextTime)
            : days.compactMap { day in
                var at = time
                at.weekday = day
                return calendar.nextDate(after: now, matching: at, matchingPolicy: .nextTime)
            }.min()
        guard let snoozed, snoozed > now else { return usual }
        return min(snoozed, usual ?? snoozed)
    }
    /// The last time it should have rung, if it has not.
    func due(_ now: Date, _ calendar: Calendar) -> Date? {
        var out: Date?, at = since
        while let new = next(after: at, calendar), new <= now { (out, at) = (new, new) }
        return out
    }
    var isWaiting: Bool { isOn || snoozed != nil }
    /// It has rung, or its user has seen to it.
    mutating func rang(_ now: Date) {
        (snoozed, since) = (nil, now)
        if days.isEmpty { isOn = false }
    }
    mutating func turn(_ on: Bool) { (isOn, snoozed, since) = (on, nil, Date()) }
    func time(_ format: DateFormatter) -> String {
        let calendar = Calendar(identifier: .gregorian)
        return format.string(from: calendar.date(from: DateComponents(year: 2001, month: 1, day: 1, hour: hour, minute: minute)) ?? Date())
    }
    func summary(_ calendar: Calendar) -> String {
        switch days {
        case []: return tr("Once")
        case Set(1...7): return tr("Every day")
        case Set(2...6): return tr("Weekdays")
        case [1, 7]: return tr("Weekends")
        default:
            let names = calendar.shortWeekdaySymbols
            return (0..<7).map { ($0 + calendar.firstWeekday - 1) % 7 + 1 }.filter(days.contains).map { names[$0 - 1] }.joined(separator: ", ")
        }
    }
}

extension Alarm {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        (hour, minute) = (try c.decode(Int.self, forKey: .hour), try c.decode(Int.self, forKey: .minute))
        func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) { if let new = try? c.decode(T.self, forKey: key) { value = new } }
        read(.id, &id); read(.days, &days); read(.label, &label); read(.sound, &sound); read(.canSnooze, &canSnooze); read(.isOn, &isOn); read(.since, &since)
        snoozed = try? c.decode(Date.self, forKey: .snoozed)
        days = days.filter { (1...7).contains($0) }
    }
}

struct Countdown: Codable, Equatable {
    var id = UUID().uuidString
    var seconds: Double, label = ""
    /// While it runs; else it waits with what is `left`.
    var ends: Date? = nil, left: Double
    var isRunning: Bool { ends != nil }
    func rest(_ now: Date) -> Double { max(0, ends.map { $0.timeIntervalSince(now) } ?? left) }
}

struct Stopwatch: Codable, Equatable {
    /// Since when it runs, and what was there before.
    var started: Date?, before = 0.0
    /// When each lap ended, since the beginning.
    var laps: [Double] = []
    func time(_ now: Date) -> Double { max(0, before + (started.map { now.timeIntervalSince($0) } ?? 0)) }
    /// The length of each lap, with the one going on at the end.
    func lengths(_ now: Date) -> [Double] {
        let ends = laps + [time(now)]
        return ends.enumerated().map { i, end in end - (i == 0 ? 0 : ends[i - 1]) }
    }
}

struct ClockSettings: Codable, Equatable {
    var tab = Tab.world
    var cities: [City] = [City(name: "San Francisco", zone: "America/Los_Angeles"), City(name: "New York", zone: "America/New_York"), City(name: "London", zone: "Europe/London"), City(name: "Tokyo", zone: "Asia/Tokyo")]
    var alarms: [Alarm] = [], timers: [Countdown] = [], stopwatch = Stopwatch()
    /// Lengths of timers, the last one first.
    var recent: [Double] = [], timerSound = ""

    static let store = SettingsStore<ClockSettings>("clock", initial: .init())
    static var now: ClockSettings { store.settings }

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) { if let new = try? c.decode(T.self, forKey: key) { value = new } }
        read(.tab, &tab); read(.cities, &cities); read(.alarms, &alarms); read(.timers, &timers); read(.stopwatch, &stopwatch); read(.recent, &recent); read(.timerSound, &timerSound)
        alarms = alarms.filter { (0..<24).contains($0.hour) && (0..<60).contains($0.minute) }
        timers = timers.filter { $0.seconds.isFinite && $0.seconds > 0 && $0.left.isFinite }
    }
    mutating func sortAlarms() { alarms.sort { ($0.hour, $0.minute, $0.label) < ($1.hour, $1.minute, $1.label) } }
    /// Something has to ring later, also without a window.
    var isArmed: Bool { alarms.contains(where: \.isWaiting) || timers.contains(where: \.isRunning) }
}

/// Lengths of time in words and figures.
enum Span {
    /// "1:05:09" or "5:09". Rounded up, so that a timer starts with all it has and ends with 0.
    static func text(_ seconds: Double) -> String {
        let s = Int(seconds.rounded(.up))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
    /// "1 hr 30 min".
    static func words(_ seconds: Double) -> String {
        let s = Int(seconds.rounded()), (h, m, rest) = (s / 3600, s / 60 % 60, s % 60)
        let parts = (h > 0 ? [tr("\(h) hr")] : []) + (m > 0 ? [tr("\(m) min")] : []) + (rest > 0 ? [tr("\(rest) sec")] : [])
        return parts.isEmpty ? tr("\(0) sec") : parts.joined(separator: " ")
    }
    /// "01:05.37", as on a stopwatch.
    static func exact(_ seconds: Double, point: String = Writing.point) -> String {
        let hundredths = Int(seconds * 100), s = hundredths / 100, rest = String(format: "%02d:%02d", s / 60 % 60, s % 60) + point + String(format: "%02d", hundredths % 100)
        return s >= 3600 ? "\(s / 3600):" + rest : rest
    }
    /// How far a place is ahead: "+5 HRS", "−3:30 HRS".
    static func ahead(_ seconds: Int) -> String {
        let minutes = abs(seconds) / 60
        if minutes == 0 { return tr("Same time") }
        let amount = minutes % 60 == 0 ? "\(minutes / 60)" : String(format: "%d:%02d", minutes / 60, minutes % 60)
        let count = minutes % 60 == 0 ? minutes / 60 : 2
        return seconds > 0 ? tr("\(amount) hours ahead", one: "\(amount) hour ahead", count: count) : tr("\(amount) hours behind", one: "\(amount) hour behind", count: count)
    }
}
enum Writing { static var point: String { RegionSettings.store.settings.locale.decimalSeparator ?? "." } }

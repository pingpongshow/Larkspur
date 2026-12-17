import Foundation
import LarkspurKit
import LarkspurSystem

/// Where the moon is and how much of it is lit, worked out here, without asking anyone:
/// the short series of the Astronomical Almanac, good to a few minutes for rising and setting.
struct Moon {
    enum Phase: CaseIterable { case new, waxingCrescent, firstQuarter, waxingGibbous, full, waningGibbous, lastQuarter, waningCrescent }

    /// How far the moon is ahead of the sun, from 0 to 360 degrees: 0 new, 180 full.
    static func elongation(at date: Date) -> Double {
        let d = days(date)
        let g = rad(357.528 + 0.9856003 * d)
        let sun = 280.460 + 0.9856474 * d + 1.915 * sin(g) + 0.020 * sin(2 * g)
        return turn(longitude(d) - sun)
    }
    /// How much of it is lit, from 0 to 1.
    static func lit(at date: Date) -> Double { (1 - cos(rad(elongation(at: date)))) / 2 }
    static func phase(at date: Date) -> Phase {
        let e = elongation(at: date), lit = (1 - cos(rad(e))) / 2
        // Quarters, new and full are the days around them, as calendars say.
        if lit < 0.03 { return .new }
        if lit > 0.97 { return .full }
        if abs(lit - 0.5) < 0.05 { return e < 180 ? .firstQuarter : .lastQuarter }
        if e < 180 { return lit < 0.5 ? .waxingCrescent : .waxingGibbous }
        return lit < 0.5 ? .waningCrescent : .waningGibbous
    }
    /// When it is next full (or new), to the minute or so.
    static func next(_ phase: Phase, after date: Date) -> Date {
        // From 0 to 360 between one such moon and the next, a little over 12 a day.
        func since(_ t: Date) -> Double { turn(elongation(at: t) - (phase == .new ? 0 : 180)) }
        var from = date.addingTimeInterval(max(0, (360 - since(date)) / 12.19 - 1.5) * 86400), last = since(from)
        var to = from
        for _ in 0..<200 {
            to = from.addingTimeInterval(21600)
            let now = since(to)
            if now < last { break }
            (from, last) = (to, now)
        }
        // It passed in these six hours; halve them down to half a minute.
        while to.timeIntervalSince(from) > 30 {
            let middle = from.addingTimeInterval(to.timeIntervalSince(from) / 2)
            if since(middle) > 180 { from = middle } else { to = middle }
        }
        return to
    }
    /// When it rises and sets on the day of `date` in `zone`; either may not happen that day.
    static func risesAndSets(on date: Date, latitude: Double, longitude: Double, zone: TimeZone) -> (rise: Date?, set: Date?) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let start = calendar.startOfDay(for: date), step = 600.0
        // The middle of the moon is at 0.125 degrees: its parallax less the bending of the air and its half width.
        func height(_ t: Double) -> Double { altitude(start.addingTimeInterval(t), latitude: latitude, longitude: longitude) - 0.125 }
        var rise: Date?, set: Date?
        var t = 0.0, before = height(0)
        while t < 86400 {
            let after = height(t + step)
            if (before < 0) != (after < 0) {
                let at = start.addingTimeInterval(t + step * before / (before - after))
                if before < 0 { rise = rise ?? at } else { set = set ?? at }
            }
            (t, before) = (t + step, after)
        }
        return (rise, set)
    }
    /// How high it is over the horizon, in degrees.
    static func altitude(_ date: Date, latitude: Double, longitude: Double) -> Double {
        let d = days(date), lambda = rad(self.longitude(d)), beta = rad(5.128 * sin(rad(93.272 + 13.229350 * d))), e = rad(23.439 - 0.0000004 * d)
        let ra = atan2(sin(lambda) * cos(e) - tan(beta) * sin(e), cos(lambda))
        let dec = asin(sin(beta) * cos(e) + cos(beta) * sin(e) * sin(lambda))
        let hour = rad(280.46061837 + 360.98564736629 * d + longitude) - ra, phi = rad(latitude)
        return asin(sin(phi) * sin(dec) + cos(phi) * cos(dec) * cos(hour)) * 180 / .pi
    }

    private static func days(_ date: Date) -> Double { date.timeIntervalSince1970 / 86400 - 10957.5 }
    private static func longitude(_ d: Double) -> Double {
        let m = rad(134.963 + 13.064993 * d), mean = 218.316 + 13.176396 * d
        let f = rad(93.272 + 13.229350 * d), sun = rad(357.529 + 0.98560028 * d), dd = rad(297.850 + 12.190749 * d)
        // The largest of the terms that pull it from its mean way.
        return mean + 6.289 * sin(m) + 1.274 * sin(2 * dd - m) + 0.658 * sin(2 * dd) + 0.214 * sin(2 * m) - 0.186 * sin(sun) - 0.114 * sin(2 * f)
    }
    private static func rad(_ degrees: Double) -> Double { degrees * .pi / 180 }
    private static func turn(_ degrees: Double) -> Double { let t = degrees.truncatingRemainder(dividingBy: 360); return t < 0 ? t + 360 : t }
}

extension Moon.Phase {
    var title: String {
        switch self {
        case .new: tr("New Moon")
        case .waxingCrescent: tr("Waxing Crescent")
        case .firstQuarter: tr("First Quarter")
        case .waxingGibbous: tr("Waxing Gibbous")
        case .full: tr("Full Moon")
        case .waningGibbous: tr("Waning Gibbous")
        case .lastQuarter: tr("Last Quarter")
        case .waningCrescent: tr("Waning Crescent")
        }
    }
}

extension FactCard {
    /// The moon as it is seen: lit on the right while it grows north of the equator, on the left south of it.
    static func moon(_ elongation: Double, south: Bool) -> Drawing {
        { canvas, r in
            let size = min(r.width, r.height) - 12, c = Point(r.x + r.width / 2, r.y + r.height / 2), radius = size / 2
            canvas.fill(Rect(c.x - radius, c.y - radius, size, size), radius: radius, Color(1, 1, 1, 0.14))
            let lit = (1 - cos(elongation * .pi / 180)) / 2
            guard lit > 0.005 else { return }
            if lit > 0.995 { canvas.fill(Rect(c.x - radius, c.y - radius, size, size), radius: radius, Color(hex: 0xF4F1E6)); return }
            let inner = max(0.01, radius * abs(1 - 2 * lit)), top = c.y - radius, bottom = c.y + radius
            let f = { (v: Double) in String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), v) }
            // The lit edge is half a circle; the line between light and dark is half an ellipse.
            let shape = Shape("M\(f(c.x)) \(f(top)) A\(f(radius)) \(f(radius)) 0 0 1 \(f(c.x)) \(f(bottom)) A\(f(inner)) \(f(radius)) 0 0 \(lit < 0.5 ? 0 : 1) \(f(c.x)) \(f(top)) Z")
            let isWaning = elongation > 180
            canvas.mirrored(across: isWaning != south, down: false, around: c) { canvas.fill(shape, Color(hex: 0xF4F1E6)) }
        }
    }
}

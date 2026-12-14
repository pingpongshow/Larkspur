import Foundation
import LarkspurSystem

/// Numbers in the units of the region, with words for what they mean.
struct Measures {
    enum System { case metric, uk, us }
    var system = System.metric, locale = Locale.current
    static var now: Measures {
        let locale = RegionSettings.store.settings.locale
        return Measures(system: locale.measurementSystem == .us ? .us : locale.measurementSystem == .uk ? .uk : .metric, locale: locale)
    }
    private func number(_ value: Double, _ digits: Int = 0) -> String {
        let shown = (value * pow(10, Double(digits))).rounded() == 0 ? 0 : value
        return shown.formatted(.number.precision(.fractionLength(digits)).locale(locale))
    }
    var speedUnit: String { system == .metric ? "km/h" : "mph" }
    func speedNumber(_ kmh: Double) -> String { number(system == .metric ? kmh : kmh / 1.609344) }
    func speed(_ kmh: Double) -> String { speedNumber(kmh) + " " + speedUnit }
    func distance(_ metres: Double) -> String {
        let value = system == .metric ? metres / 1000 : metres / 1609.344
        return number(value, value < 10 ? 1 : 0) + (system == .metric ? " km" : " mi")
    }
    func pressure(_ hPa: Double) -> String { system == .us ? number(hPa / 33.8639, 2) + " inHg" : number(hPa) + " hPa" }
    func rain(_ mm: Double) -> String { system == .us ? number(mm / 25.4, mm < 2.54 && mm > 0 ? 2 : 1) + " in" : number(mm, mm < 10 && mm > 0 ? 1 : 0) + " mm" }

    static let winds = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"], directions = ["north", "northeast", "east", "southeast", "south", "southwest", "west", "northwest"]
    static func direction(_ degrees: Double) -> Int { Int((degrees / 45).rounded()) % 8 }

    static func uv(_ index: Double) -> String {
        switch index.rounded() { case ..<3: "Low"; case ..<6: "Moderate"; case ..<8: "High"; case ..<11: "Very High"; default: "Extreme" }
    }
    /// The index of the region, what it means, and how bad that is from 0 to 1.
    func air(_ air: Forecast.Air) -> (index: Int, scale: String, word: String, share: Double)? {
        if system != .us, let index = air.european {
            let word = switch index { case ..<20: "Good"; case ..<40: "Fair"; case ..<60: "Moderate"; case ..<80: "Poor"; case ..<100: "Very Poor"; default: "Extremely Poor" }
            return (Int(index.rounded()), "European index", word, min(1, index / 120))
        }
        guard let index = air.american else { return nil }
        let word = switch index { case ..<51: "Good"; case ..<101: "Moderate"; case ..<151: "Unhealthy for Some"; case ..<201: "Unhealthy"; case ..<301: "Very Unhealthy"; default: "Hazardous" }
        return (Int(index.rounded()), "US index", word, min(1, index / 300))
    }
    /// Why it feels as it does.
    static func feeling(_ feels: Double, _ now: Forecast) -> String {
        let difference = feels - now.degrees
        if abs(difference) < 1.5 { return "About what it is." }
        if difference > 0 { return (now.details.humidity ?? 0) >= 60 ? "Warmer, as the air is damp." : "Warmer, as the sun shines." }
        return (now.details.wind ?? 0) >= 12 ? "Colder because of the wind." : "Colder than it is."
    }
    static func visibility(_ metres: Double) -> String {
        switch metres { case ..<1000: "Fog."; case ..<4000: "Poor."; case ..<10000: "Hazy."; case ..<20000: "Good."; default: "Perfectly clear." }
    }
    /// Over the last three hours: rising, falling or steady.
    static func trend(_ forecast: Forecast, at now: Date) -> Double? {
        let known = forecast.hours.compactMap { hour in hour.pressure.map { (hour.time, $0) } }
        func near(_ date: Date) -> Double? { known.min { abs($0.0.timeIntervalSince(date)) < abs($1.0.timeIntervalSince(date)) }.flatMap { abs($0.0.timeIntervalSince(date)) < 5400 ? $0.1 : nil } }
        guard let a = near(now.addingTimeInterval(-3 * 3600)), let b = near(now) else { return nil }
        return b - a
    }
}

import Foundation
import LarkspurKit
import LarkspurSystem

/// Numbers in the units of the region, with words for what they mean.
struct Measures {
    enum System { case metric, uk, us }
    var system = System.metric, locale = Language.locale
    /// What was chosen in View, where it differs from the region.
    var choice = WeatherSettings()
    static var now: Measures {
        let locale = RegionSettings.store.settings.locale
        return Measures(system: locale.measurementSystem == .us ? .us : locale.measurementSystem == .uk ? .uk : .metric, locale: locale, choice: WeatherSettings.store.settings)
    }
    var speedIn: WeatherSettings.Speed { choice.speed ?? (system == .metric ? .kmh : .mph) }
    var depthIn: WeatherSettings.Depth { choice.depth ?? (system == .us ? .inches : .millimetres) }
    var pressureIn: WeatherSettings.Pressure { choice.pressure ?? (system == .us ? .inchesOfMercury : .hectopascals) }
    var distanceIn: WeatherSettings.Distance { choice.distance ?? (system == .metric ? .kilometres : .miles) }

    private func number(_ value: Double, _ digits: Int = 0) -> String {
        let shown = (value * pow(10, Double(digits))).rounded() == 0 ? 0 : value
        return shown.formatted(.number.precision(.fractionLength(digits)).locale(locale))
    }
    var speedUnit: String { Self.symbol(speedIn) }
    func speedNumber(_ kmh: Double) -> String {
        switch speedIn {
        case .kmh: number(kmh)
        case .mph: number(kmh / 1.609344)
        case .metresPerSecond: number(kmh / 3.6, kmh / 3.6 < 10 ? 1 : 0)
        case .knots: number(kmh / 1.852)
        }
    }
    func speed(_ kmh: Double) -> String { speedNumber(kmh) + " " + speedUnit }
    func distance(_ metres: Double) -> String {
        let value = distanceIn == .kilometres ? metres / 1000 : metres / 1609.344
        return number(value, value < 10 ? 1 : 0) + " " + Self.symbol(distanceIn)
    }
    func pressure(_ hPa: Double) -> String {
        switch pressureIn {
        case .hectopascals, .millibars: number(hPa) + " " + Self.symbol(pressureIn)
        case .kilopascals: number(hPa / 10, 1) + " kPa"
        case .inchesOfMercury: number(hPa / 33.8639, 2) + " inHg"
        case .millimetresOfMercury: number(hPa * 0.750062) + " mmHg"
        }
    }
    func rain(_ mm: Double) -> String { depthIn == .inches ? number(mm / 25.4, mm < 2.54 && mm > 0 ? 2 : 1) + " in" : number(mm, mm < 10 && mm > 0 ? 1 : 0) + " mm" }

    // The signs of units are the same in every language.
    static func symbol(_ unit: WeatherSettings.Speed) -> String { switch unit { case .kmh: "km/h"; case .mph: "mph"; case .metresPerSecond: "m/s"; case .knots: "kn" } } // the same in every language
    static func symbol(_ unit: WeatherSettings.Depth) -> String { unit == .inches ? "in" : "mm" } // the same in every language
    static func symbol(_ unit: WeatherSettings.Pressure) -> String { switch unit { case .hectopascals: "hPa"; case .millibars: "mbar"; case .kilopascals: "kPa"; case .inchesOfMercury: "inHg"; case .millimetresOfMercury: "mmHg" } } // the same in every language
    static func symbol(_ unit: WeatherSettings.Distance) -> String { unit == .miles ? "mi" : "km" } // the same in every language

    /// Where the wind comes from, short.
    static var winds: [String] {
        [tr("N", context: "wind"), tr("NE", context: "wind"), tr("E", context: "wind"), tr("SE", context: "wind"),
         tr("S", context: "wind"), tr("SW", context: "wind"), tr("W", context: "wind"), tr("NW", context: "wind")]
    }
    /// How fast the wind is and where it comes from, said whole.
    static func wind(_ speed: String, from direction: Int) -> String {
        switch direction {
        case 0: tr("\(speed), from the north")
        case 1: tr("\(speed), from the northeast")
        case 2: tr("\(speed), from the east")
        case 3: tr("\(speed), from the southeast")
        case 4: tr("\(speed), from the south")
        case 5: tr("\(speed), from the southwest")
        case 6: tr("\(speed), from the west")
        default: tr("\(speed), from the northwest")
        }
    }
    static func direction(_ degrees: Double) -> Int { Int((degrees / 45).rounded()) % 8 }

    static func uv(_ index: Double) -> String {
        switch index.rounded() { case ..<3: tr("Low", context: "uv"); case ..<6: tr("Moderate", context: "uv"); case ..<8: tr("High", context: "uv"); case ..<11: tr("Very High", context: "uv"); default: tr("Extreme", context: "uv") }
    }
    /// The index of the region, what it means, and how bad that is from 0 to 1.
    func air(_ air: Forecast.Air) -> (index: Int, scale: String, word: String, share: Double)? {
        if system != .us, let index = air.european {
            let word = switch index { case ..<20: tr("Good", context: "air"); case ..<40: tr("Fair", context: "air"); case ..<60: tr("Moderate", context: "air"); case ..<80: tr("Poor", context: "air"); case ..<100: tr("Very Poor", context: "air"); default: tr("Extremely Poor", context: "air") }
            return (Int(index.rounded()), tr("European index"), word, min(1, index / 120))
        }
        guard let index = air.american else { return nil }
        let word = switch index { case ..<51: tr("Good", context: "air"); case ..<101: tr("Moderate", context: "air"); case ..<151: tr("Unhealthy for Some", context: "air"); case ..<201: tr("Unhealthy", context: "air"); case ..<301: tr("Very Unhealthy", context: "air"); default: tr("Hazardous", context: "air") }
        return (Int(index.rounded()), tr("US index"), word, min(1, index / 300))
    }
    /// Why it feels as it does.
    static func feeling(_ feels: Double, _ now: Forecast) -> String {
        let difference = feels - now.degrees
        if abs(difference) < 1.5 { return tr("About what it is.") }
        if difference > 0 { return (now.details.humidity ?? 0) >= 60 ? tr("Warmer, as the air is damp.") : tr("Warmer, as the sun shines.") }
        return (now.details.wind ?? 0) >= 12 ? tr("Colder because of the wind.") : tr("Colder than it is.")
    }
    static func visibility(_ metres: Double) -> String {
        switch metres { case ..<1000: tr("Fog."); case ..<4000: tr("Poor."); case ..<10000: tr("Hazy."); case ..<20000: tr("Good."); default: tr("Perfectly clear.") }
    }
    /// Over the last three hours: rising, falling or steady.
    static func trend(_ forecast: Forecast, at now: Date) -> Double? {
        let known = forecast.hours.compactMap { hour in hour.pressure.map { (hour.time, $0) } }
        func near(_ date: Date) -> Double? { known.min { abs($0.0.timeIntervalSince(date)) < abs($1.0.timeIntervalSince(date)) }.flatMap { abs($0.0.timeIntervalSince(date)) < 5400 ? $0.1 : nil } }
        guard let a = near(now.addingTimeInterval(-3 * 3600)), let b = near(now) else { return nil }
        return b - a
    }
}

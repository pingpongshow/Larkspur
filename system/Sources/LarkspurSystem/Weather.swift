import Foundation
@_spi(Shell) import LarkspurKit

/// The places whose weather the user wants to know. Without any, nothing is asked of anyone.
public struct WeatherSettings: Codable, Equatable {
    public struct Place: Codable, Equatable, Sendable {
        public var name: String, region: String, country: String, countryCode: String
        public var latitude: Double, longitude: Double
        public init(name: String, region: String, country: String, countryCode: String, latitude: Double, longitude: Double) {
            (self.name, self.region, self.country, self.countryCode, self.latitude, self.longitude) = (name, region, country, countryCode, latitude, longitude)
        }
        /// What tells it from others with its name.
        public var detail: String { [region == name ? "" : region, country].filter { !$0.isEmpty }.joined(separator: ", ") }
        var key: String { String(format: "%.2f,%.2f", latitude, longitude) }
    }
    public enum Unit: String, Codable, CaseIterable { case celsius, fahrenheit }
    /// The first one is in the menu bar.
    public var places: [Place] = []
    /// Nil for the usual one of the region.
    public var unit: Unit?
    /// How fast the wind is told.
    public enum Speed: String, Codable, CaseIterable, Sendable { case kmh, mph, metresPerSecond, knots }
    /// How much rain and snow fall.
    public enum Depth: String, Codable, CaseIterable, Sendable { case millimetres, inches }
    public enum Pressure: String, Codable, CaseIterable, Sendable { case hectopascals, millibars, kilopascals, inchesOfMercury, millimetresOfMercury }
    public enum Distance: String, Codable, CaseIterable, Sendable { case kilometres, miles }
    /// Each nil for the usual one of the region.
    public var speed: Speed?
    public var depth: Depth?
    public var pressure: Pressure?
    public var distance: Distance?
    public static let store = SettingsStore<WeatherSettings>("weather", initial: .init())
    public init() {}
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        places = (try? c.decode([Place].self, forKey: .places)) ?? []
        unit = try? c.decode(Unit.self, forKey: .unit)
        speed = try? c.decode(Speed.self, forKey: .speed)
        depth = try? c.decode(Depth.self, forKey: .depth)
        pressure = try? c.decode(Pressure.self, forKey: .pressure)
        distance = try? c.decode(Distance.self, forKey: .distance)
    }
    public var usesFahrenheit: Bool { unit.map { $0 == .fahrenheit } ?? ["US", "BS", "BZ", "KY", "PW", "LR", "FM", "MH"].contains(RegionSettings.store.settings.locale.region?.identifier ?? "") }
    public static let most = 20
    public mutating func add(_ place: Place) {
        places.removeAll { $0.key == place.key }
        // The first one stays, as it is in the menu bar.
        places = Array(places.prefix(Self.most - 1)) + [place]
    }
}

/// The sky, as the codes of the World Meteorological Organization tell it.
public enum Sky: Sendable, Equatable {
    case clear, mostlyClear, partlyCloudy, cloudy, fog, drizzle, rain, heavyRain, sleet, snow, showers, thunder, unknown
    public init(code: Int) {
        self = switch code {
        case 0: .clear
        case 1: .mostlyClear
        case 2: .partlyCloudy
        case 3: .cloudy
        case 45, 48: .fog
        case 51, 53, 55: .drizzle
        case 61, 63: .rain
        case 65, 82: .heavyRain
        case 56, 57, 66, 67: .sleet
        case 71, 73, 75, 77, 85, 86: .snow
        case 80, 81: .showers
        case 95, 96, 99: .thunder
        default: .unknown
        }
    }
    public func title(isDay: Bool) -> String {
        switch self {
        case .clear: isDay ? tr("Sunny") : tr("Clear", context: "weather")
        case .mostlyClear: isDay ? tr("Mostly Sunny") : tr("Mostly Clear")
        case .partlyCloudy: tr("Partly Cloudy")
        case .cloudy: tr("Cloudy")
        case .fog: tr("Fog")
        case .drizzle: tr("Drizzle")
        case .rain: tr("Rain")
        case .heavyRain: tr("Heavy Rain")
        case .sleet: tr("Freezing Rain")
        case .snow: tr("Snow")
        case .showers: tr("Showers")
        case .thunder: tr("Thunderstorms")
        case .unknown: ""
        }
    }
}

public struct Forecast: Sendable, Equatable {
    public struct Hour: Sendable, Equatable { public var time: Date, degrees: Double, sky: Sky, isDay: Bool, chance: Int, pressure: Double? }
    public struct Day: Sendable, Equatable { public var time: Date, low: Double, high: Double, sky: Sky, chance: Int, rain: Double?, sunrise: Date?, sunset: Date?, uv: Double? }
    /// More about now, as far as it is known: kilometres per hour, metres, hectopascals, millimetres.
    public struct Details: Sendable, Equatable {
        public var feelsLike, humidity, dewPoint, rain, clouds, pressure, visibility, wind, windFrom, gusts, uv: Double?
    }
    public struct Air: Sendable, Equatable { public var european: Double?, american: Double?, dust: Double?, ozone: Double? }
    public struct Warning: Sendable, Equatable { public var title: String, text: String }
    /// In Celsius, like all others.
    public var degrees: Double, sky: Sky, isDay: Bool
    public var hours: [Hour], days: [Day], warnings: [Warning] = [], details = Details(), air: Air? = nil
    public var zone: TimeZone
    public var asked = Date()

    public static func text(_ celsius: Double, fahrenheit: Bool) -> String {
        let value = (fahrenheit ? celsius * 9 / 5 + 32 : celsius).rounded()
        // Never "-0°".
        return "\(value == 0 ? 0 : Int(value))°"
    }

    /// Of an answer from Open-Meteo.
    static func parse(_ data: Data) -> Forecast? {
        struct Answer: Decodable {
            struct Current: Decodable {
                var temperature_2m: Double, weather_code: Int, is_day: Int
                var apparent_temperature, relative_humidity_2m, dew_point_2m, precipitation, cloud_cover, pressure_msl, visibility, wind_speed_10m, wind_direction_10m, wind_gusts_10m, uv_index: Double?
            }
            struct Hourly: Decodable { var time: [Double], temperature_2m: [Double?], weather_code: [Int?], is_day: [Int?], precipitation_probability: [Int?]?, pressure_msl: [Double?]? }
            struct Daily: Decodable { var time: [Double], temperature_2m_min: [Double?], temperature_2m_max: [Double?], weather_code: [Int?], precipitation_probability_max: [Int?]?, precipitation_sum: [Double?]?, sunrise: [Double?]?, sunset: [Double?]?, uv_index_max: [Double?]? }
            var current: Current, hourly: Hourly, daily: Daily, timezone: String?, utc_offset_seconds: Int?
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data), abs(answer.current.temperature_2m) < 100 else { return nil }
        func at<T>(_ list: [T?]?, _ i: Int) -> T? { list.flatMap { $0.indices.contains(i) ? $0[i] : nil } }
        let h = answer.hourly, d = answer.daily
        let hours = h.time.indices.compactMap { i -> Hour? in
            guard let degrees = at(h.temperature_2m, i) else { return nil }
            return Hour(time: Date(timeIntervalSince1970: h.time[i]), degrees: degrees, sky: Sky(code: at(h.weather_code, i) ?? -1), isDay: at(h.is_day, i) != 0, chance: at(h.precipitation_probability, i) ?? 0, pressure: at(h.pressure_msl, i))
        }
        let days = d.time.indices.compactMap { i -> Day? in
            guard let low = at(d.temperature_2m_min, i), let high = at(d.temperature_2m_max, i) else { return nil }
            // Where the sun does not rise, the time is nothing.
            func time(_ list: [Double?]?) -> Date? { at(list, i).flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil } }
            return Day(time: Date(timeIntervalSince1970: d.time[i]), low: low, high: high, sky: Sky(code: at(d.weather_code, i) ?? -1), chance: at(d.precipitation_probability_max, i) ?? 0,
                       rain: at(d.precipitation_sum, i), sunrise: time(d.sunrise), sunset: time(d.sunset), uv: at(d.uv_index_max, i))
        }
        let zone = answer.timezone.flatMap(TimeZone.init(identifier:)) ?? TimeZone(secondsFromGMT: answer.utc_offset_seconds ?? 0) ?? .current
        let c = answer.current
        let details = Details(feelsLike: c.apparent_temperature, humidity: c.relative_humidity_2m, dewPoint: c.dew_point_2m, rain: c.precipitation, clouds: c.cloud_cover, pressure: c.pressure_msl,
                              visibility: c.visibility, wind: c.wind_speed_10m, windFrom: c.wind_direction_10m, gusts: c.wind_gusts_10m, uv: c.uv_index)
        return Forecast(degrees: c.temperature_2m, sky: Sky(code: c.weather_code), isDay: c.is_day != 0, hours: hours, days: days, details: details, zone: zone)
    }
    static func parseAir(_ data: Data) -> Air? {
        struct Answer: Decodable { struct Current: Decodable { var european_aqi, us_aqi, pm2_5, ozone: Double? }; var current: Current }
        guard let now = (try? JSONDecoder().decode(Answer.self, from: data))?.current, now.european_aqi != nil || now.us_aqi != nil else { return nil }
        return Air(european: now.european_aqi, american: now.us_aqi, dust: now.pm2_5, ozone: now.ozone)
    }
    static func parsePlaces(_ data: Data) -> [WeatherSettings.Place]? {
        struct Answer: Decodable {
            struct Found: Decodable { var name: String, latitude: Double, longitude: Double, country: String?, country_code: String?, admin1: String? }
            var results: [Found]?
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { return nil }
        return (answer.results ?? []).map { .init(name: $0.name, region: $0.admin1 ?? "", country: $0.country ?? "", countryCode: $0.country_code ?? "", latitude: $0.latitude, longitude: $0.longitude) }
    }
    /// Of the weather service of the United States.
    static func parseWarnings(_ data: Data) -> [Warning] {
        struct Answer: Decodable {
            struct Feature: Decodable { struct Properties: Decodable { var event: String?, headline: String? }; var properties: Properties }
            var features: [Feature]
        }
        var seen: Set<String> = []
        return ((try? JSONDecoder().decode(Answer.self, from: data))?.features ?? []).compactMap { feature in
            guard let event = feature.properties.event, seen.insert(event).inserted else { return nil }
            return Warning(title: event, text: feature.properties.headline ?? "")
        }
    }
}

/// Asks a service on the internet for the weather at the user's places, and for
/// nothing else. It learns no more than where they roughly are.
public final class Weather {
    public static let shared = Weather()
    /// Who it comes from, which has to be named.
    public static let source = "Open-Meteo.com", address = "https://open-meteo.com/"
    private let observers = Observers(), store = WeatherSettings.store
    private var forecasts: [String: Forecast] = [:], asking: Set<String> = [], timer: EventLoop.Timer?
    public private(set) var hasFailed = false
    /// Asks for the quality of the air too.
    public var wantsAir = false

    public func observe(_ change: @escaping () -> Void) -> Observation { observers.add(change) }
    private init() { store.onChange = { [unowned self] in observers.tell(); refresh() } }

    public var places: [WeatherSettings.Place] { store.settings.places }
    public func forecast(_ place: WeatherSettings.Place) -> Forecast? { forecasts[place.key] }
    public func text(_ celsius: Double) -> String { Forecast.text(celsius, fahrenheit: store.settings.usesFahrenheit) }

    /// Keeps the first place up to date while the menu bar shows it.
    public func keepFresh(_ isShown: Bool) {
        guard isShown != (timer != nil) else { return }
        timer?.cancel()
        timer = isShown ? Application.shared.loop.schedule(after: 60, every: 60) { [unowned self] in refresh() } : nil
        if isShown { refresh() }
    }
    /// Asks for what is too old: for all places, or for the first one.
    public func refresh(all: Bool = false) {
        guard all || timer != nil else { return }
        for place in all ? places : Array(places.prefix(1)) {
            let age = forecasts[place.key].map { -$0.asked.timeIntervalSinceNow } ?? .infinity
            // A little roughly, so that not every computer asks at the same moment.
            if age > (all ? 600 : 1800 + Double(abs(place.name.utf8.count * 37) % 300)) { ask(place) }
        }
    }
    private func ask(_ place: WeatherSettings.Place) {
        let key = place.key
        guard asking.insert(key).inserted else { return }
        let spot = String(format: "latitude=%.2f&longitude=%.2f", locale: Locale(identifier: "en_US_POSIX"), place.latitude, place.longitude)
        let point = String(format: "%.2f,%.2f", locale: Locale(identifier: "en_US_POSIX"), place.latitude, place.longitude)
        let wantsAir = wantsAir
        Application.shared.loop.inBackground({ () -> Forecast? in
            let words = "&current=temperature_2m,weather_code,is_day,apparent_temperature,relative_humidity_2m,dew_point_2m,precipitation,cloud_cover,pressure_msl,visibility,wind_speed_10m,wind_direction_10m,wind_gusts_10m,uv_index"
                + "&hourly=temperature_2m,weather_code,is_day,precipitation_probability,pressure_msl"
                + "&daily=weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,precipitation_sum,sunrise,sunset,uv_index_max"
            guard var out = WebFile.load("https://api.open-meteo.com/v1/forecast?\(spot)\(words)&timezone=auto&timeformat=unixtime&forecast_days=10").flatMap(Forecast.parse) else { return nil }
            if place.countryCode == "US" { out.warnings = WebFile.load("https://api.weather.gov/alerts/active?point=\(point)").map(Forecast.parseWarnings) ?? [] }
            if wantsAir { out.air = WebFile.load("https://air-quality-api.open-meteo.com/v1/air-quality?\(spot)&current=european_aqi,us_aqi,pm2_5,ozone").flatMap(Forecast.parseAir) }
            return out
        }) { [unowned self] found in
            asking.remove(key)
            hasFailed = found == nil
            if let found { forecasts[key] = found }
            observers.tell()
        }
    }

    /// Places with this name. Nil if nobody answered.
    public func find(_ name: String, _ done: @escaping ([WeatherSettings.Place]?) -> Void) {
        let words = name.trimmingCharacters(in: .whitespaces)
        guard words.count > 1, let encoded = words.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return done([]) }
        Application.shared.loop.inBackground({ WebFile.load("https://geocoding-api.open-meteo.com/v1/search?count=6&format=json&language=en&name=\(encoded)").flatMap(Forecast.parsePlaces) }, then: done)
    }
}

/// The sky in colours on a grid of 20 by 20, or in one colour for the menu bar.
public enum SkyGlyph {
    private static let cloud = "M6 15 A3.2 3.2 0 0 1 5.6 8.7 A4.6 4.6 0 0 1 14.4 8 A3.6 3.6 0 0 1 14 15 Z"
    private static let moon = "M15.5 12 A6.5 6.5 0 1 1 8 4.5 A5.2 5.2 0 0 0 15.5 12 Z"
    private static let sun = Symbol.sun
    private static let rain = Symbol(path: "M7 14.2 L6 17 M10.4 14.2 L9.4 17 M13.8 14.2 L12.8 17")
    private static let heavy = Symbol(path: "M6.2 13.8 L4.8 17.8 M9 13.8 L7.6 17.8 M11.8 13.8 L10.4 17.8 M14.6 13.8 L13.2 17.8")
    private static let drops = Symbol(path: "M7 14.6 L6.6 15.8 M10.4 15.8 L10 17 M13.8 14.6 L13.4 15.8")
    private static let flakes = Symbol(path: "M6.6 15 V15.1 M10 16.8 V16.9 M13.4 15 V15.1")
    private static let bolt = Symbol(path: "M10.8 12 L8.6 15 H11.2 L9.2 18")
    private static let fog = Symbol(path: "M4.5 14 H15.5 M6 16.8 H14")

    public static func draw(_ sky: Sky, isDay: Bool, in r: Rect, size: Double, ink: Color? = nil, isOnDark: Bool? = nil, on canvas: Canvas) {
        let box = Rect(r.x + (r.width - size) / 2, r.y + (r.height - size) / 2, size, size)
        let isDark = isOnDark ?? (Theme.appearance == .dark)
        let white = ink ?? (isDark ? Color(1, 1, 1) : Color(hex: 0xA9B4C4))
        let yellow = ink ?? Color(hex: 0xFFCC2E), blue = ink ?? Color(hex: 0x4FB4F7), pale = ink ?? (isDark ? Color(hex: 0xE4E9FF) : Color(hex: 0x7F8DB8))
        func part(_ x: Double, _ y: Double, _ scale: Double) -> Rect { Rect(box.x + x * size, box.y + y * size, size * scale, size * scale) }
        func fill(_ path: String, _ r: Rect, _ color: Color) { canvas.mapped(to: r, units: 20) { if let shape = shape(path) { canvas.fill(shape, color) } } }
        func line(_ symbol: Symbol, _ r: Rect, _ weight: Double, _ color: Color) { canvas.draw(symbol, in: r, size: r.width, weight: weight * size / 20, color) }
        func light(_ r: Rect) {
            if isDay {
                line(sun, r, 1.5, yellow)
                canvas.fill(Rect(r.x + r.width * 0.33, r.y + r.height * 0.33, r.width * 0.34, r.height * 0.34), radius: r.width * 0.17, yellow)
            } else { fill(moon, r, pale) }
        }
        switch sky {
        case .clear: light(box)
        case .mostlyClear, .partlyCloudy:
            light(part(0.32, -0.02, 0.70))
            fill(cloud, part(-0.08, 0.18, 0.92), white)
        case .cloudy, .unknown: fill(cloud, part(-0.04, -0.06, 1.08), white)
        default:
            fill(cloud, part(0, -0.16, 1), white)
            switch sky {
            case .drizzle: line(drops, box, 1.7, blue)
            case .heavyRain: line(heavy, box, 1.6, blue)
            case .snow: line(flakes, box, 2.4, ink ?? Color(hex: 0x9FD8FF))
            case .sleet: line(rain, box, 1.6, blue); line(flakes, part(0.1, 0.02, 1), 2.2, white)
            case .thunder: line(bolt, box, 1.7, yellow)
            case .fog: line(fog, box, 1.6, white.opacity(0.8))
            default: line(rain, box, 1.6, blue)
            }
        }
    }
    nonisolated(unsafe) private static var shapes: [String: Shape] = [:]
    private static func shape(_ path: String) -> Shape? {
        if let known = shapes[path] { return known }
        let new = Shape(path)
        shapes[path] = new
        return new
    }
}

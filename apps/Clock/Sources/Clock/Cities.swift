import Foundation
import LarkspurKit
import LarkspurSystem

/// Cities to choose from: those that time zones are named after, and large ones besides,
/// with where they lie, for the map and the times of the sun.
enum Cities {
    struct Choice { var city: City, country: String }
    private static let more: [(String, String, String, Double, Double)] = [
        ("Beijing", "CN", "Asia/Shanghai", 39.90, 116.41), ("Shenzhen", "CN", "Asia/Shanghai", 22.54, 114.06), ("Guangzhou", "CN", "Asia/Shanghai", 23.13, 113.26), ("Chengdu", "CN", "Asia/Shanghai", 30.66, 104.06),
        ("Osaka", "JP", "Asia/Tokyo", 34.69, 135.50), ("Kyoto", "JP", "Asia/Tokyo", 35.01, 135.77), ("Busan", "KR", "Asia/Seoul", 35.18, 129.08),
        ("Mumbai", "IN", "Asia/Kolkata", 19.08, 72.88), ("New Delhi", "IN", "Asia/Kolkata", 28.61, 77.21), ("Bengaluru", "IN", "Asia/Kolkata", 12.97, 77.59), ("Chennai", "IN", "Asia/Kolkata", 13.08, 80.27), ("Hyderabad", "IN", "Asia/Kolkata", 17.39, 78.49),
        ("Hanoi", "VN", "Asia/Bangkok", 21.03, 105.85), ("Abu Dhabi", "AE", "Asia/Dubai", 24.45, 54.38), ("Mecca", "SA", "Asia/Riyadh", 21.39, 39.86), ("Ankara", "TR", "Europe/Istanbul", 39.93, 32.86),
        ("Islamabad", "PK", "Asia/Karachi", 33.68, 73.05), ("Lahore", "PK", "Asia/Karachi", 31.55, 74.34), ("Tel Aviv", "IL", "Asia/Jerusalem", 32.09, 34.78),
        ("Cupertino", "US", "America/Los_Angeles", 37.32, -122.03), ("San Francisco", "US", "America/Los_Angeles", 37.77, -122.42), ("San Diego", "US", "America/Los_Angeles", 32.72, -117.16), ("Seattle", "US", "America/Los_Angeles", 47.61, -122.33),
        ("Portland", "US", "America/Los_Angeles", 45.52, -122.68), ("Las Vegas", "US", "America/Los_Angeles", 36.17, -115.14), ("Salt Lake City", "US", "America/Denver", 40.76, -111.89),
        ("Austin", "US", "America/Chicago", 30.27, -97.74), ("Dallas", "US", "America/Chicago", 32.78, -96.80), ("Houston", "US", "America/Chicago", 29.76, -95.37), ("Minneapolis", "US", "America/Chicago", 44.98, -93.27),
        ("New Orleans", "US", "America/Chicago", 29.95, -90.07), ("Nashville", "US", "America/Chicago", 36.16, -86.78),
        ("Atlanta", "US", "America/New_York", 33.75, -84.39), ("Boston", "US", "America/New_York", 42.36, -71.06), ("Miami", "US", "America/New_York", 25.76, -80.19), ("Philadelphia", "US", "America/New_York", 39.95, -75.17),
        ("Washington, D.C.", "US", "America/New_York", 38.91, -77.04), ("Montreal", "CA", "America/Toronto", 45.50, -73.57), ("Ottawa", "CA", "America/Toronto", 45.42, -75.70), ("Calgary", "CA", "America/Edmonton", 51.05, -114.07),
        ("Quebec City", "CA", "America/Toronto", 46.81, -71.21),
        ("Rio de Janeiro", "BR", "America/Sao_Paulo", -22.91, -43.17), ("Brasília", "BR", "America/Sao_Paulo", -15.79, -47.88), ("Medellín", "CO", "America/Bogota", 6.24, -75.58), ("Guadalajara", "MX", "America/Mexico_City", 20.66, -103.35),
        ("Cusco", "PE", "America/Lima", -13.53, -71.97),
        ("Munich", "DE", "Europe/Berlin", 48.14, 11.58), ("Hamburg", "DE", "Europe/Berlin", 53.55, 9.99), ("Frankfurt", "DE", "Europe/Berlin", 50.11, 8.68), ("Cologne", "DE", "Europe/Berlin", 50.94, 6.96),
        ("Geneva", "CH", "Europe/Zurich", 46.20, 6.14), ("Bern", "CH", "Europe/Zurich", 46.95, 7.45), ("Barcelona", "ES", "Europe/Madrid", 41.39, 2.17), ("Milan", "IT", "Europe/Rome", 45.46, 9.19), ("Venice", "IT", "Europe/Rome", 45.44, 12.32),
        ("Lyon", "FR", "Europe/Paris", 45.76, 4.84), ("Marseille", "FR", "Europe/Paris", 43.30, 5.37), ("Edinburgh", "GB", "Europe/London", 55.95, -3.19), ("Manchester", "GB", "Europe/London", 53.48, -2.24),
        ("Rotterdam", "NL", "Europe/Amsterdam", 51.92, 4.48), ("The Hague", "NL", "Europe/Amsterdam", 52.07, 4.30), ("Kraków", "PL", "Europe/Warsaw", 50.06, 19.94), ("Saint Petersburg", "RU", "Europe/Moscow", 59.93, 30.34),
        ("Gothenburg", "SE", "Europe/Stockholm", 57.71, 11.97), ("Porto", "PT", "Europe/Lisbon", 41.15, -8.61), ("Reykjavík", "IS", "Atlantic/Reykjavik", 64.15, -21.94),
        ("Cape Town", "ZA", "Africa/Johannesburg", -33.92, 18.42), ("Alexandria", "EG", "Africa/Cairo", 31.20, 29.92), ("Marrakesh", "MA", "Africa/Casablanca", 31.63, -7.99), ("Abuja", "NG", "Africa/Lagos", 9.08, 7.40),
        ("Canberra", "AU", "Australia/Sydney", -35.28, 149.13), ("Gold Coast", "AU", "Australia/Brisbane", -28.02, 153.40), ("Wellington", "NZ", "Pacific/Auckland", -41.29, 174.78),
    ]
    /// Each zone of zone.tab, with its country and where its city lies.
    private static let zones: [(code: String, zone: String, latitude: Double, longitude: Double)] = {
        ((try? String(contentsOfFile: "/usr/share/zoneinfo/zone.tab", encoding: .utf8)) ?? "").split(separator: "\n").compactMap { line in
            guard !line.hasPrefix("#") else { return nil }
            let parts = line.split(separator: "\t")
            guard parts.count > 2, let place = place(String(parts[1])) else { return nil }
            return (String(parts[0]), String(parts[2]), place.0, place.1)
        }
    }()
    /// "+4043-07400" or "+404251-0740023": degrees, minutes and maybe seconds.
    static func place(_ text: String) -> (Double, Double)? {
        guard let split = text.dropFirst().firstIndex(where: { $0 == "+" || $0 == "-" }) else { return nil }
        func value(_ part: Substring, _ degreeDigits: Int) -> Double? {
            let sign: Double = part.first == "-" ? -1 : 1, digits = part.dropFirst()
            guard digits.allSatisfy(\.isNumber), digits.count == degreeDigits + 2 || digits.count == degreeDigits + 4 else { return nil }
            let numbers = digits.map { Double(String($0))! }
            func n(_ from: Int, _ count: Int) -> Double { numbers[from..<from + count].reduce(0) { $0 * 10 + $1 } }
            let d = n(0, degreeDigits), m = n(degreeDigits, 2), s = digits.count > degreeDigits + 2 ? n(degreeDigits + 2, 2) : 0
            return sign * (d + m / 60 + s / 3600)
        }
        guard let lat = value(text[..<split], 2), let lon = value(text[split...], 3) else { return nil }
        return (lat, lon)
    }
    /// Time zones name one city for several countries; zone.tab has each with its own.
    static let all: [Choice] = {
        let names = Language.locale
        var out: [Choice] = [], seen: Set<String> = []
        func add(_ name: String, _ code: String, _ zone: String, _ lat: Double, _ lon: Double) {
            guard TimeZone(identifier: zone) != nil, seen.insert(name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) + code).inserted else { return }
            out.append(Choice(city: City(name: name, zone: zone, latitude: lat, longitude: lon), country: names.localizedString(forRegionCode: code) ?? code))
        }
        for (name, code, zone, lat, lon) in more { add(name, code, zone, lat, lon) }
        for z in zones { add(SystemClock.city(z.zone), z.code, z.zone, z.latitude, z.longitude) }
        return out.sorted { $0.city.name.localizedCompare($1.city.name) == .orderedAscending }
    }()
    /// Where a city lies, for those kept before that was known: by its name, else by its zone.
    static func locate(_ city: City) -> (latitude: Double, longitude: Double)? {
        if let lat = city.latitude, let lon = city.longitude { return (lat, lon) }
        if let known = all.first(where: { $0.city.name == city.name && $0.city.zone == city.zone }), let lat = known.city.latitude, let lon = known.city.longitude { return (lat, lon) }
        return zones.first { $0.zone == city.zone }.map { ($0.latitude, $0.longitude) }
    }
}

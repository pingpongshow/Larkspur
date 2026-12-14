import Foundation
import LarkspurSystem

/// Cities to choose from: those that time zones are named after, and large ones besides.
enum Cities {
    struct Choice { var city: City, country: String }
    private static let more: [(String, String, String)] = [
        ("Beijing", "CN", "Asia/Shanghai"), ("Shenzhen", "CN", "Asia/Shanghai"), ("Guangzhou", "CN", "Asia/Shanghai"), ("Chengdu", "CN", "Asia/Shanghai"), ("Osaka", "JP", "Asia/Tokyo"), ("Kyoto", "JP", "Asia/Tokyo"), ("Busan", "KR", "Asia/Seoul"),
        ("Mumbai", "IN", "Asia/Kolkata"), ("New Delhi", "IN", "Asia/Kolkata"), ("Bengaluru", "IN", "Asia/Kolkata"), ("Chennai", "IN", "Asia/Kolkata"), ("Hyderabad", "IN", "Asia/Kolkata"), ("Hanoi", "VN", "Asia/Bangkok"), ("Abu Dhabi", "AE", "Asia/Dubai"), ("Mecca", "SA", "Asia/Riyadh"), ("Ankara", "TR", "Europe/Istanbul"), ("Islamabad", "PK", "Asia/Karachi"), ("Lahore", "PK", "Asia/Karachi"), ("Tel Aviv", "IL", "Asia/Jerusalem"),
        ("San Francisco", "US", "America/Los_Angeles"), ("San Diego", "US", "America/Los_Angeles"), ("Cupertino", "US", "America/Los_Angeles"), ("Seattle", "US", "America/Los_Angeles"), ("Portland", "US", "America/Los_Angeles"), ("Las Vegas", "US", "America/Los_Angeles"), ("Salt Lake City", "US", "America/Denver"), ("Austin", "US", "America/Chicago"), ("Dallas", "US", "America/Chicago"), ("Houston", "US", "America/Chicago"), ("Minneapolis", "US", "America/Chicago"), ("New Orleans", "US", "America/Chicago"), ("Nashville", "US", "America/Chicago"),
        ("Atlanta", "US", "America/New_York"), ("Boston", "US", "America/New_York"), ("Miami", "US", "America/New_York"), ("Philadelphia", "US", "America/New_York"), ("Washington, D.C.", "US", "America/New_York"), ("Montreal", "CA", "America/Toronto"), ("Ottawa", "CA", "America/Toronto"), ("Calgary", "CA", "America/Edmonton"), ("Quebec City", "CA", "America/Toronto"),
        ("Rio de Janeiro", "BR", "America/Sao_Paulo"), ("Brasília", "BR", "America/Sao_Paulo"), ("Medellín", "CO", "America/Bogota"), ("Guadalajara", "MX", "America/Mexico_City"), ("Cusco", "PE", "America/Lima"),
        ("Munich", "DE", "Europe/Berlin"), ("Hamburg", "DE", "Europe/Berlin"), ("Frankfurt", "DE", "Europe/Berlin"), ("Cologne", "DE", "Europe/Berlin"), ("Geneva", "CH", "Europe/Zurich"), ("Bern", "CH", "Europe/Zurich"), ("Barcelona", "ES", "Europe/Madrid"), ("Milan", "IT", "Europe/Rome"), ("Venice", "IT", "Europe/Rome"), ("Lyon", "FR", "Europe/Paris"), ("Marseille", "FR", "Europe/Paris"), ("Edinburgh", "GB", "Europe/London"), ("Manchester", "GB", "Europe/London"), ("Rotterdam", "NL", "Europe/Amsterdam"), ("The Hague", "NL", "Europe/Amsterdam"), ("Kraków", "PL", "Europe/Warsaw"), ("Saint Petersburg", "RU", "Europe/Moscow"), ("Gothenburg", "SE", "Europe/Stockholm"), ("Porto", "PT", "Europe/Lisbon"), ("Reykjavík", "IS", "Atlantic/Reykjavik"),
        ("Cape Town", "ZA", "Africa/Johannesburg"), ("Alexandria", "EG", "Africa/Cairo"), ("Marrakesh", "MA", "Africa/Casablanca"), ("Abuja", "NG", "Africa/Lagos"), ("Canberra", "AU", "Australia/Sydney"), ("Gold Coast", "AU", "Australia/Brisbane"), ("Wellington", "NZ", "Pacific/Auckland"),
    ]
    /// Time zones name one city for several countries; zone.tab has each with its own.
    static let all: [Choice] = {
        let names = Locale.current
        var out: [Choice] = [], seen: Set<String> = []
        func add(_ name: String, _ code: String, _ zone: String) {
            guard TimeZone(identifier: zone) != nil, seen.insert(name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) + code).inserted else { return }
            out.append(Choice(city: City(name: name, zone: zone), country: names.localizedString(forRegionCode: code) ?? code))
        }
        for (name, code, zone) in more { add(name, code, zone) }
        for line in ((try? String(contentsOfFile: "/usr/share/zoneinfo/zone.tab", encoding: .utf8)) ?? "").split(separator: "\n") where !line.hasPrefix("#") {
            let parts = line.split(separator: "\t")
            if parts.count > 2 { add(SystemClock.city(String(parts[2])), String(parts[0]), String(parts[2])) }
        }
        return out.sorted { $0.city.name.localizedCompare($1.city.name) == .orderedAscending }
    }()
}

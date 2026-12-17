import Foundation
import Testing
@testable import Weather
@testable import LarkspurSystem

struct MeasuresTests {
    private let english = Locale(identifier: "en_US")
    @Test func units() {
        let metric = Measures(system: .metric, locale: english), us = Measures(system: .us, locale: english), german = Measures(system: .metric, locale: Locale(identifier: "de_DE"))
        #expect(metric.speed(19.8) == "20 km/h" && us.speed(19.8) == "12 mph" && metric.speed(0.2) == "0 km/h")
        #expect(metric.distance(20160) == "20 km" && us.distance(4000) == "2.5 mi" && german.distance(4200) == "4,2 km")
        #expect(metric.pressure(1015.5) == "1,016 hPa" && us.pressure(1015.5) == "29.99 inHg")
        #expect(metric.rain(0) == "0 mm" && metric.rain(2.34) == "2.3 mm" && us.rain(1) == "0.04 in" && us.rain(0) == "0.0 in")
        // Each unit as chosen in View, whatever the region.
        var chosen = WeatherSettings()
        chosen.speed = .knots; chosen.pressure = .millimetresOfMercury; chosen.distance = .miles; chosen.depth = .inches
        let mixed = Measures(system: .metric, locale: english, choice: chosen)
        #expect(mixed.speed(18.52) == "10 kn" && mixed.pressure(1013.25) == "760 mmHg" && mixed.distance(16093.44) == "10 mi" && mixed.rain(25.4) == "1.0 in")
        chosen.speed = .metresPerSecond; chosen.pressure = .kilopascals
        #expect(Measures(system: .us, locale: english, choice: chosen).speed(18) == "5.0 m/s" && Measures(system: .us, locale: english, choice: chosen).pressure(1013) == "101.3 kPa")
        let older = try! JSONDecoder().decode(WeatherSettings.self, from: Data(#"{"places":[],"unit":"celsius"}"#.utf8))
        #expect(older.speed == nil && older.unit == .celsius)
    }
    @Test func moon() {
        func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
        // The full moon of 23 April 2024 was at 23:49 UTC, the new moon before it at 18:21 on the 8th.
        #expect(abs(Moon.next(.full, after: date("2024-04-10T00:00:00Z")).timeIntervalSince(date("2024-04-23T23:49:00Z"))) < 3600)
        #expect(abs(Moon.next(.new, after: date("2024-03-25T00:00:00Z")).timeIntervalSince(date("2024-04-08T18:21:00Z"))) < 3600)
        #expect(Moon.phase(at: date("2024-04-23T23:49:00Z")) == .full && Moon.phase(at: date("2024-04-08T18:21:00Z")) == .new)
        #expect(Moon.phase(at: date("2024-04-15T19:13:00Z")) == .firstQuarter && Moon.phase(at: date("2024-05-01T11:27:00Z")) == .lastQuarter)
        #expect(Moon.phase(at: date("2024-04-12T00:00:00Z")) == .waxingCrescent && Moon.phase(at: date("2024-04-27T00:00:00Z")) == .waningGibbous)
        #expect(Moon.lit(at: date("2024-04-23T23:49:00Z")) > 0.99 && Moon.lit(at: date("2024-04-08T18:21:00Z")) < 0.01)
        // A full moon rises as the sun sets, and sets as it rises: London, 23 April 2024.
        let london = TimeZone(identifier: "Europe/London")!, times = Moon.risesAndSets(on: date("2024-04-23T12:00:00Z"), latitude: 51.5, longitude: -0.12, zone: london)
        #expect(times.rise.map { (date("2024-04-23T17:30:00Z")...date("2024-04-23T20:30:00Z")).contains($0) } == true, "\(String(describing: times.rise))")
        #expect(times.set.map { (date("2024-04-23T03:00:00Z")...date("2024-04-23T06:30:00Z")).contains($0) } == true, "\(String(describing: times.set))")
    }
    @Test func directions() {
        #expect(Measures.winds[Measures.direction(3)] == "N" && Measures.winds[Measures.direction(350)] == "N" && Measures.winds[Measures.direction(226)] == "SW")
        #expect(Measures.wind("12 km/h", from: Measures.direction(226)) == "12 km/h, from the southwest")
    }
    @Test func words() {
        #expect(Measures.uv(2.4) == "Low" && Measures.uv(2.5) == "Moderate" && Measures.uv(11) == "Extreme")
        let air = Forecast.Air(european: 30, american: 42, dust: nil, ozone: nil)
        #expect(Measures(system: .metric, locale: english).air(air)?.word == "Fair" && Measures(system: .us, locale: english).air(air)?.word == "Good")
        #expect(Measures(system: .us, locale: english).air(.init(european: 30, american: nil, dust: nil, ozone: nil)) == nil)
    }
}

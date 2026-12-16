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

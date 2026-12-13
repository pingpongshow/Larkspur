import Foundation
import Testing
@testable import LarkspurSystem

@Suite struct WeatherTests {
    @Test func anAnswer() throws {
        let text = """
            {"timezone":"Europe/Paris","utc_offset_seconds":3600,"current":{"time":1765600000,"temperature_2m":-0.3,"weather_code":71,"is_day":0},
             "hourly":{"time":[1765598400,1765602000,1765605600],"temperature_2m":[1.5,null,2.5],"weather_code":[0,1,95],"is_day":[0,1,1],"precipitation_probability":[0,10,80]},
             "daily":{"time":[1765580400],"temperature_2m_min":[-2.0],"temperature_2m_max":[4.6],"weather_code":[61],"precipitation_probability_max":[70]}}
            """
        let forecast = try #require(Forecast.parse(Data(text.utf8)))
        #expect(forecast.sky == .snow && !forecast.isDay && forecast.zone.identifier == "Europe/Paris")
        // The hour without a temperature is left out.
        #expect(forecast.hours.count == 2 && forecast.hours[1].sky == .thunder && forecast.hours[1].chance == 80)
        #expect(forecast.days.count == 1 && forecast.days[0].high == 4.6 && forecast.days[0].sky == .rain)
        #expect(Forecast.parse(Data("{}".utf8)) == nil && Forecast.parse(Data()) == nil)
    }
    @Test func degrees() {
        #expect(Forecast.text(-0.3, fahrenheit: false) == "0°" && Forecast.text(-0.3, fahrenheit: true) == "31°" && Forecast.text(-12.6, fahrenheit: false) == "-13°")
    }
    @Test func places() throws {
        let found = try #require(Forecast.parsePlaces(Data(#"{"results":[{"id":1,"name":"Paris","latitude":48.85341,"longitude":2.3488,"country_code":"FR","country":"France","admin1":"Île-de-France"},{"name":"X","latitude":1,"longitude":2}]}"#.utf8)))
        #expect(found.count == 2 && found[0].detail == "Île-de-France, France" && found[0].key == "48.85,2.35" && found[1].detail == "")
        #expect(Forecast.parsePlaces(Data("{}".utf8)) == [])
        #expect(Forecast.parsePlaces(Data("no".utf8)) == nil)
        var settings = WeatherSettings()
        settings.add(found[0]); settings.add(found[1]); settings.add(found[0])
        #expect(settings.places.map(\.name) == ["X", "Paris"])
    }
    @Test func warnings() {
        let text = #"{"features":[{"properties":{"event":"Flood Warning","headline":"Until noon"}},{"properties":{"event":"Flood Warning"}},{"properties":{}}]}"#
        #expect(Forecast.parseWarnings(Data(text.utf8)) == [.init(title: "Flood Warning", text: "Until noon")] && Forecast.parseWarnings(Data()).isEmpty)
    }
}

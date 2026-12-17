import Foundation
import Testing
@testable import LarkspurSystem

@Suite struct WorldMapTests {
    private func at(_ zone: String, _ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0) -> (Date, TimeZone) {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: zone)!
        return (c.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!, c.timeZone)
    }
    private func clock(_ date: Date?, _ zone: TimeZone) -> Int {
        guard let date else { return -1 }
        var c = Calendar(identifier: .gregorian)
        c.timeZone = zone
        let p = c.dateComponents([.hour, .minute], from: date)
        return p.hour! * 60 + p.minute!
    }

    @Test func theLandIsThere() {
        #expect(WorldMap.land.count > 250)
        #expect(WorldMap.land.reduce(0) { $0 + $1.count } > 10000)
        // Everything lies on the Earth.
        #expect(WorldMap.land.allSatisfy { $0.allSatisfy { abs($0.longitude) <= 180 && abs($0.latitude) <= 90 } })
    }
    @Test func theSunStandsWhereItShould() {
        let (noon, _) = at("UTC", 2026, 6, 21)
        let sun = WorldMap.subsolar(at: noon)
        #expect(abs(sun.latitude - 23.44) < 0.1)
        #expect(abs(sun.longitude) < 1)
        let (evening, _) = at("UTC", 2026, 12, 21, 18)
        let winter = WorldMap.subsolar(at: evening)
        #expect(abs(winter.latitude + 23.44) < 0.1)
        #expect(abs(winter.longitude + 90) < 1.5)
    }
    @Test func sunriseAndSunset() {
        // London at midsummer: 4:43 and 21:21 in summer time.
        let (june, london) = at("Europe/London", 2026, 6, 21)
        let summer = WorldMap.sunTimes(latitude: 51.5, longitude: -0.13, on: june, in: london)
        #expect(abs(clock(summer.rise, london) - (4 * 60 + 43)) <= 3)
        #expect(abs(clock(summer.set, london) - (21 * 60 + 21)) <= 3)
        // New York at midwinter: 7:17 and 16:32.
        let (december, york) = at("America/New_York", 2026, 12, 21)
        let winter = WorldMap.sunTimes(latitude: 40.71, longitude: -74.0, on: december, in: york)
        #expect(abs(clock(winter.rise, york) - (7 * 60 + 17)) <= 3)
        #expect(abs(clock(winter.set, york) - (16 * 60 + 32)) <= 3)
        // Sydney, far east of Greenwich, keeps its own day.
        let (january, sydney) = at("Australia/Sydney", 2027, 1, 10)
        let there = WorldMap.sunTimes(latitude: -33.87, longitude: 151.21, on: january, in: sydney)
        #expect(abs(clock(there.rise, sydney) - (5 * 60 + 54)) <= 4)
        #expect(abs(clock(there.set, sydney) - (20 * 60 + 10)) <= 4)
        // Above the Arctic Circle in December the sun does not rise.
        let (dark, tromso) = at("Europe/Oslo", 2026, 12, 21)
        let polar = WorldMap.sunTimes(latitude: 69.65, longitude: 18.96, on: dark, in: tromso)
        #expect(polar.rise == nil && polar.set == nil)
    }
}

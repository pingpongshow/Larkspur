import Foundation
import Testing
@testable import LarkspurSystem

@Suite struct RegionTests {
    private func settings(_ region: String?, _ hours: Bool? = nil) -> RegionSettings {
        var out = RegionSettings()
        (out.region, out.uses24Hours) = (region, hours)
        return out
    }
    @Test func hoursFollowTheRegionUnlessChosen() {
        #expect(settings("DE").regionUses24Hours)
        #expect(!settings("US").regionUses24Hours)
        let afternoon = Calendar.current.date(from: DateComponents(year: 2027, month: 3, day: 5, hour: 15, minute: 7, second: 9))!
        #expect(settings("DE").clock(afternoon).hasSuffix("15:07"))
        #expect(settings("US").clock(afternoon).contains("3:07"))
        #expect(settings("US", true).clock(afternoon).hasSuffix("15:07"))
        #expect(settings("DE", false).clock(afternoon).contains("3:07"))
    }
    @Test func theClockShowsWhatWasChosen() {
        let date = Calendar.current.date(from: DateComponents(year: 2027, month: 3, day: 5, hour: 15, minute: 7, second: 9))!
        var one = settings("GB")
        #expect(one.clock(date) == "Fri 5 Mar  15:07")
        one.showsWeekday = false
        #expect(one.clock(date) == "5 Mar  15:07")
        (one.showsDate, one.showsSeconds) = (false, true)
        #expect(one.clock(date) == "15:07:09")
    }
    @Test func weeksBeginAsInTheRegion() {
        #expect(settings("DE").calendar.firstWeekday == 2)
        #expect(settings("US").calendar.firstWeekday == 1)
        var one = settings("US")
        one.firstWeekday = 7
        #expect(one.calendar.firstWeekday == 7)
    }
}

@Suite struct ComputerNameTests {
    @Test func namesForTheNetwork() {
        #expect(ComputerName.networkName(for: "Anna’s Büro-PC") == "annas-buro-pc")
        #expect(ComputerName.networkName(for: "  Küche!! ") == "kuche")
        #expect(ComputerName.networkName(for: "🌸") == "larkspur")
        #expect(ComputerName.networkName(for: String(repeating: "a", count: 90)).count == 63)
    }
    @Test func zonesForPeople() {
        let winter = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(SystemClock.title("Europe/Berlin", at: winter) == "Berlin, GMT+1")
        #expect(SystemClock.title("America/Argentina/Buenos_Aires", at: winter) == "Buenos Aires, GMT−3")
        #expect(SystemClock.title("Asia/Kolkata", at: winter) == "Kolkata, GMT+5:30")
    }
}

@Suite struct UserTests {
    @Test func accountNames() {
        #expect(Users.login(for: "Anna Müller", taken: []) == "anna")
        #expect(Users.login(for: "Anna Müller", taken: ["anna", "anna2"]) == "anna3")
        #expect(Users.login(for: "李 雷", taken: []).allSatisfy { $0.isASCII })
        #expect(Users.login(for: "   ", taken: []) == "user")
        #expect(Users.problem(login: "kim-2", taken: []) == nil)
        #expect(Users.problem(login: "root", taken: []) != nil)
        for wrong in ["", "Kim", "2kim", "kim meadow", "kím", "-kim", "kim:x", String(repeating: "a", count: 33)] { #expect(Users.problem(login: wrong, taken: []) != nil, "\(wrong)") }
    }
}

@Suite struct PrinterTests {
    @Test func names() {
        #expect(Printers.id(for: "Büro 2 (Laser)", taken: []) == "B_ro_2__Laser_")
        #expect(Printers.id(for: "Office", taken: ["Office"]) == "Office_2")
        #expect(Printers.id(for: "プリンター", taken: []) == "Printer")
    }
    @Test func addresses() {
        #expect(Printers.uri(for: " 192.0.2.4 ") == "ipp://192.0.2.4/ipp/print")
        #expect(Printers.uri(for: "ipps://desk.local:631/x") == "ipps://desk.local:631/x")
        for wrong in ["", "a b", "x/y", "ipp://"] { #expect(Printers.uri(for: wrong) == nil, "\(wrong)") }
    }
    @Test func problemsInWords() {
        #expect(Printers.problem(["none"]) == nil)
        #expect(Printers.problem(["toner-low-warning", "media-jam-error"]) == "Paper is stuck")
    }
}

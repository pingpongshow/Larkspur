import Foundation
import Testing
@testable import Logs

struct JournalTests {
    @Test func reads() throws {
        let text = #"""
            {"__CURSOR":"a","__REALTIME_TIMESTAMP":"1797213417361488","PRIORITY":"3","SYSLOG_IDENTIFIER":"cupsd","MESSAGE":"No paper","_PID":"12"}
            {"__CURSOR":"b","__REALTIME_TIMESTAMP":"1797213418000000","_COMM":"sh","MESSAGE":[104,105,27,91,51,49,109,33]}
            {"__CURSOR":"c","__REALTIME_TIMESTAMP":"1797213419000000","MESSAGE":null,"_TRANSPORT":"kernel","PRIORITY":"4"}
            no json
            {"MESSAGE":"without a place"}
            """#
        let all = Journal.parse(Data(text.utf8))
        try #require(all.count == 3)
        #expect(all.map(\.kind) == [.error, .note, .warning] && all.map(\.name) == ["cupsd", "sh", "kernel"] && all.map(\.message) == ["No paper", "hi!", ""])
        #expect(Int(all[0].time.timeIntervalSince1970) == 1797213417 && all[0].facts["_PID"] == "12" && !all[0].isCrash)
    }
    @Test func asks() {
        #expect(Question().filter == [])
        #expect(Question(source: .errors, name: "cupsd", words: " a.b é ").filter == ["--priority=warning", "--identifier=cupsd", "--grep=a\\.b\\ é", "--case-sensitive=false"])
        #expect(Question(source: .start("abc")).filter == ["--boot=abc"])
    }
    @Test func plain() { #expect(Report.plain("\u{1B}[1;31mRed\u{1B}[0m\u{7} end\n") == "Red end") }
}

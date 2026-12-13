import Foundation
import Testing
@testable import larkspur_shell

@Suite struct AuthorizationTests {
    @Test func whatTheHelperSays() {
        typealias Line = PasswordChecker.Line
        #expect(Line("PAM_PROMPT_ECHO_OFF Password: ") == .question)
        #expect(Line("PAM_PROMPT_ECHO_ON Code: ") == .question)
        #expect(Line("SUCCESS") == .success)
        #expect(Line("FAILURE") == .failure)
        #expect(Line("SUCCESSFUL") == .other)
        #expect(Line("PAM_ERROR_MSG The account is locked.\\nAsk K\\303\\274che.") == .remark("The account is locked. Ask Küche."))
        #expect(Line.plain("a\\\\b\\\"c\\") == "a\\b\"c\\")
    }
    @Test func knownQuestions() {
        #expect(Authorization.question(for: "org.freedesktop.timedate1.set-timezone") == "A password is needed to change the time zone.")
        #expect(Authorization.question(for: "org.freedesktop.timedate1.set-ntp") == "A password is needed to change the clock.")
        #expect(Authorization.question(for: "com.example.other") == nil)
    }
    @Test func whoeverIsThereComesFirst() {
        let people = ["root", "kim", "anna"].map { Authorization.Person(login: $0, name: $0.capitalized) }
        #expect(Authorization.order(people, me: "kim").map(\.login) == ["kim", "anna", "root"])
        #expect(Authorization.order(people, me: "nobody").map(\.login) == ["anna", "kim", "root"])
    }
}

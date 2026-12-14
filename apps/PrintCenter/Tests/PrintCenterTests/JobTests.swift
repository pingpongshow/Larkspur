import Foundation
import Testing
@testable import PrintCenter
import LarkspurSystem

struct JobTests {
    @Test func states() {
        var job = Printers.Job(id: 1, printer: "a", title: "", isPrinting: false, isHeld: false)
        #expect(PrintWindow.title(job) == "Document" && PrintWindow.state(job) == "Waiting")
        job.isHeld = true
        #expect(PrintWindow.state(job) == "Held")
        job.end = .failed
        #expect(PrintWindow.state(job) == "Failed")
    }
}

import Testing
import LarkspurKit
@testable import LarkspurWeb

@Suite struct PictureTests {
    @Test func boxesForgetWhatIsGone() {
        final class Thing {}
        let box = Box<Thing>()
        do { let thing = Thing(); box.object = thing; #expect(box.object != nil) }
        #expect(box.object == nil)
    }
}

import Foundation
import Testing
@testable import LarkspurKit

@Suite struct ScrollTests {
    private func axis(at offset: Double = 0) -> ScrollAxis {
        var a = ScrollAxis()
        a.setSize(content: 2000, visible: 500)
        a.jump(to: offset)
        return a
    }
    private func run(_ a: inout ScrollAxis, _ seconds: Double, hz: Double = 60, _ each: (ScrollAxis) -> Void = { _ in }) {
        for _ in 0..<Int((seconds * hz).rounded()) { a.advance(by: 1 / hz); each(a) }
    }

    @Test func followsFingersExactly() {
        var a = axis(at: 100)
        a.grab()
        for _ in 0..<10 { a.follow(7) }
        #expect(a.offset == 170)
    }

    @Test func givesWayPastTheEndButNeverFar() {
        var a = axis()
        a.grab()
        a.follow(-100)
        #expect(a.offset < -20 && a.offset > -100)
        let before = a.offset
        a.follow(-100)
        #expect(a.offset < before && before - a.offset < -before) // Ever harder.
        a.follow(-1e6)
        #expect(a.offset > -500)
        // Back by the same way, without a dead zone.
        a.follow(1e6 + 100)
        #expect(abs(a.offset - before) < 0.01)
    }

    @Test func returnsFromPastTheEndWithoutOvershoot() {
        var a = axis()
        a.grab(); a.follow(-200); a.release(velocity: 0)
        var last = a.offset
        run(&a, 1.5) { #expect($0.offset >= last - 1e-9 && $0.offset <= 1e-9); last = $0.offset }
        #expect(a.offset == 0 && !a.isMoving)
    }

    @Test func glidesOnAndStops() {
        var a = axis()
        a.grab(); a.release(velocity: 1000)
        run(&a, 4)
        #expect(!a.isMoving)
        #expect(abs(a.offset - 1000 * ScrollAxis.glide) < 10)
    }

    @Test func slowReleaseStaysPut() {
        var a = axis(at: 300)
        a.grab(); a.release(velocity: 20)
        #expect(!a.isMoving && a.offset == 300)
    }

    @Test func motionDoesNotDependOnTheFrameRate() {
        for velocity in [1500.0, 9000, -2500] {
            var slow = axis(at: 600), fast = axis(at: 600)
            slow.grab(); slow.release(velocity: velocity)
            fast.grab(); fast.release(velocity: velocity)
            run(&slow, 0.5, hz: 30); run(&fast, 0.5, hz: 240)
            #expect(abs(slow.offset - fast.offset) < 0.5, "\(velocity)")
        }
    }

    @Test func bouncesAtTheEnd() {
        var a = axis(at: 1400)
        a.grab(); a.release(velocity: 3000)
        var furthest = 0.0
        run(&a, 3) { furthest = max(furthest, $0.offset) }
        #expect(furthest > 1510 && furthest < 1700)
        #expect(a.offset == 1500 && !a.isMoving)
    }

    @Test func canBeCaughtOnTheWay() {
        var a = axis()
        a.grab(); a.release(velocity: 2000)
        run(&a, 0.1)
        let at = a.offset
        a.grab()
        #expect(abs(a.offset - at) < 1e-9)
        a.follow(5)
        #expect(abs(a.offset - at - 5) < 1e-9)
        a.release(velocity: 2000); a.halt()
        run(&a, 0.2)
        #expect(abs(a.offset - at - 5) < 1e-9)
    }

    @Test func wheelStepsAddUp() {
        var a = axis()
        for _ in 0..<5 { a.glide(by: 48); run(&a, 0.03) }
        run(&a, 1)
        #expect(a.offset == 240)
        a.glide(by: 1e9)
        run(&a, 1)
        #expect(a.offset == 1500)
    }

    @Test func shrinkingContentStaysInView() {
        var a = axis(at: 1500)
        a.setSize(content: 800, visible: 500)
        #expect(a.offset == 300)
        a.setSize(content: 100, visible: 500)
        #expect(a.offset == 0 && !a.canScroll)
    }

    @Test func velocityIsThatOfTheLastMoments() {
        var t = VelocityTracker()
        for i in 0..<20 { t.add(Point(0, i < 10 ? 1 : 8), at: Double(i) * 0.008) }
        #expect(abs(t.velocity(at: 0.16).y - 1000) < 60)
        #expect(t.velocity(at: 0.4).y == 0) // Rested before leaving.
        #expect(VelocityTracker().velocity(at: 1) == Point(0, 0))
    }
}

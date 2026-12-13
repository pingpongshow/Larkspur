import Testing
@testable import LarkspurKit

private func run(_ spring: Spring, seconds: Double, hz: Double) -> Spring {
    var s = spring
    for _ in 0..<Int((seconds * hz).rounded()) { s.advance(by: 1 / hz) }
    return s
}

@Test(arguments: [0.5, 0.8, 1.0])
func pathDoesNotDependOnFrameRate(damping: Double) {
    var s = Spring(0, response: 0.5, damping: damping)
    s.target = 1
    let slow = run(s, seconds: 0.2, hz: 30), fast = run(s, seconds: 0.2, hz: 240)
    #expect(abs(slow.value - fast.value) < 1e-9)
    #expect(abs(slow.velocity - fast.velocity) < 1e-9)
}

@Test(arguments: [0.5, 0.8, 1.0])
func velocityMatchesMotion(damping: Double) {
    var s = Spring(0, response: 0.5, damping: damping)
    s.target = 1
    s = run(s, seconds: 0.1, hz: 60)
    var next = s
    next.advance(by: 1e-6)
    #expect(abs((next.value - s.value) / 1e-6 - s.velocity) < 1e-3)
}

@Test func retargetingKeepsPositionAndVelocity() {
    var s = Spring(0)
    s.target = 1
    s = run(s, seconds: 0.1, hz: 60)
    let before = s
    s.target = 0
    #expect(s.value == before.value && s.velocity == before.velocity && s.velocity > 0)
}

@Test(arguments: [0.5, 0.8, 1.0])
func settlesExactlyOnTarget(damping: Double) {
    var s = Spring(0, damping: damping)
    s.target = 1
    s = run(s, seconds: 5, hz: 60)
    #expect(s.isSettled && s.value == 1)
}

@Test func criticalDampingNeverOvershoots() {
    var s = Spring(0, damping: 1)
    s.target = 1
    for _ in 0..<600 { s.advance(by: 1.0 / 120); #expect(s.value <= 1) }
}

import Foundation

/// How content moves along one axis: with the fingers, on its own after they
/// let go, and back when pulled past its end. It knows nothing about views.
struct ScrollAxis {
    private enum Motion {
        case still
        /// Follows the fingers. Keeps how far they moved, which past the ends is
        /// more than the content does.
        case following(Double)
        case coasting(velocity: Double)
        case settling(Spring)
    }
    private var motion = Motion.still
    /// Where the content is. Past 0 or `limit` while pulled over the end.
    private(set) var offset = 0.0
    /// The furthest offset.
    private(set) var limit = 0.0
    /// How much of the content can be seen at once.
    private(set) var visible = 0.0

    /// Seconds in which the speed drops to about a third.
    static let glide = 0.42
    /// Slower than this, in points a second, looks like stuttering.
    static let slowest = 12.0
    static let stretch = 0.55

    var isMoving: Bool {
        switch motion {
        case .still, .following: false
        case .coasting, .settling: true
        }
    }
    var isFollowing: Bool { if case .following = motion { true } else { false } }
    var canScroll: Bool { limit > 0 }
    private var isOutside: Bool { offset < 0 || offset > limit }
    private func clamp(_ v: Double) -> Double { max(0, min(v, limit)) }

    mutating func setSize(content: Double, visible: Double) {
        self.visible = visible
        limit = max(0, content - visible)
        switch motion {
        case .still: offset = clamp(offset)
        case .settling(var spring):
            spring.target = clamp(spring.target)
            motion = .settling(spring)
        case .following, .coasting: break
        }
    }

    /// Past the end, content moves ever less for the same distance.
    private func eased(_ pulled: Double) -> Double {
        guard visible > 0 else { return clamp(pulled) }
        let edge = clamp(pulled), over = abs(pulled - edge)
        let moved = visible * Self.stretch * over / (visible + Self.stretch * over)
        return pulled < edge ? edge - moved : edge + moved
    }
    private func pulled(for offset: Double) -> Double {
        let edge = clamp(offset), moved = min(abs(offset - edge), visible * 0.95)
        guard visible > 0, moved > 0 else { return edge }
        let over = moved * visible / (Self.stretch * (visible - moved))
        return offset < edge ? edge - over : edge + over
    }

    /// Content above the visible part grew or shrank; stay on the same content.
    mutating func shift(by distance: Double) {
        guard distance != 0 else { return }
        offset += distance
        switch motion {
        case .still, .coasting: break
        case .following(let pulled): motion = .following(pulled + distance)
        case .settling(let spring):
            motion = .settling(Spring(offset, target: spring.target + distance, velocity: spring.velocity, response: 0.28))
        }
    }

    // MARK: Fingers

    /// Takes hold of the content, wherever it is on its way.
    mutating func grab() { motion = .following(pulled(for: offset)) }

    mutating func follow(_ distance: Double) {
        guard case .following(let pulled) = motion else { return }
        motion = .following(pulled + distance)
        offset = eased(pulled + distance)
    }

    /// `velocity` is in points a second.
    mutating func release(velocity: Double) {
        guard case .following = motion else { return }
        if isOutside {
            bounce(velocity: velocity)
        } else {
            motion = canScroll && abs(velocity) > Self.slowest * 4 ? .coasting(velocity: velocity) : .still
        }
    }

    /// Fingers came to rest on the trackpad, or something was clicked.
    mutating func halt() {
        if case .coasting = motion { motion = .still }
    }

    // MARK: Jumps

    mutating func jump(to target: Double) {
        motion = .still
        offset = clamp(target)
    }
    /// Moves smoothly. Calls during a movement add up.
    mutating func glide(to target: Double) {
        var velocity = 0.0
        if case .settling(let spring) = motion { velocity = spring.velocity }
        motion = .settling(Spring(offset, target: clamp(target), velocity: velocity, response: 0.28))
    }
    mutating func glide(by distance: Double) { glide(to: destination + distance) }
    /// Where it will come to rest.
    var destination: Double {
        switch motion {
        case .still, .following: clamp(offset)
        case .coasting(let velocity): clamp(offset + velocity * Self.glide)
        case .settling(let spring): spring.target
        }
    }

    // MARK: Time

    private mutating func bounce(velocity: Double) {
        motion = .settling(Spring(offset, target: clamp(offset), velocity: velocity, response: 0.45))
    }

    /// Exact for any frame rate.
    mutating func advance(by dt: Double) {
        switch motion {
        case .still, .following: break
        case .coasting(let velocity):
            let left = exp(-dt / Self.glide)
            let next = offset + velocity * Self.glide * (1 - left)
            let edge = clamp(next)
            if next != edge {
                // Reached the end on the way; carry the speed into the bounce.
                let part = min(1, abs(edge - offset) / abs(next - offset))
                let time = -Self.glide * log(1 - part * (1 - left))
                offset = edge
                let speed = velocity * exp(-time / Self.glide)
                bounce(velocity: max(-4000, min(4000, speed)))
                advance(by: dt - time)
            } else {
                offset = next
                motion = abs(velocity * left) < Self.slowest ? .still : .coasting(velocity: velocity * left)
            }
        case .settling(var spring):
            spring.advance(by: dt)
            offset = spring.value
            if abs(spring.value - spring.target) < 0.1, abs(spring.velocity) < Self.slowest {
                offset = spring.target
                motion = .still
            } else {
                motion = .settling(spring)
            }
        }
    }
}

/// Finds how fast fingers were moving as they left.
struct VelocityTracker {
    private var samples: [(time: Double, distance: Point)] = []
    private static let window = 0.08

    mutating func reset() { samples.removeAll() }
    mutating func add(_ distance: Point, at time: Double) {
        samples.append((time, distance))
        samples.removeAll { time - $0.time > Self.window }
    }
    /// Points a second. None if the fingers rested before they left.
    func velocity(at time: Double) -> Point {
        guard let first = samples.first, let last = samples.last, time - last.time < 0.05 else { return Point(0, 0) }
        // The first one covers the time before it, which is not known.
        let duration = last.time - first.time
        guard samples.count > 1, duration > 0.004 else { return Point(0, 0) }
        let sum = samples.dropFirst().reduce(Point(0, 0)) { Point($0.x + $1.distance.x, $0.y + $1.distance.y) }
        return Point(sum.x / duration, sum.y / duration)
    }
}

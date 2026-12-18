import Foundation

/// Fingers on a touch screen, made into what a Mac's trackpad and mouse do, so that
/// every view works by touch without knowing of it:
///
/// - A tap clicks, two taps double-click.
/// - A finger that moves scrolls what can scroll there; elsewhere, or on a view
///   that asks for it, it drags as the mouse does.
/// - A finger held still opens the menu of what is under it, as a right click does.
///   Moving it then drags: a file, or a selection of text.
/// - Two fingers scroll, pinch to zoom and turn, and a tap with two clicks with
///   the other button.
final class TouchTracker {
    private struct Finger {
        var start: Point
        var now: Point
    }
    private enum Phase {
        /// One finger down and not yet moved far.
        case waiting
        /// One finger scrolls what is under it.
        case scrolling
        /// One finger is the mouse, its button down.
        case dragging
        /// One finger was held: the menu was asked for. It drags once it moves.
        case held(pressed: Bool)
        /// Two fingers, not yet sure what they do.
        case twoWaiting
        case twoScrolling
        case pinching
        /// Done with until all fingers are up.
        case ignored
    }

    /// How far a finger may wander and still count as held still, in points.
    static let slop = 10.0
    /// Held this long, a finger asks for a menu.
    static let holdTime = 0.5

    private var fingers: [Int32: Finger] = [:]
    /// The order they came down in.
    private var order: [Int32] = []
    private var phase = Phase.waiting
    private(set) weak var host: SurfaceHost?
    private var serial: UInt32 = 0
    private var startTime = 0.0
    private var lastTime = 0.0
    private var holdTimer: EventLoop.Timer?
    /// The first finger stopped content that was gliding: its tap does nothing more.
    private var stoppedGliding = false
    private var lastTap: (time: Double, location: Point, count: Int)?
    private var pinchStart: (distance: Double, angle: Double, center: Point) = (1, 0, Point(0, 0))
    private var lastAngle = 0.0
    private var lastCenter = Point(0, 0)

    private let app: Application

    init(app: Application) { self.app = app }

    var isActive: Bool { !fingers.isEmpty }

    // MARK: From the window server

    func down(_ id: Int32, on host: SurfaceHost?, at p: Point, serial: UInt32, time: Double) {
        if fingers.isEmpty {
            guard let host else { return }
            self.host = host
            self.serial = serial
            (startTime, lastTime) = (time, time)
            fingers[id] = Finger(start: p, now: p)
            order = [id]
            stoppedGliding = host.stopGliding()
            phase = .waiting
            app.touchSerial(serial)
            // Keys, sliders and the like answer at once, as to the mouse.
            if host.takesTouchDrag(at: p) {
                startDrag(at: p)
            } else {
                holdTimer = app.loop.schedule(after: Self.holdTime) { [weak self] in self?.held() }
            }
            return
        }
        // Typing fast, the next finger comes down before the last is up: that one is let go of.
        if case .dragging = phase, host === self.host, let host, host.takesTouchDrag(at: p),
           let first = order.first, let finger = fingers[first] {
            app.touchPointer(.released, on: host, at: finger.now)
            fingers[id] = Finger(start: p, now: p)
            order.insert(id, at: 0)
            app.touchSerial(serial)
            app.touchPointer(.pressed(clicks: 1), on: host, at: p)
            return
        }
        guard host === self.host, fingers.count == 1 else {
            // A third finger, or one somewhere else: the gesture is over.
            if fingers[id] == nil, host === self.host { fingers[id] = Finger(start: p, now: p); order.append(id) }
            return
        }
        fingers[id] = Finger(start: p, now: p)
        order.append(id)
        switch phase {
        case .waiting, .scrolling:
            holdTimer?.cancel()
            if case .scrolling = phase { endScroll(time: time, glide: false) }
            phase = .twoWaiting
            startTime = time
            let (a, b) = pair()
            pinchStart = (max(1, distance(a, b)), angle(a, b), center(a, b))
            lastCenter = pinchStart.center
            lastAngle = pinchStart.angle
        default:
            break
        }
    }

    func motion(_ id: Int32, to p: Point, time: Double) {
        guard fingers[id] != nil, let host else { return }
        fingers[id]!.now = p
        let previous = lastTime
        lastTime = time
        switch phase {
        case .waiting:
            guard id == order.first else { return }
            let finger = fingers[id]!
            guard length(finger.now - finger.start) >= Self.slop else { return }
            holdTimer?.cancel()
            if host.takesTouchDrag(at: finger.start) {
                startDrag(at: finger.start)
            } else if host.touchScroll(.began, at: finger.start, delta: finger.start - finger.now, time: time) {
                phase = .scrolling
                return
            } else {
                startDrag(at: finger.start)
            }
            app.touchPointer(.moved, on: host, at: p)
        case .scrolling:
            guard id == order.first else { return }
            _ = previous
            scroll(by: lastPosition(id, p), at: p, time: time)
        case .dragging:
            if id == order.first { app.touchPointer(.moved, on: host, at: p) }
        case .held(let pressed):
            guard id == order.first, let finger = fingers[id] else { return }
            if !pressed {
                guard length(finger.now - finger.start) >= Self.slop else { return }
                // The menu gives way to a drag.
                app.closeMenus()
                startDrag(at: finger.start)
            }
            app.touchPointer(.moved, on: host, at: p)
        case .twoWaiting:
            let (a, b) = pair()
            let scale = distance(a, b) / pinchStart.distance
            let moved = length(center(a, b) - pinchStart.center)
            if abs(scale - 1) > 0.08 || abs(angle(a, b) - pinchStart.angle) > 12 {
                phase = .pinching
                lastAngle = angle(a, b)
                host.magnify(MagnifyEvent(phase: .began, location: center(a, b), scale: 1, rotation: 0))
            } else if moved >= Self.slop {
                if host.touchScroll(.began, at: pinchStart.center, delta: pinchStart.center - center(a, b), time: time) {
                    phase = .twoScrolling
                    lastCenter = center(a, b)
                } else {
                    phase = .ignored
                }
            }
        case .twoScrolling:
            let (a, b) = pair()
            let c = center(a, b)
            _ = host.touchScroll(.changed, at: c, delta: lastCenter - c, time: time)
            lastCenter = c
        case .pinching:
            let (a, b) = pair()
            let turn = angle(a, b) - lastAngle
            lastAngle = angle(a, b)
            host.magnify(MagnifyEvent(phase: .changed, location: center(a, b), scale: distance(a, b) / pinchStart.distance,
                                      rotation: (turn + 540).truncatingRemainder(dividingBy: 360) - 180))
        case .ignored:
            break
        }
    }

    func up(_ id: Int32, time: Double) {
        guard let finger = fingers.removeValue(forKey: id) else { return }
        let wasFirst = order.first == id
        order.removeAll { $0 == id }
        lastTime = time
        let isLast = fingers.isEmpty
        switch phase {
        case .waiting:
            holdTimer?.cancel()
            if !stoppedGliding, let host { tap(on: host, at: finger.start, time: time) }
        case .scrolling:
            endScroll(time: time, glide: true)
        case .dragging, .held(pressed: true):
            if wasFirst, let host { app.touchPointer(.released, on: host, at: finger.now) }
        case .held(pressed: false):
            break
        case .twoWaiting:
            // Two fingers tapped together.
            if isLast || fingers.count == 1, time - startTime < 0.35, let host, let other = fingers.values.first ?? Optional(finger) {
                app.touchPointer(.secondary, on: host, at: center(finger.now, other.now))
            }
            phase = .ignored
        case .twoScrolling:
            endScroll(time: time, glide: true)
            phase = .ignored
        case .pinching:
            host?.magnify(MagnifyEvent(phase: .ended, location: finger.now, scale: 1, rotation: 0))
            phase = .ignored
        case .ignored:
            break
        }
        if isLast { finish() }
    }

    /// The window server took the fingers back, as for a gesture of its own.
    func cancel() {
        holdTimer?.cancel()
        if let host {
            switch phase {
            case .scrolling, .twoScrolling: endScroll(time: lastTime, glide: false)
            case .dragging, .held(pressed: true):
                if let first = order.first, let finger = fingers[first] { app.touchPointer(.released, on: host, at: finger.now) }
            case .pinching: host.magnify(MagnifyEvent(phase: .cancelled, location: Point(0, 0), scale: 1, rotation: 0))
            default: break
            }
        }
        fingers.removeAll()
        order.removeAll()
        finish()
    }

    // MARK: What the fingers do

    private func held() {
        guard case .waiting = phase, fingers.count == 1, let host, let first = order.first, let finger = fingers[first] else { return }
        phase = .held(pressed: false)
        app.touchPointer(.secondary, on: host, at: finger.start)
        // Nothing has a menu there: the finger is the mouse, held down, as on a file or in text.
        if !app.hasMenuOpen {
            app.touchPointer(.pressed(clicks: 1), on: host, at: finger.start)
            phase = .held(pressed: true)
        }
    }

    private func startDrag(at p: Point) {
        guard let host else { return }
        if case .held(pressed: true) = phase { return }
        app.touchPointer(.pressed(clicks: 1), on: host, at: p)
        phase = .dragging
    }

    private func tap(on host: SurfaceHost, at p: Point, time: Double) {
        // Fingers are less exact than a mouse, and taps slower than clicks.
        var count = 1
        if let last = lastTap, time - last.time < 0.45, length(p - last.location) < 24 { count = last.count + 1 }
        lastTap = (time, p, count)
        app.touchPointer(.pressed(clicks: count), on: host, at: p)
        app.touchPointer(.released, on: host, at: p)
    }

    private var lastScrollAt: Point?
    private func lastPosition(_ id: Int32, _ p: Point) -> Point {
        defer { lastScrollAt = p }
        return lastScrollAt ?? fingers[id]?.start ?? p
    }

    private func scroll(by from: Point, at p: Point, time: Double) {
        _ = host?.touchScroll(.changed, at: p, delta: from - p, time: time)
    }

    private func endScroll(time: Double, glide: Bool) {
        // Content that the fingers held still before letting go stays where it is.
        let rested = !glide || time - lastTime > 0.08
        _ = host?.touchScroll(rested ? .rested : .ended, at: lastCenter, delta: Point(0, 0), time: time)
        if rested { _ = host?.touchScroll(.ended, at: lastCenter, delta: Point(0, 0), time: .infinity) }
        lastScrollAt = nil
    }

    private func finish() {
        holdTimer?.cancel()
        holdTimer = nil
        lastScrollAt = nil
        phase = .waiting
        if let host { app.touchEnded(on: host) }
        host = nil
    }

    // MARK: Geometry

    private func pair() -> (Point, Point) {
        let a = fingers[order[0]]!.now, b = fingers[order[1]]!.now
        return (a, b)
    }
    private func distance(_ a: Point, _ b: Point) -> Double { length(a - b) }
    private func center(_ a: Point, _ b: Point) -> Point { Point((a.x + b.x) / 2, (a.y + b.y) / 2) }
    private func angle(_ a: Point, _ b: Point) -> Double { atan2(b.y - a.y, b.x - a.x) * 180 / .pi }
    private func length(_ p: Point) -> Double { (p.x * p.x + p.y * p.y).squareRoot() }
}

private func - (a: Point, b: Point) -> Point { Point(a.x - b.x, a.y - b.y) }

extension SurfaceHost {
    /// Scrolls by touch, as fingers on a trackpad would. Returns whether a view took it.
    func touchScroll(_ phase: ScrollEvent.Phase, at p: Point, delta: Point, time: Double) -> Bool {
        scroll(ScrollEvent(phase: phase, location: p, delta: delta, modifiers: [], time: time))
        return phase != .began || isScrolling
    }

    /// Whether a view under a point wants a finger to drag as the mouse does.
    func takesTouchDrag(at p: Point) -> Bool {
        var view = root.hitTest(p)
        while let v = view {
            if v.takesTouchDrag(at: v.convertFromWindow(p)) { return true }
            view = v.superview
        }
        return false
    }
}

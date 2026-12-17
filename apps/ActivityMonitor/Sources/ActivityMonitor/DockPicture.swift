import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// View › Dock Icon: the icon in the Dock shows what is measured, live.
enum DockPicture {
    private static var watching: Observation?, isShown = false

    static func start() {
        watching = watching ?? Monitor.shared.observe { update() }
        update()
    }
    static func update() {
        let mode = MonitorSettings.now.dockIcon
        guard mode != .app else {
            if isShown { Application.shared.setDockIcon(nil); isShown = false }
            return
        }
        Application.shared.setDockIcon { draw(mode, $0) }
        isShown = true
    }

    private static let green = Color(hex: 0x4CD964), red = Color(hex: 0xFF453A), blue = Color(hex: 0x40A0FF), dim = Color(1, 1, 1, 0.12)

    /// In a square of 64 units, as an icon is.
    static func draw(_ mode: DockIcon, _ canvas: Canvas) {
        let plate = Rect(5, 5, 54, 54)
        canvas.shadow(plate.offsetBy(0, 1), radius: 12, blur: 3, Color(0, 0, 0, 0.35))
        canvas.fill(plate, radius: 12, from: Color(hex: 0x2C2C2E), to: Color(hex: 0x111113))
        canvas.stroke(plate.insetBy(0.4), radius: 12, width: 0.8, Color(1, 1, 1, 0.16))
        let inside = plate.insetBy(6)
        let monitor = Monitor.shared, load = monitor.load, past = monitor.history
        canvas.clipped(to: inside, radius: 3) {
            switch mode {
            case .app: break
            case .cpu: bars(load.processors, in: inside, canvas)
            case .cpuHistory:
                history([(past.map(\.system), red), (past.map(\.user), green)], top: 1, in: inside, canvas)
            case .memory: memory(load.memory, in: inside, canvas)
            case .network: mirrored(past.map(\.received.rate), past.map(\.sent.rate), in: inside, canvas)
            case .disk: mirrored(past.map(\.read.rate), past.map(\.written.rate), in: inside, canvas)
            }
        }
    }

    /// Each processor as a column of lights.
    private static func bars(_ values: [Double], in r: Rect, _ canvas: Canvas) {
        let count = max(1, values.count), shown = min(count, 16), gap = shown > 8 ? 1.0 : 2.0
        let width = (r.width - gap * Double(shown - 1)) / Double(shown), parts = 10, height = (r.height - Double(parts - 1)) / Double(parts)
        for i in 0..<shown {
            // With many processors, neighbours share a column.
            let group = values.indices.filter { $0 * shown / count == i }, value = group.isEmpty ? 0 : group.reduce(0) { $0 + values[$1] } / Double(group.count)
            let lit = Int((value * Double(parts)).rounded(.up))
            for part in 0..<parts {
                let cell = Rect(r.x + Double(i) * (width + gap), r.y + r.height - Double(part + 1) * height - Double(part), width, height)
                canvas.fill(cell, radius: 0.6, part < lit && value > 0.005 ? (part >= parts - 2 ? red : green) : dim)
            }
        }
    }
    /// Lines that lie on each other, the newest at the right.
    private static func history(_ bands: [(values: [Double], color: Color)], top: Double, in r: Rect, _ canvas: Canvas) {
        let step = 1.0, count = Int(r.width / step)
        var base = [Double](repeating: 0, count: count)
        for band in bands {
            let values = band.values.suffix(count), first = count - values.count
            for (i, value) in values.enumerated() {
                let at = first + i, low = base[at], high = min(1, low + max(0, value) / top)
                let x = r.x + Double(at) * step
                canvas.fill(Rect(x, r.y + r.height * (1 - high), step + 0.2, r.height * (high - low)), band.color)
                base[at] = high
            }
        }
    }
    /// What comes in grows up from the middle, what goes out down.
    private static func mirrored(_ incoming: [Double], _ outgoing: [Double], in r: Rect, _ canvas: Canvas) {
        let count = Int(r.width), most = max(1024, (incoming.suffix(count) + outgoing.suffix(count)).max() ?? 0) * 1.1, middle = r.y + r.height / 2
        canvas.fill(Rect(r.x, middle - 0.25, r.width, 0.5), dim)
        for (values, color, up) in [(incoming, blue, true), (outgoing, red, false)] {
            let shown = values.suffix(count), first = count - shown.count
            for (i, value) in shown.enumerated() {
                let h = min(1, value / most) * (r.height / 2 - 1)
                canvas.fill(Rect(r.x + Double(first + i), up ? middle - h : middle, 1.2, h), color)
            }
        }
    }
    /// How full memory is, as a ring in the colour of its pressure.
    private static func memory(_ m: ComputerLoad.Memory, in r: Rect, _ canvas: Canvas) {
        let used = m.total == 0 ? 0 : Double(m.used) / Double(m.total), center = Point(r.x + r.width / 2, r.y + r.height / 2), radius = r.width / 2 - 4
        canvas.stroke(ring(center, radius, 0, 1), width: 6, dim)
        if used > 0.005 { canvas.stroke(ring(center, radius, 0, min(0.999, used)), width: 6, Summary.color(of: m)) }
        let text = TextLayout("\(Int((used * 100).rounded()))%", font: Font(size: 11, weight: 700), color: Color(1, 1, 1))
        canvas.draw(text, at: Point(center.x - text.width / 2, center.y - text.height / 2))
    }
    private static func ring(_ c: Point, _ r: Double, _ from: Double, _ to: Double) -> Shape {
        func at(_ part: Double) -> Point { let a = (part - 0.25) * 2 * .pi; return Point(c.x + r * cos(a), c.y + r * sin(a)) }
        let a = at(from), b = at(to), large = to - from > 0.5 ? 1 : 0
        return Shape("M\(a.x) \(a.y) A\(r) \(r) 0 \(large) 1 \(b.x) \(b.y)")
    }
}

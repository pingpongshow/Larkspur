import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

enum Colors {
    static var user: Color { Color(hex: Theme.appearance == .dark ? 0x3E9BFF : 0x2F7FE8) }
    static var system: Color { Color(hex: Theme.appearance == .dark ? 0xFF6961 : 0xE5483F) }
    static var good: Color { Color(hex: Theme.appearance == .dark ? 0x4CD07D : 0x35B265) }
    static var tight: Color { Color(hex: Theme.appearance == .dark ? 0xF7C948 : 0xE0A613) }
}

/// What was measured lately, the newest at the end.
final class Graph: View {
    struct Band { var values: [Double], color: Color }
    /// Lie on top of each other, or each starts at the bottom.
    var bands: [Band] = [], isStacked = false
    /// The value at the top. Nil for one that fits what is shown.
    var top: Double? = 1
    private let label: String, describe: () -> String
    init(_ label: String, describe: @escaping () -> String) { (self.label, self.describe) = (label, describe); super.init() }

    func show(_ bands: [Band]) { self.bands = bands; setNeedsDisplay() }

    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, radius: 5, theme.fieldBackground)
        let r = bounds.insetBy(1), step = 3.0, count = Int(r.width / step) + 1
        let most = top ?? max(1, bands.flatMap { $0.values.suffix(count) }.max() ?? 1) * 1.15
        canvas.clipped(to: r, radius: 4) {
            for part in 1..<4 { canvas.fill(Rect(r.x, (r.y + r.height * Double(part) / 4).rounded(), r.width, 0.5), theme.text.opacity(0.08)) }
            var base = [Double](repeating: 0, count: count)
            for band in bands {
                let values = band.values.suffix(count).map { max(0, min(1, $0 / most)) }, first = count - values.count
                func x(_ i: Int) -> Double { Theme.isRightToLeft ? r.x + Double(count - 1 - i) * step : r.x + r.width - Double(count - 1 - i) * step }
                func y(_ value: Double) -> Double { r.y + r.height - min(1, value) * (r.height - 1) }
                for i in values.indices {
                    let at = first + i, low = base[at], high = low + values[i]
                    canvas.fill(Rect(x(at) - (Theme.isRightToLeft ? 0 : step), y(high), step + 0.25, y(low) - y(high) + (low == 0 ? 2 : 0)), band.color.opacity(isStacked ? 0.35 : 0.2))
                    if i > 0 { canvas.line(from: Point(x(at - 1), y(previous(values, i, isStacked ? base : nil, at))), to: Point(x(at), y(high)), width: 1.4, band.color) }
                }
                if isStacked { for i in values.indices { base[first + i] += values[i] } }
            }
        }
        canvas.stroke(bounds.insetBy(0.25), radius: 5, width: 0.5, theme.fieldBorder)
    }
    private func previous(_ values: [Double], _ i: Int, _ base: [Double]?, _ at: Int) -> Double { values[i - 1] + (base?[at - 1] ?? 0) }
    override var accessibility: Accessibility? {
        var out = Accessibility(.image, label: label)
        out.description = describe()
        return out
    }
}

/// How busy one processor is, as a column that fills.
final class ProcessorBar: View {
    var value = 0.0 { didSet { if value != oldValue { setNeedsDisplay() } } }
    private let number: Int
    init(_ number: Int) { self.number = number; super.init() }
    override func draw(_ canvas: Canvas) {
        let parts = max(4, Int(bounds.height / 6)), lit = Int((value * Double(parts)).rounded(.up)), gap = 1.5
        let height = (bounds.height - gap * Double(parts - 1)) / Double(parts)
        for i in 0..<parts {
            let r = Rect(0, bounds.height - Double(i + 1) * height - Double(i) * gap, bounds.width, height)
            canvas.fill(r, radius: 1, i < lit && value > 0.005 ? (Double(i) / Double(parts) > 0.8 ? Colors.system : Colors.good) : theme.text.opacity(0.09))
        }
    }
    override var accessibility: Accessibility? { Accessibility(.label, value: tr("Processor \(number): \(Int((value * 100).rounded())) percent")) }
}

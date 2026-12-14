import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// The colours of the sky, from its top to the horizon. White letters can be
/// read on all of them.
struct SkyColors: Equatable {
    var top, bottom: Color
    init(_ forecast: Forecast?, at now: Date = Date()) {
        guard let f = forecast else { (top, bottom) = (Color(hex: 0x3F5C86), Color(hex: 0x6C86AC)); return }
        let today = f.days.first, edge = 40 * 60.0
        let isEdge = [today?.sunrise, today?.sunset].contains { $0.map { abs($0.timeIntervalSince(now)) < edge } ?? false }
        let colors: (UInt32, UInt32) = switch f.sky {
        case .clear, .mostlyClear, .partlyCloudy:
            isEdge ? (0x35407F, 0xC2745F) : f.isDay ? (0x2868BC, 0x5B9BDB) : (0x0A1130, 0x2C3870)
        case .cloudy, .unknown, .fog: f.isDay ? (0x51667C, 0x7C8EA0) : (0x171D2C, 0x38424F)
        case .drizzle, .rain, .showers, .sleet: f.isDay ? (0x3C5168, 0x64798D) : (0x121A29, 0x303C4C)
        case .heavyRain, .thunder: f.isDay ? (0x2E3B4E, 0x56657A) : (0x0E1320, 0x2A3142)
        case .snow: f.isDay ? (0x5D7690, 0x8B9FB3) : (0x1B2436, 0x46536A)
        }
        (top, bottom) = (Color(hex: colors.0), Color(hex: colors.1))
    }
}

/// The sky over a place, behind everything that is told about it.
final class SkyView: View {
    var forecast: Forecast? { didSet { if forecast != oldValue { setNeedsDisplay() } } }
    /// Soft heaps, as parts of the width of a cloud: x, y, width, height.
    private static let heaps = [(0.0, 0.26, 0.5, 0.2), (0.2, 0.1, 0.42, 0.3), (0.46, 0.18, 0.4, 0.26), (0.3, 0.28, 0.7, 0.18)]
    /// The same places every time, between 0 and 1.
    private static let spots: [(x: Double, y: Double, size: Double)] = {
        var seed: UInt64 = 88172645463325252
        func next() -> Double { seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17; return Double(seed % 100000) / 100000 }
        return (0..<160).map { _ in (next(), next(), next()) }
    }()
    override func draw(_ canvas: Canvas) {
        let colors = SkyColors(forecast), w = bounds.width, h = bounds.height
        canvas.fill(bounds, from: colors.top, to: colors.bottom)
        guard let f = forecast else { return }
        let light = Color(1, 1, 1)
        func clouds(_ opacity: Double, _ all: [(Double, Double, Double)]) {
            for (x, y, size) in all {
                for heap in Self.heaps {
                    let r = Rect(x * w - size / 2 + heap.0 * size, y + heap.1 * size, heap.2 * size, heap.3 * size)
                    canvas.shadow(r, radius: r.height / 2, blur: size * 0.11, light.opacity(opacity))
                }
            }
        }
        switch f.sky {
        case .clear, .mostlyClear, .partlyCloudy:
            if f.isDay {
                // The sun itself is a `SunView`.
            } else {
                for s in Self.spots where s.y < 0.75 {
                    let r = 0.5 + s.size
                    canvas.fill(Rect(s.x * w, s.y * h, r, r), radius: r / 2, light.opacity(0.25 + 0.6 * s.size * (1 - s.y)))
                }
            }
            if f.sky == .partlyCloudy { clouds(f.isDay ? 0.20 : 0.07, [(0.16, -40, 300), (0.82, 20, 260), (0.52, -110, 360)]) }
        case .cloudy, .unknown: clouds(f.isDay ? 0.10 : 0.05, [(0.08, -80, 420), (0.45, -150, 520), (0.86, -90, 460), (0.66, 10, 300)])
        case .fog: for i in 0..<7 { canvas.fill(Rect(0, h * Double(i) / 7, w, h / 14), from: light.opacity(0), to: light.opacity(0.06)) }
        default:
            clouds(f.isDay ? 0.08 : 0.04, [(0.08, -120, 420), (0.48, -190, 520), (0.88, -130, 460)])
            if f.sky == .snow || f.sky == .sleet {
                for s in Self.spots { let r = 1.5 + 2.5 * s.size; canvas.fill(Rect(s.x * w, s.y * h, r, r), radius: r / 2, light.opacity(0.25 + 0.3 * s.size)) }
            }
            if f.sky != .snow {
                let count = f.sky == .drizzle ? 50 : f.sky == .heavyRain || f.sky == .thunder ? 160 : 100
                for s in Self.spots.prefix(count) {
                    let length = 12 + 16 * s.size, a = Point(s.x * w, s.y * h)
                    canvas.line(from: a, to: Point(a.x - length * 0.22, a.y + length), width: 1, light.opacity(0.08 + 0.14 * s.size))
                }
            }
        }
    }
}

/// The sun goes up with what is scrolled, so that nothing has to be read on it.
final class SunView: View {
    static let side = 330.0
    override func draw(_ canvas: Canvas) {
        let sun = Rect(80, 80, 170, 170)
        canvas.shadow(sun, radius: 85, blur: 70, Color(hex: 0xFFE9A8, 0.55))
        canvas.shadow(sun.insetBy(30), radius: 55, blur: 26, Color(hex: 0xFFF3CC, 0.8))
        canvas.fill(sun.insetBy(44), radius: 41, Color(hex: 0xFFFBEA))
    }
}

/// Letters and cards on the sky.
enum Ink {
    static let text = Color(1, 1, 1), second = Color(1, 1, 1, 0.76), faint = Color(1, 1, 1, 0.2), card = Color(0, 0, 0, 0.2), blue = Color(hex: 0x9BD9FF)
    static func format(_ template: String, _ zone: TimeZone) -> DateFormatter { let out = RegionSettings.format(template); out.timeZone = zone; return out }
}

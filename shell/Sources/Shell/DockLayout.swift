import Foundation
import LarkspurSystem

/// Where everything on the Dock lies, as distances along the edge of the screen
/// and away from it.
///
/// The zoom is a smooth wave around the pointer. What is at the pointer stays
/// there while its neighbours move aside, so an icon never slips away from
/// under the mouse, and a click always meets the icon that one sees.
struct DockLayout {
    /// What depends on the size of the icons only.
    struct Metrics: Equatable {
        var size: Double
        /// Between the Dock and the edge of the screen.
        var margin: Double { size < 32 ? 4 : 6 }
        /// Between the icons and the Dock's own border; the dots lie in it.
        var padding: Double { max(4, (size * 0.15).rounded()) }
        var thickness: Double { size + 2 * padding }
        var radius: Double { min(thickness * 0.34, 30) }
        var dot: Double { max(3, min(5, (size * 0.08).rounded())) }
        /// How far from the edge the icons stand.
        var base: Double { margin + padding }
        /// What windows leave free.
        var reserved: Double { DockSettings.reserved(for: size) }
    }

    /// An icon and the space around it, in icons.
    static let cell = 1.06, divider = 0.36
    /// How far the wave reaches to each side, in icons.
    static let reach = 2.7

    let metrics: Metrics
    /// Where each item begins, and at last where the last one ends.
    let rest: [Double], places: [Double]

    /// - Parameters:
    ///   - weights: how wide each item is, in icons.
    ///   - zoom: the size of the icon in the middle of the wave.
    ///   - pointer: where the wave is.
    init(weights: [Double], size: Double, zoom: Double, pointer: Double?, length: Double) {
        metrics = Metrics(size: size)
        let total = weights.reduce(0, +) * size
        var at = (length - total) / 2
        var edges = [at]
        for weight in weights { at += weight * size; edges.append(at) }
        rest = edges
        guard let pointer, zoom > size else { places = edges; return }
        let reach = Self.reach * size, strength = Self.strength(size: size, zoom: zoom)
        let p = max(edges[0], min(edges.last!, pointer))
        places = edges.map { $0 + Self.push($0 - p, reach, strength) }
    }

    /// How much something at a distance from the pointer moves aside: the
    /// integral of a raised cosine, which is how much everything between grows.
    private static func push(_ d: Double, _ reach: Double, _ strength: Double) -> Double {
        if d >= reach { return strength * reach / 2 }
        if d <= -reach { return -strength * reach / 2 }
        return strength * (d / 2 + reach / (2 * .pi) * sin(.pi * d / reach))
    }
    /// So that an icon right at the pointer gets the wanted size.
    private static func strength(size: Double, zoom: Double) -> Double {
        let (reach, half) = (Self.reach, cell / 2)
        return (zoom / size - 1) / (push(half, reach, 1) / half)
    }

    /// The most that the wave adds to the length.
    static func growth(size: Double, zoom: Double) -> Double { zoom > size ? strength(size: size, zoom: zoom) * reach * size : 0 }

    /// The largest sizes up to the wanted ones with which all items fit.
    static func fit(weight: Double, size: Double, zoom: Double, length: Double) -> (size: Double, zoom: Double) {
        func fits(_ size: Double, _ zoom: Double) -> Bool {
            let m = Metrics(size: size)
            return weight * size + growth(size: size, zoom: zoom) + 2 * (m.padding + 8) <= length
        }
        let zoom = max(size, zoom)
        if fits(size, zoom) { return (size, zoom) }
        var (low, high) = (4.0, size)
        for _ in 0..<24 { let middle = (low + high) / 2; if fits(middle, zoom) { low = middle } else { high = middle } }
        // Whole points keep the icons sharp.
        let best = max(4, low.rounded(.down))
        if fits(best, zoom) { return (best, zoom) }
        var small = best, large = zoom
        for _ in 0..<24 { let middle = (small + large) / 2; if fits(best, middle) { small = middle } else { large = middle } }
        return (best, small)
    }

    /// The item at a distance along the edge.
    func index(at p: Double) -> Int? {
        guard let first = places.first, let last = places.last, p >= first, p < last else { return nil }
        return places.dropFirst().firstIndex { p < $0 }.map { $0 - 1 }
    }
    /// How much larger than at rest an item is.
    func scale(_ i: Int) -> Double {
        let w = rest[i + 1] - rest[i]
        return w > 0.001 ? (places[i + 1] - places[i]) / w : 1
    }
    /// From the first to the last pixel of the bar.
    var bar: (from: Double, to: Double) { (places[0] - metrics.padding, places.last! + metrics.padding) }
}

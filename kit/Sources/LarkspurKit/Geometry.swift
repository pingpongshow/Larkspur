public struct Point: Equatable, Sendable {
    public var x, y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
}

public struct Size: Equatable, Sendable {
    public var width, height: Double
    public init(_ width: Double, _ height: Double) { self.width = width; self.height = height }
}

public struct Rect: Equatable, Sendable {
    public var x, y, width, height: Double
    public init(_ x: Double, _ y: Double, _ width: Double, _ height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }
    public init(size: Size) { self.init(0, 0, size.width, size.height) }

    public var size: Size { Size(width, height) }
    public var isEmpty: Bool { width <= 0 || height <= 0 }

    public func contains(_ p: Point) -> Bool {
        p.x >= x && p.x < x + width && p.y >= y && p.y < y + height
    }
    public func intersects(_ r: Rect) -> Bool {
        !isEmpty && !r.isEmpty && x < r.x + r.width && r.x < x + width && y < r.y + r.height && r.y < y + height
    }
    /// The smallest rectangle covering both; an empty one adds nothing.
    public func union(_ r: Rect) -> Rect {
        if isEmpty { return r }
        if r.isEmpty { return self }
        let (left, top) = (min(x, r.x), min(y, r.y))
        return Rect(left, top, max(x + width, r.x + r.width) - left, max(y + height, r.y + r.height) - top)
    }
    /// What both cover; empty if nothing.
    public func intersection(_ r: Rect) -> Rect {
        let (left, top) = (max(x, r.x), max(y, r.y))
        return Rect(left, top, max(0, min(x + width, r.x + r.width) - left), max(0, min(y + height, r.y + r.height) - top))
    }
    public func insetBy(_ d: Double) -> Rect { insetBy(d, d) }
    public func insetBy(_ dx: Double, _ dy: Double) -> Rect {
        Rect(x + dx, y + dy, max(0, width - 2 * dx), max(0, height - 2 * dy))
    }
    public func offsetBy(_ dx: Double, _ dy: Double) -> Rect { Rect(x + dx, y + dy, width, height) }
}

public struct Color: Equatable, Sendable {
    public var r, g, b, a: Double
    public init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }
    public init(hex: UInt32, _ a: Double = 1) {
        self.init(Double(hex >> 16 & 255) / 255, Double(hex >> 8 & 255) / 255, Double(hex & 255) / 255, a)
    }
    /// Such as `ff5b52`.
    var hex: String { String(format: "%02x%02x%02x", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded())) }
    public func mixed(with other: Color, _ t: Double) -> Color {
        Color(r + (other.r - r) * t, g + (other.g - g) * t, b + (other.b - b) * t, a + (other.a - a) * t)
    }
    public func opacity(_ factor: Double) -> Color { Color(r, g, b, a * factor) }
}

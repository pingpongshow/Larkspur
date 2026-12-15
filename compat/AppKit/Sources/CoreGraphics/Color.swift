import Foundation

public final class CGColorSpace: Hashable, @unchecked Sendable {
    public let name: CFString?
    public let numberOfComponents: Int
    init(_ name: String, _ components: Int) { (self.name, self.numberOfComponents) = (name, components) }
    public init?(name: CFString) {
        self.name = name
        numberOfComponents = name == CGColorSpace.genericGrayGamma2_2 || name == CGColorSpace.linearGray ? 1 : 3
    }
    public static func == (a: CGColorSpace, b: CGColorSpace) -> Bool { a.name == b.name }
    public func hash(into h: inout Hasher) { h.combine(name) }
    public static let sRGB: CFString = "kCGColorSpaceSRGB"
    public static let genericRGBLinear: CFString = "kCGColorSpaceGenericRGBLinear"
    public static let displayP3: CFString = "kCGColorSpaceDisplayP3"
    public static let genericGrayGamma2_2: CFString = "kCGColorSpaceGenericGrayGamma2_2"
    public static let linearGray: CFString = "kCGColorSpaceLinearGray"
    public static let extendedSRGB: CFString = "kCGColorSpaceExtendedSRGB"
}
public typealias CFString = String

public func CGColorSpaceCreateDeviceRGB() -> CGColorSpace { CGColorSpace(CGColorSpace.sRGB, 3) }
public func CGColorSpaceCreateDeviceGray() -> CGColorSpace { CGColorSpace(CGColorSpace.genericGrayGamma2_2, 1) }

/// A color in sRGB, which is all that Larkspur draws in.
public final class CGColor: Hashable, CustomStringConvertible, @unchecked Sendable {
    public let red, green, blue, alpha: CGFloat
    public init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        (self.red, self.green, self.blue, self.alpha) = (red, green, blue, alpha)
    }
    public convenience init(srgbRed red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        self.init(red: red, green: green, blue: blue, alpha: alpha)
    }
    public convenience init(gray: CGFloat, alpha: CGFloat) { self.init(red: gray, green: gray, blue: gray, alpha: alpha) }
    public convenience init?(colorSpace: CGColorSpace, components: UnsafePointer<CGFloat>) {
        if colorSpace.numberOfComponents == 1 {
            self.init(gray: components[0], alpha: components[1])
        } else {
            self.init(red: components[0], green: components[1], blue: components[2], alpha: components[3])
        }
    }
    public static let black = CGColor(gray: 0, alpha: 1)
    public static let white = CGColor(gray: 1, alpha: 1)
    public static let clear = CGColor(gray: 0, alpha: 0)

    public var components: [CGFloat]? { [red, green, blue, alpha] }
    public var numberOfComponents: Int { 4 }
    public var colorSpace: CGColorSpace? { CGColorSpaceCreateDeviceRGB() }
    public func copy(alpha: CGFloat) -> CGColor? { CGColor(red: red, green: green, blue: blue, alpha: alpha) }
    public func converted(to space: CGColorSpace, intent: CGColorRenderingIntent, options: Any?) -> CGColor? { self }
    public static func == (a: CGColor, b: CGColor) -> Bool {
        a.red == b.red && a.green == b.green && a.blue == b.blue && a.alpha == b.alpha
    }
    public func hash(into h: inout Hasher) { h.combine(red); h.combine(green); h.combine(blue); h.combine(alpha) }
    public var description: String { "CGColor(\(red), \(green), \(blue), \(alpha))" }
}
public enum CGColorRenderingIntent: Int32, Sendable { case defaultIntent, absoluteColorimetric, relativeColorimetric, perceptual, saturation }

public func CGColorCreateGenericRGB(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat) -> CGColor { CGColor(red: r, green: g, blue: b, alpha: a) }
public func CGColorCreateGenericGray(_ g: CGFloat, _ a: CGFloat) -> CGColor { CGColor(gray: g, alpha: a) }

/// A gradient of colors at locations from 0 to 1.
public final class CGGradient: @unchecked Sendable {
    public let colors: [CGColor], locations: [CGFloat]
    public init?(colorsSpace: CGColorSpace?, colors: [CGColor], locations: UnsafePointer<CGFloat>?) {
        guard !colors.isEmpty else { return nil }
        self.colors = colors
        self.locations = locations.map { l in (0..<colors.count).map { l[$0] } }
            ?? (0..<colors.count).map { colors.count == 1 ? 0 : CGFloat($0) / CGFloat(colors.count - 1) }
    }
    public convenience init?(colorsSpace: CGColorSpace?, colors: [CGColor], locations: [CGFloat]?) {
        if let locations { self.init(colorsSpace: colorsSpace, colors: colors, locations: locations.withUnsafeBufferPointer { $0.baseAddress }) }
        else { self.init(colorsSpace: colorsSpace, colors: colors, locations: nil as UnsafePointer<CGFloat>?) }
    }
    /// The color at `t`, from 0 to 1.
    public func color(at t: CGFloat) -> CGColor {
        guard let after = locations.firstIndex(where: { $0 >= t }) else { return colors.last! }
        guard after > 0 else { return colors[0] }
        let (a, b) = (colors[after - 1], colors[after])
        let span = locations[after] - locations[after - 1]
        let f = span > 0 ? (t - locations[after - 1]) / span : 1
        return CGColor(red: a.red + (b.red - a.red) * f, green: a.green + (b.green - a.green) * f,
                       blue: a.blue + (b.blue - a.blue) * f, alpha: a.alpha + (b.alpha - a.alpha) * f)
    }
}
public struct CGGradientDrawingOptions: OptionSet, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let drawsBeforeStartLocation = CGGradientDrawingOptions(rawValue: 1)
    public static let drawsAfterEndLocation = CGGradientDrawingOptions(rawValue: 2)
}

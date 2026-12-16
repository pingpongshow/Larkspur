import Foundation
@_exported import Foundation
@_exported import ObjectiveC
@_exported import CoreGraphics
@_exported import QuartzCore
@_exported import UniformTypeIdentifiers
@_spi(Shell) @_spi(Compat) import LarkspurKit

// Conversions between AppKit's types and LarkspurKit's.

extension CGRect {
    var kit: Rect { Rect(Double(origin.x), Double(origin.y), Double(size.width), Double(size.height)) }
    init(_ r: Rect) { self.init(x: r.x, y: r.y, width: r.width, height: r.height) }
}
extension CGPoint {
    var kit: Point { Point(Double(x), Double(y)) }
    init(_ p: Point) { self.init(x: p.x, y: p.y) }
}
extension CGSize {
    var kit: Size { Size(Double(width), Double(height)) }
    init(_ s: Size) { self.init(width: s.width, height: s.height) }
}

public struct NSUserInterfaceItemIdentifier: RawRepresentable, Hashable, Sendable, ExpressibleByStringLiteral {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { rawValue = value }
}

public protocol NSUserInterfaceItemIdentification: AnyObject {
    var identifier: NSUserInterfaceItemIdentifier? { get set }
}

/// Something a menu item or toolbar item does, which a responder may turn off.
public protocol NSValidatedUserInterfaceItem: AnyObject {
    var action: Selector? { get }
    var tag: Int { get }
}
public protocol NSUserInterfaceValidations: AnyObject {
    func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool
}

public struct NSDirectionalEdgeInsets: Equatable, Sendable {
    public var top, leading, bottom, trailing: CGFloat
    public init(top: CGFloat, leading: CGFloat, bottom: CGFloat, trailing: CGFloat) { (self.top, self.leading, self.bottom, self.trailing) = (top, leading, bottom, trailing) }
    public init() { self.init(top: 0, leading: 0, bottom: 0, trailing: 0) }
}
public let NSEdgeInsetsZero = NSEdgeInsets()
public func NSEdgeInsetsMake(_ top: CGFloat, _ left: CGFloat, _ bottom: CGFloat, _ right: CGFloat) -> NSEdgeInsets { NSEdgeInsets(top: top, left: left, bottom: bottom, right: right) }

public enum NSUserInterfaceLayoutDirection: Int, Sendable { case leftToRight, rightToLeft }
public enum NSUserInterfaceLayoutOrientation: Int, Sendable { case horizontal, vertical }
public enum NSControlSize: UInt, Sendable { case regular, small, mini, large }
public enum NSFocusRingType: UInt, Sendable { case `default`, none, exterior }

/// Light or dark, following Larkspur's setting.
open class NSAppearance: NSObject, @unchecked Sendable {
    public struct Name: RawRepresentable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public init(_ rawValue: String) { self.rawValue = rawValue }
        public static let aqua = Name("NSAppearanceNameAqua"), darkAqua = Name("NSAppearanceNameDarkAqua")
        public static let vibrantLight = Name("NSAppearanceNameVibrantLight"), vibrantDark = Name("NSAppearanceNameVibrantDark")
        public static let accessibilityHighContrastAqua = Name("NSAppearanceNameAccessibilityAqua")
        public static let accessibilityHighContrastDarkAqua = Name("NSAppearanceNameAccessibilityDarkAqua")
    }
    public let name: Name
    public init?(named name: Name) { self.name = name }
    init(_ name: Name) { self.name = name }
    nonisolated(unsafe) static var forced: NSAppearance?
    public static var currentDrawing: NSAppearance { NSAppearance.drawing ?? forced ?? system }
    nonisolated(unsafe) static var drawing: NSAppearance?
    public class var current: NSAppearance! { get { currentDrawing } set { drawing = newValue } }
    static var system: NSAppearance { NSAppearance(Theme.appearance == .dark ? .darkAqua : .aqua) }
    var isDark: Bool { name == .darkAqua || name == .vibrantDark || name == .accessibilityHighContrastDarkAqua }
    public func bestMatch(from names: [Name]) -> Name? {
        let wanted: [Name] = isDark ? [name, .darkAqua, .vibrantDark] : [name, .aqua, .vibrantLight]
        return wanted.first { names.contains($0) } ?? names.first
    }
    public func performAsCurrentDrawingAppearance(_ block: () -> Void) {
        let old = NSAppearance.drawing
        NSAppearance.drawing = self
        block()
        NSAppearance.drawing = old
    }
}
public protocol NSAppearanceCustomization: AnyObject {
    var appearance: NSAppearance? { get set }
    var effectiveAppearance: NSAppearance { get }
}

/// Beeps, as AppKit does for a key that does nothing.
public func NSBeep() { Sound.alert() }

public func NSLocalizedString(_ key: String, tableName: String? = nil, bundle: Bundle = .app, value: String = "", comment: String) -> String {
    bundle.localizedString(forKey: key, value: value.isEmpty ? key : value, table: tableName)
}

public typealias NSInteger = Int
public typealias NSUInteger = UInt
public typealias NSTimeInterval = TimeInterval

extension Notification.Name {
    public static let NSManagedObjectContextObjectsDidChange = Notification.Name("NSManagedObjectContextObjectsDidChange")
}

/// What AppKit runs once before anything else: the main queue and Foundation's timers
/// join LarkspurKit's loop, and bitmaps can be drawn.
enum Startup {
    // A static constant is made once, and other threads wait until it is there.
    private static let started: Void = {
        Drawing.registerBitmaps()
        TestDump.install()
        NSResponder.registerStandardCommands()
        Actions.register()
    }()
    static func once() { _ = started }
}

extension Bundle {
    /// The app's bundle. Foundation on Linux takes the folder of the program for the
    /// main bundle; a Mac app's program is in `Contents/MacOS` (`Contents/Linux-aarch64` and the like
    /// on Larkspur, see docs/app-bundles.md), so this finds the `.app`
    /// around it. `portkit` turns an app's `Bundle.main` into this.
    public static let app: Bundle = {
        let exe = URL(fileURLWithPath: (try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/self/exe")) ?? CommandLine.arguments[0]).standardizedFileURL
        let programs = exe.deletingLastPathComponent(), contents = programs.deletingLastPathComponent()
        let folder = programs.lastPathComponent
        if folder == "MacOS" || folder == "Linux" || folder.hasPrefix("Linux-"), contents.lastPathComponent == "Contents", let b = Bundle(path: contents.deletingLastPathComponent().path) { return b }
        return .main
    }()
}

import CGraphics

/// Small line drawings for buttons, menus and lists, on a grid of 20 by 20.
public struct Symbol: Equatable, Sendable {
    let path: String
    public init(path: String) { self.path = path }

    public static let check = Symbol(path: "M5 10.5 L8.6 14 L15 6.5")
    public static let dash = Symbol(path: "M5.5 10 H14.5")
    public static let plus = Symbol(path: "M10 4 V16 M4 10 H16")
    public static let minus = Symbol(path: "M4 10 H16")
    public static let cross = Symbol(path: "M5.5 5.5 L14.5 14.5 M14.5 5.5 L5.5 14.5")
    public static let chevronLeft = Symbol(path: "M12 4.5 L6.5 10 L12 15.5")
    public static let chevronRight = Symbol(path: "M8 4.5 L13.5 10 L8 15.5")
    public static let chevronUp = Symbol(path: "M4.5 12.5 L10 7 L15.5 12.5")
    public static let chevronDown = Symbol(path: "M4.5 7.5 L10 13 L15.5 7.5")
    public static let chevronUpDown = Symbol(path: "M6.5 8 L10 4.5 L13.5 8 M6.5 12 L10 15.5 L13.5 12")
    public static let chevronsRight = Symbol(path: "M5 5 L10 10 L5 15 M10.5 5 L15.5 10 L10.5 15")
    public static let sidebar = Symbol(path: "M5 4 H15 A2 2 0 0 1 17 6 V14 A2 2 0 0 1 15 16 H5 A2 2 0 0 1 3 14 V6 A2 2 0 0 1 5 4 Z M8 4 V16 M5 7 H6 M5 9.5 H6")
    public static let search = Symbol(path: "M13 8.5 A4.5 4.5 0 1 1 4 8.5 A4.5 4.5 0 1 1 13 8.5 M12 12 L16 16")
    public static let share = Symbol(path: "M10 12 V3 M6.8 6 L10 2.8 L13.2 6 M7 8.5 H5 V17 H15 V8.5 H13")
    public static let trash = Symbol(path: "M4 5.5 H16 M8 5.5 V3.5 H12 V5.5 M5.5 5.5 L6.3 16.5 H13.7 L14.5 5.5 M8.5 8.5 V13.5 M11.5 8.5 V13.5")
    public static let folder = Symbol(path: "M3 6 A1.5 1.5 0 0 1 4.5 4.5 H8 L9.8 6.5 H15.5 A1.5 1.5 0 0 1 17 8 V14 A1.5 1.5 0 0 1 15.5 15.5 H4.5 A1.5 1.5 0 0 1 3 14 Z")
    public static let document = Symbol(path: "M5.5 3 H11.5 L15 6.5 V17 H5.5 Z M11.5 3 V6.5 H15")
    public static let list = Symbol(path: "M3.5 5.5 H4 M7 5.5 H16.5 M3.5 10 H4 M7 10 H16.5 M3.5 14.5 H4 M7 14.5 H16.5")
    public static let grid = Symbol(path: "M4 4 H8.5 V8.5 H4 Z M11.5 4 H16 V8.5 H11.5 Z M4 11.5 H8.5 V16 H4 Z M11.5 11.5 H16 V16 H11.5 Z")
    public static let more = Symbol(path: "M5 10 H5.1 M10 10 H10.1 M15 10 H15.1")
    public static let warning = Symbol(path: "M10 3.5 L17.5 16 H2.5 Z M10 8 V11.5 M10 13.7 V13.8")

    /// The same, pointing the other way in right-to-left languages.
    public static var back: Symbol { Theme.isRightToLeft ? chevronRight : chevronLeft }
    public static var forward: Symbol { Theme.isRightToLeft ? chevronLeft : chevronRight }

    /// Shapes are read once and kept; there are only a few dozen.
    private static var shapes: [String: OpaquePointer?] = [:]
    fileprivate var shape: OpaquePointer? {
        if let known = Self.shapes[path] { return known }
        let new = path.withCString { mg_path_create($0) }
        Self.shapes[path] = new
        return new
    }
}

extension Canvas {
    /// Draws a symbol in the middle of a rectangle. `size` is that of its grid.
    public func draw(_ symbol: Symbol, in r: Rect, size: Double = 20, weight: Double = 1.4, _ color: Color) {
        guard let shape = symbol.shape else { return }
        mg_canvas_save(handle)
        mg_canvas_translate(handle, Float(r.x + (r.width - size) / 2), Float(r.y + (r.height - size) / 2))
        mg_canvas_scale(handle, Float(size / 20), Float(size / 20))
        mg_canvas_stroke_path(handle, shape, Float(weight * 20 / size), color.c)
        mg_canvas_restore(handle)
    }
    /// A soft shadow, drawn before whatever casts it.
    public func shadow(_ rect: Rect, radius: Double, blur: Double, _ color: Color) {
        mg_canvas_shadow(handle, rect.c, Float(radius), Float(blur), color.c)
    }
}

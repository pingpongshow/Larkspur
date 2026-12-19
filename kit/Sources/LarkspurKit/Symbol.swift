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
    public static let flag = Symbol(path: "M5 17 V3.8 C7.5 2.6 9.5 5.2 12 4.6 C13.2 4.3 14.4 3.8 15 3.6 V11.2 C12.4 12.6 10.5 10.2 8 10.8 C6.6 11.1 5.6 11.6 5 11.9")
    public static let tray = Symbol(path: "M3.5 11 L5.6 4.5 H14.4 L16.5 11 V15.5 H3.5 Z M3.5 11 H7.4 A2.6 2.6 0 0 0 12.6 11 H16.5")
    public static let list = Symbol(path: "M3.5 5.5 H4 M7 5.5 H16.5 M3.5 10 H4 M7 10 H16.5 M3.5 14.5 H4 M7 14.5 H16.5")
    public static let grid = Symbol(path: "M4 4 H8.5 V8.5 H4 Z M11.5 4 H16 V8.5 H11.5 Z M4 11.5 H8.5 V16 H4 Z M11.5 11.5 H16 V16 H11.5 Z")
    public static let more = Symbol(path: "M5 10 H5.1 M10 10 H10.1 M15 10 H15.1")
    public static let warning = Symbol(path: "M10 3.5 L17.5 16 H2.5 Z M10 8 V11.5 M10 13.7 V13.8")

    /// The same, pointing the other way in right-to-left languages.
    public static let computer = Symbol(path: "M4.5 4 H15.5 A1.5 1.5 0 0 1 17 5.5 V11.5 A1.5 1.5 0 0 1 15.5 13 H4.5 A1.5 1.5 0 0 1 3 11.5 V5.5 A1.5 1.5 0 0 1 4.5 4 Z M10 13 V16 M7 16.2 H13")
    public static let picture = Symbol(path: "M4.5 4.5 H15.5 A1.5 1.5 0 0 1 17 6 V14 A1.5 1.5 0 0 1 15.5 15.5 H4.5 A1.5 1.5 0 0 1 3 14 V6 A1.5 1.5 0 0 1 4.5 4.5 Z M3.4 13.6 L7.4 9.6 L11 13 L13 11.2 L16.6 14.2 M13.6 7.8 A0.9 0.9 0 1 1 11.8 7.8 A0.9 0.9 0 1 1 13.6 7.8")
    public static let calculator = Symbol(path: "M5 3.5 H15 V16.5 H5 Z M7.5 6 H12.5 V8 H7.5 Z M7.5 11 H7.6 M10 11 H10.1 M12.5 11 H12.6 M7.5 13.8 H7.6 M10 13.8 H10.1 M12.5 13.8 H12.6")
    public static let keyboard = Symbol(path: "M3 5.5 H17 V14.5 H3 Z M5.8 8.2 H5.9 M8.6 8.2 H8.7 M11.4 8.2 H11.5 M14.2 8.2 H14.3 M7 11.8 H13")
    public static let speaker = Symbol(path: "M4 8 H6.5 L10 4.8 V15.2 L6.5 12 H4 Z M12.6 7.6 A3.4 3.4 0 0 1 12.6 12.4 M14.8 5.4 A6.5 6.5 0 0 1 14.8 14.6")
    public static let envelope = Symbol(path: "M4.2 5 H15.8 A1.4 1.4 0 0 1 17.2 6.4 V13.6 A1.4 1.4 0 0 1 15.8 15 H4.2 A1.4 1.4 0 0 1 2.8 13.6 V6.4 A1.4 1.4 0 0 1 4.2 5 Z M3.2 5.8 L10 11 L16.8 5.8")
    public static let moon = Symbol(path: "M15.5 12 A6.5 6.5 0 1 1 8 4.5 A5.2 5.2 0 0 0 15.5 12 Z")
    public static let restart = Symbol(path: "M15 7 A6 6 0 1 0 16 11 M15.4 3.6 V7.2 H11.8")
    public static let power = Symbol(path: "M10 3.5 V9.5 M6.3 5.8 A6 6 0 1 0 13.7 5.8")
    public static let speakerSoft = Symbol(path: "M4 8 H6.5 L10 4.8 V15.2 L6.5 12 H4 Z M12.6 7.6 A3.6 3.6 0 0 1 12.6 12.4")
    public static let speakerEmpty = Symbol(path: "M4 8 H6.5 L10 4.8 V15.2 L6.5 12 H4 Z")
    public static let speakerMuted = Symbol(path: "M4 8 H6.5 L10 4.8 V15.2 L6.5 12 H4 Z M12.6 8 L16.6 12 M16.6 8 L12.6 12")
    public static let headphones = Symbol(path: "M4 14 V10.5 A6 6 0 0 1 16 10.5 V14 M4 11.5 H6.4 V16 H5 A1 1 0 0 1 4 15 Z M16 11.5 H13.6 V16 H15 A1 1 0 0 0 16 15 Z")
    public static let microphone = Symbol(path: "M10 3 A2.4 2.4 0 0 1 12.4 5.4 V9.4 A2.4 2.4 0 0 1 7.6 9.4 V5.4 A2.4 2.4 0 0 1 10 3 Z M5 9.4 A5 5 0 0 0 15 9.4 M10 14.4 V17 M7.4 17 H12.6")
    public static let microphoneMuted = Symbol(path: "M10 3 A2.4 2.4 0 0 1 12.4 5.4 V9.4 A2.4 2.4 0 0 1 7.6 9.4 V5.4 A2.4 2.4 0 0 1 10 3 Z M5 9.4 A5 5 0 0 0 15 9.4 M10 14.4 V17 M7.4 17 H12.6 M3.6 3.6 L16.4 16.4")
    public static let sun = Symbol(path: "M13.2 10 A3.2 3.2 0 1 1 6.8 10 A3.2 3.2 0 1 1 13.2 10 M10 2.6 V4.2 M10 15.8 V17.4 M2.6 10 H4.2 M15.8 10 H17.4 M4.8 4.8 L5.9 5.9 M14.1 14.1 L15.2 15.2 M15.2 4.8 L14.1 5.9 M5.9 14.1 L4.8 15.2")
    /// The light under the keys: a sun rising from them.
    /// Keys of the keyboard on the screen.
    public static let deleteBackward = Symbol(path: "M7 5 H16 A1.5 1.5 0 0 1 17.5 6.5 V13.5 A1.5 1.5 0 0 1 16 15 H7 L2.5 10 Z M9.5 7.8 L13.5 12.2 M13.5 7.8 L9.5 12.2")
    public static let shift = Symbol(path: "M10 3 L17 10.5 H13.2 V16.5 H6.8 V10.5 H3 Z")
    public static let shiftLocked = Symbol(path: "M10 2.5 L17 9.5 H13.2 V13.2 H6.8 V9.5 H3 Z M6.8 16.5 H13.2")
    public static let keyboardHide = Symbol(path: "M3 3.5 H17 V11.5 H3 Z M5.8 6 H5.9 M8.6 6 H8.7 M11.4 6 H11.5 M14.2 6 H14.3 M7 9 H13 M7.5 14 L10 16.5 L12.5 14")
    public static let arrowLeft = Symbol(path: "M15 10 H5 M9 6 L5 10 L9 14")
    public static let arrowRight = Symbol(path: "M5 10 H15 M11 6 L15 10 L11 14")
    public static let arrowUp = Symbol(path: "M10 15 V5 M6 9 L10 5 L14 9")
    public static let arrowDown = Symbol(path: "M10 5 V15 M6 11 L10 15 L14 11")
    public static let keyboardLight = Symbol(path: "M3.5 15 H16.5 M6.4 15 A3.6 3.6 0 0 1 13.6 15 M10 6.6 V8.4 M4.9 8.7 L6.1 9.9 M15.1 8.7 L13.9 9.9 M2.8 12.6 H4.4 M15.6 12.6 H17.2")
    public static let bluetooth = Symbol(path: "M6 6.4 L14 13.6 L10 17 V3 L14 6.4 L6 13.6")
    public static let wiFi = Symbol(path: "M2.6 8 A10.6 10.6 0 0 1 17.4 8 M5.2 10.8 A6.9 6.9 0 0 1 14.8 10.8 M7.8 13.4 A3.2 3.2 0 0 1 12.2 13.4 M10 15.9 H10.1")
    public static let wired = Symbol(path: "M7.4 3.5 H12.6 V7.5 H7.4 Z M10 7.5 V10 M4.6 12.5 V10 H15.4 V12.5 M2.2 12.5 H7 V16.5 H2.2 Z M13 12.5 H17.8 V16.5 H13 Z")
    public static let hand = Symbol(path: "M6.6 11.4 V5.6 A1.15 1.15 0 0 1 8.9 5.6 V9.6 M8.9 9.4 V4.2 A1.15 1.15 0 0 1 11.2 4.2 V9.4 M11.2 9.6 V5.2 A1.15 1.15 0 0 1 13.5 5.2 V10 M13.5 9.8 V7.2 A1.1 1.1 0 0 1 15.7 7.2 V12 C15.7 15.4 13.8 17.2 11 17.2 C8.6 17.2 7.4 16.2 6.2 14.2 L4 10.9 C3.5 10.1 4.7 9.1 5.5 9.9 L6.6 11.4")
    public static let lock = Symbol(path: "M5 9 H15 V16.5 H5 Z M7 9 V6.5 A3 3 0 0 1 13 6.5 V9")
    public static let bell = Symbol(path: "M5 13.8 V9 A5 5 0 0 1 15 9 V13.8 L16.4 15 H3.6 Z M8.4 17.2 H11.6")
    public static let controls = Symbol(path: "M6 4 H14 A2.6 2.6 0 0 1 14 9.2 H6 A2.6 2.6 0 0 1 6 4 Z M6 10.8 H14 A2.6 2.6 0 0 1 14 16 H6 A2.6 2.6 0 0 1 6 10.8 Z M14 6.6 H14.1 M6 13.4 H6.1")
    /// Half light and half dark.
    public static let contrast = Symbol(path: "M16.5 10 A6.5 6.5 0 1 1 3.5 10 A6.5 6.5 0 1 1 16.5 10 M10 3.5 V16.5 M12.2 4.6 V15.4 M14.4 6.2 V13.8")
    public static let dock = Symbol(path: "M3 4.5 H17 V15.5 H3 Z M6 12.8 H14 M6 4.5 H6.1")
    public static let person = Symbol(path: "M11.6 4.4 A1.6 1.6 0 1 1 8.4 4.4 A1.6 1.6 0 1 1 11.6 4.4 M4.5 7.4 L8.4 8.4 H11.6 L15.5 7.4 M8.4 8.4 V11.8 L7.2 17 M11.6 8.4 V11.8 L12.8 17 M8.4 11.8 H11.6")
    public static let calendar = Symbol(path: "M4.5 5 H15.5 A1.5 1.5 0 0 1 17 6.5 V15 A1.5 1.5 0 0 1 15.5 16.5 H4.5 A1.5 1.5 0 0 1 3 15 V6.5 A1.5 1.5 0 0 1 4.5 5 Z M3 8.6 H17 M6.8 3.2 V6 M13.2 3.2 V6 M6.6 12.4 H6.7 M10 12.4 H10.1 M13.4 12.4 H13.5")
    public static let globe = Symbol(path: "M17 10 A7 7 0 1 1 3 10 A7 7 0 1 1 17 10 M3 10 H17 M10 3 C5.6 7 5.6 13 10 17 C14.4 13 14.4 7 10 3")
    /// A private network of one's own devices, such as a tailnet: three joined to one another.
    public static let tailnet = Symbol(path: "M12.2 4.5 A2.2 2.2 0 1 1 7.8 4.5 A2.2 2.2 0 1 1 12.2 4.5 M6.7 14.5 A2.2 2.2 0 1 1 2.3 14.5 A2.2 2.2 0 1 1 6.7 14.5 M17.7 14.5 A2.2 2.2 0 1 1 13.3 14.5 A2.2 2.2 0 1 1 17.7 14.5 M8.94 6.43 L5.56 12.57 M11.06 6.43 L14.44 12.57 M6.7 14.5 H13.3")
    /// Head and shoulders, for somebody with an account.
    public static let user = Symbol(path: "M13.2 6.8 A3.2 3.2 0 1 1 6.8 6.8 A3.2 3.2 0 1 1 13.2 6.8 M3.8 16.6 C3.8 13.2 6.4 11.9 10 11.9 C13.6 11.9 16.2 13.2 16.2 16.6")
    public static let people = Symbol(path: "M10.6 6.8 A2.8 2.8 0 1 1 5 6.8 A2.8 2.8 0 1 1 10.6 6.8 M2.4 16 C2.4 9.8 13.2 9.8 13.2 16 M12.4 4.2 A2.7 2.7 0 0 1 12.8 9.4 M14.6 11.6 C16.6 12.2 17.6 13.8 17.6 16")
    public static let printer = Symbol(path: "M6 7.5 V3.5 H14 V7.5 M6 14 H4.5 A1.5 1.5 0 0 1 3 12.5 V9 A1.5 1.5 0 0 1 4.5 7.5 H15.5 A1.5 1.5 0 0 1 17 9 V12.5 A1.5 1.5 0 0 1 15.5 14 H14 M6 11.5 H14 V17 H6 Z M14.4 9.6 H14.5")
    public static let trackpad = Symbol(path: "M4.5 4 H15.5 A1.5 1.5 0 0 1 17 5.5 V14.5 A1.5 1.5 0 0 1 15.5 16 H4.5 A1.5 1.5 0 0 1 3 14.5 V5.5 A1.5 1.5 0 0 1 4.5 4 Z M3 12.5 H17 M10 12.5 V16")
    public static let play = Symbol(path: "M6.5 4.5 L15.5 10 L6.5 15.5 Z")
    public static let pause = Symbol(path: "M7.2 5 V15 M12.8 5 V15")
    public static let skipForward = Symbol(path: "M4 5.5 L11 10 L4 14.5 Z M11 5.5 V14.5 M11 5.5 L16.5 10 L11 14.5 M16.8 5.5 V14.5")
    public static let skipBack = Symbol(path: "M16 5.5 L9 10 L16 14.5 Z M9 5.5 V14.5 M9 5.5 L3.5 10 L9 14.5 M3.2 5.5 V14.5")
    public static let display = Symbol(path: "M3 4.5 H17 V13.5 H3 Z M10 13.5 V16.5 M6.8 16.5 H13.2")
    public static let mouse = Symbol(path: "M10 3 A4 4 0 0 1 14 7 V13 A4 4 0 0 1 6 13 V7 A4 4 0 0 1 10 3 Z M10 5.6 V8")
    public static let phone = Symbol(path: "M6.6 3 H13.4 A1 1 0 0 1 14.4 4 V16 A1 1 0 0 1 13.4 17 H6.6 A1 1 0 0 1 5.6 16 V4 A1 1 0 0 1 6.6 3 Z M9 14.8 H11")
    public static let game = Symbol(path: "M6.5 6 H13.5 A4 4 0 0 1 17.4 11 L16.8 14 A1.8 1.8 0 0 1 13.6 14.4 L12.4 12.8 H7.6 L6.4 14.4 A1.8 1.8 0 0 1 3.2 14 L2.6 11 A4 4 0 0 1 6.5 6 Z M7 8 V10.6 M5.7 9.3 H8.3 M13 9.3 H13.1")
    public static let bolt = Symbol(path: "M11.4 2.8 L5 11.2 H9.4 L8.6 17.2 L15 8.8 H10.6 Z")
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

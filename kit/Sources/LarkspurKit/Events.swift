import CXkb

public struct Modifiers: OptionSet, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }
    public static let shift = Modifiers(rawValue: 1)
    public static let control = Modifiers(rawValue: 2)
    public static let option = Modifiers(rawValue: 4)
    /// The Command key; the Super or Windows key on PC keyboards.
    public static let command = Modifiers(rawValue: 8)
}

public enum Key: Equatable, Sendable {
    case left, right, up, down, home, end, pageUp, pageDown
    case returnKey, tab, escape, space, deleteBackward, deleteForward
    /// F1 to F12.
    case function(Int)
    /// Any other key, as the lowercase Latin letter or symbol printed on it.
    /// Shortcuts compare this, so Cmd-C works in every keyboard layout.
    case character(Character)
    case other
}

public struct KeyEvent: Sendable {
    public let key: Key
    public let modifiers: Modifiers
    /// What the key types, after dead keys and composition; empty for none.
    public let characters: String
    public let isRepeat: Bool
    /// The key itself and what it means, as X11 numbers them. For programs that bring
    /// their own idea of a keyboard, such as a web page.
    @_spi(Shell) public var code: UInt32 = 0
    @_spi(Shell) public var symbol: UInt32 = 0
}

public struct MouseEvent: Sendable {
    /// In the coordinates of the view receiving the event.
    public let location: Point
    public let modifiers: Modifiers
    /// 2 for the second press of a double-click, and so on.
    public let clickCount: Int
    /// A finger on a touch screen stands for the mouse: there was no pointer over the place before.
    public var isTouch = false

    /// The same somewhere else.
    @_spi(Shell) public func moved(to p: Point) -> MouseEvent {
        var out = MouseEvent(location: p, modifiers: modifiers, clickCount: clickCount)
        out.isTouch = isTouch
        return out
    }
}

/// Two fingers on a trackpad, or a wheel.
public struct ScrollEvent: Sendable {
    public enum Phase: Sendable {
        /// Fingers start to move, go on, and leave.
        case began, changed, ended
        /// Fingers touched the trackpad and lie still.
        case rested
        /// Clicks of a mouse wheel, or parts of one.
        case wheel
    }
    public let phase: Phase
    /// In the coordinates of the view receiving the event.
    public internal(set) var location: Point
    /// How far the visible part should move over the content: in points, or in
    /// clicks of a wheel.
    public let delta: Point
    public let modifiers: Modifiers
    /// In seconds.
    public let time: Double
    /// Nothing further out can scroll, so give way at the end.
    var mayBounce = false
}

/// Two fingers move apart, together or around each other.
public struct MagnifyEvent: Sendable {
    public enum Phase: Sendable { case began, changed, ended, cancelled }
    public let phase: Phase
    public internal(set) var location: Point
    /// Compared with the start of the gesture.
    public let scale: Double
    /// In degrees, since the last event.
    public let rotation: Double
}

public enum CursorShape: Sendable { case arrow, text, pointingHand, resizeHorizontal, resizeVertical, resizeDiagonalDown, resizeDiagonalUp, crosshair, openHand, closedHand, hidden }

/// Implemented by views that edit text, so that input methods can work in them.
/// Text offsets are in UTF-16 units; `deleteSurrounding` counts UTF-8 bytes.
public protocol TextInputClient: View {
    func insertText(_ string: String)
    func setMarkedText(_ string: String, caret: Int?)
    func deleteSurrounding(bytesBefore: Int, bytesAfter: Int)
    /// Nil for passwords, which an input method must not see.
    var textForInputMethod: (text: String, caret: Int, anchor: Int)? { get }
    var isSecureEntry: Bool { get }
    /// Where to show candidates, in the view's coordinates.
    var caretRect: Rect { get }
    /// False while the view has the keyboard, but nothing in it where text could go.
    var takesText: Bool { get }
}
extension TextInputClient { public var takesText: Bool { true } }

import Foundation
@_spi(Shell) import LarkspurKit

/// A key as it is drawn: what is on it, and what a screen reader says.
struct KeyFace {
    enum Look { case digit, other, sign }
    var key: Key, title: String, name: String, look = Look.other, symbol: Symbol?

    init(_ key: Key, _ title: String, _ name: String? = nil, _ look: Look = .other, symbol: Symbol? = nil) {
        (self.key, self.title, self.name, self.look, self.symbol) = (key, title, name ?? title, look, symbol)
    }
    static func digit(_ n: Int) -> KeyFace { KeyFace(.digit(n), String(n, radix: 16).uppercased(), nil, .digit) }
    static let plus = KeyFace(.op(.add), "+", tr("Add", context: "math"), .sign), minus = KeyFace(.op(.subtract), "−", tr("Subtract"), .sign)
    static let times = KeyFace(.op(.multiply), "×", tr("Multiply"), .sign), divided = KeyFace(.op(.divide), "÷", tr("Divide"), .sign)
    static let equals = KeyFace(.equals, "=", tr("Equals"), .sign), clear = KeyFace(.clear, "AC", tr("All Clear"))
    static let delete = KeyFace(.delete, "", tr("Delete"), symbol: .backspace), percent = KeyFace(.ending(.percent), "%", tr("Percent")), sign = KeyFace(.sign, "±", tr("Change Sign"), .digit)
    static var point: KeyFace { KeyFace(.point, Writing.point, tr("Decimal Point"), .digit) }
    static let open = KeyFace(.open, "(", tr("Open Parenthesis")), close = KeyFace(.close, ")", tr("Close Parenthesis"))

    static var basic: [[KeyFace]] {
        [[.delete, .clear, .percent, .divided], [.digit(7), .digit(8), .digit(9), .times], [.digit(4), .digit(5), .digit(6), .minus],
         [.digit(1), .digit(2), .digit(3), .plus], [.sign, .digit(0), .point, .equals]]
    }
    static func scientific(_ second: Bool, degrees: Bool) -> [[KeyFace]] {
        func f(_ function: Function, _ name: String) -> KeyFace { KeyFace(.function(function), function.sign, name) }
        let left: [[KeyFace]] = [
            [.open, .close, KeyFace(.memoryClear, "mc", tr("Memory Clear")), KeyFace(.memoryAdd, "m+", tr("Memory Add")), KeyFace(.memorySubtract, "m−", tr("Memory Subtract")), KeyFace(.memoryRead, "mr", tr("Memory Recall"))],
            [KeyFace(.second, "2nd", tr("Second Functions")), KeyFace(.ending(.square), "x²", tr("Square", context: "math")), KeyFace(.ending(.cube), "x³", tr("Cube")), KeyFace(.op(.power), "xʸ", tr("Power", context: "math")),
             second ? KeyFace(.raise("2"), "2ˣ", tr("2 to the Power of")) : KeyFace(.raise("e"), "eˣ", tr("e to the Power of")), KeyFace(.raise("10"), "10ˣ", tr("10 to the Power of"))],
            [KeyFace(.ending(.inverse), "¹⁄x", tr("Reciprocal")), KeyFace(.function(.sqrt), "√x", tr("Square Root")), KeyFace(.function(.cbrt), "∛x", tr("Cube Root")), KeyFace(.op(.root), "ʸ√x", tr("Root")),
             second ? f(.log2, tr("Logarithm to Base 2")) : f(.ln, tr("Natural Logarithm")), second ? KeyFace(.op(.logBase), "logᵧ", tr("Logarithm to Base")) : f(.log, tr("Logarithm to Base 10"))],
            [KeyFace(.ending(.factorial), "x!", tr("Factorial"))] + (second ? [f(.asin, tr("Inverse Sine")), f(.acos, tr("Inverse Cosine")), f(.atan, tr("Inverse Tangent"))] : [f(.sin, tr("Sine")), f(.cos, tr("Cosine")), f(.tan, tr("Tangent"))])
                + [KeyFace(.e, "e"), KeyFace(.exponent, "EE", tr("Exponent"))],
            [KeyFace(.random, "Rand", tr("Random Number"))] + (second ? [f(.asinh, tr("Inverse Hyperbolic Sine")), f(.acosh, tr("Inverse Hyperbolic Cosine")), f(.atanh, tr("Inverse Hyperbolic Tangent"))]
                : [f(.sinh, tr("Hyperbolic Sine")), f(.cosh, tr("Hyperbolic Cosine")), f(.tanh, tr("Hyperbolic Tangent"))]) + [KeyFace(.pi, "π", tr("Pi")), KeyFace(.degrees, degrees ? "Rad" : "Deg", degrees ? tr("Use Radians") : tr("Use Degrees"))],
        ]
        return zip(left, basic).map { $0 + $1 }
    }
    static let programmer: [[KeyFace]] = [
        [KeyFace(.op(.and), "AND"), KeyFace(.op(.or), "OR"), .digit(13), .digit(14), .digit(15), .delete, .clear],
        [KeyFace(.op(.nor), "NOR"), KeyFace(.op(.xor), "XOR"), .digit(10), .digit(11), .digit(12), KeyFace(.rotateLeft, "RoL", tr("Rotate Left", context: "math")), KeyFace(.rotateRight, "RoR", tr("Rotate Right", context: "math"))],
        [KeyFace(.shiftLeft, "<<", tr("Shift Left by One")), KeyFace(.shiftRight, ">>", tr("Shift Right by One")), .digit(7), .digit(8), .digit(9), KeyFace(.twosComplement, "2’s", tr("Two’s Complement")), KeyFace(.onesComplement, "1’s", tr("One’s Complement"))],
        [KeyFace(.op(.shiftLeft), "x<<y", tr("Shift Left", context: "math")), KeyFace(.op(.shiftRight), "x>>y", tr("Shift Right", context: "math")), .digit(4), .digit(5), .digit(6), .divided, .minus],
        [KeyFace(.flipBytes, "flip₈", tr("Flip Bytes")), KeyFace(.flipWords, "flip₁₆", tr("Flip Words")), .digit(1), .digit(2), .digit(3), .times, .plus],
        [.open, .close, KeyFace(.twoDigits("FF"), "FF", nil, .digit), .digit(0), KeyFace(.twoDigits("00"), "00", nil, .digit), KeyFace(.op(.remainder), "mod", tr("Remainder")), .equals],
    ]
}

extension Symbol {
    static let backspace = Symbol(path: "M7.4 5 H15.5 A1.5 1.5 0 0 1 17 6.5 V13.5 A1.5 1.5 0 0 1 15.5 15 H7.4 L3 10 Z M9.4 8 L13.4 12 M13.4 8 L9.4 12")
    static let history = Symbol(path: "M4.2 6.6 A7 7 0 1 1 3.2 11.2 M3.8 3.4 V7 H7.4 M10 6.4 V10.2 L12.8 11.8")
    static let swap = Symbol(path: "M7 16 V4.5 M4 7.5 L7 4.5 L10 7.5 M13 4 V15.5 M10 12.5 L13 15.5 L16 12.5")
}

final class KeyButton: PressControl {
    var face: KeyFace { didSet { if face.title != oldValue.title || face.key != oldValue.key { setNeedsDisplay(); window?.accessibilityNeedsUpdate() } } }
    /// Such as the second functions while they are shown.
    var isOn = false { didSet { if isOn != oldValue { setNeedsDisplay() } } }
    private let action: (Key) -> Void
    private var cache = CachedText(), light = Spring(0, response: 0.25, damping: 1)
    override var ringRadius: Double { bounds.height / 2 }

    init(_ face: KeyFace, _ action: @escaping (Key) -> Void) { (self.face, self.action) = (face, action); super.init() }
    override func press() { action(face.key) }
    /// Lights up for a key that was typed.
    func flash() { light = Spring(1, response: 0.3, damping: 1); light.target = 0; setNeedsDisplay() }
    override func animate(by dt: Double) -> Bool {
        let ring = super.animate(by: dt)
        guard !light.isSettled else { return ring }
        light.advance(by: dt)
        setNeedsDisplay()
        return ring || !light.isSettled
    }
    override var accessibility: Accessibility? {
        var out = Accessibility(.button, label: face.name)
        out.isEnabled = isEnabled
        out.actions = [.press]
        if isOn { out.toggle = .on }
        return out
    }
    override func draw(_ canvas: Canvas) {
        let isDark = Theme.appearance == .dark, isSign = face.look == .sign
        let base: Color = isSign ? theme.accent : theme.text.opacity(isOn ? 0.34 : face.look == .digit ? (isDark ? 0.17 : 0.08) : (isDark ? 0.30 : 0.17))
        let strength = max(isPressed ? 1 : 0, light.value)
        canvas.fill(bounds, radius: bounds.height / 2, isEnabled ? base : base.opacity(0.45))
        if strength > 0.01 { canvas.fill(bounds, radius: bounds.height / 2, (isDark ? Color(1, 1, 1) : Color(0, 0, 0)).opacity((isSign ? 0.22 : 0.16) * strength)) }
        let ink = isSign ? theme.onAccent : isEnabled ? theme.text : theme.disabledText
        if let symbol = face.symbol { canvas.draw(symbol, in: bounds, size: 22, weight: 1.5, ink) } else {
            let size = face.title.count == 1 ? (isSign ? 25.0 : 21) : face.title.count > 3 ? 13 : 15
            cache.draw(face.title, in: bounds, font: Font(size: size, weight: face.title.count == 1 ? 400 : 500), color: ink, alignment: .center, on: canvas)
        }
        drawFocusRing(canvas)
    }
}

/// All keys in rows of the same width. It is not mirrored: calculators are the same everywhere.
final class Keypad: View {
    private var buttons: [[KeyButton]] = []
    private let action: (Key) -> Void
    private let size: Size
    static let gap = 7.0, margin = 12.0

    init(_ faces: [[KeyFace]], size: Size, _ action: @escaping (Key) -> Void) {
        (self.size, self.action) = (size, action)
        super.init()
        buttons = faces.map { $0.map { KeyButton($0, action) } }
        buttons.joined().forEach(addSubview)
    }
    /// Other words on the same keys.
    func show(_ faces: [[KeyFace]]) { for (row, new) in zip(buttons, faces) { for (button, face) in zip(row, new) { button.face = face } } }
    func button(_ key: Key) -> KeyButton? { buttons.joined().first { $0.face.key == key } }
    func enable(_ can: (Key) -> Bool) { for button in buttons.joined() { button.isEnabled = can(button.face.key) } }
    override func naturalSize(forWidth width: Double? = nil) -> Size {
        let columns = Double(buttons.first?.count ?? 0), rows = Double(buttons.count)
        return Size(columns * size.width + (columns - 1) * Self.gap + 2 * Self.margin, rows * size.height + (rows - 1) * Self.gap + Self.margin)
    }
    override func layout() {
        for (y, row) in buttons.enumerated() { for (x, button) in row.enumerated() { button.frame = Rect(Self.margin + Double(x) * (size.width + Self.gap), Double(y) * (size.height + Self.gap), size.width, size.height) } }
    }
    override var accessibility: Accessibility? { Accessibility(.group, label: tr("Keys")) }
}

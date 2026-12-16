import Foundation

/// Several numbers in one field, such as hours and minutes. Each is typed, or
/// changed with the up and down keys or the wheel; typing one to its end goes
/// on to the next.
public final class NumberFields: Control {
    public struct Part {
        var label: String, range: ClosedRange<Int>, digits: Int, names: [String], after: String
        /// `digits` is how many are always shown; `after` stands behind the number.
        public init(_ label: String, _ range: ClosedRange<Int>, digits: Int = 2, after: String = "") { (self.label, self.range, self.digits, names, self.after) = (label, range, digits, [], after) }
        /// One of a few words, such as AM and PM.
        public init(_ label: String, _ names: [String]) { (self.label, range, digits, self.names, after) = (label, 0...max(0, names.count - 1), 0, names, "") }
    }
    public private(set) var values: [Int]
    public var onChange: ([Int]) -> Void = { _ in }
    /// Return was pressed.
    /// Return was pressed. Without it, that goes to the default button.
    public var onEnter: (() -> Void)?
    fileprivate let font: Font
    private let parts: [PartView]

    public init(_ parts: [Part], values: [Int], font: Font = Font(size: 13)) {
        precondition(!parts.isEmpty && parts.count == values.count)
        (self.values, self.font) = (zip(parts, values).map { min(max($1, $0.range.lowerBound), $0.range.upperBound) }, font)
        self.parts = parts.enumerated().map { PartView($1, $0, font) }
        super.init()
        for view in self.parts { view.owner = self; addSubview(view) }
    }
    /// Sets them without telling `onChange`.
    public func set(_ new: [Int]) {
        guard new != values, new.count == values.count else { return }
        values = new
        parts.forEach { $0.setNeedsDisplay() }
        setNeedsLayout()
        accessibilityChanged()
    }
    public func edit() { window?.focus(parts[0]) }
    fileprivate func change(_ i: Int, to value: Int) {
        let range = parts[i].part.range, new = min(max(value, range.lowerBound), range.upperBound)
        guard new != values[i] else { return }
        values[i] = new
        parts[i].setNeedsDisplay()
        accessibilityChanged()
        onChange(values)
    }
    fileprivate func move(from i: Int, by step: Int) { if parts.indices.contains(i + step) { window?.focus(parts[i + step]) } }

    // The numbers take the focus, not the field.
    public override var acceptsFocus: Bool { false }
    public override func mouseDown(_ event: MouseEvent) {
        if let near = parts.min(by: { abs($0.frame.x + $0.frame.width / 2 - event.location.x) < abs($1.frame.x + $1.frame.width / 2 - event.location.x) }) { window?.focus(near) }
    }
    private var side: Double { (font.size * 0.45).rounded() }
    public override func naturalSize(forWidth width: Double? = nil) -> Size { Size(parts.reduce(2 * side) { $0 + $1.width }, (font.size * 1.6 + 8).rounded()) }
    public override func layout() {
        // Times are written from left to right in every language.
        var x = ((bounds.width - parts.reduce(0) { $0 + $1.width }) / 2).rounded()
        for part in parts { part.frame = Rect(x, 3, part.width, bounds.height - 6); x += part.width }
    }
    public override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, radius: 7, theme.fieldBackground)
        canvas.stroke(bounds, radius: 7, width: 1, theme.fieldBorder)
    }
    public override var accessibility: Accessibility? { Accessibility(.group) }

    fileprivate final class PartView: Control {
        let part: Part, index: Int
        weak var owner: NumberFields?
        private let font: Font
        private var typed = "", text = CachedText(), after = CachedText(), wheel = 0.0
        lazy var number: Double = {
            let samples = part.names.isEmpty ? [String(repeating: "8", count: max(part.digits, "\(part.range.upperBound)".count))] : part.names
            return (samples.map { TextLayout($0, font: font, color: theme.text).width }.max()! + font.size * 0.4).rounded(.up)
        }()
        /// Words stand a little apart, a colon does not.
        private var gap: Double { part.after.first?.isLetter == true ? (font.size * 0.22).rounded() : 0 }
        lazy var width: Double = number + (part.after.isEmpty ? 0 : TextLayout(part.after, font: font, color: theme.text).width + gap + font.size * 0.1).rounded(.up)
        init(_ part: Part, _ index: Int, _ font: Font) { (self.part, self.index, self.font) = (part, index, font); super.init() }

        private var value: Int { owner?.values[index] ?? part.range.lowerBound }
        private var words: String { part.names.isEmpty ? String(format: "%0\(max(1, part.digits))d", value) : part.names[value] }
        /// Goes around at the ends.
        private func step(_ by: Int) {
            let count = part.range.count, at = value - part.range.lowerBound + by
            owner?.change(index, to: part.range.lowerBound + (at % count + count) % count)
            typed = ""
        }
        override var takesFocusOnClick: Bool { true }
        override func mouseDown(_ event: MouseEvent) { window?.focus(self) }
        override func focusChanged() { typed = ""; wheel = 0; super.focusChanged(); setNeedsDisplay() }
        override func scroll(_ event: ScrollEvent) -> Bool {
            guard isFocused else { return false }
            wheel += event.phase == .wheel ? event.delta.y : event.delta.y / 16
            while abs(wheel) >= 1 { step(wheel > 0 ? -1 : 1); wheel -= wheel > 0 ? 1 : -1 }
            return true
        }
        override func keyDown(_ event: KeyEvent) -> Bool {
            guard event.modifiers.isSubset(of: .shift) else { return false }
            switch event.key {
            case .up: step(1)
            case .down: step(-1)
            case .left: owner?.move(from: index, by: -1)
            case .right: owner?.move(from: index, by: 1)
            case .home: owner?.change(index, to: part.range.lowerBound)
            case .end: owner?.change(index, to: part.range.upperBound)
            case .deleteBackward, .deleteForward: typed = ""; owner?.change(index, to: part.range.lowerBound)
            case .returnKey:
                guard let enter = owner?.onEnter, !event.isRepeat else { return false }
                enter()
            default: return type(event.characters)
            }
            return true
        }
        private func type(_ text: String) -> Bool {
            guard let c = text.first, text.count == 1 else { return false }
            // Names, as months are, can be typed by their first letter or by their number, from 1.
            let isNamed = !part.names.isEmpty
            if isNamed, c.wholeNumberValue == nil {
                guard let i = part.names.firstIndex(where: { $0.lowercased().hasPrefix(c.lowercased()) }) else { return false }
                owner?.change(index, to: i)
                return true
            }
            if c == ":" || c == "." || c == "," || c == "/" || c == "-" { owner?.move(from: index, by: 1); return true }
            guard let n = c.wholeNumberValue, n < 10 else { return false }
            let least = isNamed ? 1 : part.range.lowerBound, most = isNamed ? part.names.count : part.range.upperBound
            let longest = "\(most)".count
            if Int(typed + "\(n)")! > most { typed = "" }
            typed += "\(n)"
            let new = Int(typed)!
            if new >= least { owner?.change(index, to: isNamed ? new - 1 : new) }
            // No further digit fits.
            if typed.count == longest || new * 10 > most { typed = ""; owner?.move(from: index, by: 1) }
            return true
        }
        override func draw(_ canvas: Canvas) {
            let box = Rect(0, 0, number, bounds.height), active = isFocused && window?.isActive != false
            if active { canvas.fill(box, radius: 5, theme.accent) }
            text.draw(words, in: box, font: font, color: active ? theme.onAccent : theme.text, alignment: .center, on: canvas)
            if !part.after.isEmpty { after.draw(part.after, in: Rect(number + gap, 0, width - number - gap + 2, bounds.height), font: font, color: theme.secondaryText, alignment: .left, on: canvas) }
        }
        override func accessibilityAdjust(up: Bool) { step(up ? 1 : -1) }
        override func accessibilitySet(_ value: Double) { if value.isFinite { owner?.change(index, to: Int(min(max(value, -1e6), 1e6))) } }
        override var accessibility: Accessibility? {
            var out = Accessibility(.slider, label: part.label, value: part.names.isEmpty ? nil : words)
            out.number = .init(Double(value), Double(part.range.lowerBound)...Double(part.range.upperBound), step: 1)
            out.actions = [.adjust]
            return out
        }
    }
}

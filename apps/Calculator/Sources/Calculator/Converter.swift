import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// What is converted, and between which units, above the keys.
final class Converter: View {
    static let height = 226.0, currency = "currency"
    private var kinds: [String] { [Self.currency] + MeasuringUnit.Kind.allCases.map(\.rawValue) }
    private let kind = PopUpButton([]), from = PopUpButton([]), to = PopUpButton([]), note = Label("", font: Font(size: 11), isSecondary: true, alignment: .center)
    private lazy var swap = RoundButton(.swap, tr("Swap Units")) { [unowned self] in change { $0 = .init(from: $0.to, to: $0.from) } }
    let source = Display(), target = Display()
    private var value = Value.zero

    override init(frame: Rect = Rect(0, 0, 0, 0)) {
        super.init(frame: frame)
        [kind, source, from, swap, target, to, note].forEach(addSubview)
        kind.accessibilityLabel = tr("Measure")
        (from.accessibilityLabel, to.accessibilityLabel) = (tr("From", context: "unit"), tr("To", context: "unit"))
        kind.onChange = { [unowned self] i in let new = kinds[i]; CalculatorSettings.store.change { $0.kind = new } }
        from.onChange = { [unowned self] i in choose(i, isTarget: false) }
        to.onChange = { [unowned self] i in choose(i, isTarget: true) }
        // Not in an initializer of the view: the rates come for whoever is shown last.
        Rates.shared.onChange = { [weak self] in self?.refresh() }
    }

    private var now: String { let k = CalculatorSettings.now.kind; return kinds.contains(k) ? k : "length" }
    private var isCurrency: Bool { now == Self.currency }
    private var ids: [String] { isCurrency ? Rates.shared.codes : MeasuringUnit.Kind(rawValue: now)!.units.map(\.symbol) }
    private var pair: CalculatorSettings.Pair {
        let ids = ids
        if let known = CalculatorSettings.now.pairs[now], isCurrency || ids.contains(known.from) && ids.contains(known.to) { return known }
        if isCurrency {
            let own = Writing.locale.currency?.identifier ?? "USD", a = ids.contains(own) || ids.isEmpty ? own : "USD"
            return .init(from: a, to: a == "EUR" ? "USD" : "EUR")
        }
        let first = MeasuringUnit.Kind(rawValue: now)!.units[0]
        return .init(from: first.symbol, to: first.usual ?? ids[1])
    }
    private func change(_ edit: (inout CalculatorSettings.Pair) -> Void) {
        var new = pair
        edit(&new)
        let name = now
        CalculatorSettings.store.change { $0.pairs[name] = new }
    }
    private func choose(_ i: Int, isTarget: Bool) {
        let ids = ids
        guard ids.indices.contains(i) else { return }
        change { pair in
            // The same on both sides would be no question.
            if isTarget { if pair.from == ids[i] { pair.from = pair.to }; pair.to = ids[i] } else { if pair.to == ids[i] { pair.to = pair.from }; pair.from = ids[i] }
        }
    }

    func show(_ engine: Engine) {
        (source.main, source.missing, source.isTrouble) = (engine.main, engine.openCount, engine.state.trouble != nil)
        value = engine.value ?? .zero
        refresh()
    }
    private(set) var result = ""
    func refresh() {
        if isCurrency { Rates.shared.refresh() }
        let pair = pair, ids = ids
        kind.choices = kinds.map { $0 == Self.currency ? tr("Currency") : MeasuringUnit.Kind(rawValue: $0)!.title }
        kind.selected = kinds.firstIndex(of: now)!
        let names = isCurrency ? ids.map { "\(Rates.shared.name($0)) (\($0))" } : MeasuringUnit.Kind(rawValue: now)!.units.map { "\($0.name) (\($0.symbol))" }
        (from.choices, to.choices) = (names, names)
        (from.selected, to.selected) = (ids.firstIndex(of: pair.from) ?? 0, ids.firstIndex(of: pair.to) ?? 0)
        for button in [from, to] { button.isEnabled = !ids.isEmpty }
        swap.isEnabled = !ids.isEmpty
        var out: Double?, digits = 10
        if isCurrency {
            out = Rates.shared.convert(value.double, pair.from, pair.to)
            // Two places, or more for what is worth little.
            if let out, out != 0 { digits = max(3, Int(log10(abs(out)).rounded(.down)) + 3) }
        } else if let a = MeasuringUnit.all.first(where: { $0.kind.rawValue == now && $0.symbol == pair.from }), let b = MeasuringUnit.all.first(where: { $0.kind == a.kind && $0.symbol == pair.to }) { out = a.convert(value.double, to: b) }
        result = out.map { $0.isFinite ? Writing.text(Value($0), digits: digits) : "–" } ?? "–"
        (target.main, target.isTrouble) = (result, out == nil)
        note.text = isCurrency ? Rates.shared.note : ""
    }
    override func layout() {
        let side = 12.0, w = bounds.width - 2 * side
        kind.frame = Rect(side, 12, w, 28)
        source.frame = Rect(0, 42, bounds.width, 52)
        from.frame = Rect(side, 96, w - 36, 28)
        swap.frame = Rect(bounds.width - side - 28, 96, 28, 28)
        target.frame = Rect(0, 126, bounds.width, 52)
        to.frame = Rect(side, 180, w, 28)
        note.frame = Rect(0, 0, 0, 0)
        if !note.text.isEmpty { note.frame = Rect(side, 213, w, 16) }
    }
}

private final class RoundButton: PressControl {
    private let symbol: Symbol, name: String, action: () -> Void
    init(_ symbol: Symbol, _ name: String, _ action: @escaping () -> Void) { (self.symbol, self.name, self.action) = (symbol, name, action); super.init() }
    override func press() { action() }
    override var ringRadius: Double { bounds.height / 2 }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, radius: bounds.height / 2, pressed(theme.text.opacity(0.1)))
        canvas.draw(symbol, in: bounds, size: 18, weight: 1.5, isEnabled ? theme.text : theme.disabledText)
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? {
        var out = Accessibility(.button, label: name)
        (out.actions, out.isEnabled) = ([.press], isEnabled)
        return out
    }
}

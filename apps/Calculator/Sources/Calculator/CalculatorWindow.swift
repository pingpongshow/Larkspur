import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// The one window. Its size follows from what is in it.
final class CalculatorWindow {
    private(set) static var current: CalculatorWindow?
    /// It goes on where it was when the window opens again.
    static let engine = Engine()

    static func show(token: String? = nil) {
        if current == nil { current = CalculatorWindow() }
        current!.window.activate(token: token)
    }

    let window: Window
    private let engine = CalculatorWindow.engine, face = Face()
    private let modeButton = ToolbarButton(.calculator, tr("Mode")) {}, historyButton = ToolbarButton(.history, tr("History")) {}
    private var watching: [Observation] = []
    private var isSecond = false

    private init() {
        let size = Self.size(CalculatorSettings.now)
        let toolbar = Toolbar(trailing: [modeButton, historyButton])
        toolbar.showsTitle = false
        window = Window(title: tr("Calculator"), size: size, minimumSize: size, toolbar: toolbar)
        modeButton.menuOnPress = { Menu(MainMenu.modes()) }
        historyButton.action = { CalculatorSettings.store.change { $0.showsHistory.toggle() } }
        face.onKey = { [unowned self] in typed($0) }
        face.engine = engine
        face.history = HistoryPanel { [unowned self] entry in engine.put(entry.value); window.focus(face) }
        window.content.addSubview(Filling(face))
        window.onClose = { Self.current = nil }
        engine.onChange = { Self.current?.refresh() }
        engine.onResult = { entry in CalculatorSettings.store.change { s in s.history.insert(entry, at: 0); s.history = Array(s.history.prefix(CalculatorSettings.mostEntries)) } }
        settingsChanged()
        window.focus(face)
    }
    private static func size(_ s: CalculatorSettings) -> Size {
        let inner = Face.size(s.mode)
        return Size(inner.width + (s.showsHistory ? HistoryPanel.width : 0), inner.height)
    }
    func settingsChanged() {
        let now = CalculatorSettings.now
        engine.mode = now.mode
        if engine.numbers.usesDegrees != now.usesDegrees { engine.numbers.usesDegrees = now.usesDegrees }
        engine.setBits { ($0.base, $0.width, $0.isSigned) = (now.base, now.width, now.isSigned) }
        historyButton.isOn = now.showsHistory
        if face.mode != now.mode { face.show(now.mode) { [unowned self] in press($0) }; window.focus(face) }
        face.history.isHidden = !now.showsHistory
        face.history.show(now.history)
        window.resizeContent(to: Self.size(now))
        face.setNeedsLayout()
        refresh()
    }
    private func refresh() { face.refresh(isSecond) }

    private func press(_ key: Key) {
        switch key {
        case .second: isSecond.toggle(); refresh()
        case .degrees: CalculatorSettings.store.change { $0.usesDegrees.toggle() }
        default: engine.press(key)
        }
    }
    /// From the keyboard: the key on the screen lights up.
    private func typed(_ key: Key) {
        face.button(key)?.flash()
        press(key)
    }
}

/// Everything below the title bar.
final class Face: View {
    var engine: Engine!
    var history: HistoryPanel! { didSet { addSubview(history) } }
    var onKey: (Key) -> Void = { _ in }
    private(set) var mode: Mode?
    private var pad: Keypad?, display: Display?, converter: Converter?, bitField: BitField?, bases: SegmentedControl?, width: PopUpButton?, signed: Checkbox?
    private static let displayHeight = 84.0

    private static func keys(_ mode: Mode) -> (faces: [[KeyFace]], size: Size) {
        switch mode {
        case .basic: (KeyFace.basic, Size(50, 46))
        case .scientific: (KeyFace.scientific(false, degrees: true), Size(52, 42))
        case .programmer: (KeyFace.programmer, Size(56, 36))
        case .convert: (KeyFace.basic, Size(63, 42))
        }
    }
    static func size(_ mode: Mode) -> Size {
        let (faces, size) = keys(mode), pad = Keypad(faces, size: size) { _ in }.naturalSize()
        return Size(pad.width, pad.height + above(mode))
    }
    private static func above(_ mode: Mode) -> Double {
        switch mode { case .basic, .scientific: displayHeight; case .programmer: displayHeight + BitField.height + 44; case .convert: Converter.height + 14 }
    }

    func show(_ new: Mode, _ press: @escaping (Key) -> Void) {
        mode = new
        for view in [pad, display, converter, bitField, bases, width, signed] as [View?] { view?.removeFromSuperview() }
        (display, converter, bitField, bases, width, signed) = (nil, nil, nil, nil, nil, nil)
        if new == .convert {
            converter = Converter()
            for part in [converter!.source, converter!.target] { part.contextMenu = { [unowned self] in Menu([MenuItem(tr("Copy")) { [unowned self] in perform(.copy) }, MenuItem(tr("Paste")) { [unowned self] in perform(.paste) }]) } }
            addSubview(converter!)
        } else {
            display = Display()
            display!.contextMenu = { [unowned self] in Menu([MenuItem(tr("Copy")) { [unowned self] in perform(.copy) }, MenuItem(tr("Paste")) { [unowned self] in perform(.paste) }]) }
            addSubview(display!)
        }
        if new == .programmer {
            let all = [2, 8, 10, 16], widths = [8, 16, 32, 64]
            bases = SegmentedControl([tr("Bin"), tr("Oct"), tr("Dec"), tr("Hex")], selected: 2) { i in CalculatorSettings.store.change { $0.base = all[i] } }
            bases!.accessibilityLabel = tr("Base")
            width = PopUpButton(widths.map { tr("\($0) Bits") }) { i in CalculatorSettings.store.change { $0.width = widths[i] } }
            width!.accessibilityLabel = tr("Size")
            signed = Checkbox(tr("Signed")) { on in CalculatorSettings.store.change { $0.isSigned = on } }
            bitField = BitField { [unowned self] in engine.flip(bit: $0) }
            for view in [bases!, width!, signed!, bitField!] as [View] { addSubview(view) }
        }
        let (faces, size) = Self.keys(new)
        pad = Keypad(faces, size: size, press)
        addSubview(pad!)
        setNeedsLayout()
        window?.accessibilityNeedsUpdate()
    }
    func button(_ key: Key) -> KeyButton? { pad?.button(key) }

    func refresh(_ isSecond: Bool) {
        guard let mode, let engine else { return }
        if let display {
            (display.main, display.above, display.missing, display.isTrouble) = (engine.main, engine.above, engine.openCount, engine.state.trouble != nil)
            display.signs = [engine.memory == nil || mode == .basic ? nil : "M", mode == .scientific ? (engine.numbers.usesDegrees ? "Deg" : "Rad") : nil].compactMap { $0 }.joined(separator: "  ")
        }
        converter?.show(engine)
        if mode == .scientific {
            pad?.show(KeyFace.scientific(isSecond, degrees: engine.numbers.usesDegrees))
            button(.second)?.isOn = isSecond
            button(.memoryRead)?.isEnabled = engine.memory != nil
            button(.memoryClear)?.isEnabled = engine.memory != nil
        }
        if mode == .programmer {
            let bits = engine.bits
            (bitField!.width, bitField!.bits) = (bits.width, engine.lastBits)
            bases!.select([2, 8, 10, 16].firstIndex(of: bits.base)!)
            (width!.selected, signed!.state) = ([8, 16, 32, 64].firstIndex(of: bits.width)!, bits.isSigned ? .on : .off)
            pad?.enable { key in
                switch key {
                case .digit(let n): n < bits.base
                case .twoDigits(let d): d == "00" || bits.base == 16
                case .flipBytes: bits.width > 8
                case .flipWords: bits.width > 16
                default: true
                }
            }
        }
    }

    override func layout() {
        guard let mode else { return }
        let width = Self.size(mode).width, top = Self.above(mode), side = Keypad.margin
        display?.frame = Rect(0, 0, width, Self.displayHeight)
        converter?.frame = Rect(0, 0, width, top)
        if mode == .programmer {
            let y = Self.displayHeight, size = bases!.naturalSize(), popUp = self.width!.naturalSize(), box = signed!.naturalSize()
            bases!.frame = Rect(side, y, size.width, 28)
            self.width!.frame = Rect(width - side - popUp.width, y, popUp.width, 28)
            signed!.frame = Rect(width - side - popUp.width - 14 - box.width, y + 4, box.width, 20)
            bitField!.frame = Rect(side + 2, y + 40, width - 2 * side - 4, BitField.height)
        }
        pad?.frame = Rect(0, top, width, bounds.height - top)
        history.frame = Rect(width, 0, max(0, bounds.width - width), bounds.height)
    }

    // MARK: Keyboard

    override var acceptsFocus: Bool { true }
    override func keyDown(_ event: KeyEvent) -> Bool {
        guard event.modifiers.isSubset(of: .shift), let key = key(event) else { return false }
        onKey(key)
        return true
    }
    private func key(_ event: KeyEvent) -> Key? {
        switch event.key {
        case .returnKey: return .equals
        case .deleteBackward, .deleteForward: return .delete
        case .escape: return .clear
        default: break
        }
        let isProgrammer = mode == .programmer, isScientific = mode == .scientific
        guard let c = event.characters.first, event.characters.count == 1 else { return nil }
        if isProgrammer, let n = c.hexDigitValue, n < 16 { return n < engine.bits.base ? .digit(n) : nil }
        if let n = c.wholeNumberValue, n < 10 { return .digit(n) }
        if String(c) == Writing.point || c == "." || c == "," && Writing.point == "," { return isProgrammer ? nil : .point }
        switch c {
        case "+": return .op(.add)
        case "-", "−": return .op(.subtract)
        case "*", "×": return .op(.multiply)
        case "x" where !isScientific: return .op(.multiply)
        case "/", "÷", ":": return .op(.divide)
        case "=": return .equals
        case "%": return isProgrammer ? .op(.remainder) : .ending(.percent)
        case "(": return .open
        case ")": return .close
        case "^": return isProgrammer ? .op(.xor) : .op(.power)
        case "&" where isProgrammer: return .op(.and)
        case "|" where isProgrammer: return .op(.or)
        case "~" where isProgrammer: return .onesComplement
        case "<" where isProgrammer: return .op(.shiftLeft)
        case ">" where isProgrammer: return .op(.shiftRight)
        case "!" where !isProgrammer: return .ending(.factorial)
        case "e" where isScientific, "E" where isScientific: return .exponent
        case "p" where isScientific: return .pi
        case "s" where isScientific: return .function(.sin)
        case "c" where isScientific: return .function(.cos)
        case "t" where isScientific: return .function(.tan)
        case "l" where isScientific: return .function(.ln)
        case "r" where isScientific: return .function(.sqrt)
        default: return nil
        }
    }

    // MARK: Edit menu

    override func canPerform(_ command: EditCommand) -> Bool {
        switch command {
        case .copy, .paste: true
        case .undo: engine.canUndo
        case .redo: engine.canRedo
        case .delete: !engine.isClear
        default: false
        }
    }
    override func perform(_ command: EditCommand) {
        switch command {
        case .copy:
            if let converter { Clipboard.shared.copy(converter.copied) } else if !engine.copied.isEmpty { Clipboard.shared.copy(engine.copied) }
        case .paste: Clipboard.shared.readText { [weak self] text in if let self, let text, !engine.paste(text) { Sound.alert() } }
        case .undo: engine.undo()
        case .redo: engine.redo()
        case .delete: engine.press(.delete)
        default: break
        }
    }
}

extension Converter {
    /// Without groups, so that any program can read it.
    var copied: String {
        var text = result
        if let group = Writing.locale.groupingSeparator { text = text.replacingOccurrences(of: group, with: "") }
        return text.replacingOccurrences(of: "−", with: "-")
    }
}

import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

extension Symbol {
    static let straight = Symbol(path: "M4.5 15.5 L15.5 4.5")
    static let marker = Symbol(path: "M12.6 3.4 L16.6 7.4 L10.2 13.8 H6.2 V9.8 Z M6.2 13.8 L4.2 16 M10.2 16.6 H16.6")
    static let pen = Symbol(path: "M13.4 3.6 L16.4 6.6 L7 16 L3.6 16.4 L4 13 Z M11.4 5.6 L14.4 8.6")
    static let select = Symbol(path: "M4 6.5 V4 H6.5 M9 4 H11 M13.5 4 H16 V6.5 M16 9 V11 M16 13.5 V16 H13.5 M11 16 H9 M6.5 16 H4 V13.5 M4 11 V9")
    static let scribble = Symbol(path: "M3.5 12 C5 5 8 5 8 9 C8 14 11 15 12 10 C12.8 6.5 15 7 16.5 9")
    static let arrow = Symbol(path: "M4.5 15.5 L15.5 4.5 M9 4.5 H15.5 V11")
    static let box = Symbol(path: "M4 5 H16 V15 H4 Z")
    static let oval = Symbol(path: "M16.5 10 A6.5 5 0 1 1 3.5 10 A6.5 5 0 1 1 16.5 10")
    static let letter = Symbol(path: "M4.5 6.5 V4.5 H15.5 V6.5 M10 4.5 V15.5 M8 15.5 H12")
    static let cut = Symbol(path: "M6 2.8 V14 H17.2 M2.8 6 H14 V17.2")
    static let sketch = Symbol(path: "M3.5 13 C5.5 6 8.5 6 8.5 10 C8.5 14 11 14 12.5 9.5 M14.5 3 V7 M12.5 5 H16.5")
    static let shapes = Symbol(path: "M3.5 3.5 H11 V11 H3.5 Z M16.5 12.5 A4 4 0 1 1 8.5 12.5 A4 4 0 1 1 16.5 12.5")
    static let roundedBox = Symbol(path: "M7 5 H13 Q16 5 16 8 V12 Q16 15 13 15 H7 Q4 15 4 12 V8 Q4 5 7 5 Z")
    static let bubble = Symbol(path: "M6.5 4 H13.5 Q16.5 4 16.5 7 V10 Q16.5 13 13.5 13 H9 L5.5 16 L6 13 Q3.5 13 3.5 10 V7 Q3.5 4 6.5 4 Z")
    static let star = Symbol(path: "M10 3.2 L12 8 L17 8.3 L13.1 11.5 L14.4 16.4 L10 13.7 L5.6 16.4 L6.9 11.5 L3 8.3 L8 8 Z")
    static let polygon = Symbol(path: "M6.5 4 H13.5 L17 10 L13.5 16 H6.5 L3 10 Z")
    static let highlightBox = Symbol(path: "M3.5 6.5 H16.5 V13.5 H3.5 Z M6 9 H14 M6 11 H11")
    static let loupe = Symbol(path: "M14.5 8.5 A5.5 5.5 0 1 1 3.5 8.5 A5.5 5.5 0 1 1 14.5 8.5 M12.9 12.9 L16.8 16.8 M6.5 8.5 H11.5 M9 6 V11")
    static let wand = Symbol(path: "M4 16 L12 8 M12.5 3 V5.5 M16.5 7 H14 M15.4 4.1 L13.6 5.9 M9.5 4.1 L11 5.6 M15.4 9.9 L13.9 8.4")
    static let adjust = Symbol(path: "M3.5 6 H16.5 M3.5 10 H16.5 M3.5 14 H16.5 M7 4.2 V7.8 M13 8.2 V11.8 M9 12.2 V15.8")
    static let sign = Symbol(path: "M3 13.5 C4.5 9 6 5 7 6 C8 7 6 13 7.5 13 C9 13 9.5 9 10.5 9.5 C11.3 10 11 12.5 12 12.5 C13 12.5 14 11 15 11.5 M3 16 H17")
    static let note = Symbol(path: "M4 4 H16 V12 L12 16 H4 Z M12 16 V12 H16 M7 7.5 H13 M7 10 H11")
    static let shapeStyle = Symbol(path: "M3.5 5 H16.5 M3.5 9 H16.5 M3.5 13.5 H16.5")
    static let textStyle = Symbol(path: "M2.5 15 L6.5 5 L10.5 15 M4 11.5 H9 M16.5 15 V10.5 Q16.5 8.5 14.3 8.5 Q12.6 8.5 12 9.6 M16.5 12 Q12 11.6 12 13.6 Q12 15.2 13.8 15.2 Q15.8 15.2 16.5 13.4")
    /// Markup: a pen tip in a circle.
    static let markup = Symbol(path: "M17 10 A7 7 0 1 1 3 10 A7 7 0 1 1 17 10 M12.2 6.6 L13.4 7.8 L8.6 12.6 L6.9 13.1 L7.4 11.4 Z")
}
func color(_ hex: String) -> Color { Color(hex: UInt32(hex, radix: 16) ?? 0) }

/// A dot of a colour for a menu.
func dot(_ hex: String) -> Image? {
    Image(width: 32, height: 32, scale: 2) { $0.fill(Rect(2, 2, 12, 12), radius: 6, color(hex)); $0.stroke(Rect(2, 2, 12, 12), radius: 6, width: 0.5, Color(0, 0, 0, 0.25)) }
}
enum Inks {
    static let marks = [(tr("Yellow"), "ffd54a"), (tr("Green"), "9be36a"), (tr("Blue"), "8ecbff"), (tr("Pink"), "ffa3cb"), (tr("Purple"), "cbb2ff")]
    static let pens = [(tr("Red"), "ff3b30"), (tr("Orange"), "ff9500"), (tr("Yellow"), "ffcc00"), (tr("Green"), "34c759"), (tr("Blue"), "007aff"), (tr("Purple"), "af52de"), (tr("Black"), "000000"), (tr("White"), "ffffff")]
    static func menu(_ all: [(String, String)], _ now: String, _ choose: @escaping (String) -> Void) -> [MenuItem] {
        all.map { name, hex in let item = MenuItem(name, state: hex == now ? .on : .off) { choose(hex) }; item.image = dot(hex); return item }
    }
}

/// What can be drawn on a picture or the pages of a PDF document, and how: tools in groups on plates
/// in the middle, as in the Mac's Preview.
final class MarkupBar: View {
    static let height = 44.0
    private let desk: Desk, row: Stack
    private let select: ToolbarButton, sketch: ToolbarButton, pen: ToolbarButton, shapes: ToolbarButton, text: ToolbarButton, sign: ToolbarButton, note: ToolbarButton
    private let style: ToolbarButton, border: ToolbarButton, fill: ToolbarButton, font: ToolbarButton, crop: ToolbarButton, cropPlate: ToolbarCapsule
    private let wand: ToolbarButton, adjust: ToolbarButton
    static let shapeKinds: [(Symbol, String, Drawn.Kind)] = [
        (.straight, tr("Line", context: "shape"), .line), (.arrow, tr("Arrow"), .arrow), (.box, tr("Rectangle"), .box), (.roundedBox, tr("Rounded Rectangle"), .roundedBox),
        (.oval, tr("Oval"), .oval), (.bubble, tr("Speech Bubble"), .bubble), (.star, tr("Star"), .star), (.polygon, tr("Polygon"), .polygon), (.highlightBox, tr("Highlight", context: "shape"), .highlight), (.loupe, tr("Loupe"), .loupe),
    ]
    /// The shape drawn last, which the Shapes button draws again.
    private var shape = Drawn.Kind.box

    init(_ desk: Desk) {
        self.desk = desk
        select = ToolbarButton(.select, tr("Select")) {}
        sketch = ToolbarButton(.sketch, tr("Sketch")) {}
        pen = ToolbarButton(.scribble, tr("Draw")) {}
        shapes = ToolbarButton(.box, tr("Shapes")) {}
        text = ToolbarButton(.letter, tr("Text")) {}
        sign = ToolbarButton(.sign, tr("Sign")) {}
        note = ToolbarButton(.note, tr("Note")) {}
        style = ToolbarButton(.shapeStyle, tr("Shape Style")) {}
        border = ToolbarButton(.letter, tr("Border Color")) {}
        fill = ToolbarButton(.letter, tr("Fill Color")) {}
        font = ToolbarButton(.textStyle, tr("Text Style")) {}
        crop = ToolbarButton(.cut, tr("Crop")) {}
        wand = ToolbarButton(.wand, tr("Instant Alpha")) {}
        adjust = ToolbarButton(.adjust, tr("Adjust Color")) {}
        cropPlate = ToolbarCapsule([wand, adjust, crop])
        border.picture = { canvas, r, edge in
            let ring = Rect(r.x + r.width / 2 - 7.5, r.y + r.height / 2 - 7.5, 15, 15)
            canvas.stroke(ring.insetBy(1.5), radius: 6, width: 3, color(PreviewSettings.now.ink))
            canvas.stroke(ring, radius: 7.5, width: 0.5, edge.opacity(0.35))
        }
        fill.picture = { canvas, r, edge in
            let dot = Rect(r.x + r.width / 2 - 7.5, r.y + r.height / 2 - 7.5, 15, 15), hex = PreviewSettings.now.fill
            if hex.isEmpty {
                canvas.stroke(dot.insetBy(0.5), radius: 7, width: 1, edge.opacity(0.6))
                canvas.stroke(Shape("M\(dot.x + 3) \(dot.y + dot.height - 3) L\(dot.x + dot.width - 3) \(dot.y + 3)"), width: 1.4, Color(hex: 0xE5484D))
            } else {
                canvas.fill(dot, radius: 7.5, color(hex))
                canvas.stroke(dot, radius: 7.5, width: 0.5, edge.opacity(0.35))
            }
        }
        for button in [shapes, sign] { button.hasMenuIndicator = true }
        row = Stack(.horizontal, spacing: 8, insets: Insets(top: 6, left: 10, bottom: 6, right: 10), [
            Spacer(), ToolbarCapsule([select, sketch, pen]), ToolbarCapsule([shapes, text, sign, note]), ToolbarCapsule([style, border, fill, font]), cropPlate, Spacer(),
        ])
        super.init()
        addSubview(row)
        for (button, tool) in [(select, Desk.Tool.select), (sketch, .sketch), (pen, .draw(.pen)), (text, .draw(.text)), (note, .draw(.note))] {
            button.action = { [unowned self] in desk.tool = desk.tool == tool ? .select : tool; refresh() }
        }
        shapes.menuOnPress = { [unowned self] in
            Menu(Self.shapeKinds.map { symbol, name, kind in
                let item = MenuItem(name, state: desk.tool == .draw(kind) ? .on : .off) { [unowned self] in shape = kind; desk.tool = .draw(kind); refresh() }
                item.symbol = symbol
                return item
            })
        }
        sign.menuOnPress = { [unowned self] in signMenu() }
        style.menuOnPress = { [unowned self] in
            Menu([(tr("Hairline"), 1.0), (tr("Thin"), 2.0), (tr("Medium"), 4.0), (tr("Thick"), 8.0), (tr("Very Thick"), 14.0)].map { name, value in
                let item = MenuItem(name, state: PreviewSettings.now.width == value ? .on : .off) { [unowned self] in PreviewSettings.change { $0.width = value }; refresh(); desk.inkChanged() }
                item.image = Image(width: 64, height: 32, scale: 2) { $0.fill(Rect(2, 8 - min(6, value) / 2, 28, min(6, max(1, value))), radius: min(3, value / 2), Color(0.2, 0.2, 0.2)) }
                return item
            })
        }
        border.menuOnPress = { [unowned self] in Menu(Inks.menu(Inks.pens, PreviewSettings.now.ink) { [unowned self] hex in PreviewSettings.change { $0.ink = hex }; refresh(); desk.inkChanged() }) }
        fill.menuOnPress = { [unowned self] in
            let none = MenuItem(tr("No Fill"), state: PreviewSettings.now.fill.isEmpty ? .on : .off) { [unowned self] in PreviewSettings.change { $0.fill = "" }; refresh(); desk.inkChanged() }
            return Menu([none, .separator] + Inks.menu(Inks.pens, PreviewSettings.now.fill) { [unowned self] hex in PreviewSettings.change { $0.fill = hex }; refresh(); desk.inkChanged() })
        }
        font.menuOnPress = { [unowned self] in
            Menu([(tr("Automatic", context: "text size"), 0.0), (tr("Small"), 12.0), (tr("Medium"), 18.0), (tr("Large"), 28.0), (tr("Huge"), 44.0)].map { name, value in
                MenuItem(name, state: PreviewSettings.now.textSize == value ? .on : .off) { [unowned self] in PreviewSettings.change { $0.textSize = value }; refresh(); desk.inkChanged() }
            } + [.separator] + Inks.menu(Inks.pens, PreviewSettings.now.ink) { [unowned self] hex in PreviewSettings.change { $0.ink = hex }; refresh(); desk.inkChanged() })
        }
        crop.action = { desk.crop() }
        wand.action = { [unowned self] in desk.tool = desk.tool == .instantAlpha ? .select : .instantAlpha; refresh() }
        adjust.action = { if let picture = desk.picture { AdjustColorPanel.show(picture) } }
        refresh()
    }
    private func signMenu() -> Menu {
        let all = PreviewSettings.now.signatures
        var items: [MenuItem] = all.enumerated().map { i, signature in
            let item = MenuItem(all.count > 1 ? tr("Signature \(i + 1)") : tr("Signature")) { [unowned self] in desk.place(signature: signature.points, aspect: signature.aspect) }
            item.image = signature.image(height: 26)
            return item
        }
        if all.isEmpty { items.append(MenuItem(tr("No signatures yet"), isEnabled: false) {}) }
        items += [.separator, MenuItem(tr("Create Signature…")) { [unowned self] in if let window { SignatureWindow.show(on: window) { [weak self] in self?.refresh() } } }]
        if !all.isEmpty {
            items.append(MenuItem(tr("Delete Signature"), submenu: Menu(all.enumerated().map { i, signature in
                let item = MenuItem(all.count > 1 ? tr("Signature \(i + 1)") : tr("Signature")) { PreviewSettings.change { $0.signatures.remove(at: i) } }
                item.image = signature.image(height: 26)
                return item
            })))
        }
        return Menu(items)
    }
    func refresh() {
        let settings = PreviewSettings.now
        desk.ink = color(settings.ink)
        desk.width = settings.width
        desk.fill = settings.fill.isEmpty ? nil : color(settings.fill)
        desk.textSize = settings.textSize
        let can = desk.canDraw
        if case .draw(let kind) = desk.tool, Self.shapeKinds.contains(where: { $0.2 == kind }) { shape = kind }
        shapes.symbol = Self.shapeKinds.first { $0.2 == shape }?.0 ?? .box
        let isShape = if case .draw(let kind) = desk.tool { Self.shapeKinds.contains { $0.2 == kind } } else { false }
        for (button, isOn) in [(select, desk.tool == .select), (sketch, desk.tool == .sketch), (pen, desk.tool == .draw(.pen)), (shapes, isShape), (text, desk.tool == .draw(.text)), (note, desk.tool == .draw(.note))] {
            button.isOn = isOn
            button.isEnabled = can || button === select
        }
        for button in [sign, style, border, fill, font] { button.isEnabled = can; button.setNeedsDisplay() }
        // Notes belong to PDF documents; cutting to pictures.
        note.isHidden = desk.picture != nil
        cropPlate.isHidden = desk.picture == nil
        crop.isEnabled = desk.area != nil && can
        wand.isOn = desk.tool == .instantAlpha
        (wand.isEnabled, adjust.isEnabled) = (can, can)
        row.setNeedsLayout()
        setNeedsDisplay()
    }
    override func layout() { row.frame = bounds }
    override func windowActivityChanged() { setNeedsDisplay() }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, theme.titleBar)
        canvas.fill(Rect(0, bounds.height - 1, bounds.width, 1), theme.separator)
    }
    override var accessibility: Accessibility? { Accessibility(.toolbar, label: tr("Markup")) }
}

/// Signatures written with the mouse or trackpad, to put on documents.
struct Signature: Codable, Equatable {
    /// Each stroke's points from 0 to 1 across its box, x and y after each other.
    var strokes: [[Double]], aspect: Double
    var points: [[Point]] { strokes.map { flat in stride(from: 0, to: flat.count - 1, by: 2).map { Point(flat[$0], flat[$0 + 1]) } } }
    func image(height: Double) -> Image? {
        let width = min(140, height * aspect)
        return Image(width: Int(width * 2), height: Int(height * 2), scale: 2) { canvas in
            let one = Drawn(kind: .signature, points: [Point(1, 1), Point(width - 1, height - 1)], color: Color(0.1, 0.1, 0.1), width: 3, strokes: points)
            one.draw(canvas)
        }
    }
}

/// Where one signs, on a line, as on paper.
final class SignatureWindow {
    private static var open: SignatureWindow?
    private let window: Window, pad = Pad()
    static func show(on parent: Window, _ done: @escaping () -> Void) {
        open?.window.close()
        open = SignatureWindow(parent, done)
        open!.window.activate()
    }
    private init(_ parent: Window, _ done: @escaping () -> Void) {
        window = Window(title: tr("Create Signature"), size: Size(460, 300), kind: .sheet(on: parent))
        let hint = Label(tr("Sign your name on the line using the mouse or trackpad."), font: Font(size: 12), isSecondary: true, alignment: .center, maxLines: 2)
        let clear = Button(tr("Clear")) { [unowned self] in pad.strokes = [] }
        let cancel = Button(tr("Cancel")) { [unowned self] in window.close() }
        cancel.isCancel = true
        let finish = Button(tr("Done"), style: .prominent) { [unowned self] in
            guard let signature = pad.signature else { return Sound.alert() }
            PreviewSettings.change { $0.signatures.append(signature) }
            window.close()
            done()
        }
        pad.onChange = { finish.isEnabled = $0 }
        finish.isEnabled = false
        window.content.addSubview(Filling(Stack(.vertical, spacing: 12, insets: Insets(top: 16, left: 20, bottom: 16, right: 20), alignment: .fill, [
            hint, pad, Stack(.horizontal, spacing: 8, [clear, Spacer(), cancel, finish]),
        ])))
        finish.isDefault = true
        window.onClose = { [unowned self] in if Self.open === self { Self.open = nil } }
    }
    private final class Pad: View {
        var strokes: [[Point]] = [] { didSet { setNeedsDisplay(); onChange(!strokes.isEmpty); accessibilityChanged() } }
        var onChange: (Bool) -> Void = { _ in }
        override var acceptsMouse: Bool { true }
        override var cursor: CursorShape { .crosshair }
        override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 400, 170) }
        override func mouseDown(_ event: MouseEvent) { strokes.append([event.location]) }
        override func mouseDragged(_ event: MouseEvent) {
            guard var last = strokes.popLast() else { return }
            if let end = last.last, hypot(end.x - event.location.x, end.y - event.location.y) >= 1.5 { last.append(event.location) }
            strokes.append(last)
        }
        /// Fitted to its own box.
        var signature: Signature? {
            let all = strokes.flatMap { $0 }
            guard all.count > 3, let minX = all.map(\.x).min(), let maxX = all.map(\.x).max(), let minY = all.map(\.y).min(), let maxY = all.map(\.y).max() else { return nil }
            let w = max(1, maxX - minX), h = max(1, maxY - minY)
            return Signature(strokes: strokes.map { $0.flatMap { [($0.x - minX) / w, ($0.y - minY) / h] } }, aspect: w / h)
        }
        override func draw(_ canvas: Canvas) {
            canvas.fill(bounds, radius: 8, Color(1, 1, 1))
            canvas.stroke(bounds.insetBy(0.5), radius: 8, width: 1, theme.separator)
            let line = bounds.height * 0.72
            canvas.fill(Rect(24, line, bounds.width - 48, 1), Color(0, 0, 0, 0.3))
            canvas.draw(TextLayout("×", font: Font(size: 16), color: Color(0, 0, 0, 0.45)), at: Point(24, line - 22))
            for stroke in strokes where !stroke.isEmpty {
                var d = "M\(stroke[0].x) \(stroke[0].y)"
                for p in stroke.dropFirst() { d += " L\(p.x) \(p.y)" }
                if stroke.count == 1 { d += " L\(stroke[0].x + 0.1) \(stroke[0].y)" }
                canvas.stroke(Shape(d), width: 2.2, Color(0.08, 0.08, 0.1))
            }
        }
        override var accessibility: Accessibility? { Accessibility(.image, label: tr("Signature"), value: strokes.isEmpty ? tr("Empty", context: "signature") : tr("Signed", context: "signature")) }
    }
}

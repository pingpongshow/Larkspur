import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

extension Symbol {
    static let zoomIn = Symbol(path: "M13 8.5 A4.5 4.5 0 1 1 4 8.5 A4.5 4.5 0 1 1 13 8.5 M12 12 L16 16 M8.5 6.5 V10.5 M6.5 8.5 H10.5")
    static let zoomOut = Symbol(path: "M13 8.5 A4.5 4.5 0 1 1 4 8.5 A4.5 4.5 0 1 1 13 8.5 M12 12 L16 16 M6.5 8.5 H10.5")
    static let rotateLeft = Symbol(path: "M5 8.5 H15 V16.5 H5 Z M14 5.8 A4 4 0 0 0 7 4.6 M7.2 2.2 L6.6 5 L9.4 5.4")
    static let marker = Symbol(path: "M12.6 3.4 L16.6 7.4 L10.2 13.8 H6.2 V9.8 Z M6.2 13.8 L4.2 16 M10.2 16.6 H16.6")
    static let pen = Symbol(path: "M13.4 3.6 L16.4 6.6 L7 16 L3.6 16.4 L4 13 Z M11.4 5.6 L14.4 8.6")
    static let select = Symbol(path: "M4 6.5 V4 H6.5 M9 4 H11 M13.5 4 H16 V6.5 M16 9 V11 M16 13.5 V16 H13.5 M11 16 H9 M6.5 16 H4 V13.5 M4 11 V9")
    static let scribble = Symbol(path: "M3.5 12 C5 5 8 5 8 9 C8 14 11 15 12 10 C12.8 6.5 15 7 16.5 9")
    static let line = Symbol(path: "M4.5 15.5 L15.5 4.5")
    static let arrow = Symbol(path: "M4.5 15.5 L15.5 4.5 M9 4.5 H15.5 V11")
    static let box = Symbol(path: "M4 5 H16 V15 H4 Z")
    static let oval = Symbol(path: "M16.5 10 A6.5 5 0 1 1 3.5 10 A6.5 5 0 1 1 16.5 10")
    static let letter = Symbol(path: "M4.5 6.5 V4.5 H15.5 V6.5 M10 4.5 V15.5 M8 15.5 H12")
    static let cut = Symbol(path: "M6 2.8 V14 H17.2 M2.8 6 H14 V17.2")
}
func color(_ hex: String) -> Color { Color(hex: UInt32(hex, radix: 16) ?? 0) }

/// A dot of a colour for a menu.
func dot(_ hex: String) -> Image? {
    Image(width: 32, height: 32, scale: 2) { $0.fill(Rect(2, 2, 12, 12), radius: 6, color(hex)); $0.stroke(Rect(2, 2, 12, 12), radius: 6, width: 0.5, Color(0, 0, 0, 0.25)) }
}
enum Inks {
    static let marks = [("Yellow", "ffd54a"), ("Green", "9be36a"), ("Blue", "8ecbff"), ("Pink", "ffa3cb"), ("Purple", "cbb2ff")]
    static let pens = [("Red", "ff3b30"), ("Orange", "ff9500"), ("Yellow", "ffcc00"), ("Green", "34c759"), ("Blue", "007aff"), ("Purple", "af52de"), ("Black", "000000"), ("White", "ffffff")]
    static func menu(_ all: [(String, String)], _ now: String, _ choose: @escaping (String) -> Void) -> [MenuItem] {
        all.map { name, hex in let item = MenuItem(name, state: hex == now ? .on : .off) { choose(hex) }; item.image = dot(hex); return item }
    }
}

/// Which page one is at. Goes to another one.
final class PageButton: PressControl {
    var text = "" { didSet { if text != oldValue { setNeedsDisplay(); window?.toolbar?.setNeedsLayout(); accessibilityChanged() } } }
    var action: () -> Void = {}
    private var isHovered = false { didSet { setNeedsDisplay() } }
    private var layout: TextLayout { TextLayout(control: text, font: Font(size: 12, weight: 500), color: window?.isActive == true ? theme.text.opacity(0.75) : theme.secondaryText) }
    override init(frame: Rect = Rect(0, 0, 0, 0)) { super.init(frame: frame) }
    override func press() { action() }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(text.isEmpty ? 0 : (layout.width + 18).rounded(.up), 28) }
    override func mouseEntered() { isHovered = true }
    override func mouseExited() { isHovered = false }
    override var accessibility: Accessibility? { var element = Accessibility(.button, label: text.isEmpty ? nil : "Page " + text); element.actions = [.press]; return element }
    override func draw(_ canvas: Canvas) {
        if isHovered || isPressed { canvas.fill(bounds, radius: 6, theme.text.opacity(isPressed ? 0.14 : 0.06)) }
        let layout = layout
        canvas.draw(layout, at: Point((bounds.width - layout.width) / 2, (bounds.height - layout.height) / 2))
        drawFocusRing(canvas)
    }
}

/// What can be drawn on a picture, and how.
final class MarkupBar: View {
    static let height = 40.0
    private let desk: Desk, tools: [(ToolbarButton, Desk.Tool)], ink: ToolbarButton, width: ToolbarButton, crop: ToolbarButton, row: Stack
    init(_ desk: Desk) {
        self.desk = desk
        let all: [(Symbol, String, Desk.Tool)] = [(.select, "Select", .select), (.scribble, "Draw", .draw(.pen)), (.line, "Line", .draw(.line)), (.arrow, "Arrow", .draw(.arrow)), (.box, "Rectangle", .draw(.box)), (.oval, "Oval", .draw(.oval)), (.letter, "Text", .draw(.text))]
        tools = all.map { symbol, name, tool in (ToolbarButton(symbol, name) {}, tool) }
        ink = ToolbarButton(.letter, "Color") {}
        ink.picture = { canvas, r, edge in
            let dot = Rect(r.x + r.width / 2 - 7.5, r.y + r.height / 2 - 7.5, 15, 15)
            canvas.fill(dot, radius: 7.5, color(PreviewSettings.now.ink))
            canvas.stroke(dot, radius: 7.5, width: 1, edge.opacity(0.35))
        }
        width = ToolbarButton(.letter, "Thickness") {}
        width.picture = { canvas, r, color in
            for (y, height) in [(-6.5, 1.0), (-2.5, 2.0), (2.5, 4.0)] { canvas.fill(Rect(r.x + r.width / 2 - 7.5, r.y + r.height / 2 + y, 15, height), radius: height / 2, color) }
        }
        crop = ToolbarButton(.cut, "Crop") {}
        row = Stack(.horizontal, spacing: 4, insets: Insets(top: 6, left: 10, bottom: 6, right: 10), tools.map(\.0) + [Spacer(), ink, width, crop])
        super.init()
        addSubview(row)
        for (button, tool) in tools { button.action = { [unowned self] in desk.tool = desk.tool == tool ? .select : tool; refresh() } }
        ink.menuOnPress = { [unowned self] in Menu(Inks.menu(Inks.pens, PreviewSettings.now.ink) { hex in PreviewSettings.change { $0.ink = hex }; self.refresh(); desk.inkChanged() }) }
        width.menuOnPress = { [unowned self] in Menu([("Thin", 2.0), ("Medium", 4.0), ("Thick", 8.0), ("Very Thick", 14.0)].map { name, value in
            MenuItem(name, state: PreviewSettings.now.width == value ? .on : .off) { PreviewSettings.change { $0.width = value }; self.refresh(); desk.inkChanged() }
        }) }
        crop.action = { desk.crop() }
        refresh()
    }
    func refresh() {
        desk.ink = color(PreviewSettings.now.ink)
        desk.width = PreviewSettings.now.width
        let can = desk.picture?.canEdit == true
        for (button, tool) in tools { button.isOn = desk.tool == tool; button.isEnabled = can }
        ink.setNeedsDisplay()
        crop.isEnabled = desk.area != nil && can
        setNeedsDisplay()
    }
    override func layout() { row.frame = bounds }
    override func windowActivityChanged() { setNeedsDisplay() }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, theme.titleBar)
        canvas.fill(Rect(0, bounds.height - 1, bounds.width, 1), theme.separator)
    }
    override var accessibility: Accessibility? { Accessibility(.toolbar, label: "Markup") }
}

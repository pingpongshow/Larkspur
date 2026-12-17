import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// The row above rich text, as in TextEdit: the style of paragraphs, the font, its face and size,
/// the colours, bold and the like, alignment, line spacing and lists.
final class FormatBar: View {
    static let height = 36.0
    /// The text it works on.
    weak var text: RichTextView?

    private let styles = BarPopup(tr("Paragraph Styles"), symbol: "¶", width: 34)
    private let family = BarPopup(tr("Font Family"), width: 150), face = BarPopup(tr("Typeface"), width: 92), size = BarPopup(tr("Font Size"), width: 52)
    private let color = ColorWell(tr("Text Color"), isBackground: false), background = ColorWell(tr("Text Background Color"), isBackground: true)
    private let bold = StyleToggle(.bold), italic = StyleToggle(.italic), underline = StyleToggle(.underline), strike = StyleToggle(.strike)
    private let alignments: [StyleToggle] = [.init(.left), .init(.center), .init(.justified), .init(.right)]
    private let spacing = BarPopup(tr("Line and Paragraph Spacing"), symbol: "spacing", width: 40), lists = BarPopup(tr("Lists Bullets and Numbering"), symbol: "list", width: 40)
    private var groups: [[View]] { [[styles], [family, face, size], [color, background], [bold, italic, underline, strike], alignments, [spacing], [lists]] }

    override init(frame: Rect = Rect(0, 0, 0, 0)) {
        super.init(frame: frame)
        for group in groups { for v in group { addSubview(v) } }
        styles.menu = { [unowned self] in styleMenu() }
        family.menu = { [unowned self] in familyMenu() }
        face.menu = { [unowned self] in faceMenu() }
        size.menu = { [unowned self] in sizeMenu() }
        spacing.menu = { [unowned self] in spacingMenu() }
        lists.menu = { [unowned self] in listMenu() }
        color.onPick = { [unowned self] in text?.setColor($0); update() }
        background.onPick = { [unowned self] in text?.setBackground($0); update() }
        bold.action = { [unowned self] in text?.toggle(\.isBold); update() }
        italic.action = { [unowned self] in text?.toggle(\.isItalic); update() }
        underline.action = { [unowned self] in text?.toggle(\.isUnderlined); update() }
        strike.action = { [unowned self] in text?.toggle(\.isStruck); update() }
        for (k, a) in [RichText.Paragraph.Alignment.leading, .center, .justified, .trailing].enumerated() { alignments[k].action = { [unowned self] in text?.setAlignment(a); update() } }
    }
    override var accessibility: Accessibility? { Accessibility(.toolbar, label: tr("Format")) }

    /// Shows what the selection, or typing, has now.
    func update() {
        guard let text else { return }
        let s = text.currentStyle, p = text.currentParagraph
        family.title = text.family(p, s)
        face.title = Self.faceName(bold: s.isBold || (p.kind.level != nil), italic: s.isItalic)
        size.title = Self.number(text.pointSize(p, s))
        color.color = s.color.map { Color(hex: $0) }
        background.color = s.background.map { Color(hex: $0) }
        bold.isOn = text.has { $0.isBold }
        italic.isOn = text.has { $0.isItalic }
        underline.isOn = text.has { $0.isUnderlined }
        strike.isOn = text.has { $0.isStruck }
        for (k, a) in [RichText.Paragraph.Alignment.leading, .center, .justified, .trailing].enumerated() { alignments[k].isOn = p.alignment == a }
    }
    static func number(_ v: Double) -> String { v == v.rounded() ? "\(Int(v))" : String(format: "%.1f", v) }
    static func faceName(bold: Bool, italic: Bool) -> String {
        switch (bold, italic) {
        case (false, false): tr("Regular", context: "typeface")
        case (false, true): tr("Italic", context: "typeface")
        case (true, false): tr("Bold", context: "typeface")
        case (true, true): tr("Bold Italic", context: "typeface")
        }
    }

    // MARK: Menus

    static let kinds: [(RichText.Paragraph.Kind, String)] = [(.title, tr("Title")), (.heading, tr("Heading")), (.subheading, tr("Subheading")), (.body, tr("Body")), (.mono, tr("Monostyled"))]
    private func styleMenu() -> Menu {
        let now = text?.currentParagraph.kind
        return Menu(Self.kinds.map { kind, title in MenuItem(title, state: now == kind ? .on : .off) { [weak self] in self?.text?.setKind(kind); self?.update() } })
    }
    private func familyMenu() -> Menu {
        guard let text else { return Menu() }
        let now = text.family(text.currentParagraph, text.currentStyle)
        var names = Fonts.families
        if !names.contains(now) { names.insert(now, at: 0) }
        return Menu(names.map { name in MenuItem(name, state: name == now ? .on : .off) { [weak self] in self?.text?.setFont(name); self?.update() } })
    }
    private func faceMenu() -> Menu {
        guard let text else { return Menu() }
        let s = text.currentStyle
        return Menu([(false, false), (false, true), (true, false), (true, true)].map { b, i in
            MenuItem(Self.faceName(bold: b, italic: i), state: s.isBold == b && s.isItalic == i ? .on : .off) { [weak self] in
                self?.text?.setStyle { $0.isBold = b; $0.isItalic = i }
                self?.update()
            }
        })
    }
    static let sizes: [Double] = [9, 10, 11, 12, 13, 14, 18, 24, 36, 48, 64, 72, 96, 144, 288]
    private func sizeMenu() -> Menu {
        guard let text else { return Menu() }
        let now = text.pointSize(text.currentParagraph, text.currentStyle)
        let all = Set(Self.sizes + [now]).sorted()
        return Menu(all.map { v in MenuItem(Self.number(v), state: v == now ? .on : .off) { [weak self] in self?.text?.setSize(v); self?.update() } })
    }
    static let spacings: [Double] = [1, 1.15, 1.5, 2]
    private func spacingMenu() -> Menu {
        let now = text?.currentParagraph.spacing ?? 1
        return Menu(Self.spacings.map { v in MenuItem(String(format: v == 1 || v == 2 ? "%.1f" : "%g", v), state: abs(v - now) < 0.01 ? .on : .off) { [weak self] in self?.text?.setSpacing(v) } })
    }
    static let listKinds: [(RichText.Paragraph.Kind, String)] = [(.body, tr("None", context: "list")), (.bullet, "•  " + tr("Bullets")), (.dash, "–  " + tr("Dashes")), (.number, "1.  " + tr("Numbers", context: "list")), (.checklist, "○  " + tr("Checklist"))]
    private func listMenu() -> Menu {
        let now = text?.currentParagraph.kind
        return Menu(Self.listKinds.map { kind, title in
            MenuItem(title, state: now == kind || (kind == .body && now?.isList == false) ? .on : .off) { [weak self] in
                guard let text = self?.text else { return }
                if kind == .body { if text.currentParagraph.kind.isList { text.setKind(text.currentParagraph.kind) } } else { text.setKind(kind) }
                self?.update()
            }
        })
    }

    // MARK: Look

    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 600, Self.height) }
    override func layout() {
        var x = 10.0
        for (k, group) in groups.enumerated() {
            if k > 0 { x += 12 }
            for (j, v) in group.enumerated() {
                let w = v.naturalSize(forWidth: nil).width
                let gap = group.count > 1 && j > 0 && v is BarPopup ? 4.0 : 0
                x += gap
                let h = v.naturalSize(forWidth: nil).height
                v.frame = Rect(x, (bounds.height - h) / 2, w, h)
                // What does not fit is left out, from the end.
                v.isHidden = x + w > bounds.width - 6
                x += w
            }
        }
    }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, theme.titleBar)
        canvas.fill(Rect(0, bounds.height - 1, bounds.width, 1), theme.separator)
    }
    override func windowActivityChanged() { setNeedsDisplay() }
}

/// The font families that are there, by name.
enum Fonts {
    nonisolated(unsafe) private static var known: [String]?
    static var families: [String] {
        if let known { return known }
        let process = Process(), pipe = Pipe()
        (process.executableURL, process.arguments, process.standardOutput, process.standardError) = (URL(fileURLWithPath: "/usr/bin/fc-list"), ["--format", "%{family[0]}\\n"], pipe, FileHandle.nullDevice)
        var out = ""
        if (try? process.run()) != nil {
            out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
        }
        let names = Set(out.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix(".") })
        let sorted = names.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        known = sorted
        return sorted
    }
}

/// A small button that opens a menu, saying what is chosen.
final class BarPopup: PressControl {
    var menu: () -> Menu = { Menu() }
    var title = "" { didSet { if title != oldValue { setNeedsDisplay(); window?.accessibilityNeedsUpdate() } } }
    private let name: String, symbol: String?, width: Double
    private var cache = CachedText()
    private var isHovered = false { didSet { setNeedsDisplay() } }
    init(_ name: String, symbol: String? = nil, width: Double) { (self.name, self.symbol, self.width) = (name, symbol, width); super.init() }
    override func press() { menu().open(below: self) }
    override func mouseEntered() { isHovered = true }
    override func mouseExited() { isHovered = false }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(self.width, 24) }
    override var ringRadius: Double { 6 }
    override func draw(_ canvas: Canvas) {
        let r = bounds
        canvas.fill(r, radius: 6, theme.controlBackground.opacity(isPressed ? 0.7 : 1))
        canvas.stroke(r, radius: 6, width: 1, theme.fieldBorder)
        if isHovered || isPressed { canvas.fill(r, radius: 6, theme.text.opacity(isPressed ? 0.1 : 0.04)) }
        let arrow = Rect(r.width - 15, (r.height - 12) / 2, 12, 12)
        canvas.draw(.chevronUpDown, in: arrow, size: 11, weight: 1.5, theme.secondaryText)
        let inside = Rect(7, 0, r.width - 22, r.height)
        switch symbol {
        case "list":
            for k in 0..<3 {
                let y = inside.y + 7 + Double(k) * 5
                canvas.fill(Rect(inside.x + 1, y - 1, 2.5, 2.5), radius: 1.25, theme.text)
                canvas.fill(Rect(inside.x + 6, y - 0.5, inside.width - 7, 1.4), theme.text)
            }
        case "spacing":
            for k in 0..<3 { canvas.fill(Rect(inside.x + 7, inside.y + 7 + Double(k) * 5, inside.width - 8, 1.4), theme.text) }
            canvas.draw(.chevronUpDown, in: Rect(inside.x - 3, inside.y + 4, 10, 16), size: 10, weight: 1.4, theme.text)
        case let s?:
            cache.draw(s, in: inside, font: Font(size: 14, weight: 600), color: theme.text, alignment: .center, on: canvas)
        case nil:
            cache.draw(title, in: inside, font: Font(size: 12), color: isEnabled ? theme.text : theme.disabledText, on: canvas)
        }
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? {
        var out = Accessibility(.popUpButton, label: name, value: symbol == nil ? title : nil)
        (out.actions, out.opensMenu) = ([.press], true)
        return out
    }
}

/// Bold, italic and the like, or an alignment: on or off.
final class StyleToggle: PressControl {
    enum Kind { case bold, italic, underline, strike, left, center, justified, right }
    var action: () -> Void = {}
    var isOn = false { didSet { if isOn != oldValue { setNeedsDisplay(); window?.accessibilityNeedsUpdate() } } }
    private let kind: Kind
    private var cache = CachedText()
    init(_ kind: Kind) { self.kind = kind; super.init() }
    override func press() { action() }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(28, 24) }
    override var ringRadius: Double { 6 }
    var name: String {
        switch kind {
        case .bold: tr("Bold"); case .italic: tr("Italic"); case .underline: tr("Underline"); case .strike: tr("Strikethrough")
        case .left: tr("Align Left"); case .center: tr("Center"); case .justified: tr("Justify"); case .right: tr("Align Right")
        }
    }
    override func draw(_ canvas: Canvas) {
        let r = bounds
        if isOn { canvas.fill(r, radius: 6, theme.text.opacity(isPressed ? 0.24 : 0.16)) } else if isPressed { canvas.fill(r, radius: 6, theme.text.opacity(0.1)) }
        let ink = theme.text
        switch kind {
        case .bold, .italic, .underline, .strike:
            let letter = kind == .bold ? "B" : kind == .italic ? "I" : kind == .underline ? "U" : "S"
            var run = TextLayout.Run(0..<1, Font(size: 14, weight: kind == .bold ? 700 : 500, family: "Times New Roman, DejaVu Serif, serif"), ink)
            run.isItalic = kind == .italic
            run.isUnderlined = kind == .underline
            run.isStruck = kind == .strike
            let layout = TextLayout(Array(letter.utf16), [run], maxWidth: 40)
            canvas.draw(layout, at: Point((r.width - layout.width) / 2, (r.height - layout.height) / 2))
        default:
            // Lines as the alignment sets them.
            let widths = [12.0, 8, 12, 9]
            for (k, w) in widths.enumerated() {
                let full = 12.0, width = kind == .justified ? full : w
                let x0 = (r.width - full) / 2
                let x = kind == .left || kind == .justified ? x0 : kind == .right ? x0 + full - width : x0 + (full - width) / 2
                canvas.fill(Rect(x, 6.5 + Double(k) * 3.4, width, 1.5), ink)
            }
        }
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? {
        var out = Accessibility(.checkBox, label: name)
        (out.actions, out.toggle) = ([.press], isOn ? .on : .off)
        return out
    }
}

/// A colour to choose for letters or behind them, from a grid of colours.
final class ColorWell: PressControl {
    var color: Color? { didSet { if color != oldValue { setNeedsDisplay() } } }
    var onPick: (UInt32?) -> Void = { _ in }
    private let name: String, isBackground: Bool
    private var popover: Popover?
    init(_ name: String, isBackground: Bool) { (self.name, self.isBackground) = (name, isBackground); super.init() }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(38, 24) }
    override var ringRadius: Double { 6 }
    override func press() {
        let grid = Swatches(noneTitle: isBackground ? tr("No Color") : tr("Automatic", context: "text color")) { [weak self] picked in
            self?.popover?.close()
            self?.onPick(picked)
        }
        popover = Popover(grid, of: self, .below)
    }
    override func draw(_ canvas: Canvas) {
        let r = bounds
        canvas.fill(r, radius: 6, theme.controlBackground)
        canvas.stroke(r, radius: 6, width: 1, theme.fieldBorder)
        let well = Rect(5, 5, r.width - 22, r.height - 10)
        if let color { canvas.fill(well, radius: 3, color) } else if isBackground {
            canvas.stroke(well, radius: 3, width: 1, theme.secondaryText.opacity(0.6))
            canvas.fill(Rect(well.x + 1, well.y + well.height / 2 - 0.6, well.width - 2, 1.2), Color(hex: 0xE0443E))
        } else { canvas.fill(well, radius: 3, theme.text) }
        canvas.draw(.chevronDown, in: Rect(r.width - 15, (r.height - 11) / 2, 11, 11), size: 10, weight: 1.6, theme.secondaryText)
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? {
        var out = Accessibility(.button, label: name)
        out.actions = [.press]
        return out
    }
}

/// Colours in rows: greys, then each hue from light to dark.
final class Swatches: View {
    static let columns = 10, cell = 20.0, gap = 3.0, pad = 10.0
    static let colors: [UInt32] = {
        var out: [UInt32] = [0xFFFFFF, 0xE6E6E6, 0xCCCCCC, 0xB3B3B3, 0x999999, 0x808080, 0x666666, 0x4D4D4D, 0x333333, 0x000000]
        let hues: [Double] = [0, 25, 45, 60, 100, 160, 200, 220, 265, 310]
        for light in [0.88, 0.75, 0.6, 0.5, 0.38, 0.26] {
            for h in hues { out.append(hsl(h, light < 0.5 ? 0.75 : 0.85, light)) }
        }
        return out
    }()
    static func hsl(_ h: Double, _ s: Double, _ l: Double) -> UInt32 {
        let c = (1 - abs(2 * l - 1)) * s, x = c * (1 - abs((h / 60).truncatingRemainder(dividingBy: 2) - 1)), m = l - c / 2
        let (r, g, b): (Double, Double, Double) = switch h { case ..<60: (c, x, 0); case ..<120: (x, c, 0); case ..<180: (0, c, x); case ..<240: (0, x, c); case ..<300: (x, 0, c); default: (c, 0, x) }
        func byte(_ v: Double) -> UInt32 { UInt32(max(0, min(255, ((v + m) * 255).rounded()))) }
        return byte(r) << 16 | byte(g) << 8 | byte(b)
    }
    private let none: Button, cells: [Swatch]
    init(noneTitle: String, pick: @escaping (UInt32?) -> Void) {
        none = Button(noneTitle) { pick(nil) }
        cells = Self.colors.map { c in Swatch(c) { pick(c) } }
        super.init()
        addSubview(none)
        cells.forEach(addSubview)
    }
    private var rows: Int { (Self.colors.count + Self.columns - 1) / Self.columns }
    override func naturalSize(forWidth width: Double? = nil) -> Size {
        Size(Self.pad * 2 + Double(Self.columns) * (Self.cell + Self.gap) - Self.gap, Self.pad * 2 + Double(rows) * (Self.cell + Self.gap) + 34)
    }
    override func layout() {
        for (k, cell) in cells.enumerated() {
            cell.frame = Rect(Self.pad + Double(k % Self.columns) * (Self.cell + Self.gap), Self.pad + Double(k / Self.columns) * (Self.cell + Self.gap), Self.cell, Self.cell)
        }
        none.frame = Rect(Self.pad, bounds.height - Self.pad - 26, bounds.width - Self.pad * 2, 26)
    }
    override var accessibility: Accessibility? { Accessibility(.group, label: tr("Colors")) }

    final class Swatch: PressControl {
        let color: UInt32, action: () -> Void
        private var isHovered = false { didSet { setNeedsDisplay() } }
        init(_ color: UInt32, _ action: @escaping () -> Void) { (self.color, self.action) = (color, action); super.init() }
        override func press() { action() }
        override func mouseEntered() { isHovered = true }
        override func mouseExited() { isHovered = false }
        override var ringRadius: Double { 4 }
        override func draw(_ canvas: Canvas) {
            canvas.fill(bounds, radius: 4, Color(hex: color))
            canvas.stroke(bounds, radius: 4, width: 1, theme.text.opacity(0.12))
            if isHovered || isPressed { canvas.stroke(bounds.insetBy(-1, -1), radius: 5, width: 2, theme.accent) }
            drawFocusRing(canvas)
        }
        override var accessibility: Accessibility? {
            var a = Accessibility(.button, label: String(format: "#%06X", color))
            a.actions = [.press]
            return a
        }
    }
}

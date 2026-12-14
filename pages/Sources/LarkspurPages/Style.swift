import Foundation
import LarkspurKit

enum Length: Equatable { case auto, px(Double), percent(Double)
    /// `whole` is what percentages are of.
    func value(of whole: Double) -> Double? { switch self { case .auto: nil; case .px(let v): v; case .percent(let p): p / 100 * whole } }
}
struct Sides<T: Equatable>: Equatable { var top, right, bottom, left: T
    init(_ v: T) { (top, right, bottom, left) = (v, v, v, v) }
}

/// How an element looks. What is in a new one is what it takes over from the element around it.
struct Style {
    enum Display { case none, block, inline, inlineBlock, listItem, table, row, rows, cell, caption, flex }
    enum Space { case normal, pre, preWrap, preLine, nowrap }
    enum Vertical: Equatable { case baseline, top, middle, bottom, sub, sup }
    enum Side { case none, left, right, both }
    enum ListMark { case none, disc, circle, square, decimal, zero, lowerAlpha, upperAlpha, lowerRoman, upperRoman }
    enum Align { case start, left, right, center, justify }
    enum Case { case none, upper, lower, words, small }
    enum LineHeight: Equatable { case normal, times(Double), px(Double) }
    struct Border: Equatable { var width = 0.0, color: Color?, isShown = false, isDashed = false; var size: Double { isShown ? width : 0 } }

    // Taken over.
    var size = 16.0, families = "", weight = 400, isItalic = false
    var color = Color(0, 0, 0), align = Align.start, indent = Length.px(0), lineHeight = LineHeight.normal
    var space = Space.normal, letterCase = Case.none, spacing = 0.0, isUnderlined = false, isStruck = false
    /// Blocks go to the middle too, as with “align” in HTML.
    var centersBlocks = false
    var listMark = ListMark.disc, isRightToLeft = false, isHidden = false, borderSpacing = 2.0, isCollapsed = false
    /// Above the line, added up.
    var raise = 0.0
    /// Colours of its own were given, so it needs the background it was made for.
    var hasOwnColor = false

    // For each one anew.
    var display = Display.inline
    var background: Color?
    var margin = Sides(Length.px(0)), padding = Sides(Length.px(0)), border = Sides(Border()), radius = 0.0
    var width = Length.auto, height = Length.auto, minWidth = Length.px(0), maxWidth = Length.auto, maxHeight = Length.auto
    var vertical = Vertical.baseline, float = Side.none, clear = Side.none
    var breaksBefore = false, breaksAfter = false, staysWhole = false, clips = false, isBorderBox = false

    func inherited() -> Style {
        var s = self
        let n = Style()
        (s.display, s.background, s.margin, s.padding, s.border, s.radius) = (n.display, n.background, n.margin, n.padding, n.border, n.radius)
        (s.width, s.height, s.minWidth, s.maxWidth, s.maxHeight) = (n.width, n.height, n.minWidth, n.maxWidth, n.maxHeight)
        (s.vertical, s.float, s.clear, s.breaksBefore, s.breaksAfter, s.staysWhole, s.clips, s.isBorderBox) = (n.vertical, n.float, n.clear, false, false, false, false, false)
        return s
    }
    var isVisible: Bool { display != .none }

    // MARK: Reading values


    /// `em` is the size of the font, for lengths that go by it.
    static func length(_ v: String, em: Double, root: Double) -> Length? {
        let v = v.lowercased()
        if v == "auto" { return .auto }
        if v.hasPrefix("calc(") { return nil }
        let digits = v.prefix { $0.isNumber || $0 == "." || $0 == "-" || $0 == "+" }
        guard let n = Double(digits), n.isFinite, abs(n) < 1e6 else { return nil }
        switch v.dropFirst(digits.count) {
        case "", "px": return .px(n)
        case "%": return .percent(n)
        case "em": return .px(n * em)
        case "rem": return .px(n * root)
        case "ex", "ch": return .px(n * em / 2)
        case "pt": return .px(n * 4 / 3)
        case "pc": return .px(n * 16)
        case "in": return .px(n * 96)
        case "cm": return .px(n * 96 / 2.54)
        case "mm": return .px(n * 96 / 25.4)
        case "vw", "vh": return .percent(n)
        default: return nil
        }
    }
    static func fontSize(_ v: String, parent: Double, root: Double) -> Double? {
        let names = ["xx-small": 0.6, "x-small": 0.75, "small": 0.89, "medium": 1, "large": 1.2, "x-large": 1.5, "xx-large": 2, "xxx-large": 3]
        let l = v.lowercased()
        if let n = names[l] { return root * n }
        if l == "smaller" { return parent / 1.2 }
        if l == "larger" { return parent * 1.2 }
        return length(l, em: parent, root: root)?.value(of: parent).map { min(400, max(0, $0)) }
    }
    static func fontWeight(_ v: String, _ parent: Int) -> Int? {
        switch v.lowercased() { case "normal": 400; case "bold": 700; case "bolder": parent < 400 ? 400 : parent < 600 ? 700 : 900; case "lighter": parent < 600 ? 100 : parent < 800 ? 400 : 700; default: Int(v).flatMap { (1...1000).contains($0) ? $0 : nil } }
    }

    /// Takes over one declaration. The size of the font must have been set before all others, as lengths go by it.
    mutating func set(_ name: String, _ value: String, parent: Style, root: Double) {
        let v = value.lowercased()
        func length(_ t: String) -> Length? { Style.length(t, em: size, root: root) }
        func four(_ body: (String) -> Length?) -> Sides<Length>? {
            let p = StyleSheet.split(v, at: " ").map(body)
            guard (1...4).contains(p.count), !p.contains(where: { $0 == nil }) else { return nil }
            var s = Sides(p[0]!)
            if p.count > 1 { s.right = p[1]!; s.left = p[1]! }
            if p.count > 2 { s.bottom = p[2]! }
            if p.count > 3 { s.left = p[3]! }
            return s
        }
        switch name {
        case "display":
            switch v {
            case "none": display = .none
            case "inline": display = .inline
            case "inline-block", "inline-table", "inline-flex": display = .inlineBlock
            case "list-item": display = .listItem
            case "table": display = .table
            case "table-row": display = .row
            case "table-row-group", "table-header-group", "table-footer-group": display = .rows
            case "table-cell": display = .cell
            case "table-caption": display = .caption
            case "flex": display = .flex
            case "block", "grid", "flow-root": display = .block
            default: break
            }
        case "flex-direction", "flex-flow": if v.contains("column"), display == .flex { display = .block }
        case "color": if v == "inherit" { color = parent.color } else if let c = Style.color(v, current: parent.color) { color = c; hasOwnColor = true }
        case "background-color": if v == "inherit" { background = parent.background } else if let c = Style.color(v, current: color) { background = c.a > 0 ? c : nil }
        case "background":
            if v == "none" { background = nil }
            for p in StyleSheet.split(v, at: " ") { if let c = Style.color(p, current: color) { background = c.a > 0 ? c : nil; break } }
        case "font-weight": if let w = Style.fontWeight(v, parent.weight) { weight = w }
        case "font-style": isItalic = v == "italic" || v.hasPrefix("oblique") || v == "inherit" && parent.isItalic
        case "font-variant", "font-variant-caps": if v.contains("small-caps") { letterCase = .small } else if v == "normal", letterCase == .small { letterCase = .none }
        case "font-family": if v != "inherit" { families = Style.families(value) }
        case "text-align":
            centersBlocks = v == "-webkit-center"
            switch v { case "left", "-webkit-left": align = .left; case "right", "-webkit-right": align = .right; case "center", "-webkit-center": align = .center; case "justify": align = .justify; case "start", "initial": align = .start; case "end": align = isRightToLeft ? .left : .right; default: break }
        case "text-indent": if let l = length(v) { indent = l }
        case "text-decoration", "text-decoration-line": isUnderlined = v.contains("underline"); isStruck = v.contains("line-through")
        case "text-transform": switch v { case "uppercase": letterCase = .upper; case "lowercase": letterCase = .lower; case "capitalize": letterCase = .words; case "none": letterCase = .none; default: break }
        case "letter-spacing": spacing = v == "normal" ? 0 : length(v)?.value(of: size) ?? spacing
        case "line-height":
            if v == "normal" { lineHeight = .normal } else if let n = Double(v) { lineHeight = .times(n) } else if let l = length(v), let p = l.value(of: size) { lineHeight = .px(p) }
        case "white-space": switch v { case "normal": space = .normal; case "pre": space = .pre; case "pre-wrap", "break-spaces": space = .preWrap; case "pre-line": space = .preLine; case "nowrap": space = .nowrap; default: break }
        case "vertical-align":
            switch v { case "sub": vertical = .sub; case "super": vertical = .sup; case "top", "text-top": vertical = .top; case "middle": vertical = .middle; case "bottom", "text-bottom": vertical = .bottom; default: vertical = .baseline }
        case "list-style", "list-style-type":
            for p in v.split(separator: " ") {
                switch p { case "none": listMark = .none; case "disc": listMark = .disc; case "circle": listMark = .circle; case "square": listMark = .square; case "decimal": listMark = .decimal; case "decimal-leading-zero": listMark = .zero
                case "lower-alpha", "lower-latin": listMark = .lowerAlpha; case "upper-alpha", "upper-latin": listMark = .upperAlpha; case "lower-roman": listMark = .lowerRoman; case "upper-roman": listMark = .upperRoman; default: break }
            }
        case "direction": isRightToLeft = v == "rtl"
        case "visibility": isHidden = v == "hidden" || v == "collapse"
        case "opacity": if Double(v) == 0 { display = .none }
        case "float", "align-self": if name == "float" { float = v == "left" ? .left : v == "right" ? .right : .none }
        case "clear": clear = v == "left" ? .left : v == "right" ? .right : v == "both" ? .both : .none
        case "overflow", "overflow-y": clips = v == "hidden"
        case "box-sizing": isBorderBox = v == "border-box"
        case "margin": if let s = four(length) { margin = s }
        case "margin-top": if let l = length(v) { margin.top = l }
        case "margin-right", "margin-inline-end": if let l = length(v) { margin.right = l }
        case "margin-bottom": if let l = length(v) { margin.bottom = l }
        case "margin-left", "margin-inline-start": if let l = length(v) { margin.left = l }
        case "padding": if let s = four(length) { padding = s }
        case "padding-top": if let l = length(v) { padding.top = l }
        case "padding-right", "padding-inline-end": if let l = length(v) { padding.right = l }
        case "padding-bottom": if let l = length(v) { padding.bottom = l }
        case "padding-left", "padding-inline-start": if let l = length(v) { padding.left = l }
        case "width": if let l = length(v) { width = l }
        case "height": if let l = length(v) { height = l }
        case "min-width": if let l = length(v) { minWidth = l }
        case "max-width": if v == "none" { maxWidth = .auto } else if let l = length(v) { maxWidth = l }
        case "max-height": if v == "none" { maxHeight = .auto } else if let l = length(v) { maxHeight = l }
        case "border-spacing": if let l = length(String(v.split(separator: " ").first ?? "0"))?.value(of: 0) { borderSpacing = min(100, max(0, l)) }
        case "border-collapse": isCollapsed = v == "collapse"
        case "border-radius": if let l = length(String(v.split(separator: " ").first ?? "0")) { radius = max(0, l.value(of: 40) ?? 0) }
        case "border": var b = Border(); Style.read(value, into: &b, length, color, isNew: true); border = Sides(b)
        case "border-top": border.top = Border(); Style.read(value, into: &border.top, length, color, isNew: true)
        case "border-right": border.right = Border(); Style.read(value, into: &border.right, length, color, isNew: true)
        case "border-bottom": border.bottom = Border(); Style.read(value, into: &border.bottom, length, color, isNew: true)
        case "border-left": border.left = Border(); Style.read(value, into: &border.left, length, color, isNew: true)
        case "border-width", "border-color", "border-style":
            let p = StyleSheet.split(value, at: " ")
            guard !p.isEmpty else { return }
            let t = p[0], r = p.count > 1 ? p[1] : t, b = p.count > 2 ? p[2] : t, l = p.count > 3 ? p[3] : r
            Style.read(t, into: &border.top, length, color); Style.read(r, into: &border.right, length, color)
            Style.read(b, into: &border.bottom, length, color); Style.read(l, into: &border.left, length, color)
        case "border-top-width", "border-top-color", "border-top-style": Style.read(value, into: &border.top, length, color)
        case "border-right-width", "border-right-color", "border-right-style": Style.read(value, into: &border.right, length, color)
        case "border-bottom-width", "border-bottom-color", "border-bottom-style": Style.read(value, into: &border.bottom, length, color)
        case "border-left-width", "border-left-color", "border-left-style": Style.read(value, into: &border.left, length, color)
        case "page-break-before", "break-before": breaksBefore = ["always", "page", "left", "right", "recto", "verso"].contains(v)
        case "page-break-after", "break-after": breaksAfter = ["always", "page", "left", "right", "recto", "verso"].contains(v)
        case "page-break-inside", "break-inside": staysWhole = v.hasPrefix("avoid")
        case "font": font(value, parent: parent, root: root)
        default: break
        }
    }
    private mutating func font(_ value: String, parent: Style, root: Double) {
        let p = StyleSheet.split(value, at: " ")
        // All after the size is the name.
        guard let i = p.firstIndex(where: { Style.fontSize(String($0.split(separator: "/").first ?? ""), parent: parent.size, root: root) != nil && Int($0) == nil }) else { return }
        (weight, isItalic, lineHeight) = (400, false, .normal)
        for w in p[..<i] { let l = w.lowercased(); if l == "italic" || l == "oblique" { isItalic = true } else if l == "small-caps" { letterCase = .small } else if let n = Style.fontWeight(l, parent.weight) { weight = n } }
        if let slash = p[i].firstIndex(of: "/") { set("line-height", String(p[i][p[i].index(after: slash)...]), parent: parent, root: root) }
        let names = p[(i + 1)...].joined(separator: " ")
        if !names.isEmpty { families = Style.families(names) }
    }
    /// The size that a whole “font” gives.
    static func sizeInFont(_ value: String, parent: Double, root: Double) -> Double? {
        StyleSheet.split(value, at: " ").lazy.filter { Int($0) == nil }.compactMap { fontSize(String($0.split(separator: "/").first ?? ""), parent: parent, root: root) }.first
    }
    private static func read(_ value: String, into b: inout Border, _ length: (String) -> Length?, _ current: Color, isNew: Bool = false) {
        if isNew { b.width = 3 }
        for p in StyleSheet.split(value, at: " ") {
            switch p.lowercased() {
            case "none", "hidden": b.isShown = false
            case "solid", "double", "groove", "ridge", "inset", "outset": b.isShown = true; b.isDashed = false
            case "dashed", "dotted": b.isShown = true; b.isDashed = true
            case "thin": b.width = 1
            case "medium": b.width = 3
            case "thick": b.width = 5
            default: if let l = length(p)?.value(of: 0) { b.width = min(200, max(0, l)) } else if let c = color(p, current: current) { b.color = c }
            }
        }
    }

    /// Fonts that are not here are written with ones much like them.
    static func families(_ value: String) -> String {
        StyleSheet.split(value, at: ",").compactMap { one -> String? in
            let name = one.trimmingCharacters(in: CharacterSet(charactersIn: " \"'\n\t"))
            switch name.lowercased() {
            case "": return nil
            case "serif", "georgia", "times", "times new roman", "palatino", "palatino linotype", "book antiqua", "garamond", "cambria", "baskerville", "iowan old style", "charter": return "Noto Serif"
            case "monospace", "courier", "courier new", "consolas", "menlo", "monaco", "sf mono", "ui-monospace": return "JetBrains Mono"
            case "sans-serif", "arial", "helvetica", "helvetica neue", "verdana", "tahoma", "segoe ui", "roboto", "calibri", "trebuchet ms", "lucida grande", "geneva", "-apple-system", "blinkmacsystemfont", "system-ui", "ui-sans-serif", "sf pro text", "sf pro display": return "Inter"
            case "inherit", "initial": return nil
            default: return name.contains(",") ? nil : name
            }
        }.joined(separator: ",")
    }

    static func color(_ text: String, current: Color) -> Color? {
        let v = text.lowercased()
        if v.hasPrefix("#") {
            let h = Array(v.dropFirst())
            guard let n = UInt32(String(h), radix: 16) else { return nil }
            switch h.count {
            case 3, 4:
                let f = { (shift: UInt32) in Double(n >> shift & 15) / 15 }
                return h.count == 3 ? Color(f(8), f(4), f(0)) : Color(f(12), f(8), f(4), f(0))
            case 6: return Color(hex: n)
            case 8: return Color(hex: n >> 8, Double(n & 255) / 255)
            default: return nil
            }
        }
        if v == "transparent" { return Color(0, 0, 0, 0) }
        if v == "currentcolor" { return current }
        if let open = v.firstIndex(of: "("), v.hasSuffix(")") {
            let p = v[v.index(after: open)...].dropLast().split { $0 == "," || $0 == "/" || $0 == " " }.map { s in (Double(s.prefix { $0.isNumber || $0 == "." || $0 == "-" }) ?? 0, s.hasSuffix("%")) }
            guard p.count >= 3 else { return nil }
            let a = p.count > 3 ? min(1, max(0, p[3].1 ? p[3].0 / 100 : p[3].0)) : 1
            if v.hasPrefix("rgb") { let c = p.prefix(3).map { min(1, max(0, $0.1 ? $0.0 / 100 : $0.0 / 255)) }; return Color(c[0], c[1], c[2], a) }
            if v.hasPrefix("hsl") {
                let h = (p[0].0.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 30, s = min(1, max(0, p[1].0 / 100)), l = min(1, max(0, p[2].0 / 100))
                let f = { (n: Double) -> Double in let k = (n + h).truncatingRemainder(dividingBy: 12); return l - s * min(l, 1 - l) * max(-1, min(k - 3, 9 - k, 1)) }
                return Color(f(0), f(8), f(4), a)
            }
            return nil
        }
        return names[v].map { Color(hex: $0) }
    }
    private static let names: [String: UInt32] = ["aliceblue": 0xf0f8ff, "antiquewhite": 0xfaebd7, "aqua": 0x00ffff, "aquamarine": 0x7fffd4, "azure": 0xf0ffff, "beige": 0xf5f5dc, "bisque": 0xffe4c4, "black": 0x000000, "blanchedalmond": 0xffebcd, "blue": 0x0000ff, "blueviolet": 0x8a2be2, "brown": 0xa52a2a, "burlywood": 0xdeb887, "cadetblue": 0x5f9ea0, "chartreuse": 0x7fff00, "chocolate": 0xd2691e, "coral": 0xff7f50, "cornflowerblue": 0x6495ed, "cornsilk": 0xfff8dc, "crimson": 0xdc143c, "cyan": 0x00ffff, "darkblue": 0x00008b, "darkcyan": 0x008b8b, "darkgoldenrod": 0xb8860b, "darkgray": 0xa9a9a9, "darkgreen": 0x006400, "darkgrey": 0xa9a9a9, "darkkhaki": 0xbdb76b, "darkmagenta": 0x8b008b, "darkolivegreen": 0x556b2f, "darkorange": 0xff8c00, "darkorchid": 0x9932cc, "darkred": 0x8b0000, "darksalmon": 0xe9967a, "darkseagreen": 0x8fbc8f, "darkslateblue": 0x483d8b, "darkslategray": 0x2f4f4f, "darkslategrey": 0x2f4f4f, "darkturquoise": 0x00ced1, "darkviolet": 0x9400d3, "deeppink": 0xff1493, "deepskyblue": 0x00bfff, "dimgray": 0x696969, "dimgrey": 0x696969, "dodgerblue": 0x1e90ff, "firebrick": 0xb22222, "floralwhite": 0xfffaf0, "forestgreen": 0x228b22, "fuchsia": 0xff00ff, "gainsboro": 0xdcdcdc, "ghostwhite": 0xf8f8ff, "gold": 0xffd700, "goldenrod": 0xdaa520, "gray": 0x808080, "green": 0x008000, "greenyellow": 0xadff2f, "grey": 0x808080, "honeydew": 0xf0fff0, "hotpink": 0xff69b4, "indianred": 0xcd5c5c, "indigo": 0x4b0082, "ivory": 0xfffff0, "khaki": 0xf0e68c, "lavender": 0xe6e6fa, "lavenderblush": 0xfff0f5, "lawngreen": 0x7cfc00, "lemonchiffon": 0xfffacd, "lightblue": 0xadd8e6, "lightcoral": 0xf08080, "lightcyan": 0xe0ffff, "lightgoldenrodyellow": 0xfafad2, "lightgray": 0xd3d3d3, "lightgreen": 0x90ee90, "lightgrey": 0xd3d3d3, "lightpink": 0xffb6c1, "lightsalmon": 0xffa07a, "lightseagreen": 0x20b2aa, "lightskyblue": 0x87cefa, "lightslategray": 0x778899, "lightslategrey": 0x778899, "lightsteelblue": 0xb0c4de, "lightyellow": 0xffffe0, "lime": 0x00ff00, "limegreen": 0x32cd32, "linen": 0xfaf0e6, "magenta": 0xff00ff, "maroon": 0x800000, "mediumaquamarine": 0x66cdaa, "mediumblue": 0x0000cd, "mediumorchid": 0xba55d3, "mediumpurple": 0x9370db, "mediumseagreen": 0x3cb371, "mediumslateblue": 0x7b68ee, "mediumspringgreen": 0x00fa9a, "mediumturquoise": 0x48d1cc, "mediumvioletred": 0xc71585, "midnightblue": 0x191970, "mintcream": 0xf5fffa, "mistyrose": 0xffe4e1, "moccasin": 0xffe4b5, "navajowhite": 0xffdead, "navy": 0x000080, "oldlace": 0xfdf5e6, "olive": 0x808000, "olivedrab": 0x6b8e23, "orange": 0xffa500, "orangered": 0xff4500, "orchid": 0xda70d6, "palegoldenrod": 0xeee8aa, "palegreen": 0x98fb98, "paleturquoise": 0xafeeee, "palevioletred": 0xdb7093, "papayawhip": 0xffefd5, "peachpuff": 0xffdab9, "peru": 0xcd853f, "pink": 0xffc0cb, "plum": 0xdda0dd, "powderblue": 0xb0e0e6, "purple": 0x800080, "rebeccapurple": 0x663399, "red": 0xff0000, "rosybrown": 0xbc8f8f, "royalblue": 0x4169e1, "saddlebrown": 0x8b4513, "salmon": 0xfa8072, "sandybrown": 0xf4a460, "seagreen": 0x2e8b57, "seashell": 0xfff5ee, "sienna": 0xa0522d, "silver": 0xc0c0c0, "skyblue": 0x87ceeb, "slateblue": 0x6a5acd, "slategray": 0x708090, "slategrey": 0x708090, "snow": 0xfffafa, "springgreen": 0x00ff7f, "steelblue": 0x4682b4, "tan": 0xd2b48c, "teal": 0x008080, "thistle": 0xd8bfd8, "tomato": 0xff6347, "turquoise": 0x40e0d0, "violet": 0xee82ee, "wheat": 0xf5deb3, "white": 0xffffff, "whitesmoke": 0xf5f5f5, "yellow": 0xffff00, "yellowgreen": 0x9acd32, "windowtext": 0x000000, "window": 0xffffff]
}

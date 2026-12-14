import Foundation
import LarkspurKit

/// A part of a page that takes up room: a block with others in it, a table, a picture, or a paragraph.
final class Box {
    enum Kind { case block, table, row, cell, image(Picture), paragraph(Paragraph) }
    let kind: Kind
    var style: Style
    var children: [Box] = []
    var id: String?
    var mark: TextLayout?
    var isBody = false, isHeading = false, columns = 1, rows = 1
    var link: String?
    var widths: (min: Double, max: Double)?
    /// How big it was as a part of a line, for a width.
    var measured: (room: Double, size: Size, below: Double)?
    init(_ kind: Kind, _ style: Style) { (self.kind, self.style) = (kind, style) }
}
/// A picture whose size is known at once. What it shows may come later.
public final class PagePicture {
    public let size: Size
    public var image: Image?
    public init(_ image: Image? = nil, size: Size) { (self.image, self.size) = (image, size) }
}
final class Picture {
    let source: PagePicture?, alternative: String
    var size: Size? { source?.size }
    var image: Image? { source?.image }
    init(_ source: PagePicture?, _ alternative: String) { (self.source, self.alternative) = (source, alternative) }
}
final class Paragraph {
    var text: [UInt16] = []
    var runs: [TextLayout.Run] = []
    var links: [(range: Range<Int>, address: String)] = []
    /// What stands between the letters, such as small pictures.
    var atoms: [(at: Int, box: Box, size: Double)] = []
    var anchors: [(at: Int, id: String)] = []
    /// Where it begins in the text of the page.
    var start = 0
    var layout: TextLayout?
    var isHeading = false
}

/// Goes through the elements and makes boxes of them.
struct Builder {
    let sheet: StyleSheet, own: StyleSheet, options: Page.Options, loader: Page.Loader
    private(set) var text: [UInt16] = []
    private(set) var usesOwnColors = false, missesPictures = false
    private var count = 0
    private static let most = 150_000

    init(_ sheet: StyleSheet, _ options: Page.Options, _ loader: Page.Loader) { (self.sheet, self.options, self.loader) = (sheet, options, loader); own = Self.usual }

    private static let usual: StyleSheet = {
        let s = StyleSheet()
        s.add("""
        html,body,div,p,section,article,aside,header,footer,nav,main,figure,figcaption,address,blockquote,center,dl,dt,dd,fieldset,form,h1,h2,h3,h4,h5,h6,hr,pre,ul,ol,menu,dir,details,summary,hgroup,legend,body,search,svg{display:block}
        head,script,style,title,template,select,input,textarea,iframe,audio,video,link,meta,base,noembed,noframes,datalist,param,map,area,rp{display:none}
        body{margin:8px} p,dl,blockquote,figure,pre,ul,ol,menu,dir{margin-top:1em;margin-bottom:1em}
        blockquote,figure{margin-left:40px;margin-right:40px} blockquote[type=cite]{margin:0;padding-left:12px;border-left:2px solid #8e8ef0}
        h1{font-size:2em;margin:.67em 0} h2{font-size:1.5em;margin:.83em 0} h3{font-size:1.17em;margin:1em 0} h4{margin:1.33em 0} h5{font-size:.83em;margin:1.67em 0} h6{font-size:.67em;margin:2.33em 0}
        h1,h2,h3,h4,h5,h6,b,strong,th{font-weight:bold} i,em,cite,dfn,var,address{font-style:italic}
        u,ins{text-decoration:underline} s,strike,del{text-decoration:line-through} small{font-size:smaller} big{font-size:larger}
        sub{vertical-align:sub;font-size:.75em} sup{vertical-align:super;font-size:.75em}
        tt,code,kbd,samp,pre{font-family:monospace;font-size:.92em} pre{white-space:pre-wrap} pre code{font-size:1em} nobr{white-space:nowrap}
        ul,ol,menu,dir{padding-left:40px} ol{list-style:decimal} ul,menu,dir{list-style:disc} ul ul,ol ul{list-style:circle;margin:0} ul ul ul{list-style:square} ol ol,ul ol{margin:0} li{display:list-item} dd{margin-left:40px}
        hr{border-top:1px solid #9a9aa2;margin:.5em 0} mark{background:#ffe66b;color:#000} center{text-align:-webkit-center} a:link{text-decoration:underline}
        table{display:table;text-indent:0;border-spacing:2px} tr{display:table-row} thead,tbody,tfoot{display:table-row-group} td,th{display:table-cell;padding:1px;vertical-align:middle} th{text-align:center} caption{display:table-caption;text-align:center} col,colgroup{display:none}
        fieldset{border:1px solid #9a9aa2;padding:.5em 1em} button{display:inline-block;padding:2px 8px;border:1px solid #9a9aa2;border-radius:5px;text-align:center} rt{font-size:.6em}
        """)
        return s
    }()

    // MARK: Styles

    private mutating func style(of e: Element, in parent: Style) -> Style {
        var s = parent.inherited(), given: [StyleSheet.Declaration] = [], strong: [StyleSheet.Declaration] = []
        for r in own.rules(for: e) { given += r.declarations }
        let usual = given.count
        given += attributes(of: e)
        for r in sheet.rules(for: e) { for d in r.declarations { if d.isImportant { strong.append(d) } else { given.append(d) } } }
        if let t = e["style"] { for d in StyleSheet.declarations(t) { if d.isImportant { strong.append(d) } else { given.append(d) } } }
        given += strong
        let root = options.size
        // First the size, as the other lengths go by it.
        for d in given {
            if d.name == "font-size" { if let n = Style.fontSize(d.value, parent: parent.size, root: root) { s.size = n } }
            else if d.name == "font", let n = Style.sizeInFont(d.value, parent: parent.size, root: root) { s.size = n }
        }
        if let least = options.smallest, s.size > 2 { s.size = max(least, s.size) }
        // What is in the middle is the table, not what it says.
        if s.display == .inline, e.name == "table" || s.centersBlocks && given.contains(where: { $0.name == "display" && $0.value == "table" }), s.centersBlocks { (s.align, s.centersBlocks) = (.start, false) }
        var gaveColor = false
        for (i, d) in given.enumerated() {
            if options.ignoresColors, i >= usual, d.name.contains("color") || d.name == "background" {
                if d.name.hasPrefix("border") { s.set(d.name, d.value, parent: parent, root: root) }
                continue
            }
            if i >= usual { if options.ignoresFonts, d.name == "font-family" || d.name == "font" { continue }; if options.isJustified != nil, d.name == "text-align", d.value == "justify" || d.value == "left" { continue } }
            let before = s.hasOwnColor
            s.set(d.name, d.value, parent: parent, root: root)
            if i < usual { s.hasOwnColor = before } else if s.hasOwnColor, !before { usesOwnColors = true }
            if i >= usual, s.background != nil { usesOwnColors = true }
            if i >= usual, d.name == "color", d.value != "inherit" { gaveColor = true }
        }
        if e.name == "a", e["href"] != nil, !gaveColor { s.color = options.link }
        if options.ignoresColors, e.name == "mark" { s.background = nil }
        switch s.vertical {
        case .sup where s.display == .inline: s.raise = parent.raise + parent.size * 0.36
        case .sub where s.display == .inline: s.raise = parent.raise - parent.size * 0.16
        default: break
        }
        if s.float != .none, s.display == .inline || s.display == .inlineBlock { s.display = .block }
        // Nothing can be seen of it; it is how messages hide their first words.
        if s.clips, s.maxHeight == .px(0) || s.height == .px(0) { s.display = .none }
        if e["hidden"] != nil { s.display = .none }
        return s
    }
    /// What was said in the old way, without style sheets.
    private func attributes(of e: Element) -> [StyleSheet.Declaration] {
        guard !e.attributes.isEmpty || e.name == "td" || e.name == "th" else { return [] }
        var out: [StyleSheet.Declaration] = []
        func add(_ n: String, _ v: String) { out.append(.init(name: n, value: v, isImportant: false)) }
        func size(_ v: String) -> String? { let t = v.trimmingCharacters(in: .whitespaces); return t.hasSuffix("%") || t.hasSuffix("px") ? t : Double(t).map { "\($0)px" } }
        func color(_ v: String) -> String { v.count == 6 && UInt32(v, radix: 16) != nil ? "#" + v : v }
        if let v = e["bgcolor"] { add("background-color", color(v)) }
        if let v = e["dir"]?.lowercased() { add("direction", v); if v == "rtl", e["align"] == nil { add("text-align", "start") } }
        if let v = e["width"], ["table", "td", "th", "img", "image", "hr", "col"].contains(e.name), let l = size(v), l != "0.0px" { add("width", l) }
        if let v = e["height"], ["table", "td", "th", "tr", "img", "image"].contains(e.name), let l = size(v) { add("height", l) }
        if let v = e["align"]?.lowercased() {
            switch e.name {
            case "table", "img": if v == "left" || v == "right" { add("float", v) } else if v == "center" || v == "middle" { if e.name == "table" { add("margin-left", "auto"); add("margin-right", "auto") } else { add("vertical-align", "middle") } }
            default: add("text-align", v == "center" || v == "middle" ? "-webkit-center" : v)
            }
        }
        if let v = e["valign"]?.lowercased() { add("vertical-align", v) }
        if e["nowrap"] != nil { add("white-space", "nowrap") }
        if let v = e["clear"]?.lowercased() { add("clear", v == "all" ? "both" : v) }
        switch e.name {
        case "font":
            if let v = e["color"] { add("color", color(v)) }
            if let v = e["face"] { add("font-family", v) }
            if let v = e["size"], let n = Int(v) { let at = min(7, max(1, v.hasPrefix("+") || v.hasPrefix("-") ? 3 + n : n)); add("font-size", ["", "x-small", "small", "medium", "large", "x-large", "xx-large", "xxx-large"][at]) }
        case "body": if let v = e["text"] { add("color", color(v)) }
        case "table":
            if let v = e["cellspacing"], let l = size(v) { add("border-spacing", l) }
            if let v = e["border"], v != "0" { add("border", "\(Double(v) ?? 1)px solid #9a9aa2") }
        case "td", "th":
            var t = e.parent
            while let x = t, x.name != "table" { t = x.parent }
            if let v = t?["cellpadding"], let l = size(v) { add("padding", l) }
            if let v = t?["border"], v != "0" { add("border", "1px solid #9a9aa2") }
        case "img": if let v = e["border"], let l = size(v), v != "0" { add("border", "\(l) solid") }; if let v = e["hspace"], let l = size(v) { add("margin-left", l); add("margin-right", l) }
        case "ol": if let v = e["type"] { add("list-style", v == "a" ? "lower-alpha" : v == "A" ? "upper-alpha" : v == "i" ? "lower-roman" : v == "I" ? "upper-roman" : "decimal") }
        default: break
        }
        return out
    }

    // MARK: Boxes

    /// Letters and small things in one line after another, until a block comes.
    private final class Line {
        enum Piece { case text(String, Style, String?), atom(Element, Style, String?), break_(Style), anchor(String) }
        var pieces: [Piece] = []
    }

    mutating func build(_ root: Element) -> Box {
        var s = Style()
        (s.size, s.families, s.color) = (options.size, options.family, options.color)
        if options.isJustified == true { s.align = .justify }
        if let lang = root["lang"] ?? root["xml:lang"], ["ar", "he", "fa", "ur", "yi"].contains(String(lang.prefix(2)).lowercased()), root["dir"] == nil { s.isRightToLeft = true }
        let style = style(of: root, in: s)
        let box = Box(.block, style)
        let line = Line()
        fill(box, with: root, style, line, nil)
        flush(line, into: box)
        return box
    }

    private mutating func fill(_ box: Box, with e: Element, _ style: Style, _ line: Line, _ link: String?) {
        var number = Int(e["start"] ?? "") ?? 1
        for child in e.children {
            switch child {
            case .text(let t): line.pieces.append(.text(t, style, link))
            case .element(let c):
                count += 1
                guard count < Self.most else { return }
                let s = self.style(of: c, in: style)
                guard s.isVisible else { continue }
                let link = c.name == "a" ? c["href"].flatMap { $0.isEmpty ? nil : $0 } ?? link : link
                if s.display == .inline {
                    if let id = c["id"] ?? (c.name == "a" ? c["name"] : nil) { line.pieces.append(.anchor(id)) }
                    switch c.name {
                    case "br": line.pieces.append(.break_(s))
                    case "wbr": line.pieces.append(.text("\u{200B}", s, link))
                    case "img", "image": line.pieces.append(.atom(c, s, link))
                    case "q": line.pieces.append(.text("“", s, link)); fill(box, with: c, s, line, link); line.pieces.append(.text("”", s, link))
                    default: fill(box, with: c, s, line, link)
                    }
                } else if s.display == .inlineBlock {
                    line.pieces.append(.atom(c, s, link))
                } else {
                    flush(line, into: box)
                    let made = block(c, s, link)
                    if s.display == .listItem, s.listMark != .none {
                        if let v = c["value"].flatMap(Int.init) { number = v }
                        made.mark = mark(number, s)
                    }
                    if s.display == .listItem { number += 1 }
                    box.children.append(made)
                }
            }
        }
    }
    private mutating func block(_ e: Element, _ s: Style, _ link: String?) -> Box {
        if e.name == "img" || e.name == "image" { let b = picture(e, s); b.link = link; return b }
        let box: Box
        switch s.display {
        case .table, .flex: box = table(e, s, link)
        default:
            box = Box(.block, s)
            let line = Line()
            if s.display == .cell || s.display == .row || s.display == .rows { box.style.display = .block }
            fill(box, with: e, s, line, link)
            flush(line, into: box)
        }
        box.id = e["id"] ?? (e.name == "a" ? e["name"] : nil)
        box.isBody = e.name == "body"
        box.isHeading = e.name.count == 2 && e.name.first == "h" && e.name != "hr"
        if box.isHeading { markHeading(box) }
        return box
    }
    private func markHeading(_ b: Box) { for c in b.children { if case .paragraph(let p) = c.kind { p.isHeading = true } else { markHeading(c) } } }

    private mutating func table(_ e: Element, _ s: Style, _ link: String?) -> Box {
        let box = Box(.table, s)
        if s.display == .flex { (box.style.borderSpacing, box.style.isCollapsed) = (0, false) }
        var loose: Box?
        func cell(_ e: Element?, _ style: Style) -> Box { let c = Box(.cell, style); if let e { c.columns = min(100, max(1, Int(e["colspan"] ?? "") ?? 1)); c.rows = min(1000, max(1, Int(e["rowspan"] ?? "") ?? 1)); c.id = e["id"] }; return c }
        func row(_ parent: Style) -> Box { if let l = loose { return l }; var st = parent.inherited(); st.display = .row; let r = Box(.row, st); box.children.append(r); loose = r; return r }
        func walk(_ me: inout Builder, _ e: Element, _ style: Style, _ target: Box?) {
            for child in e.children {
                switch child {
                case .text(let t):
                    guard t.contains(where: { !$0.isWhitespace }) else { continue }
                    let c = cell(nil, style.inherited()), line = Line()
                    line.pieces.append(.text(t, style, link))
                    me.flush(line, into: c)
                    (target ?? row(style)).children.append(c)
                case .element(let x):
                    me.count += 1
                    guard me.count < Self.most else { return }
                    let st = me.style(of: x, in: style)
                    guard st.isVisible else { continue }
                    switch st.display {
                    case .rows where target == nil: loose = nil; walk(&me, x, st, nil); loose = nil
                    case .row where target == nil:
                        loose = nil
                        let r = Box(.row, st)
                        r.id = x["id"]
                        box.children.append(r)
                        walk(&me, x, st, r)
                    case .caption:
                        var c = st
                        c.display = .block
                        box.children.append(me.block(x, c, link))
                    case .cell:
                        let c = cell(x, st), line = Line()
                        me.fill(c, with: x, st, line, link)
                        me.flush(line, into: c)
                        (target ?? row(style)).children.append(c)
                        // Copied, the cells of a row are in one line.
                        if me.text.last == 10 { me.text[me.text.count - 1] = 9 }
                    default:
                        let c = cell(nil, style.inherited())
                        c.style.width = st.width
                        var inside = st
                        if st.display == .inline || st.display == .inlineBlock { inside.display = .block }
                        if case .percent = st.width { inside.width = .auto }
                        c.style.vertical = .top
                        c.children.append(me.block(x, inside, x.name == "a" ? x["href"] ?? link : link))
                        (target ?? row(style)).children.append(c)
                    }
                }
            }
            if target != nil, me.text.last == 9 { me.text[me.text.count - 1] = 10 }
        }
        walk(&self, e, s, nil)
        return box
    }

    private mutating func picture(_ e: Element, _ s: Style) -> Box {
        let address = e["src"] ?? e["href"] ?? ""
        let found = address.isEmpty ? nil : loader.picture(address)
        if case .blocked? = found { missesPictures = true }
        var source: PagePicture?
        if case .picture(let p)? = found { source = p }
        return Box(.image(Picture(source, (e["alt"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines))), s)
    }

    private mutating func flush(_ line: Line, into box: Box) {
        let pieces = line.pieces
        line.pieces = []
        guard !pieces.isEmpty else { return }
        let p = Paragraph()
        var isAfterSpace = true, has = false, first: Style?, inside: [(Element, Style, String?)] = []
        func run(_ units: [UInt16], _ s: Style, _ link: String?) -> Bool {
            guard !units.isEmpty else { return false }
            let from = p.text.count
            p.text += units
            var r = TextLayout.Run(from..<p.text.count, Font(size: s.letterCase == .small ? s.size * 0.82 : s.size, weight: s.weight, family: Self.family(s.families, options.family)), s.isHidden ? Color(0, 0, 0, 0) : s.color)
            (r.isItalic, r.isUnderlined, r.isStruck, r.raise, r.spacing) = (s.isItalic, s.isUnderlined, s.isStruck, s.raise, s.spacing)
            if s.display == .inline { r.background = s.background }
            r.lineHeight = height(s)
            if let last = p.runs.last, last.box == nil, last.range.upperBound == from, same(last, r) { p.runs[p.runs.count - 1].range = last.range.lowerBound..<p.text.count } else { p.runs.append(r) }
            if let link { if let l = p.links.last, l.address == link, l.range.upperBound == from { p.links[p.links.count - 1].range = l.range.lowerBound..<p.text.count } else { p.links.append((from..<p.text.count, link)) } }
            return true
        }
        func same(_ a: TextLayout.Run, _ b: TextLayout.Run) -> Bool { var c = a; c.range = b.range; return c == b }
        /// Spaces at the end of a line are none.
        func trim() {
            while p.text.last == 32, let r = p.runs.last, r.box == nil {
                p.text.removeLast()
                if r.range.count == 1 { p.runs.removeLast() } else { p.runs[p.runs.count - 1].range = r.range.lowerBound..<p.text.count }
                if let l = p.links.last, l.range.upperBound > p.text.count { if l.range.count == 1 { p.links.removeLast() } else { p.links[p.links.count - 1].range = l.range.lowerBound..<p.text.count } }
            }
        }
        for piece in pieces {
            switch piece {
            case .anchor(let id): p.anchors.append((p.text.count, id))
            case .break_(let s):
                if first == nil { first = s }
                if s.space == .normal || s.space == .nowrap { trim() }
                _ = run([10], s, nil)
                (isAfterSpace, has) = (true, true)
            case .atom(let e, let s, let link):
                if first == nil { first = s }
                let box = e.name == "img" || e.name == "image" ? picture(e, s) : Box(.block, s)
                // A dot that only counts who reads it.
                if case .image(let i) = box.kind, case .px(let w) = s.width, w <= 2 || i.size.map({ $0.width <= 2 }) ?? false { continue }
                if case .image(let i) = box.kind, i.image == nil, i.alternative.isEmpty, s.width == .auto { continue }
                box.link = link
                let at = p.text.count
                p.text.append(0xFFFC)
                p.runs.append(TextLayout.Run(at..<at + 1, Font(size: s.size, family: options.family), s.color))
                if let link { p.links.append((at..<at + 1, link)) }
                p.atoms.append((at, box, s.size))
                if case .block = box.kind { inside.append((e, s, link)) } else { inside.append((e, s, nil)) }
                (isAfterSpace, has) = (false, true)
            case .text(let t, let s, let link):
                var units: [UInt16] = []
                units.reserveCapacity(t.utf16.count)
                let keeps = s.space == .pre || s.space == .preWrap
                for u in t.utf16 {
                    let isSpace = u == 32 || u == 10 || u == 9 || u == 13 || u == 12
                    if !isSpace { units.append(u); isAfterSpace = false; has = true; continue }
                    if keeps { if u == 9 { units += [32, 32, 32, 32] } else if u != 13 { units.append(u) }; has = true; isAfterSpace = u == 10; continue }
                    if s.space == .preLine, u == 10 { units.append(10); isAfterSpace = true; has = true; continue }
                    if !isAfterSpace { units.append(32); isAfterSpace = true }
                }
                if units.contains(where: { $0 != 32 }) || first == nil && keeps, first == nil || !has { first = s }
                if s.letterCase != .none, !units.isEmpty {
                    let w = String(decoding: units, as: UTF16.self)
                    units = Array((s.letterCase == .upper || s.letterCase == .small ? w.uppercased() : s.letterCase == .lower ? w.lowercased() : w.capitalized).utf16)
                }
                _ = run(units, s, link)
            }
        }
        guard has else {
            // Nothing to see, but places in it may be looked for.
            if let a = p.anchors.first { let e = Box(.block, box.style.inherited()); e.style.display = .block; e.id = a.id; box.children.append(e) }
            return
        }
        trim()
        // One break at the end only ends the line.
        if p.text.count > 1, p.text.last == 10, let r = p.runs.last { p.text.removeLast(); if r.range.count == 1 { p.runs.removeLast() } else { p.runs[p.runs.count - 1].range = r.range.lowerBound..<p.text.count } }
        // A line with nothing but a break is one empty line, and not two.
        if p.text == [10] { p.text = [32] }
        p.start = text.count
        text += p.text
        text.append(10)
        for (i, (e, s, link)) in inside.enumerated() {
            let atom = p.atoms[i].box
            guard case .block = atom.kind else { continue }
            let l = Line()
            atom.id = e["id"]
            fill(atom, with: e, s, l, link)
            flush(l, into: atom)
        }
        var style = box.style.inherited()
        style.display = .block
        let made = Box(.paragraph(p), style)
        box.children.append(made)
    }
    /// One that is here comes before those that only might be.
    private static func family(_ names: String, _ usual: String) -> String { names.isEmpty ? usual : names + "," + usual }
    /// The reader's choice is for running text. Large letters, such as an initial that reaches over several lines, keep to what the book says.
    private func height(_ s: Style) -> Double {
        let own = Self.ownHeight(s)
        guard let h = options.lineHeight else { return own }
        return s.size <= options.size * 1.5 ? h : own > 0 ? min(h, max(0.8, own)) : min(h, 1.25)
    }
    private static func ownHeight(_ s: Style) -> Double { switch s.lineHeight { case .normal: 0; case .times(let n): n; case .px(let p): s.size > 0 ? p / s.size : 0 } }

    private func mark(_ n: Int, _ s: Style) -> TextLayout? {
        let t: String = switch s.listMark {
        case .none: ""
        case .disc: "•"
        case .circle: "◦"
        case .square: "▪"
        case .decimal: "\(n)."
        case .zero: n < 10 ? "0\(n)." : "\(n)."
        case .lowerAlpha: Self.letters(n) + "."
        case .upperAlpha: Self.letters(n).uppercased() + "."
        case .lowerRoman: Self.roman(n).lowercased() + "."
        case .upperRoman: Self.roman(n) + "."
        }
        var r = TextLayout.Run(0..<t.utf16.count, Font(size: s.size, weight: s.weight, family: Self.family(s.families, options.family)), s.color)
        r.lineHeight = height(s)
        return TextLayout(Array(t.utf16), [r], maxWidth: 1000)
    }
    static func letters(_ n: Int) -> String {
        guard n > 0 else { return String(n) }
        var n = n, out = ""
        while n > 0 { out = String(UnicodeScalar(UInt8(97 + (n - 1) % 26))) + out; n = (n - 1) / 26 }
        return out
    }
    static func roman(_ n: Int) -> String {
        guard (1...3999).contains(n) else { return String(n) }
        var n = n, out = ""
        for (v, s) in [(1000, "M"), (900, "CM"), (500, "D"), (400, "CD"), (100, "C"), (90, "XC"), (50, "L"), (40, "XL"), (10, "X"), (9, "IX"), (5, "V"), (4, "IV"), (1, "I")] { while n >= v { out += s; n -= v } }
        return out
    }
}

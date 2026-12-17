import Foundation
import LarkspurKit

/// A page of HTML, laid out for a width. It runs nothing and loads nothing by itself: what else it needs
/// it asks its loader for, which decides what there is.
public final class Page {
    public struct Options: Equatable {
        public var width = 600.0
        /// Of usual text. Everything else goes by it.
        public var size = 16.0, family = "Noto Serif"
        public var color = Color(0, 0, 0), link = Color(hex: 0x0A60D8)
        public var ignoresColors = false, ignoresFonts = false
        /// In place of what the page says.
        public var lineHeight: Double?, isJustified: Bool?
        /// Text is never smaller than this.
        public var smallest: Double?
        public var isDark = false
        /// No picture is higher, so that it fits on one page.
        public var tallest = 1e6
        /// The space around everything, in place of the page's own.
        public var margin: Double?
        public init() {}
    }
    public enum Found { case picture(PagePicture), blocked, missing }
    public struct Loader {
        public var picture: (String) -> Found
        public var style: (String) -> String?
        public init(picture: @escaping (String) -> Found = { _ in .missing }, style: @escaping (String) -> String? = { _ in nil }) { (self.picture, self.style) = (picture, style) }
    }

    struct Text {
        var layout: TextLayout, at: Point, start: Int, length: Int, paragraph: Paragraph, from: Int, height: Double
        var rect: Rect { Rect(at.x, at.y, max(layout.width, 1), height) }
    }
    enum Item {
        case nothing
        case fill(Rect, Color, Double)
        case border(Rect, Sides<Style.Border>, Double, Color)
        case text(Text)
        case mark(TextLayout, Point)
        case picture(Rect, Picture, Double, String?)
    }
    private(set) var items: [Item] = []
    /// All its text, in UTF-16 units. Paragraphs end with a line break, cells with a tab.
    public private(set) var units: [UInt16] = []
    public private(set) var height = 0.0
    /// Wider than it should be if something doesn't fit.
    public private(set) var width = 0.0
    /// It has colours that go together, so it should be shown on white.
    public private(set) var usesOwnColors = false
    /// There are pictures that were not loaded.
    public private(set) var missesPictures = false
    private var anchors: [String: Double] = [:], anchorOffsets: [String: Int] = [:]
    /// What must not be cut by the end of a page.
    private var solids: [(top: Double, bottom: Double, isHeading: Bool)] = []
    private var forced: [Double] = []
    private let options: Options

    public convenience init(html: String, isXML: Bool = false, options: Options = Options(), loader: Loader = Loader()) {
        self.init(HTMLParser.parse(html, isXML: isXML), options: options, loader: loader)
    }
    public init(_ root: Element, options: Options = Options(), loader: Loader = Loader()) {
        self.options = options
        let sheet = StyleSheet()
        func collect(_ e: Element, _ depth: Int) {
            for c in e.elements {
                if c.name == "style" || c.name == "link" {
                    if let media = c["media"], !StyleSheet.applies(media.lowercased(), options.width, options.isDark) { continue }
                    if c.name == "style" { sheet.add(c.text, width: options.width, isDark: options.isDark) }
                    else if (c["rel"] ?? "").lowercased() == "stylesheet", let a = c["href"], let css = loader.style(a) { sheet.add(css, width: options.width, isDark: options.isDark) }
                } else { collect(c, depth + 1) }
            }
        }
        collect(root, 0)
        var builder = Builder(sheet, options, loader)
        let box = builder.build(root)
        (units, usesOwnColors, missesPictures) = (builder.text, builder.usesOwnColors, builder.missesPictures)
        if let m = options.margin {
            box.style.margin = Sides(.px(0))
            box.style.padding = Sides(.px(m))
            for b in box.children where b.isBody { b.style.margin = Sides(.px(0)) }
        }
        flow = Flow()
        place(box, x: 0, width: options.width)
        flush()
        height = max(flow.y, flow.floats.map(\.rect).map { $0.y + $0.height }.max() ?? 0)
        for i in items { switch i { case .text(let t): width = max(width, t.at.x + t.layout.width); case .fill(let r, _, _), .border(let r, _, _, _), .picture(let r, _, _, _): width = max(width, r.x + r.width); default: break } }
        solids.sort { $0.top < $1.top }
        forced.sort()
    }

    // MARK: Layout

    /// Where the next thing goes.
    private struct Flow {
        var y = 0.0
        /// The space asked for below the last thing, which goes together with what the next one wants above it.
        var pending = 0.0
        /// Blocks that have begun, and where the first thing in them is.
        var tops: [Double?] = []
        var floats: [(rect: Rect, isLeft: Bool)] = []
    }
    private var flow = Flow()

    private func flush() {
        flow.y += flow.pending
        flow.pending = 0
        for i in flow.tops.indices where flow.tops[i] == nil { flow.tops[i] = flow.y }
    }
    private func add(margin m: Double) {
        let p = flow.pending
        flow.pending = m >= 0 && p >= 0 ? max(m, p) : m < 0 && p < 0 ? min(m, p) : m + p
    }
    /// The room beside what stands at the sides, and down to where it stays that way.
    private func room(_ x: Double, _ width: Double, at y: Double) -> (left: Double, right: Double, until: Double) {
        var (l, r, b) = (x, x + width, Double.infinity)
        for f in flow.floats where f.rect.y <= y + 0.01 && f.rect.y + f.rect.height > y + 0.01 {
            if f.isLeft { l = max(l, f.rect.x + f.rect.width) } else { r = min(r, f.rect.x) }
            b = min(b, f.rect.y + f.rect.height)
        }
        return (l, r, b)
    }
    private func clear(_ side: Style.Side) {
        guard side != .none else { return }
        let bottom = flow.floats.filter { side == .both || $0.isLeft == (side == .left) }.map { $0.rect.y + $0.rect.height }.max() ?? 0
        if bottom > flow.y + flow.pending { flow.pending = 0; flow.y = bottom }
    }
    private func px(_ l: Length, _ whole: Double) -> Double { l.value(of: whole) ?? 0 }
    /// What is beside the content: padding and border.
    private func sides(_ s: Style, _ whole: Double) -> Sides<Double> {
        var o = Sides(0.0)
        (o.top, o.right) = (max(0, px(s.padding.top, whole)) + s.border.top.size, max(0, px(s.padding.right, whole)) + s.border.right.size)
        (o.bottom, o.left) = (max(0, px(s.padding.bottom, whole)) + s.border.bottom.size, max(0, px(s.padding.left, whole)) + s.border.left.size)
        return o
    }
    private func anchor(_ id: String?, above: Double) { if let id, anchors[id] == nil { anchors[id] = flow.y + max(flow.pending, above) } }

    private func place(_ b: Box, x: Double, width: Double) {
        clear(b.style.clear)
        if b.style.breaksBefore { flush(); forced.append(flow.y) }
        defer { if b.style.breaksAfter { flush(); forced.append(flow.y) } }
        if b.style.float != .none { return float(b, x: x, width: width) }
        anchor(b.id, above: px(b.style.margin.top, width))
        switch b.kind {
        case .paragraph(let p): paragraph(p, b.style, x: x, width: width)
        case .image:
            let m = b.style.margin
            add(margin: px(m.top, width))
            flush()
            let r = room(x, width, at: flow.y), size = pictureSize(b, r.right - r.left)
            let spare = max(0, r.right - r.left - size.width)
            let at = m.left == .auto && m.right == .auto ? spare / 2 : m.left == .auto ? spare : px(m.left, width)
            picture(b, Rect(r.left + at, flow.y, size.width, size.height))
            flow.y += size.height
            add(margin: px(m.bottom, width))
        case .table: table(b, x: x, width: width)
        case .block, .row, .cell: block(b, x: x, width: width)
        }
    }

    private func float(_ b: Box, x: Double, width: Double) {
        // It stands where the text is now, at the side.
        let w = min(width, max(b.style.width == .auto ? 0 : 1, outerWidth(b, width)))
        var y = flow.y + flow.pending
        while true {
            let r = room(x, width, at: y)
            if r.right - r.left >= w - 0.5 || !r.until.isFinite { break }
            y = r.until
        }
        let r = room(x, width, at: y), isLeft = b.style.float == .left
        let size = inside(b, x: isLeft ? r.left : r.right - w, y: y, width: w)
        flow.floats.append((Rect(isLeft ? r.left : r.right - w, y, w, size), isLeft))
        for i in flow.tops.indices where flow.tops[i] == nil { flow.tops[i] = y }
    }
    /// Lays out a box by itself, with its margins, and returns its height.
    @discardableResult private func inside(_ b: Box, x: Double, y: Double, width: Double) -> Double {
        let old = flow
        flow = Flow()
        flow.y = y
        let s = b.style
        // Its width is found already, and it stands by itself.
        b.style.width = isTable(b) ? .px(max(0, width - px(s.margin.left, width) - px(s.margin.right, width))) : .auto
        b.style.maxWidth = .auto
        b.style.float = .none
        place(b, x: x, width: width)
        b.style = s
        flow.y += max(0, flow.pending)
        let bottom = max(flow.y, flow.floats.map { $0.rect.y + $0.rect.height }.max() ?? 0)
        flow = old
        return max(0, bottom - y)
    }
    private func isTable(_ b: Box) -> Bool { if case .table = b.kind { true } else if case .image = b.kind { true } else { false } }

    private func block(_ b: Box, x: Double, width: Double) {
        let s = b.style, e = sides(s, width)
        var (ml, mr) = (px(s.margin.left, width), px(s.margin.right, width))
        var w = width - ml - mr
        if let g = s.width.value(of: width) { w = min(g + (s.isBorderBox ? 0 : e.left + e.right), max(g, 1e5)) }
        if let m = s.maxWidth.value(of: width) { w = min(w, m + (s.isBorderBox ? 0 : e.left + e.right)) }
        if let m = s.minWidth.value(of: width) { w = max(w, m) }
        w = max(e.left + e.right, w)
        let spare = width - ml - mr - w
        if spare > 0 {
            if s.margin.left == .auto, s.margin.right == .auto { ml += spare / 2 } else if s.margin.left == .auto { ml += spare; mr = 0 }
        }
        add(margin: px(s.margin.top, width))
        let paints = s.background != nil || s.border != Sides(Style.Border())
        let place1 = items.count
        if paints { items.append(.nothing) }
        flow.tops.append(nil)
        let begins = s.height.value(of: 0) ?? 0
        if e.top > 0 || begins > 0 && paints { flush(); flow.y += e.top }
        if let mark = b.mark {
            let isRTL = s.isRightToLeft
            let first = flow.y + flow.pending, at = items.count
            items.append(.nothing)
            children(b, x: x + ml + e.left, width: w - e.left - e.right)
            // On the line of the first words.
            var baseline: Double?
            for i in items[(at + 1)...] { if case .text(let t) = i { baseline = t.at.y + t.layout.baseline; break } }
            let markY = baseline.map { $0 - mark.baseline } ?? first
            if baseline == nil { flush(); flow.y = max(flow.y, first + mark.height) }
            let gap = s.size * 0.5
            items[at] = .mark(mark, Point(isRTL ? x + ml + w + gap : x + ml - mark.width - gap, markY))
        } else { children(b, x: x + ml + e.left, width: w - e.left - e.right) }
        if e.bottom > 0 { flush(); flow.y += e.bottom }
        let top = flow.tops.removeLast()
        if begins > 0 {
            let whole = begins + (s.isBorderBox ? 0 : e.top + e.bottom), t = top ?? flow.y + flow.pending
            if flow.y < t + whole { if top == nil { flush() } else { flow.pending = 0 }; flow.y = t + whole }
        }
        if paints, let top = top ?? (begins > 0 ? flow.y - begins : nil) {
            let r = Rect(x + ml, top, w, flow.y - top)
            paint(s, r, at: place1)
            if b.children.isEmpty, e.top + e.bottom > 0 { solids.append((top, flow.y, false)) }
        }
        add(margin: px(s.margin.bottom, width))
    }
    private func children(_ b: Box, x: Double, width: Double) {
        for c in b.children {
            if b.style.centersBlocks, c.style.margin.left != .auto, c.style.float == .none {
                var can = true
                if case .paragraph = c.kind { can = false }
                if case .block = c.kind, c.style.width == .auto { can = false }
                if can { let s = c.style; c.style.margin.left = .auto; c.style.margin.right = .auto; place(c, x: x, width: width); c.style = s; continue }
            }
            place(c, x: x, width: width)
        }
    }
    private func paint(_ s: Style, _ r: Rect, at i: Int) {
        guard r.height > 0, r.width > 0 else { return }
        let hasBorder = s.border.top.size + s.border.right.size + s.border.bottom.size + s.border.left.size > 0
        if let b = s.background { items[i] = .fill(r, b, s.radius); if hasBorder { items.insert(.border(r, s.border, s.radius, s.color), at: i + 1) } }
        else if hasBorder { items[i] = .border(r, s.border, s.radius, s.color) }
    }

    // MARK: Pictures

    private func pictureSize(_ b: Box, _ room: Double) -> Size {
        guard case .image(let p) = b.kind else { return Size(0, 0) }
        let s = b.style
        var natural = p.size ?? Size(0, 0)
        if p.size == nil { natural = p.alternative.isEmpty ? Size(0, 0) : Size(min(room, 160), 40) }
        let shape = natural.width > 0 ? natural.height / natural.width : 0
        var w = s.width.value(of: room), h: Double? = if case .px(let v) = s.height { v } else { nil }
        if w == nil, h == nil { (w, h) = (natural.width, natural.height) }
        else if w == nil { w = shape > 0 ? h! / shape : natural.width }
        else if h == nil { h = p.size == nil ? min(natural.height, 40) : w! * shape }
        var size = Size(max(0, w!), max(0, h!))
        func limit(_ most: Double) { if size.width > most { size = Size(most, size.width > 0 ? size.height * most / size.width : 0) } }
        if let m = s.maxWidth.value(of: room) { limit(max(0, m)) }
        limit(max(room, 1))
        // The line that it stands on reaches below it a little.
        let tallest = min(options.tallest - options.size * 0.8, { if case .px(let v) = s.maxHeight { v } else { .infinity } }())
        if size.height > tallest { size = Size(size.width * tallest / size.height, tallest) }
        return size
    }
    private func picture(_ b: Box, _ r: Rect) {
        guard case .image(let p) = b.kind, r.width > 0, r.height > 0 else { return }
        items.append(.picture(r, p, b.style.radius, b.link))
        if b.style.border != Sides(Style.Border()) { items.append(.border(r, b.style.border, b.style.radius, b.style.color)) }
        solids.append((r.y, r.y + r.height, false))
    }

    // MARK: Paragraphs

    private func paragraph(_ p: Paragraph, _ s: Style, x: Double, width: Double) {
        flush()
        let width = max(1, width)
        var from = 0
        let indent = px(s.indent, width)
        // Small things in it are laid out first, as their size decides how the lines go.
        var rest = 0
        while from < p.text.count || rest == 0 && p.text.isEmpty {
            rest += 1
            var r = room(x, width, at: flow.y)
            // Too narrow beside it.
            let least = min(width, max(40, flow.floats.isEmpty ? 0 : widths(p, s).min))
            while r.right - r.left < least, r.until.isFinite { flow.y = r.until; r = room(x, width, at: flow.y) }
            let w = max(1, r.right - r.left), isWhole = from == 0
            var layout = lay(p, s, from..<p.text.count, w, indent: isWhole ? indent : 0)
            var to = p.text.count
            if r.until.isFinite, flow.y + layout.height > r.until {
                let lines = layout.lines
                let shift = isWhole && indent > 0 ? 1 : 0
                if let k = lines.firstIndex(where: { flow.y + $0.top >= r.until - 2 }), k > 0 {
                    to = min(p.text.count, max(from + 1, from + lines[k].range.lowerBound - shift))
                    layout = lay(p, s, from..<to, w, indent: isWhole ? indent : 0, goesOn: true)
                }
            }
            let shift = isWhole && indent > 0 ? 1 : 0
            var lines = layout.lines, height = layout.height
            // The last one is only there for the one before to be set like all others.
            if to < p.text.count, s.align == .justify, lines.count > 1 { lines.removeLast(); height = lines.last!.top + lines.last!.height }
            emit(p, layout, lines, height, at: Point(r.left, flow.y), from: from, count: to - from, shift: shift)
            flow.y += height
            from = to
            if rest > 200 { break }
        }
    }
    /// A part of a paragraph. Space at its start stands for an indent, as one more character.
    private func lay(_ p: Paragraph, _ s: Style, _ part: Range<Int>, _ width: Double, indent: Double, goesOn: Bool = false) -> TextLayout {
        let isWhole = part.lowerBound == 0 && part.upperBound == p.text.count
        if isWhole, let l = p.layout, p.atoms.isEmpty, indent <= 0 { l.setWidth(width); return l }
        let add = part.lowerBound == 0 && indent > 0 ? 1 : 0
        var text = add == 1 ? [0xFFFC] : [UInt16](), runs: [TextLayout.Run] = []
        text += p.text[part]
        if add == 1, let f = p.runs.first { var r = TextLayout.Run(0..<1, f.font, f.color); r.box = (Size(indent, 1), 0); r.lineHeight = f.lineHeight; runs.append(r) }
        for r in p.runs where r.range.lowerBound < part.upperBound && r.range.upperBound > part.lowerBound {
            var n = r
            n.range = max(r.range.lowerBound, part.lowerBound) - part.lowerBound + add..<min(r.range.upperBound, part.upperBound) - part.lowerBound + add
            if let a = p.atoms.first(where: { $0.at == r.range.lowerBound && r.range.count == 1 }) {
                let z = atomSize(a.box, width)
                let v = a.box.style.vertical
                var below = z.below
                if v == .middle { below = z.size.height / 2 - a.size * 0.27 } else if v == .top { below = max(0, z.size.height - a.size * 0.8) } else if v == .bottom { below = a.size * 0.2 }
                n.box = (z.size, below)
            }
            runs.append(n)
        }
        if goesOn, s.align == .justify, let f = p.runs.first {
            var r = TextLayout.Run(text.count..<text.count + 1, f.font, f.color)
            r.box = (Size(width, 1), 0)
            text.append(0xFFFC)
            runs.append(r)
        }
        let a: TextAlignment = s.align == .center ? .center : s.align == .left ? .left : .leading
        let l = TextLayout(text, runs, alignment: a, isJustified: s.align == .justify, isRightToLeft: s.isRightToLeft, isRight: s.align == .right, wraps: s.space != .nowrap && s.space != .pre, maxWidth: width)
        if isWhole, p.atoms.isEmpty, add == 0 { p.layout = l }
        return l
    }
    private func atomSize(_ b: Box, _ room: Double) -> (size: Size, below: Double) {
        let m = b.style.margin, across = px(m.left, room) + px(m.right, room), down = px(m.top, room) + px(m.bottom, room)
        if case .image = b.kind { let z = pictureSize(b, room - across); return (Size(z.width + across, z.height + down), px(m.bottom, room)) }
        if let m = b.measured, m.room == room { return (m.size, m.below) }
        let w = min(room, outerWidth(b, room))
        let old = (items, solids, forced, anchors, anchorOffsets)
        items = []
        let h = inside(b, x: 0, y: 0, width: w)
        var last: Double?
        for i in items { if case .text(let t) = i { let lines = t.layout.lines; last = max(last ?? 0, t.at.y + (lines.last?.baseline ?? t.layout.baseline)) } }
        (items, solids, forced, anchors, anchorOffsets) = old
        let below = last.map { max(0, h - $0) } ?? 0
        b.measured = (room, Size(w, h), below)
        return (Size(w, h), below)
    }
    private func emit(_ p: Paragraph, _ layout: TextLayout, _ lines: [TextLayout.Line], _ height: Double, at point: Point, from: Int, count: Int, shift: Int) {
        for a in p.anchors where a.at >= from && (a.at < from + count || from + count == p.text.count) {
            let c = count > 0 ? layout.caret(at: min(count, a.at - from) + shift) : Rect(0, 0, 0, 0)
            if anchors[a.id] == nil { anchors[a.id] = point.y + c.y; anchorOffsets[a.id] = p.start + a.at }
        }
        items.append(.text(Text(layout: layout, at: point, start: p.start + from, length: count, paragraph: p, from: shift, height: height)))
        for l in lines { solids.append((point.y + l.top, point.y + l.top + l.height, p.isHeading)) }
        for a in p.atoms where a.at >= from && a.at < from + count {
            guard let r = layout.rects(for: a.at - from + shift..<a.at - from + shift + 1).first else { continue }
            // The place it got is as wide, but as high as the line.
            let z = a.box.measured.map { ($0.size, $0.below) } ?? atomSize(a.box, max(1, r.width))
            let line = lines.first { r.y + r.height / 2 >= $0.top - 1 && r.y + r.height / 2 <= $0.top + $0.height + 1 } ?? lines.first
            let v = a.box.style.vertical, w = r.width
            let h = { if case .image = a.box.kind { return self.atomSize(a.box, max(w, 1)).size.height }; return z.0.height }()
            var below = z.1
            if v == .middle { below = h / 2 - a.size * 0.27 } else if v == .top { below = max(0, h - a.size * 0.8) } else if v == .bottom { below = a.size * 0.2 }
            let top = point.y + (line?.baseline ?? 0) + below - h
            let m = a.box.style.margin
            if case .image = a.box.kind {
                let l = px(m.left, w), t = px(m.top, w)
                picture(a.box, Rect(point.x + r.x + l, top + t, max(0, w - l - px(m.right, w)), max(0, h - t - px(m.bottom, w))))
            } else { inside(a.box, x: point.x + r.x, y: top, width: w) }
        }
    }

    // MARK: How wide things want to be

    private func widths(_ p: Paragraph, _ s: Style) -> (min: Double, max: Double) {
        guard !p.text.isEmpty else { return (0, 0) }
        if p.atoms.isEmpty {
            let l = p.layout ?? lay(p, s, 0..<p.text.count, 1e5, indent: 0)
            let w = l.widths
            // Lines end by themselves at breaks, so the longest of them counts.
            l.setWidth(1e5)
            return (w.narrowest, max(l.width, w.narrowest))
        }
        var least = 0.0, most = 0.0, at = 0
        for a in p.atoms {
            let w = widths(a.box)
            least = max(least, w.min)
            most += w.max
        }
        let words = p.text.enumerated().filter { i, _ in !p.atoms.contains { $0.at == i } }.map(\.element)
        if words.contains(where: { $0 != 32 && $0 != 10 }) {
            var rest: [TextLayout.Run] = []
            at = 0
            for r in p.runs where !p.atoms.contains(where: { $0.at == r.range.lowerBound && r.range.count == 1 }) { var n = r; n.range = at..<at + r.range.count; at += r.range.count; rest.append(n) }
            let l = TextLayout(words, rest, maxWidth: 1e5), w = l.widths
            least = max(least, w.narrowest); most += l.width
        } else if p.text.contains(10) { most = p.atoms.map { widths($0.box).max }.max() ?? 0 }
        return (least, most)
    }
    /// With margins, borders and padding.
    private func widths(_ b: Box) -> (min: Double, max: Double) {
        if let w = b.widths { return w }
        let s = b.style, e = sides(s, 0), around = px(s.margin.left, 0) + px(s.margin.right, 0)
        var w = (min: 0.0, max: 0.0)
        switch b.kind {
        case .paragraph(let p): w = widths(p, s); if s.space == .nowrap || s.space == .pre { w.min = w.max }; w.max += max(0, px(s.indent, 0))
        case .image:
            let z = pictureSize(b, 1e5)
            let isFree = { if case .percent = s.width { return true }; if case .percent = s.maxWidth { return true }; return false }()
            w = (isFree ? min(z.width, 20) : z.width, z.width >= 1e5 ? 0 : z.width)
        case .table:
            let g = grid(b)
            let c = columns(g, b)
            let gaps = Double(g.count + 1) * gap(b)
            w = (c.reduce(0) { $0 + $1.min } + gaps + e.left + e.right, c.reduce(0) { $0 + $1.max } + gaps + e.left + e.right)
            for c in b.children { if case .row = c.kind { continue }; let x = widths(c); w = (max(w.min, x.min), max(w.max, x.max)) }
            if case .px(let v) = s.width { w = (max(w.min, v), max(w.min, v)) }
        default:
            var beside = 0.0
            for c in b.children {
                let x = widths(c)
                w.min = max(w.min, x.min)
                if c.style.float != .none { beside += x.max; w.max = max(w.max, beside) } else { beside = 0; w.max = max(w.max, x.max) }
            }
            if case .px(let v) = s.width { w = (v, v) }
            if case .px(let v) = s.maxWidth { w = (min(w.min, v), min(w.max, v)) }
            if case .px(let v) = s.minWidth { w = (max(w.min, v), max(w.max, v)) }
            if !(s.isBorderBox && s.width != .auto) { w.min += e.left + e.right; w.max += e.left + e.right }
        }
        w.min += around; w.max = max(w.min, w.max + (around))
        b.widths = w
        return w
    }
    /// What a box is wide when it only takes what it needs, with its margins.
    private func outerWidth(_ b: Box, _ room: Double) -> Double {
        let m = b.style.margin, around = px(m.left, room) + px(m.right, room), w = widths(b)
        if case .image = b.kind { return pictureSize(b, room).width + around }
        if let g = b.style.width.value(of: room) {
            let e = sides(b.style, room)
            return g + around + (isTable(b) || b.style.isBorderBox ? 0 : e.left + e.right)
        }
        // A little more, so that rounding breaks no line.
        return min(max(w.min, room), ceil(w.max + 0.5))
    }

    // MARK: Tables

    private struct Grid { var count = 0, cells: [(box: Box, row: Int, column: Int)] = [], rows: [Box] = [] }
    private struct Column { var min = 0.0, max = 0.0, fixed: Double?, percent: Double? }
    private func gap(_ t: Box) -> Double { t.style.isCollapsed ? 0 : t.style.borderSpacing }
    private var grids: [ObjectIdentifier: Grid] = [:]

    private func grid(_ t: Box) -> Grid {
        if let g = grids[ObjectIdentifier(t)] { return g }
        var g = Grid(), taken: [Int: Int] = [:] // Until which row each column is taken from above.
        for row in t.children { guard case .row = row.kind else { continue }
            let r = g.rows.count
            g.rows.append(row)
            var c = 0
            for cell in row.children {
                while taken[c].map({ $0 > r }) ?? false { c += 1 }
                guard c < 500 else { break }
                g.cells.append((cell, r, c))
                for k in c..<c + cell.columns where cell.rows > 1 { taken[k] = r + cell.rows }
                c += cell.columns
                g.count = max(g.count, c)
            }
        }
        grids[ObjectIdentifier(t)] = g
        return g
    }
    private func columns(_ g: Grid, _ t: Box) -> [Column] {
        var c = [Column](repeating: Column(), count: g.count)
        let gap = gap(t)
        for (cell, _, i) in g.cells where cell.columns == 1 {
            let w = widths(cell)
            c[i].min = max(c[i].min, w.min); c[i].max = max(c[i].max, w.max)
            switch cell.style.width {
            case .px(let v): let e = sides(cell.style, 0); c[i].fixed = max(c[i].fixed ?? 0, v + (cell.style.isBorderBox ? 0 : e.left + e.right), w.min)
            case .percent(let v): c[i].percent = max(c[i].percent ?? 0, min(100, v))
            case .auto: break
            }
        }
        for (cell, _, i) in g.cells where cell.columns > 1 {
            let w = widths(cell), span = i..<min(g.count, i + cell.columns), gaps = Double(span.count - 1) * gap
            let least = span.reduce(0) { $0 + c[$1].min }, most = span.reduce(0) { $0 + c[$1].max }
            func share(_ extra: Double, _ add: (Int, Double) -> Void) {
                guard extra > 0 else { return }
                let free = span.filter { c[$0].fixed == nil && c[$0].percent == nil }, into = free.isEmpty ? Array(span) : free, sum = into.reduce(0) { $0 + c[$1].max }
                for k in into { add(k, sum > 0 ? extra * c[k].max / sum : extra / Double(into.count)) }
            }
            var shares: [(Int, Double)] = []
            share(w.min - gaps - least) { shares.append(($0, $1)) }
            for (k, v) in shares { c[k].min += v }
            shares = []
            share(w.max - gaps - most) { shares.append(($0, $1)) }
            for (k, v) in shares { c[k].max += v }
        }
        for i in c.indices { c[i].max = max(c[i].max, c[i].min); if let f = c[i].fixed { c[i].max = max(f, c[i].min) } }
        return c
    }
    private func table(_ b: Box, x: Double, width: Double) {
        let s = b.style, g = grid(b), gap = gap(b), e = sides(s, width), m = s.margin
        for c in b.children { if case .row = c.kind { break }; place(c, x: x, width: width) }
        guard g.count > 0 else { return }
        var c = columns(g, b)
        let gaps = Double(g.count + 1) * gap, around = e.left + e.right + gaps
        let least = c.reduce(0) { $0 + $1.min }, most = c.reduce(0) { $0 + $1.max }
        let wants = width - px(m.left, width) - px(m.right, width)
        var whole: Double
        if let v = s.width.value(of: width) { whole = v } else {
            // Parts of a whole may need more than their text does.
            var by = most
            for k in c { if let p = k.percent, p > 0 { by = max(by, k.max * 100 / p) } }
            whole = min(wants, (c.contains { $0.percent != nil } ? by : most) + around)
            if s.display == .flex { whole = wants }
        }
        if let v = s.maxWidth.value(of: width) { whole = min(whole, v) }
        if let v = s.minWidth.value(of: width) { whole = max(whole, v) }
        whole = max(whole, least + around)
        // Share out the width.
        let room = whole - around
        var goal = c.map { k in k.percent.map { max(k.min, $0 / 100 * room) } ?? k.max }
        let sum = goal.reduce(0, +)
        if sum < room {
            let free = c.indices.filter { c[$0].fixed == nil && c[$0].percent == nil }, into = free.isEmpty ? Array(c.indices) : free, all = into.reduce(0) { $0 + goal[$1] }
            for k in into { goal[k] += (room - sum) * (all > 0 ? goal[k] / all : 1 / Double(into.count)) }
        } else if sum > room {
            var over = sum - room
            for part in [c.indices.filter { c[$0].fixed == nil && c[$0].percent == nil }, c.indices.filter { c[$0].percent != nil && c[$0].fixed == nil }, c.indices.filter { c[$0].fixed != nil }] where over > 0.01 {
                let give = part.reduce(0) { $0 + max(0, goal[$1] - c[$1].min) }, take = min(over, give)
                if give > 0 { for k in part { goal[k] -= take * max(0, goal[k] - c[k].min) / give } }
                over -= take
            }
        }
        for i in c.indices { c[i].max = goal[i] }
        add(margin: px(m.top, width))
        flush()
        let spare = width - px(m.left, width) - px(m.right, width) - whole
        var left = x + px(m.left, width)
        if spare > 0, m.left == .auto { left += m.right == .auto ? spare / 2 : spare } else if s.isRightToLeft, spare > 0, m.left != .auto, m.right != .auto { left += spare }
        // Beside something, or below it.
        while true { let r = self.room(x, width, at: flow.y); if r.left <= x, r.right >= x + width || !r.until.isFinite { break }; if whole <= r.right - r.left { left = max(left, r.left); break }; flow.y = r.until }
        let top = flow.y, painted = items.count
        items += [.nothing, .nothing]
        var xs: [Double] = [], at = left + e.left + gap
        for k in c { xs.append(at); at += k.max + gap }
        if s.isRightToLeft { xs = zip(xs, c).map { left + whole - ($0 - left) - $1.max } }
        var y = top + e.top + gap
        var tops: [Double] = [], bottoms: [Double] = []
        var open: [(box: Box, until: Int, first: Int, last: Int, height: Double, need: Double, top: Double, paint: Int, solids: Range<Int>)] = []
        let old = flow
        // Those that start in each row, found once.
        var starts = [[Int]](repeating: [], count: g.rows.count)
        for (i, cell) in g.cells.enumerated() { starts[cell.row].append(i) }
        for (r, row) in g.rows.enumerated() {
            let rowPaint = items.count
            items.append(.nothing)
            if row.style.breaksBefore { forced.append(y) }
            if let id = row.id, anchors[id] == nil { anchors[id] = y }
            var h = 0.0
            if case .px(let v) = row.style.height { h = v }
            for i in starts[r] {
                let (cell, _, k) = g.cells[i], span = k..<min(g.count, k + cell.columns)
                let w = span.reduce(0) { $0 + c[$1].max } + Double(span.count - 1) * gap, cx = s.isRightToLeft ? xs[span.upperBound - 1] : xs[k]
                let paint = items.count
                items += [.nothing, .nothing]
                let e = sides(cell.style, w), first = items.count, solid = solids.count
                if let id = cell.id, anchors[id] == nil { anchors[id] = y }
                flow = Flow()
                flow.y = y + e.top
                children(cell, x: cx + e.left, width: max(1, w - e.left - e.right))
                flow.y += max(0, flow.pending)
                var ch = max(flow.y, flow.floats.map { $0.rect.y + $0.rect.height }.max() ?? 0) - y + e.bottom
                if case .px(let v) = cell.style.height { ch = max(ch, v) }
                let used = max(flow.y, flow.floats.map { $0.rect.y + $0.rect.height }.max() ?? 0) - y + e.bottom
                open.append((cell, min(g.rows.count, r + cell.rows), first, items.count, used, ch, y, paint, solid..<solids.count))
                if cell.rows == 1 { h = max(h, ch) } else if r + 1 == g.rows.count { h = max(h, ch) }
            }
            // Those from above that end here need their room too.
            for o in open where o.until == r + 1 { h = max(h, o.top + o.need - y) }
            for o in open where o.until == r + 1 {
                let whole = y + h - o.top, free = whole - o.height
                let v = o.box.style.vertical
                if free > 0.5, v == .middle || v == .bottom { move(o.first..<o.last, o.solids, by: v == .middle ? free / 2 : free) }
                let k = g.cells.first { $0.box === o.box }!.column, span = k..<min(g.count, k + o.box.columns)
                let w = span.reduce(0) { $0 + c[$1].max } + Double(span.count - 1) * gap
                var st = o.box.style
                if s.isCollapsed { if k > 0 { st.border.left.isShown = false }; if tops.count - (o.box.rows - 1) > 0, o.top > top + 1 { st.border.top.isShown = false } }
                let rect = Rect(s.isRightToLeft ? xs[span.upperBound - 1] : xs[k], o.top, w, whole)
                if let bg = st.background { items[o.paint] = .fill(rect, bg, st.radius) }
                if st.border.top.size + st.border.right.size + st.border.bottom.size + st.border.left.size > 0 { items[o.paint + 1] = .border(rect, st.border, st.radius, st.color) }
            }
            open.removeAll { $0.until == r + 1 }
            if let bg = row.style.background { items[rowPaint] = .fill(Rect(left + e.left, y, whole - e.left - e.right, h), bg, 0) }
            tops.append(y)
            y += h + gap
            bottoms.append(y)
        }
        flow = old
        flow.y = y + e.bottom
        if case .px(let v) = s.height { flow.y = max(flow.y, top + v) }
        let rect = Rect(left, top, whole, flow.y - top)
        if let bg = s.background { items[painted] = .fill(rect, bg, s.radius) }
        if s.border.top.size + s.border.right.size + s.border.bottom.size + s.border.left.size > 0 { items[painted + 1] = .border(rect, s.border, s.radius, s.color) }
        add(margin: px(m.bottom, width))
    }
    private func move(_ part: Range<Int>, _ lines: Range<Int>, by d: Double) {
        for i in lines { solids[i].top += d; solids[i].bottom += d }
        for i in part {
            switch items[i] {
            case .nothing: break
            case .fill(let r, let c, let n): items[i] = .fill(r.offsetBy(0, d), c, n)
            case .border(let r, let b, let n, let c): items[i] = .border(r.offsetBy(0, d), b, n, c)
            case .text(var t):
                t.at.y += d
                items[i] = .text(t)
            case .mark(let l, let p): items[i] = .mark(l, Point(p.x, p.y + d))
            case .picture(let r, let p, let n, let l): items[i] = .picture(r.offsetBy(0, d), p, n, l)
            }
        }
    }

    // MARK: Pages

    /// Heights where a page may end: where one is forced, and under a line or a
    /// picture that nothing else reaches past.
    public var breaks: [Double] {
        var out = forced, reach = -Double.infinity
        // Sorted by their tops: one ends cleanly if none before it reaches further down.
        for (i, x) in solids.enumerated() {
            reach = max(reach, x.bottom)
            let nextTop = i + 1 < solids.count ? solids[i + 1].top : .infinity
            if reach <= nextTop + 0.5 { out.append(reach) }
        }
        return out.sorted()
    }

    /// Where each page begins and ends, if they are this high. No line and no picture is cut.
    public func pages(height h: Double) -> [Range<Double>] {
        guard h > 20, height > 0 else { return [0..<max(1, height)] }
        let end = solids.map(\.bottom).max() ?? height
        var out: [Range<Double>] = [], y = 0.0, f = 0, s = 0
        while y < end - 0.5, out.count < 100_000 {
            while f < forced.count, forced[f] <= y + 1 { f += 1 }
            var cut = y + h
            while s < solids.count, solids[s].bottom <= y { s += 1 }
            if f < forced.count, forced[f] <= cut { cut = forced[f] } else if cut < end {
                // Upwards, until nothing is cut.
                var changed = true
                let near = solids[s...].prefix { $0.top < y + h + 1 }
                while changed {
                    changed = false
                    for x in near where x.top < cut - 0.01 && x.bottom > cut + 0.5 { if x.top <= y + 1 { continue }; cut = x.top; changed = true }
                }
                // A heading belongs to what comes after it.
                var moved = cut
                for x in near.reversed() where x.bottom <= moved + 0.5 { if x.isHeading, x.top > y + h * 0.3 { moved = x.top } else { break } }
                cut = moved
                if cut <= y + h * 0.05 { cut = y + h }
            }
            out.append(y..<min(cut, y + h))
            // Space at the start of a page is none.
            var next = cut
            let after = solids[s...].first { $0.bottom > cut + 0.5 }
            if let a = after, a.top > cut, !(f < forced.count && forced[f] < a.top && forced[f] > cut) { next = a.top }
            y = max(next, y + 1)
        }
        return out.isEmpty ? [0..<max(1, height)] : out
    }

    // MARK: Finding

    public var length: Int { units.count }
    /// Text as it is to be copied.
    public func string(_ r: Range<Int>) -> String {
        let r = r.clamped(to: 0..<units.count)
        return String(decoding: units[r].filter { $0 != 0xFFFC && $0 != 0xAD && $0 != 0x200B }, as: UTF16.self).replacingOccurrences(of: "\n\n\n", with: "\n\n")
    }
    /// Where something with a name is, as in “#chapter”.
    public func place(of name: String) -> Double? { anchors[name] }
    func texts(in r: Range<Int>) -> [Text] { items.compactMap { if case .text(let t) = $0, t.start < r.upperBound, t.start + t.length > r.lowerBound { t } else { nil } } }
    public func rects(for r: Range<Int>) -> [Rect] {
        texts(in: r).flatMap { rects(of: r, in: $0) }
    }
    private func rects(of r: Range<Int>, in t: Text) -> [Rect] {
        t.layout.rects(for: max(0, r.lowerBound - t.start) + t.from..<min(t.length, r.upperBound - t.start) + t.from).map { $0.offsetBy(t.at.x, t.at.y) }
    }
    /// The place in the text that is closest to a point.
    public func offset(at p: Point) -> Int {
        var best: (Double, Text)?
        for case .text(let t) in items {
            let r = t.rect, dy = max(0, r.y - p.y, p.y - r.y - r.height), dx = max(0, r.x - p.x, p.x - r.x - r.width), d = dy * 4 + dx
            if best == nil || d < best!.0 { best = (d, t) }
        }
        guard let t = best?.1 else { return 0 }
        return t.start + min(t.length, max(0, t.layout.offset(at: Point(p.x - t.at.x, min(max(p.y - t.at.y, 0), t.layout.height - 1))) - t.from))
    }
    /// The first text at or below a height.
    public func offset(atHeight y: Double) -> Int {
        var best: (Double, Int)?
        for case .text(let t) in items where t.at.y + t.height > y + 0.5 {
            guard best == nil || t.at.y < best!.0 else { continue }
            let line = t.layout.lines.first { t.at.y + $0.top + $0.height > y + 0.5 }
            best = (t.at.y, t.start + max(0, (line?.range.lowerBound ?? 0) - t.from))
        }
        return best?.1 ?? length
    }
    public func height(of offset: Int) -> Double {
        for case .text(let t) in items where offset >= t.start && offset <= t.start + t.length {
            if t.length == 0 { return t.at.y }
            let o = min(offset - t.start, t.length - 1) + t.from
            return t.at.y + (t.layout.lines.last { $0.range.lowerBound <= o }?.top ?? 0)
        }
        // Between two paragraphs.
        var best: (Int, Double)?
        for case .text(let t) in items where t.start >= offset { if best == nil || t.start < best!.0 { best = (t.start, t.at.y) } }
        return best?.1 ?? height
    }
    public func link(at p: Point) -> (address: String, range: Range<Int>?)? {
        for i in items.reversed() {
            if case .picture(let r, _, _, let l?) = i, r.contains(p) { return (l, nil) }
            guard case .text(let t) = i, t.rect.insetBy(-2).contains(p) else { continue }
            for l in t.paragraph.links {
                let r = t.paragraph.start + l.range.lowerBound..<t.paragraph.start + l.range.upperBound
                if rects(for: r).contains(where: { $0.insetBy(-1).contains(p) }) { return (l.address, r) }
            }
        }
        return nil
    }
    public func picture(at p: Point) -> (image: Image, rect: Rect)? {
        for case .picture(let r, let i, _, _) in items.reversed() where r.contains(p) { if let m = i.image { return (m, r) } }
        return nil
    }
    /// All of it in order, for those who can't see it.
    public var links: [(address: String, range: Range<Int>)] {
        var out: [(String, Range<Int>)] = [], last: Paragraph?
        for case .text(let t) in items where t.paragraph !== last { last = t.paragraph; for l in t.paragraph.links { out.append((l.address, t.paragraph.start + l.range.lowerBound..<t.paragraph.start + l.range.upperBound)) } }
        return out
    }
    /// Every place with some words, without regard to case and accents.
    public func find(_ words: String, most: Int = 2000) -> [Range<Int>] {
        guard !words.isEmpty else { return [] }
        let text = NSString(string: String(decoding: units, as: UTF16.self))
        var out: [Range<Int>] = [], at = 0
        while out.count < most, at < text.length {
            let r = text.range(of: words, options: [.caseInsensitive, .diacriticInsensitive], range: NSRange(location: at, length: text.length - at))
            if r.location == NSNotFound { break }
            out.append(r.location..<r.location + r.length)
            at = r.location + max(1, r.length)
        }
        return out
    }

    // MARK: Drawing

    /// Words marked with a colour behind them, or a line under them.
    public struct Marking {
        public var range: Range<Int>, color: Color, isUnderline: Bool
        public init(_ range: Range<Int>, _ color: Color, isUnderline: Bool = false) { (self.range, self.color, self.isUnderline) = (range, color, isUnderline) }
    }
    /// Only what is seen of it. `marks` are behind the letters.
    public func draw(_ canvas: Canvas, in seen: Rect, marks: [Marking] = [], selection: (range: Range<Int>, color: Color)? = nil) {
        func behind() {
            guard !marks.isEmpty || !(selection?.range.isEmpty ?? true) else { return }
            for case .text(let t) in items where t.at.y < seen.y + seen.height && t.at.y + t.layout.height > seen.y {
                for m in marks where m.range.lowerBound < t.start + t.length && m.range.upperBound > t.start { for r in rects(of: m.range, in: t) {
                    if m.isUnderline { canvas.fill(Rect(r.x, (r.y + r.height - 1.5).rounded(), r.width, 2), radius: 1, m.color) } else { canvas.fill(r.insetBy(-1, 0), radius: 2, m.color) }
                } }
                if let s = selection, s.range.lowerBound < t.start + t.length, s.range.upperBound > t.start { for r in rects(of: s.range, in: t) { canvas.fill(r, s.color) } }
            }
        }
        let bottom = seen.y + seen.height
        // What is painted first is always behind all letters.
        for i in items {
            switch i {
            case .fill(let r, let c, let n): if r.y < bottom, r.y + r.height > seen.y { canvas.fill(r, radius: min(n, r.width / 2, r.height / 2), c) }
            case .border(let r, let b, let n, let c): if r.y < bottom, r.y + r.height > seen.y { border(canvas, r, b, n, c) }
            default: break
            }
        }
        for i in items { if case .picture(let r, let p, let n, _) = i, r.y < bottom, r.y + r.height > seen.y { picture(canvas, r, p, n) } }
        behind()
        for i in items {
            switch i {
            case .text(let t): if t.at.y < bottom, t.at.y + t.layout.height > seen.y { canvas.draw(t.layout, at: t.at) }
            case .mark(let l, let p): if p.y < bottom, p.y + l.height > seen.y { canvas.draw(l, at: p) }
            default: break
            }
        }
    }
    private func picture(_ canvas: Canvas, _ r: Rect, _ p: Picture, _ radius: Double) {
        if let m = p.image { return canvas.draw(m, in: r, radius: min(radius, r.width / 2, r.height / 2)) }
        guard r.width > 12, r.height > 12 else { return }
        canvas.stroke(r.insetBy(0.5), radius: 4, width: 1, options.color.opacity(0.22))
        guard !p.alternative.isEmpty else { return }
        let l = TextLayout(p.alternative, font: Font(size: 12), color: options.color.opacity(0.65), maxLines: max(1, Int((r.height - 8) / 15)), maxWidth: r.width - 12)
        canvas.clipped(to: r) { canvas.draw(l, at: Point(r.x + 6, r.y + max(2, (r.height - l.height) / 2))) }
    }
    private func border(_ canvas: Canvas, _ r: Rect, _ b: Sides<Style.Border>, _ radius: Double, _ current: Color) {
        if b.top == b.right, b.top == b.bottom, b.top == b.left, !b.top.isDashed {
            let w = b.top.size
            return canvas.stroke(r.insetBy(w / 2), radius: max(0, radius - w / 2), width: w, b.top.color ?? current)
        }
        func side(_ b: Style.Border, _ s: Rect, _ isAcross: Bool) {
            guard b.size > 0 else { return }
            let c = b.color ?? current
            guard b.isDashed else { return canvas.fill(s, c) }
            let step = max(4, b.size * 3), all = isAcross ? s.width : s.height
            for i in 0..<min(2000, Int(all / step / 2) + 1) { let at = Double(i) * step * 2, n = min(step, all - at); if n > 0 { canvas.fill(isAcross ? Rect(s.x + at, s.y, n, s.height) : Rect(s.x, s.y + at, s.width, n), c) } }
        }
        side(b.top, Rect(r.x, r.y, r.width, b.top.size), true)
        side(b.bottom, Rect(r.x, r.y + r.height - b.bottom.size, r.width, b.bottom.size), true)
        side(b.left, Rect(r.x, r.y, b.left.size, r.height), false)
        side(b.right, Rect(r.x + r.width - b.right.size, r.y, b.right.size, r.height), false)
    }
}

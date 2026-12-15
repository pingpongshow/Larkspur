import Foundation
import LarkspurKit

/// Shows a page, or parts of it beside each other. Its text can be selected and copied, and its links followed.
open class PageView: View {
    /// A part of the page, by its height, and where that is in the view.
    public struct Frame: Equatable { public var part: Range<Double>, at: Point; public init(_ part: Range<Double>, at: Point) { (self.part, self.at) = (part, at) } }
    public private(set) var page: Page?
    public private(set) var frames: [Frame] = []
    /// Smaller than 1 for a page that is too wide.
    public private(set) var scale = 1.0
    public var onLink: (String) -> Void = { _ in }
    /// What the link that was just followed says, which may be something else than where it leads.
    public private(set) var linkText = ""
    public var onSelect: () -> Void = {}
    /// More for the menu of the selected text.
    public var extraItems: (Range<Int>) -> [MenuItem] = { _ in [] }
    /// A click that did nothing else.
    public var onClick: (Point) -> Void = { _ in }
    /// Behind the words, such as what was marked.
    public var marks: [Page.Marking] = [] { didSet { setNeedsDisplay() } }
    /// What was searched for, in order, and the one that is looked at.
    public var found: [Range<Int>] = [] { didSet { setNeedsDisplay() } }
    public var current: Int? { didSet { setNeedsDisplay() } }
    /// Behind the page. Nil shows what is below.
    public var paper: Color? { didSet { setNeedsDisplay() } }
    public var isDark = false
    private var anchor = 0, caret = 0
    public var selection: Range<Int> { min(anchor, caret)..<max(anchor, caret) }

    public init() { super.init(frame: Rect(0, 0, 0, 0)) }

    /// A new page keeps the selection only if the text is the same.
    public func show(_ page: Page?, _ frames: [Frame]? = nil, scale: Double = 1) {
        if let a = self.page, let b = page, a.units == b.units {} else { (anchor, caret) = (0, 0) }
        self.page = page
        self.scale = scale
        self.frames = frames ?? page.map { [Frame(0..<$0.height, at: Point(0, 0))] } ?? []
        said = nil
        setNeedsLayout(); setNeedsDisplay(); accessibilityChanged(); cursorChanged()
    }
    open override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? frame.width, ((page?.height ?? 0) * scale).rounded(.up)) }

    // MARK: Places

    public func toPage(_ p: Point) -> Point {
        let x = p.x / scale, y = p.y / scale
        var best: (Double, Point)?
        for f in frames {
            let w = page.map { max($0.width, 1) } ?? 1, h = f.part.upperBound - f.part.lowerBound
            let dx = max(0, f.at.x - x, x - f.at.x - w), dy = max(0, f.at.y - y, y - f.at.y - h)
            let q = Point(x - f.at.x, min(max(y - f.at.y, 0), h - 0.1) + f.part.lowerBound)
            if best == nil || dx + dy < best!.0 { best = (dx + dy, q) }
        }
        return best?.1 ?? Point(0, 0)
    }
    /// Nil for what isn't shown now.
    public func fromPage(_ r: Rect) -> Rect? {
        for f in frames where r.y + r.height / 2 >= f.part.lowerBound && r.y + r.height / 2 <= f.part.upperBound { return Rect((r.x + f.at.x) * scale, (r.y - f.part.lowerBound + f.at.y) * scale, r.width * scale, r.height * scale) }
        return nil
    }
    private func isInside(_ p: Point) -> Bool {
        frames.contains { f in Rect(f.at.x - 4, f.at.y, (page?.width ?? 0) + 8, f.part.upperBound - f.part.lowerBound).contains(Point(p.x / scale, p.y / scale)) }
    }
    /// Brings a part of the text into view in the scroll view.
    public func reveal(_ r: Range<Int>) {
        guard let page else { return }
        let rects = page.rects(for: r)
        guard let first = rects.first, let shown = fromPage(first) else { return }
        scrollToVisible(Rect(shown.x, shown.y - 60, shown.width, shown.height + 120))
    }

    // MARK: Drawing

    open override func draw(_ canvas: Canvas) {
        if let paper { canvas.fill(bounds, paper) }
        guard let page else { return }
        let seen = (superview?.superview as? ScrollView)?.visibleRect ?? bounds
        var marks = marks
        for (i, r) in found.enumerated() where i != current { marks.append(.init(r, Color(hex: 0xFFD54A, isDark ? 0.35 : 0.5))) }
        if let c = current, found.indices.contains(c) { marks.append(.init(found[c], Color(hex: isDark ? 0xB06A00 : 0xFFB300))) }
        let color = paper != nil && !isDark ? Color(hex: 0x3C82F7, 0.28) : window?.isKey == true && isFocused ? theme.selection : theme.inactiveSelection
        canvas.scaled(scale, around: Point(0, 0)) {
            for f in frames {
                let h = f.part.upperBound - f.part.lowerBound
                let top = max(f.part.lowerBound, f.part.lowerBound + seen.y / scale - f.at.y), bottom = min(f.part.upperBound, f.part.lowerBound + (seen.y + seen.height) / scale - f.at.y)
                guard bottom > top else { continue }
                canvas.clipped(to: Rect(f.at.x - 30, f.at.y, page.width + 60, h)) {
                    canvas.translated(f.at.x, f.at.y - f.part.lowerBound) {
                        page.draw(canvas, in: Rect(0, top, 1e5, bottom - top), marks: marks, selection: (selection, color))
                        // On paper, links can still be clicked in a PDF viewer.
                        guard canvas.isPaper else { return }
                        for link in page.links {
                            for r in page.rects(for: link.range) where r.y + r.height > f.part.lowerBound && r.y < f.part.upperBound { canvas.link(r, to: link.address) }
                        }
                    }
                }
            }
        }
    }
    /// Under lines and pictures of the page, never through one.
    open override var printBreaks: [Double] {
        guard let page, frames.count == 1, frames[0].at == Point(0, 0) else { return [] }
        return page.breaks.map { $0 * scale }
    }
    open override func windowActivityChanged() { if !selection.isEmpty { setNeedsDisplay() } }
    open override func focusChanged() { if !selection.isEmpty { setNeedsDisplay() } }

    // MARK: Mouse

    open override var acceptsMouse: Bool { true }
    open override var acceptsFocus: Bool { page != nil }
    open override var takesFocusOnClick: Bool { true }
    private var pointer = Point(-1e6, 0)
    open override var cursor: CursorShape {
        guard let page, isInside(pointer) else { return .arrow }
        let p = toPage(pointer)
        if page.link(at: p) != nil { return .pointingHand }
        return page.isOnText(p) ? .text : .arrow
    }
    open override func mouseMoved(_ event: MouseEvent) { pointer = event.location; cursorChanged() }
    private enum Drag { case none, pressed(String?), letters, words(Range<Int>), paragraphs(Range<Int>) }
    private var drag = Drag.none, pressedAt = Point(0, 0)

    private func paragraph(at o: Int) -> Range<Int> {
        guard let u = page?.units, !u.isEmpty else { return 0..<0 }
        let o = min(max(0, o), u.count - 1)
        var a = o, b = o
        while a > 0, u[a - 1] != 10, u[a - 1] != 9 { a -= 1 }
        while b < u.count, u[b] != 10, u[b] != 9 { b += 1 }
        return a..<b
    }
    public func word(at o: Int) -> Range<Int> {
        let p = paragraph(at: o)
        guard let page, !p.isEmpty else { return p }
        return TextEditor.word(at: min(o, p.upperBound - 1), of: p, in: Array(page.units[p]))
    }
    public func select(_ r: Range<Int>) { (anchor, caret) = (r.lowerBound, r.upperBound); setNeedsDisplay(); onSelect() }

    open override func mouseDown(_ event: MouseEvent) {
        guard let page else { return }
        let p = toPage(event.location), o = page.offset(at: p)
        pressedAt = event.location
        switch event.clickCount {
        case 1 where event.modifiers.contains(.shift) && !selection.isEmpty: caret = o; drag = .letters; changed()
        case 1:
            drag = .pressed(isInside(event.location) ? page.link(at: p)?.address : nil)
            if !selection.isEmpty { (anchor, caret) = (o, o); drag = .letters; changed() } else { (anchor, caret) = (o, o) }
            if let l = page.link(at: p), isInside(event.location) { drag = .pressed(l.address); linkText = l.range.map(page.string) ?? "" }
        case 2: let w = word(at: o); (anchor, caret) = (w.lowerBound, w.upperBound); drag = .words(w); changed()
        default: let w = paragraph(at: o); (anchor, caret) = (w.lowerBound, w.upperBound); drag = .paragraphs(w); changed()
        }
    }
    open override func mouseDragged(_ event: MouseEvent) {
        guard let page else { return }
        if case .pressed = drag {
            guard abs(event.location.x - pressedAt.x) + abs(event.location.y - pressedAt.y) > 3 else { return }
            drag = .letters
        }
        let o = page.offset(at: toPage(event.location))
        func extend(_ first: Range<Int>, _ now: Range<Int>) { if now.lowerBound < first.lowerBound { (anchor, caret) = (first.upperBound, now.lowerBound) } else { (anchor, caret) = (first.lowerBound, max(first.upperBound, now.upperBound)) } }
        switch drag {
        case .none, .pressed: return
        case .letters: caret = o
        case .words(let f): extend(f, word(at: o))
        case .paragraphs(let f): extend(f, paragraph(at: o))
        }
        if superview?.superview is ScrollView { scrollToVisible(Rect(event.location.x, event.location.y, 1, 1)) }
        changed()
    }
    open override func mouseUp(_ event: MouseEvent) {
        defer { drag = .none }
        if case .pressed(let link) = drag { if let link { onLink(link) } else { onClick(event.location) } } else if case .letters = drag, selection.isEmpty, event.clickCount < 2 { onSelect() }
    }
    private func changed() { setNeedsDisplay(); onSelect() }

    open override func menu(for event: MouseEvent) -> Menu? {
        guard let page else { return nil }
        let p = toPage(event.location), o = page.offset(at: p)
        var items: [MenuItem] = []
        if isInside(event.location), let l = page.link(at: p)?.address {
            items += [MenuItem(tr("Open Link")) { [weak self] in self?.onLink(l) }, MenuItem(tr("Copy Link")) { Clipboard.shared.copy(l) }, .separator]
        }
        if !selection.contains(o), page.isOnText(p) { select(word(at: o)) }
        if !selection.isEmpty {
            let r = selection, text = page.string(r)
            if let l = LookUp.item(for: text) { items += [l, .separator] }
            items += [MenuItem(tr("Copy"), shortcut: Shortcut("c")) { Clipboard.shared.copy(text) }]
            items += extraItems(r)
        }
        items.append(MenuItem(tr("Select All"), shortcut: Shortcut("a")) { [weak self] in self?.perform(.selectAll) })
        return Menu(items)
    }

    // MARK: Keys

    open override func canPerform(_ command: EditCommand) -> Bool { command == .copy ? !selection.isEmpty : command == .selectAll && page != nil }
    open override func perform(_ command: EditCommand) {
        guard let page else { return }
        if command == .copy { Clipboard.shared.copy(page.string(selection).trimmingCharacters(in: .newlines)) } else if command == .selectAll { select(0..<page.length) }
    }

    // MARK: For screen readers

    private final class Said: View {
        let what: Accessibility, press: () -> Void
        init(_ what: Accessibility, _ r: Rect, _ press: @escaping () -> Void = {}) { (self.what, self.press) = (what, press); super.init(frame: r) }
        override var accessibility: Accessibility? { what }
        override func accessibilityPress() { press() }
    }
    private var said: [Said]?
    /// Screen readers hear this before the text.
    public var title = tr("Page")
    open override var accessibility: Accessibility? { Accessibility(.group, label: title) }
    open override func layout() {
        guard said == nil, let page else { return }
        for s in subviews { s.removeFromSuperview() }
        var all: [Said] = []
        for s in page.spoken where all.count < 600 {
            // Of a paragraph that goes on elsewhere, what can be seen is read.
            if let range = s.range {
                for f in frames where s.rect.y < f.part.upperBound - 1 && s.rect.y + s.rect.height > f.part.lowerBound + 1 {
                    let top = max(s.rect.y, f.part.lowerBound), end = min(s.rect.y + s.rect.height, f.part.upperBound)
                    let from = top == s.rect.y ? range.lowerBound : max(range.lowerBound, page.offset(atHeight: top)), to = end < f.part.upperBound ? range.upperBound : min(range.upperBound, max(from, page.offset(atHeight: end)))
                    let words = page.string(from..<to).trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !words.isEmpty, let r = fromPage(Rect(s.rect.x, top, s.rect.width, end - top)) else { continue }
                    all.append(Said(s.kind == .heading ? Accessibility(.heading, label: words) : Accessibility(.label, value: words), r))
                }
                continue
            }
            guard let r = fromPage(s.rect) else { continue }
            var a = Accessibility(s.kind == .picture ? .image : .link, label: s.text)
            if s.kind == .link { a.actions = [.press] }
            all.append(Said(a, r) { [weak self] in if let l = s.address { self?.linkText = s.text; self?.onLink(l) } })
        }
        said = all
        for s in all { addSubview(s) }
    }
}

extension Page {
    enum Kind { case text, heading, link, picture }
    /// What is on it, one after the other.
    var spoken: [(kind: Kind, text: String, rect: Rect, address: String?, range: Range<Int>?)] {
        var out: [(Kind, String, Rect, String?, Range<Int>?)] = []
        for i in items {
            switch i {
            case .text(let t):
                let s = string(t.start..<t.start + t.length).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !s.isEmpty else { continue }
                let links = t.paragraph.links.map { (r: t.paragraph.start + $0.range.lowerBound..<t.paragraph.start + $0.range.upperBound, a: $0.address) }.filter { $0.r.lowerBound >= t.start && $0.r.upperBound <= t.start + t.length }
                if links.count == 1, links[0].r.count >= s.utf16.count { out.append((.link, s, t.rect, links[0].a, nil)); continue }
                out.append((t.paragraph.isHeading ? .heading : .text, s, t.rect, nil, t.start..<t.start + t.length))
                for l in links { let w = string(l.r).trimmingCharacters(in: .whitespacesAndNewlines); if !w.isEmpty, let r = rects(for: l.r).first { out.append((.link, w, r, l.a, nil)) } }
            case .picture(let r, let p, _, let link): if !p.alternative.isEmpty || link != nil { out.append((link == nil ? .picture : .link, p.alternative.isEmpty ? tr("Picture") : p.alternative, r, link, nil)) }
            default: break
            }
        }
        return out
    }
    func isOnText(_ p: Point) -> Bool {
        items.contains { if case .text(let t) = $0 { t.rect.insetBy(-4, 0).contains(p) } else { false } }
    }
}

import CGraphics
import Foundation

/// A sheet of paper, in points of 1/72 inch.
public struct PaperSize: Equatable, Sendable {
    public var name: String, width: Double, height: Double
    public init(_ name: String, _ width: Double, _ height: Double) { (self.name, self.width, self.height) = (name, width, height) }

    public static let a4 = PaperSize("A4", 595.28, 841.89)
    public static let letter = PaperSize(tr("US Letter"), 612, 792)
    public static let legal = PaperSize(tr("US Legal"), 612, 1008)
    public static let a5 = PaperSize("A5", 419.53, 595.28)
    public static let all = [a4, letter, legal, a5]

    /// Letter where it is the custom, A4 everywhere else.
    public static var usual: PaperSize {
        let environment = ProcessInfo.processInfo.environment
        let locale = ["LC_ALL", "LC_PAPER", "LANG"].lazy.compactMap { environment[$0] }.first { !$0.isEmpty } ?? ""
        return usual(forLocale: locale)
    }
    static func usual(forLocale locale: String) -> PaperSize {
        let region = locale.split(separator: "_").dropFirst().first.map { String($0.prefix { $0.isLetter }) } ?? ""
        return ["US", "CA", "MX", "PH", "CL", "CO", "VE", "CR", "GT", "SV", "NI", "PA", "DO", "PR", "BZ"].contains(region) ? .letter : .a4
    }
}

/// How the pages are laid out.
public struct PageSetup: Equatable, Sendable {
    public var paper: PaperSize
    public var isLandscape: Bool
    /// Empty paper around what is printed. Most printers can't reach the edge.
    public var margin: Double
    public init(paper: PaperSize = .usual, isLandscape: Bool = false, margin: Double = 54) {
        (self.paper, self.isLandscape, self.margin) = (paper, isLandscape, margin)
    }
    public var size: Size { isLandscape ? Size(paper.height, paper.width) : Size(paper.width, paper.height) }
    /// Where things are printed; the page number goes below it.
    public var content: Rect { Rect(margin, margin, size.width - 2 * margin, size.height - 2 * margin - 18) }
}

/// Pages of a PDF document, drawn with the same means as the screen.
public final class PDFMaker {
    private var pdf: OpaquePointer?
    public private(set) var pageCount = 0

    public init?(title: String, author: String = "") {
        guard let pdf = mg_pdf_create(title, author.isEmpty ? nil : author) else { return nil }
        self.pdf = pdf
    }
    deinit { if let pdf { mg_pdf_free(mg_pdf_finish(pdf, nil)) } }

    /// One page more. Colours are those of the light look, whatever the screen shows.
    public func page(_ size: Size, _ draw: (Canvas) -> Void) {
        guard let pdf, let handle = mg_pdf_begin_page(pdf, Float(size.width), Float(size.height)) else { return }
        Theme.onPaper { draw(Canvas(handle, isPaper: true)) }
        mg_pdf_end_page(pdf)
        pageCount += 1
    }

    /// The document. It can't get more pages after this.
    public func finish() -> Data? {
        guard let pdf else { return nil }
        self.pdf = nil
        var size = 0
        guard let bytes = mg_pdf_finish(pdf, &size) else { return nil }
        defer { mg_pdf_free(bytes) }
        return Data(bytes: bytes, count: size)
    }
}

extension Canvas {
    /// On paper, a place that opens an address when it is clicked in a PDF viewer.
    public func link(_ rect: Rect, to url: String) { mg_canvas_link(handle, rect.c, url) }
}

/// Text, pictures and views one below the other, broken into pages where they
/// need to be: text between its lines, a view between its parts.
///
/// Apps print with it: they add what is to be on paper and get a PDF document,
/// which the print dialog sends to a printer or saves.
public final class PrintPages {
    public let title: String
    public var setup: PageSetup
    /// The page number at the bottom of each page, when there is more than one.
    public var numbersPages = true
    private var blocks: [Block] = []

    private enum Block {
        case text(TextLayout, indent: Double)
        case view(View)
        case made(Made)
        case picture(Image, maxHeight: Double)
        case space(Double)
        case line
        case pageBreak
    }

    public init(title: String, setup: PageSetup = PageSetup()) { (self.title, self.setup) = (title, setup) }

    public var width: Double { setup.content.width }
    public var isEmpty: Bool { blocks.isEmpty }

    /// Plain text. A tab reaches to the next multiple of a fixed width.
    public func text(_ string: String, font: Font = Font(size: 11), color: Color = Color(0, 0, 0, 1), alignment: TextAlignment = .leading, indent: Double = 0) {
        let layout = TextLayout(string, font: font, color: color, alignment: alignment, maxLines: 0, maxWidth: max(20, width - indent))
        blocks.append(.text(layout, indent: indent))
    }
    /// Text in several styles, as an app made it. It is laid out again for the width of the paper.
    public func text(_ layout: TextLayout, indent: Double = 0) {
        layout.setWidth(max(20, width - indent))
        blocks.append(.text(layout, indent: indent))
    }
    /// A heading in bold.
    public func heading(_ string: String, size: Double = 17) {
        text(string, font: Font(size: size, weight: 700))
        space(6)
    }
    /// A name and its value side by side, such as "From:" and an address in a
    /// letter. A value of several lines stays in its column.
    public func field(_ name: String, _ value: String, font: Font = Font(size: 10.5), nameWidth: Double = 72) {
        blocks.append(.view(FieldRow(name, value, font, nameWidth)))
    }
    /// A view laid out at the width of the paper, as tall as it wants to be.
    public func view(_ view: View) { blocks.append(.view(view)) }
    /// A view made for the width of the paper, and made again when that changes.
    public func view(forWidth make: @escaping (Double) -> View) { blocks.append(.made(Made(make))) }
    /// A picture as wide as the paper at most, and never taller than a page.
    public func picture(_ image: Image, maxHeight: Double = .infinity) { blocks.append(.picture(image, maxHeight: maxHeight)) }
    public func space(_ height: Double) { blocks.append(.space(height)) }
    /// A thin rule across the page.
    public func line() { blocks.append(.line) }
    public func newPage() { blocks.append(.pageBreak) }

    /// What goes on one page: a part of a block, at a height on that page.
    /// A view that is made again for another width of paper.
    private final class Made {
        let make: (Double) -> View
        var made: (width: Double, view: View)?
        init(_ make: @escaping (Double) -> View) { self.make = make }
        func view(_ width: Double) -> View {
            if let made, made.width == width { return made.view }
            let view = Theme.onPaper { make(width) }
            made = (width, view)
            return view
        }
    }

    private struct Placed { var block: Int, top: Double, from: Double, height: Double }

    private func place() -> [[Placed]] {
        let area = setup.content
        var pages: [[Placed]] = [[]], y = 0.0
        func next() { pages.append([]); y = 0 }
        func put(_ i: Int, _ from: Double, _ height: Double) {
            pages[pages.count - 1].append(Placed(block: i, top: y, from: from, height: height))
            y += height
        }
        for (i, block) in blocks.enumerated() {
            switch block {
            case .pageBreak: next()
            case .space(let h): if y > 0 { y = min(y + h, area.height) }
            case .line:
                if y + 9 > area.height { next() }
                put(i, 0, 9)
            case .picture(let image, let most):
                let (w, h0) = (Double(image.width), Double(image.height))
                let scale = min(1, area.width / max(1, w), min(most, area.height) / max(1, h0))
                let h = h0 * scale
                if y + h > area.height, y > 0 { next() }
                put(i, 0, h)
            case .text(let layout, _):
                // Line by line, so that a long text breaks between them.
                var start: Double? = nil, end = 0.0
                for line in layout.lines {
                    let bottom = line.top + line.height
                    if let first = start, y + (bottom - first) > area.height {
                        put(i, first, end - first)
                        next()
                        start = line.top
                    } else if start == nil {
                        if y + line.height > area.height, y > 0 { next() }
                        start = line.top
                    }
                    end = bottom
                }
                if let first = start { put(i, first, end - first) }
            case .view, .made:
                let view = view(of: block, area.width)
                let height = Self.lay(view, width: area.width)
                // Breaks go where a part ends, so that no row is cut in two.
                let ends = Self.breaks(in: view)
                var from = 0.0
                while from < height - 0.5 {
                    let room = area.height - y
                    if height - from <= room { put(i, from, height - from); break }
                    var cut = ends.last { $0 > from + 1 && $0 - from <= room } ?? from + room
                    if cut - from < room * 0.3, y > 0 { next(); continue }
                    if cut - from < 1 { cut = from + room }
                    put(i, from, cut - from)
                    from = cut
                    next()
                }
            }
        }
        if pages.last?.isEmpty == true, pages.count > 1 { pages.removeLast() }
        return pages
    }

    private func view(of block: Block, _ width: Double) -> View {
        switch block {
        case .view(let view): view
        case .made(let made): made.view(width)
        default: View()
        }
    }

    /// Lays out a view tree for a width, and says how tall it is.
    static func lay(_ view: View, width: Double) -> Double {
        let height = view.naturalSize(forWidth: width).height.rounded(.up)
        view.frame = Rect(0, 0, width, height)
        Theme.onPaper { view.forEachView { $0.layout() } }
        return height
    }
    /// Heights where a part of a view ends, in its own coordinates: the bottoms of
    /// its children, of their children, and so on, a few levels down.
    static func breaks(in view: View) -> [Double] {
        var out = Set(view.printBreaks)
        func walk(_ v: View, _ top: Double, _ depth: Int) {
            guard depth < 6 else { return }
            for y in v.printBreaks where v !== view { out.insert(top + y) }
            for child in v.subviews where !child.isHidden {
                let y = top + child.frame.y
                out.insert(y)
                out.insert(y + child.frame.height)
                walk(child, y, depth + 1)
            }
        }
        walk(view, 0, 0)
        return out.sorted()
    }

    /// The pages, as a PDF document.
    public func pdf() -> Data? {
        guard let maker = PDFMaker(title: title) else { return nil }
        let pages = place(), area = setup.content
        for (number, page) in pages.enumerated() {
            maker.page(setup.size) { canvas in
                for p in page {
                    let top = area.y + p.top
                    switch blocks[p.block] {
                    case .text(let layout, let indent):
                        // A little more at the sides, for letters that reach over.
                        canvas.clipped(to: Rect(area.x - 6, top, area.width + 12, p.height)) {
                            canvas.draw(layout, at: Point(area.x + indent, top - p.from))
                        }
                    case .view, .made:
                        let view = view(of: blocks[p.block], area.width)
                        canvas.clipped(to: Rect(area.x - 2, top, area.width + 4, p.height)) {
                            canvas.translated(area.x, top - p.from) {
                                view.drawTree(canvas, dirty: Rect(0, p.from, view.frame.width, p.height))
                            }
                        }
                    case .picture(let image, _):
                        let w = p.height * Double(image.width) / max(1, Double(image.height))
                        canvas.draw(image, in: Rect(area.x + (area.width - w) / 2, top, w, p.height))
                    case .line:
                        canvas.fill(Rect(area.x, top + 4, area.width, 0.5), Color(0, 0, 0, 0.25))
                    case .space, .pageBreak: break
                    }
                }
                if numbersPages, pages.count > 1 {
                    let words = TextLayout("\(number + 1) / \(pages.count)", font: Font(size: 8.5), color: Color(0, 0, 0, 0.55), alignment: .center, maxWidth: area.width)
                    canvas.draw(words, at: Point(area.x + (area.width - words.width) / 2, setup.size.height - setup.margin + 4))
                }
            }
        }
        return maker.finish()
    }

    /// How many pages it takes.
    public var pageCount: Int { place().count }
}

/// A name in grey on the left, its value on the right.
private final class FieldRow: View {
    private let name: String, value: String, font: Font, nameWidth: Double
    private var laid: (width: Double, name: TextLayout, value: TextLayout)?
    init(_ name: String, _ value: String, _ font: Font, _ nameWidth: Double) {
        (self.name, self.value, self.font, self.nameWidth) = (name, value, font, nameWidth)
        super.init()
    }
    private func lay(_ width: Double) -> (name: TextLayout, value: TextLayout) {
        if let laid, laid.width == width { return (laid.name, laid.value) }
        let n = TextLayout(name, font: Font(size: font.size, weight: 600, family: font.family), color: Color(hex: 0x555A62), maxLines: 0, maxWidth: nameWidth - 8)
        let v = TextLayout(value, font: font, color: Color(0, 0, 0, 1), maxLines: 0, maxWidth: max(20, width - nameWidth))
        laid = (width, n, v)
        return (n, v)
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size {
        let w = width ?? frame.width, (n, v) = lay(w)
        return Size(w, max(n.height, v.height) + 3)
    }
    override var printBreaks: [Double] { lay(frame.width).value.lines.map { $0.top + $0.height } }
    override func draw(_ canvas: Canvas) {
        let (n, v) = lay(frame.width)
        canvas.draw(n, at: Point(0, 0))
        canvas.draw(v, at: Point(nameWidth, 0))
    }
}

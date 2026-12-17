import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurPages
import LarkspurSystem

struct Hit { var spot: Spot, length: Int, words: String, place: String }

/// Shows an open book, one or two pages at a time. Each kind of book has its own.
class ReaderPane: View {
    /// Prints what is open, or saves it as a PDF document.
    func print(on window: Window, saving: Bool) {}
    var onMove: () -> Void = {}, onMenu: () -> Void = {}
    var look: BookSettings.Look { didSet { if look != oldValue { lookChanged() } } }
    var pageTheme: PageTheme { PageTheme.named(look.theme, isDark: Theme.appearance == .dark) }
    override func themeChanged() { super.themeChanged(); if look.theme == "auto", window != nil { lookChanged() } }
    var contents: [Entry] { [] }
    var isRightToLeft: Bool { false }
    private(set) var direction = 1.0

    init(_ look: BookSettings.Look) { self.look = look; super.init(); clipsToBounds = true }

    // What each kind does.
    func lookChanged() {}
    /// Where one is now.
    var spot: Spot { Spot() }
    /// From 0 to 1.
    var progress: Double { 0 }
    func go(to: Spot, length: Int = 0) {}
    func go(to: Entry) { go(to: Spot(chapter: to.chapter)) }
    /// Returns whether there was another page.
    @discardableResult func turn(_ by: Int) -> Bool { false }
    func goToEdge(atEnd: Bool) {}
    /// What is in view, for a bookmark.
    var shown: ClosedRange<Spot> { spot...spot }
    var placeName: String { "" }
    /// The words below the pages.
    var footer: (left: String, middle: String, right: String) { ("", "", "") }
    /// One chapter after the other. `found` gets what is new, and nil at the end. Returns what stops it.
    func search(_ words: String, _ found: @escaping ([Hit]?) -> Void) -> () -> Void { {} }
    func stop() {}
    var marker: ((Range<Int>) -> Void)?

    static let margins = Insets(top: 30, left: 56, bottom: 46, right: 56)
    private var captions = (CachedText(), CachedText(), CachedText()), news = CachedText()
    /// A short message that stands in place of the page number for a while.
    private var saying: (text: String, timer: EventLoop.Timer)?
    func say(_ text: String) {
        saying?.timer.cancel()
        saying = (text, Application.shared.loop.schedule(after: 6) { [weak self] in self?.saying = nil; self?.setNeedsDisplay(); self?.window?.accessibilityNeedsUpdate() })
        setNeedsDisplay()
        window?.accessibilityNeedsUpdate()
    }
    func drawFrame(_ canvas: Canvas, _ t: PageTheme) {
        canvas.fill(bounds, t.paper)
        if let saying {
            let font = Font(size: 12, weight: 600), w = min(bounds.width - 40, TextLayout(saying.text, font: font, color: t.ink).width + 28), r = Rect(((bounds.width - w) / 2).rounded(), bounds.height - 38, w, 24)
            canvas.fill(r, radius: 12, t.ink.opacity(0.08))
            news.draw(saying.text, in: r, font: font, color: t.ink, alignment: .center, on: canvas)
            return
        }
        let f = footer, r = Rect(32, bounds.height - 34, bounds.width - 64, 18), font = Font(size: 11.5), third = r.width * 0.36
        captions.0.draw(f.left, in: Rect(r.x, r.y, third, r.height), font: font, color: t.quiet, alignment: .left, on: canvas)
        captions.1.draw(f.middle, in: Rect(r.x + third, r.y, r.width - 2 * third, r.height), font: font, color: t.quiet, alignment: .center, on: canvas)
        captions.2.draw(f.right, in: Rect(r.x + r.width - third, r.y, third, r.height), font: font, color: t.quiet, alignment: .trailing, on: canvas)
    }

    // MARK: Keys, wheel and clicks

    override var acceptsMouse: Bool { true }
    override var acceptsFocus: Bool { true }
    override var takesFocusOnClick: Bool { true }
    override var accessibility: Accessibility? { let f = footer; return Accessibility(.group, label: tr("Pages"), value: ([saying?.text ?? ""] + [f.left, f.middle, f.right]).filter { !$0.isEmpty }.joined(separator: ", ")) }
    override func accessibilityScroll(_ d: AccessibilityScroll) { turn(d == .down || d == .right ? 1 : -1) }
    /// Books in Arabic or Hebrew go the other way.
    func turnToThe(right: Bool) { turn(right != isRightToLeft ? 1 : -1) }
    override func keyDown(_ event: KeyEvent) -> Bool {
        guard event.modifiers.isEmpty || event.modifiers == .shift && event.key == .space else { return false }
        switch event.key {
        case .left: turnToThe(right: false)
        case .right: turnToThe(right: true)
        case .up, .pageUp: turn(-1)
        case .down, .pageDown: turn(1)
        case .space: turn(event.modifiers.contains(.shift) ? -1 : 1)
        case .home: goToEdge(atEnd: false)
        case .end: goToEdge(atEnd: true)
        default: return false
        }
        return true
    }
    override func mouseUp(_ event: MouseEvent) { clicked(event.location) }
    func clicked(_ p: Point) {
        let edge = max(48, bounds.width * 0.12)
        if p.x < edge { turnToThe(right: false) } else if p.x > bounds.width - edge { turnToThe(right: true) }
    }
    private var swept = 0.0, hasTurned = false, lastWheel = -1.0
    override func scroll(_ event: ScrollEvent) -> Bool {
        if event.modifiers.contains(.command) || event.modifiers.contains(.control) { return false }
        let d = abs(event.delta.x) > abs(event.delta.y) ? event.delta.x * (isRightToLeft ? -1 : 1) : event.delta.y
        if event.phase == .wheel {
            // One page for a push of the wheel, not for each of its steps.
            guard d != 0, EventLoop.now - lastWheel > 0.18 else { return true }
            lastWheel = EventLoop.now
            turn(d > 0 ? 1 : -1)
            return true
        }
        if event.phase == .began { (swept, hasTurned) = (0, false) }
        swept += d
        if !hasTurned, abs(swept) > 60 { hasTurned = true; turn(swept > 0 ? 1 : -1) }
        return true
    }

    // MARK: Turning

    private var slide = Spring(1, response: 0.34, damping: 1)
    /// How far a turn is, from 0 to 1, and to which side.
    var turned: Double { slide.value }
    func startTurn(_ by: Int) {
        direction = by > 0 ? 1 : -1
        if isRightToLeft { direction = -direction }
        slide = Spring(Theme.reducesMotion ? 1 : 0, response: 0.34, damping: 1)
        slide.target = 1
        setNeedsLayout(); setNeedsDisplay()
    }
    func place() {}
    override func animate(by dt: Double) -> Bool {
        guard !slide.isSettled else { return false }
        slide.advance(by: min(dt, 1.0 / 30))
        place()
        setNeedsDisplay()
        return !slide.isSettled
    }
}

// MARK: - EPUB

final class EpubPane: ReaderPane {
    let book: Epub
    var notes: [Note] = [] { didSet { showNotes() } }
    var onLink: (String) -> Void = { _ in }, onNote: (Note, Rect) -> Void = { _, _ in }, itemsOf: (Range<Int>) -> [MenuItem] = { _ in [] }
    private struct Laid { var page: Page, pages: [Range<Double>] }
    private var laid: [Int: Laid] = [:], used: [Int] = []
    private var now = PageView(), before = PageView()
    private var chapter = 0, at = 0, offset = 0, size = Size(0, 0)
    private var wanted: (fragment: String?, atEnd: Bool, reveal: Range<Int>?)?
    private var pictures: [String: PagePicture] = [:]

    init(_ book: Epub, _ spot: Spot, _ look: BookSettings.Look) {
        self.book = book
        super.init(look)
        (chapter, offset) = (min(max(0, spot.chapter), book.chapters.count - 1), spot.offset)
        for v in [now, before] { prepare(v) }
        before.isHidden = true
    }
    private func prepare(_ v: PageView) {
        addSubview(v)
        v.title = tr("Page")
        v.onLink = { [unowned self] in follow($0) }
        v.extraItems = { [unowned self] in itemsOf($0) }
        v.onClick = { [unowned self, unowned v] p in
            if let page = v.page, let n = notes.last(where: { n in n.spot.chapter == chapter && page.rects(for: n.spot.offset..<n.end).contains { $0.contains(v.toPage(p)) } }), let r = page.rects(for: n.spot.offset..<n.end).first.flatMap(v.fromPage) { return onNote(n, r) }
            clicked(Point(p.x + v.frame.x, p.y))
        }
    }
    override var contents: [Entry] { book.contents }
    override var isRightToLeft: Bool { book.isRightToLeft }
    var selection: Range<Int> { now.selection }
    var page: Page? { laid[chapter]?.page }
    /// For popovers about the selected words.
    var selectionRect: Rect? { page?.rects(for: selection).lazy.compactMap { self.now.fromPage($0) }.first }
    var selectionView: PageView { now }
    func copy() { now.perform(.copy) }

    // MARK: Laying out

    private var columns: Int { look.columns == 1 ? 1 : look.columns == 2 ? (bounds.width >= 700 ? 2 : 1) : bounds.width >= 940 ? 2 : 1 }
    private var gap: Double { 64 }
    private var columnWidth: Double {
        let m = Self.margins, room = bounds.width - m.left - m.right, most = look.size * 36
        return max(120, min(most, (room - Double(columns - 1) * gap) / Double(columns))).rounded(.down)
    }
    private var columnHeight: Double { max(80, (bounds.height - Self.margins.top - Self.margins.bottom).rounded(.down)) }

    /// The chapter that is open, on paper in black on white.
    override func print(on window: Window, saving: Bool) {
        let i = chapter, path = book.chapters[i].path, book = self.book
        let pages = PrintPages(title: book.title.isEmpty ? tr("Book") : book.title)
        let tallest = pages.setup.content.height
        pages.view { width in
            var o = Page.Options()
            (o.width, o.size, o.family, o.color, o.link, o.margin, o.smallest, o.tallest) = (width, 11, "Noto Serif", Color(0, 0, 0), Color(hex: 0x0A60D8), 0, 7, tallest)
            o.ignoresColors = true
            let loader = Page.Loader(picture: { href in
                let at = Epub.join(path, href)
                guard let data = book.data(at), let size = PictureSize.of(data) else { return .missing }
                return .picture(PagePicture((try? PictureFile.read(data, fitting: 2400, 2400).get())?.frames.first?.image, size: size))
            }, style: { book.text(Epub.join(path, $0)) })
            let view = PageView()
            view.show(Page(book.root(i), options: o, loader: loader))
            return view
        }
        if saving { PrintDialog.saveAsPDF(pages, on: window) } else { PrintDialog.show(pages, on: window) }
    }
    private func laid(_ i: Int) -> Laid {
        if let l = laid[i] { used.removeAll { $0 == i }; used.append(i); return l }
        let t = pageTheme, path = book.chapters[i].path
        var o = Page.Options()
        (o.width, o.size, o.color, o.link, o.tallest, o.margin) = (columnWidth, look.size, t.ink, t.link, columnHeight, 0)
        o.ignoresColors = true
        o.isDark = t.isDark
        let font = readingFonts.first { $0.name == look.font } ?? readingFonts[0]
        o.family = font.family
        o.ignoresFonts = font.name != "book"
        (o.lineHeight, o.isJustified) = (look.spacing, look.isJustified)
        o.smallest = 9
        let page = Page(book.root(i), options: o, loader: Page.Loader(picture: { [unowned self] in picture($0, path) }, style: { [unowned self] in book.text(Epub.join(path, $0)) }))
        let l = Laid(page: page, pages: page.pages(height: columnHeight))
        laid[i] = l
        used.append(i)
        // Those that were looked at last are kept; the others can be made again.
        while used.count > 4 { laid[used.removeFirst()] = nil }
        return l
    }
    private func picture(_ href: String, _ from: String) -> Page.Found {
        let path = Epub.join(from, href)
        if let p = pictures[path] { return .picture(p) }
        guard let data = book.data(path), let size = PictureSize.of(data) else { return .missing }
        let made = PagePicture(size: size)
        pictures[path] = made
        Application.shared.loop.inBackground({ (try? PictureFile.read(data, fitting: 2000, 2000).get())?.frames.first?.image }) { [weak self] i in made.image = i; self?.now.setNeedsDisplay() }
        return .picture(made)
    }
    override func lookChanged() { again() }
    private func again() {
        if let l = laid[chapter], l.pages.indices.contains(at), wanted == nil { offset = keep ?? l.page.offset(atHeight: l.pages[at].lowerBound) }
        (laid, used) = ([:], [])
        arrange()
    }
    /// The exact place that was asked for, as long as no page is turned.
    private var keep: Int?
    override func layout() {
        guard bounds.width > 10, bounds.height > 10 else { return }
        if bounds.size != size { size = bounds.size; again() } else { place() }
    }
    /// Shows the page with the place that is looked for.
    private func arrange() {
        guard size.width > 10 else { return }
        let l = laid(chapter)
        var y: Double?
        if let w = wanted {
            wanted = nil
            if w.atEnd { at = l.pages.count - 1 } else if let f = w.fragment { y = l.page.place(of: f) ?? 0 }
            if let r = w.reveal { offset = r.lowerBound; y = l.page.height(of: offset) }
            if w.atEnd { at -= at % columns; offset = l.page.offset(atHeight: l.pages[at].lowerBound); keep = offset; return present() }
        }
        let height = (y ?? l.page.height(of: offset)) + 2
        at = l.pages.firstIndex { $0.upperBound > height } ?? l.pages.count - 1
        at -= at % columns
        keep = y == nil ? offset : l.page.offset(atHeight: y!)
        offset = keep!
        present()
    }
    private func present() {
        let l = laid(chapter), w = columnWidth, all = Double(columns) * w + Double(columns - 1) * gap, left = ((bounds.width - all) / 2).rounded()
        var frames: [PageView.Frame] = []
        for c in 0..<columns where at + c < l.pages.count {
            let side = isRightToLeft ? columns - 1 - c : c
            frames.append(.init(l.pages[at + c], at: Point(left + Double(side) * (w + gap), Self.margins.top)))
        }
        now.isDark = pageTheme.isDark
        now.show(l.page, frames)
        showNotes()
        place()
        setNeedsDisplay()
        accessibilityChanged()
        onMove()
        // The next one is ready when it is wanted.
        if at + columns >= l.pages.count, chapter + 1 < book.chapters.count, laid[chapter + 1] == nil {
            Application.shared.loop.schedule(after: 0.4) { [weak self] in if let self, size.width > 10, chapter + 1 < book.chapters.count { _ = laid(chapter + 1) } }
        }
    }
    override func place() {
        let w = bounds.width, t = turned
        now.frame = Rect((direction * w * (1 - t)).rounded(), 0, w, bounds.height)
        now.isHidden = false
        before.isHidden = t >= 0.999
        before.frame = Rect((-direction * w * t).rounded(), 0, w, bounds.height)
    }
    private func showNotes() {
        let t = pageTheme
        now.marks = notes.filter { $0.spot.chapter == chapter }.map { .init($0.spot.offset..<max($0.spot.offset, $0.end), t.marker($0.color), isUnderline: PageTheme.isUnderline($0.color)) }
    }
    override func draw(_ canvas: Canvas) { drawFrame(canvas, pageTheme) }

    // MARK: Going places

    override var spot: Spot { Spot(chapter: chapter, offset: keep ?? offset) }
    override var shown: ClosedRange<Spot> {
        guard let l = laid[chapter], l.pages.indices.contains(at) else { return spot...spot }
        let a = l.page.offset(atHeight: l.pages[at].lowerBound), last = min(l.pages.count, at + columns), b = last == l.pages.count ? l.page.length : l.page.offset(atHeight: l.pages[last].lowerBound) - 1
        return Spot(chapter: chapter, offset: min(a, spot.offset))...Spot(chapter: chapter, offset: max(a, b, spot.offset))
    }
    override var progress: Double {
        let start = book.starts[chapter], end = chapter + 1 < book.starts.count ? book.starts[chapter + 1] : 1
        guard let l = laid[chapter] else { return start }
        let done = chapter + 1 == book.chapters.count && at + columns >= l.pages.count ? 1 : Double(at) / Double(max(1, l.pages.count))
        return start + (end - start) * done
    }
    override var placeName: String { book.entry(at: chapter)?.title ?? "" }
    override var footer: (left: String, middle: String, right: String) {
        guard let l = laid[chapter] else { return ("", "", "") }
        let last = min(l.pages.count, at + columns), left = l.pages.count - last
        return (placeName, l.pages.count == 1 ? "" : last == at + 1 ? tr("Page \(last) of \(l.pages.count)") : tr("Pages \(at + 1)–\(last) of \(l.pages.count)"), left > 0 && left < 100 ? tr("\(left) pages left in this chapter  ·  \(Int(progress * 100)) %", one: "\(left) page left in this chapter  ·  \(Int(progress * 100)) %", count: left) : "\(Int(progress * 100)) %")
    }
    private func swap(_ by: Int) { (now, before) = (before, now); startTurn(by) }
    override func turn(_ by: Int) -> Bool {
        guard let l = laid[chapter] else { return false }
        let new = at + by * columns
        if l.pages.indices.contains(new) { at = new }
        else if new < 0, at > 0 { at = 0 }
        else if by > 0, chapter + 1 < book.chapters.count { chapter += 1; at = 0 }
        else if by < 0, chapter > 0 { chapter -= 1; let n = laid(chapter).pages.count - 1; at = n - n % columns }
        else { return false }
        keep = nil
        let m = laid(chapter)
        offset = m.page.offset(atHeight: m.pages[at].lowerBound)
        swap(by)
        present()
        return true
    }
    override func go(to s: Spot, length: Int = 0) {
        let isSame = s.chapter == chapter
        (chapter, offset, keep) = (min(max(0, s.chapter), book.chapters.count - 1), s.offset, nil)
        wanted = length > 0 ? (nil, false, s.offset..<s.offset + length) : nil
        arrange()
        if length > 0 { now.select(s.offset..<s.offset + length) }
        _ = isSame
    }
    override func go(to e: Entry) { go(chapter: e.chapter, e.fragment) }
    func go(chapter c: Int, _ fragment: String?) {
        (chapter, offset, keep) = (c, 0, nil)
        wanted = fragment.map { ($0, false, nil) }
        arrange()
    }
    override func goToEdge(atEnd: Bool) { if atEnd { wanted = (nil, true, nil) } else { offset = 0 }; keep = nil; arrange() }
    private func follow(_ href: String) {
        if let to = book.resolve(href, from: book.chapters[chapter].path) { onLink(""); go(chapter: to.chapter, to.fragment) } else { onLink(href) }
    }

    // MARK: Finding

    override func search(_ words: String, _ found: @escaping ([Hit]?) -> Void) -> () -> Void {
        var i = 0, isOver = false
        func step() {
            guard !isOver else { return }
            guard i < book.chapters.count else { return found(nil) }
            let page = laid[i]?.page ?? Page(book.root(i), options: Page.Options())
            let hits = page.find(words, most: 200).map { r -> Hit in
                let a = page.string(max(0, r.lowerBound - 24)..<r.lowerBound).split(whereSeparator: \.isNewline).last.map(String.init) ?? "", b = page.string(r.lowerBound..<min(page.length, r.upperBound + 50)).split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
                return Hit(spot: Spot(chapter: i, offset: r.lowerBound), length: r.count, words: (r.lowerBound > 24 ? "…" : "") + a + b, place: book.entry(at: i)?.title ?? "")
            }
            if !hits.isEmpty { found(hits) }
            i += 1
            Application.shared.loop.schedule(after: 0) { step() }
        }
        step()
        return { isOver = true }
    }
    func words(_ r: Range<Int>) -> String { page?.string(r).trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
}

// MARK: - PDF

final class PDFPane: ReaderPane {
    private let reader: PageReader, texts: PageReader, info: PDFInfo, file: String
    private var at = 0, old: [(Int, Rect)] = []
    private struct Key: Hashable { var page: Int, width: Int }
    private var pictures: [Key: Image] = [:], order: [Key] = [], asked: Set<Key> = []
    private var mark: (page: Int, boxes: [Rect])?

    static func open(_ path: String, password: String, _ spot: Spot, _ look: BookSettings.Look, _ done: @escaping (Result<PDFPane, PageReader.Failure>) -> Void) {
        let reader = PageReader(path)
        reader.ask(["open", password], { try? JSONDecoder().decode(PDFInfo.self, from: $0) }) { answer in
            done(answer.flatMap { $0.pages.isEmpty ? .failure(.ended) : .success(PDFPane(path, password, reader, $0, spot, look)) })
        }
    }
    private init(_ path: String, _ password: String, _ reader: PageReader, _ info: PDFInfo, _ spot: Spot, _ look: BookSettings.Look) {
        (self.reader, self.info, texts, file) = (reader, info, PageReader(path), path)
        super.init(look)
        texts.ask(["open", password], { _ in true }) { _ in }
        at = min(max(0, spot.chapter), info.pages.count - 1)
    }
    /// The document as it is, with the page one is at.
    override func print(on window: Window, saving: Bool) {
        let file = self.file, name = (file as NSString).lastPathComponent
        let read: (@escaping (Data?) -> Void) -> Void = { done in Application.shared.loop.inBackground({ FileManager.default.contents(atPath: file) }, then: done) }
        if saving {
            FileDialog.save(tr("Export as PDF"), name: name, [FileDialog.Kind(tr("PDF Document"), ["pdf"])], on: window) { answer in
                guard let to = answer?.files.first, to != file else { return }
                read { data in if let data { try? data.write(to: URL(fileURLWithPath: to), options: .atomic) } }
            }
        } else {
            PrintDialog.show(name, pages: info.pages.count, current: at + 1, ending: "pdf", on: window, read)
        }
    }
    override var contents: [Entry] { info.outline.compactMap { e in e.page.map { Entry(title: e.title, level: min(e.level, 5), chapter: $0, fragment: nil) } } }
    override func lookChanged() { pictures = [:]; order = []; setNeedsDisplay(); onMove() }
    override func layout() { setNeedsDisplay() }

    private var columns: Int {
        let p = info.pages[at], h = bounds.height - 60, wide = h * p.width / max(1, p.height)
        return look.columns == 1 ? 1 : wide * 2 + 60 <= bounds.width || look.columns == 2 ? 2 : 1
    }
    /// The pages beside each other. The first one is alone, as the cover of a book is.
    private func spread(_ i: Int) -> [Int] {
        guard columns == 2, i > 0 else { return [i] }
        let first = i % 2 == 1 ? i : i - 1
        return [first, first + 1].filter { $0 < info.pages.count }
    }
    private func places(_ some: [Int]) -> [(Int, Rect)] {
        let sizes = some.map { info.pages[$0] }, room = Size(bounds.width - 48, bounds.height - 62)
        let f = min(room.width / max(1, sizes.reduce(0) { $0 + $1.width }), room.height / max(1, sizes.map(\.height).max() ?? 1))
        let all = sizes.reduce(0) { $0 + $1.width * f }
        var x = ((bounds.width - all) / 2).rounded()
        return zip(some, sizes).map { i, s in
            let r = Rect(x, (16 + (room.height - s.height * f) / 2).rounded(), (s.width * f).rounded(), (s.height * f).rounded())
            x += r.width
            return (i, r)
        }
    }
    private func picture(_ i: Int, _ r: Rect) -> Image? {
        let w = max(1, Int(r.width * pixelScale)), h = max(1, Int(r.height * pixelScale)), key = Key(page: i, width: w)
        if let p = pictures[key] { return p }
        if asked.insert(key).inserted {
            let s = Double(w) / max(1, info.pages[i].width)
            reader.ask(["render", "\(i)", "0", "\(s)", "0", "0", "\(w)", "\(h)"], urgency: 1, { $0.withUnsafeBytes { Image(pixels: $0, width: w, height: h) } }) { [weak self] answer in
                guard let self else { return }
                asked.remove(key)
                guard let p = try? answer.get() else { return }
                pictures[key] = p
                order.append(key)
                while order.count > 12 { pictures[order.removeFirst()] = nil }
                setNeedsDisplay()
            }
        }
        // The same page in another size, until then.
        return pictures.first { $0.key.page == i }?.value
    }
    override func draw(_ canvas: Canvas) {
        let t = pageTheme
        drawFrame(canvas, PageTheme(name: "", title: "", paper: t.isDark ? Color(hex: 0x1C1C1E) : t.name == "sepia" ? Color(hex: 0xEADFC8) : Color(hex: 0xE4E4E8), ink: t.isDark ? Color(hex: 0xD0D0D4) : Color(hex: 0x2A2A2E), link: t.link, isDark: t.isDark))
        let x = turned, w = bounds.width
        func show(_ all: [(Int, Rect)], _ dx: Double) {
            for (i, r) in all {
                let r = r.offsetBy(dx.rounded(), 0)
                canvas.shadow(r, radius: 1, blur: 12, Color(0, 0, 0, 0.28))
                canvas.fill(r, Color(1, 1, 1))
                if let p = picture(i, r) { canvas.draw(p, in: r) }
                if let m = mark, m.page == i { let f = r.width / max(1, info.pages[i].width); for b in m.boxes { canvas.fill(Rect(r.x + b.x * f, r.y + b.y * f, b.width * f, b.height * f).insetBy(-1.5), radius: 2, Color(hex: 0xFFC400, 0.4)) } }
                // Pages of a file have their own colours, so they are only made calmer.
                if t.name == "sepia" { canvas.fill(r, Color(hex: 0xE8C98A, 0.22)) } else if t.isDark { canvas.fill(r, Color(0, 0, 0, t.name == "night" ? 0.45 : 0.25)) }
            }
        }
        if x < 0.999 { show(old, -direction * w * x) }
        let here = places(spread(at))
        show(here, direction * w * (1 - x))
        if x >= 0.999, let last = here.last?.0, last + 1 < info.pages.count { for (i, r) in places(spread(last + 1)) { _ = picture(i, r) } }
    }

    override var spot: Spot { Spot(chapter: at) }
    override var shown: ClosedRange<Spot> { let s = spread(at); return Spot(chapter: s[0])...Spot(chapter: s.last!, offset: .max) }
    override var progress: Double { Double(spread(at).last! + 1) / Double(info.pages.count) }
    private func name(_ i: Int) -> String { let l = info.pages[i].label; return l.isEmpty ? "\(i + 1)" : l }
    override var placeName: String { contents.last { $0.chapter <= at }?.title ?? tr("Page \(name(at))") }
    override var footer: (left: String, middle: String, right: String) {
        let s = spread(at)
        return (contents.last { $0.chapter <= at }?.title ?? "", (s.count == 1 ? tr("Page \(name(s[0])) of \(info.pages.count)") : tr("Pages \(name(s[0]))–\(name(s[1])) of \(info.pages.count)")), "\(Int(progress * 100)) %")
    }
    private func move(_ i: Int) {
        let new = min(max(0, i), info.pages.count - 1), now = spread(at)
        guard new != at else { return }
        old = places(now)
        let by = new > at ? 1 : -1, isSame = now.contains(new)
        at = new
        if !isSame { startTurn(by) }
        setNeedsDisplay(); accessibilityChanged(); onMove()
    }
    override func turn(_ by: Int) -> Bool {
        let s = spread(at), to = by > 0 ? s.last! + 1 : s[0] - 1
        guard info.pages.indices.contains(to) else { return false }
        mark = nil
        move(spread(to)[0])
        return true
    }
    override func go(to s: Spot, length: Int = 0) {
        mark = nil
        move(s.chapter)
        guard length > 0 else { return }
        texts.ask(["text", "\(s.chapter)"], urgency: 3, { PageText(json: $0) }) { [weak self] answer in
            guard let self, let t = try? answer.get() else { return }
            mark = (s.chapter, t.rects(s.offset..<s.offset + length)); setNeedsDisplay()
        }
    }
    override func goToEdge(atEnd: Bool) { move(atEnd ? info.pages.count - 1 : 0) }
    override func search(_ words: String, _ found: @escaping ([Hit]?) -> Void) -> () -> Void {
        var isOver = false
        let pattern = PageText.pattern(words)
        guard !pattern.isEmpty else { found(nil); return {} }
        func step(_ i: Int) {
            guard !isOver else { return }
            guard i < info.pages.count else { return found(nil) }
            texts.ask(["text", "\(i)"], { PageText(json: $0) }) { [weak self] answer in
                guard let self, !isOver else { return }
                if let t = try? answer.get() { let hits = t.find(pattern).map { Hit(spot: Spot(chapter: i, offset: $0.lowerBound), length: $0.count, words: t.surroundings($0), place: tr("Page \(self.name(i))")) }; if !hits.isEmpty { found(hits) } }
                step(i + 1)
            }
        }
        step(0)
        return { isOver = true }
    }
}

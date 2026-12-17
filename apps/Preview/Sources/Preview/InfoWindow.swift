import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// What is known about the document in front, in tabs as in the Mac's inspector: General, More Info
/// with what the camera wrote, Keywords, and the place where a photo was taken.
final class InfoWindow {
    private static var open: InfoWindow?
    private let window: Window, document: Document
    private let tabs: SegmentedControl, pages: [View], holder = View()
    static func show(_ document: Document) {
        if let open, open.document === document { return open.window.activate() }
        open?.window.close()
        open = InfoWindow(document)
        open!.window.activate()
    }
    private init(_ document: Document) {
        self.document = document
        // What a camera writes is at the start of the file.
        let data = document is PictureDocument ? try? Data(contentsOf: URL(fileURLWithPath: document.path), options: .mappedIfSafe) : nil
        let camera = data.map(PictureNotes.facts(of:)) ?? [], details = data.map(PictureNotes.details(of:))
        var titles = [tr("General")], pages: [View] = [Self.page(Self.general(document))]
        if !camera.isEmpty { titles.append(tr("More Info")); pages.append(Self.page(Self.more(camera))) }
        titles.append(tr("Keywords")); pages.append(Keywords(document.path))
        if let north = details?.north, let east = details?.east { titles.append(tr("Location")); pages.append(Location(north, east)) }
        self.pages = pages
        tabs = SegmentedControl(titles, selected: 0)
        tabs.accessibilityLabel = tr("Inspector")
        tabs.areTabs = true
        window = Window(title: tr("\(document.name) Info"), size: Size(340, 380), minimumSize: Size(320, 260), kind: .settings)
        window.content.addSubview(Filling(Layout(tabs, holder)))
        for page in pages { holder.addSubview(Filling(page)) }
        tabs.onChange = { [unowned self] in choose($0) }
        choose(0)
        window.onClose = { [unowned self] in if Self.open === self { Self.open = nil } }
    }
    private func choose(_ i: Int) {
        for (n, page) in pages.enumerated() { page.superview?.isHidden = n != i }
        if let keywords = pages[i] as? Keywords { window.focus(keywords.field) }
        window.accessibilityNeedsUpdate()
    }
    /// The tabs at the top, the chosen page below.
    private final class Layout: View {
        private let tabs: View, page: View
        init(_ tabs: View, _ page: View) { (self.tabs, self.page) = (tabs, page); super.init(); addSubview(tabs); addSubview(page) }
        override func layout() {
            let size = tabs.naturalSize()
            tabs.frame = Rect(((bounds.width - size.width) / 2).rounded(), 12, size.width, size.height)
            page.frame = Rect(0, 12 + size.height + 6, bounds.width, max(0, bounds.height - size.height - 18))
        }
    }
    private static func page(_ views: [View]) -> View { ScrollView(Stack(.vertical, spacing: 7, insets: Insets(top: 8, left: 16, bottom: 18, right: 16), alignment: .fill, views)) }
    private static func fact(_ name: String, _ value: String) -> View? { value.isEmpty ? nil : Fact(name, value, column: 92) }
    private static func heading(_ text: String) -> View { let label = Label(text, font: Font(size: 12, weight: 600)); label.isHeading = true; return label }
    private static func number(_ v: Double, _ digits: Int = 1) -> String { v.formatted(.number.precision(.fractionLength(0...digits))) }

    private static func general(_ document: Document) -> [View] {
        var views: [View?] = [heading(tr("File")), fact(tr("Name"), document.name), fact(tr("Where"), (document.path as NSString).deletingLastPathComponent)]
        if let attributes = try? FileManager.default.attributesOfItem(atPath: document.path) {
            views.append(fact(tr("Size"), FileSize.text((attributes[.size] as? Int64) ?? 0)))
            let format = DateFormatter()
            (format.locale, format.dateStyle, format.timeStyle) = (RegionSettings.store.settings.locale, .medium, .short)
            if let date = attributes[.creationDate] as? Date { views.append(fact(tr("Created"), format.string(from: date))) }
            if let date = attributes[.modificationDate] as? Date { views.append(fact(tr("Modified"), format.string(from: date))) }
        }
        views.append(Rule())
        if let pdf = document as? PDFDocument {
            views += [heading(tr("Document")), fact(tr("Title"), pdf.info.title), fact(tr("Author"), pdf.info.author), fact(tr("Pages"), pdf.count.formatted())]
            let size = pdf.extent(0)
            views.append(fact(tr("Page size"), tr("\(number(size.width / 72 * 2.54)) × \(number(size.height / 72 * 2.54)) cm")))
            views.append(fact(tr("Encrypted"), pdf.isProtected ? tr("Yes") : tr("No")))
            if !pdf.info.mayCopy { views.append(fact(tr("Copying"), tr("Not allowed"))) }
            if !pdf.info.mayChange { views.append(fact(tr("Changing"), tr("Not allowed"))) }
        } else if let picture = document as? PictureDocument {
            views.append(heading(tr("Picture")))
            views.append(fact(tr("Dimensions"), picture.isDrawing ? "\(picture.width.formatted()) × \(picture.height.formatted())" : tr("\(picture.width.formatted()) × \(picture.height.formatted()) pixels")))
            let millions = Double(picture.width * picture.height) / 1_000_000
            if !picture.isDrawing, millions >= 0.95 { views.append(fact(tr("Resolution"), tr("\(number(millions)) megapixels", one: "\(number(millions)) megapixel", count: number(millions) == "1" ? 1 : max(2, Int(millions))))) }
            if picture.frames.count > 1 { views.append(fact(tr("Frames"), picture.frames.count.formatted())) }
        }
        return views.compactMap { $0 }
    }
    private static func more(_ camera: [(name: String, value: String)]) -> [View] {
        [heading(tr("Photo"))] + camera.compactMap { fact($0.name, $0.value) }
    }
}

/// Words that describe a file, to find it by. They are the tags that Home shows.
private final class Keywords: View {
    let field = TextField(placeholder: tr("Add a keyword"))
    private let path: String
    private let list = Stack(.vertical, spacing: 4, alignment: .fill), scroller: ScrollView
    private let note = Label(tr("Keywords are kept as tags of the file, which Home shows and finds."), font: Font(size: 11), isSecondary: true, maxLines: 3)
    init(_ path: String) {
        self.path = path
        scroller = ScrollView(list)
        super.init()
        list.accessibilityLabel = tr("Keywords")
        field.accessibilityLabel = tr("Add a keyword")
        field.onSubmit = { [unowned self] text in
            let word = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: " ")
            guard !word.isEmpty else { return true }
            var tags = FileTags.read(path)
            if !tags.contains(word) { tags.append(word) }
            if !FileTags.write(tags, to: path) { Sound.alert() }
            field.text = ""
            fill()
            return true
        }
        [field, scroller, note].forEach(addSubview)
        fill()
    }
    private func fill() {
        list.subviews.forEach { $0.removeFromSuperview() }
        for tag in FileTags.read(path) {
            let remove = Button("", symbol: .cross) { [unowned self] in
                if !FileTags.write(FileTags.read(path).filter { $0 != tag }, to: path) { Sound.alert() }
                fill()
            }
            remove.accessibilityLabel = tr("Remove \(tag)")
            list.addSubview(Stack(.horizontal, spacing: 8, [Label(tag, font: Font(size: 13)), Spacer(), remove]))
        }
        list.setNeedsLayout()
        scroller.setNeedsLayout()
    }
    override func layout() {
        field.frame = Rect(16, 8, bounds.width - 32, 26)
        let noteHeight = note.naturalSize(forWidth: bounds.width - 32).height
        scroller.frame = Rect(16, 42, bounds.width - 32, max(0, bounds.height - 42 - noteHeight - 20))
        note.frame = Rect(16, bounds.height - noteHeight - 12, bounds.width - 32, noteHeight)
    }
}

/// Where a photo was taken: a pin on the map of the world, and the place in degrees.
private final class Location: View {
    private let north: Double, east: Double, words: String
    private var text = CachedText()
    init(_ north: Double, _ east: Double) {
        (self.north, self.east) = (north, east)
        func part(_ v: Double, _ plus: String, _ minus: String) -> String { abs(v).formatted(.number.precision(.fractionLength(4))) + "° " + (v < 0 ? minus : plus) }
        words = part(north, tr("N", context: "north"), tr("S", context: "south")) + ", " + part(east, tr("E", context: "east"), tr("W", context: "west"))
        super.init()
    }
    private var mapRect: Rect {
        let w = bounds.width - 32, h = w * WorldMap.extent.height / WorldMap.extent.width
        return Rect(16, 10, w, min(h, bounds.height - 50))
    }
    override func draw(_ canvas: Canvas) {
        let r = mapRect, dark = Theme.appearance == .dark
        canvas.fill(r, radius: 8, dark ? Color(hex: 0x1B1C1F) : Color(hex: 0xDCE6F0))
        WorldMap.draw(canvas, in: r, land: dark ? Color(hex: 0x45474D) : Color(hex: 0xBFC8B8))
        canvas.stroke(r, radius: 8, width: 1, theme.separator)
        // The pin.
        let p = WorldMap.point(latitude: north, longitude: east, in: r)
        canvas.fill(Rect(p.x - 7, p.y - 7, 14, 14), radius: 7, Color(1, 1, 1))
        canvas.fill(Rect(p.x - 5, p.y - 5, 10, 10), radius: 5, Color(hex: 0xE5484D))
        text.draw(words, in: Rect(16, r.y + r.height + 10, bounds.width - 32, 18), font: Font(size: 12), color: theme.text, alignment: .center, on: canvas)
    }
    override var accessibility: Accessibility? { Accessibility(.image, label: tr("Location"), value: words) }
}

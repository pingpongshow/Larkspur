import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// What Command-Space opens: a field to type into, and below it what was found.
final class SearchPanel {
    private let server: WindowServer, model = SearchModel()
    var measure: (Screen) -> (width: Double, scale: Double) = { _ in (1280, 2) }
    /// Speaks what is chosen, as the keyboard stays with the field.
    var announce: (String) -> Void = { _ in }
    /// What the system can do, by name.
    var actions: () -> [SystemAction] { get { model.actions } set { model.actions = newValue } }
    private var panel: ScreenPanel?, view: SearchView?
    /// What was looked for last is still there shortly afterwards.
    private var last = (text: "", at: -1000.0)
    private static let remembers = 120.0

    init(_ server: WindowServer) {
        self.server = server
        server.onSearch = { [unowned self] in panel == nil ? open() : close() }
        model.onChange = { [unowned self] in view?.show(model.hits, for: model.text) }
    }

    private func open() {
        guard let screen = Application.shared.screens.first(where: { $0.name == server.screen }) ?? Application.shared.screens.first else { return }
        let (width, scale) = measure(screen), height = screen.pixels.height > 0 ? screen.pixels.height / scale : 800
        let top = (height * 0.2).rounded(), view = SearchView(room: Size(width, height - top), scale: scale)
        guard let panel = ScreenPanel(tr("Search"), on: screen, size: view.size, fromTop: top - SearchView.margin, content: view) else { return }
        (self.panel, self.view) = (panel, view)
        view.onBody = { [weak panel] in panel?.touchable = [$0] }
        view.onText = { [unowned self] in model.find($0) }
        view.onClose = { [unowned self] in close() }
        view.onChoose = { [unowned self] in announce($0.map { $0.detail.isEmpty ? $0.title : "\($0.title), \($0.detail)" } ?? "") }
        view.onOpen = { [unowned self] hit, reveals in
            model.chose(hit)
            // While the panel still has the keyboard, as only what is in use may bring another app to the front.
            if reveals, let reveal = hit.reveal { reveal() } else { hit.open() }
            close(forgets: true)
        }
        // A click on anything else takes the keyboard away.
        var hadKeyboard = false
        panel.onKeyChange = { [unowned self] has in
            if has { hadKeyboard = true } else if hadKeyboard { Application.shared.loop.schedule(after: 0) { [weak self] in self?.close() } }
        }
        panel.setTakesKeyboard(true)
        panel.touchable = [view.body]
        model.prepare()
        if !last.text.isEmpty, EventLoop.now - last.at < Self.remembers { view.start(with: last.text); model.find(last.text) }
        panel.show()
        panel.focus(view.field)
        view.field.selectAll()
    }
    func close(forgets: Bool = false) {
        guard let panel else { return }
        last = (forgets ? "" : view?.field.text ?? "", EventLoop.now)
        (self.panel, view) = (nil, nil)
        panel.close()
        announce("")
        model.find("")
    }
    func updateScreens() { if let panel, !Application.shared.screens.contains(where: { $0 === panel.screen }) { close() } }
}

final class SearchView: View {
    /// Around the panel, for its shadow.
    static let margin = 48.0
    private static let width = 660.0, fieldHeight = 58.0
    let field = TextField(placeholder: tr("Search"), font: Font(size: 23), isPlain: true)
    private let background = MaterialView(.menu), glass = Glass(), list = SearchList(), scroller: ScrollView, rest = Rest()
    private let full: Double
    private var height: Spring
    var onBody: (Rect) -> Void = { _ in }, onText: (String) -> Void = { _ in }, onClose: () -> Void = {}, onChoose: (SearchHit?) -> Void = { _ in }
    var onOpen: (SearchHit, _ reveals: Bool) -> Void = { _, _ in }
    let size: Size

    init(room: Size, scale: Double) {
        full = min(520, room.height - 100)
        size = Size(min(Self.width, room.width - 40) + 2 * Self.margin, full + 2 * Self.margin)
        scroller = ScrollView(list)
        height = Spring(Self.fieldHeight, response: 0.22, damping: 1)
        list.scale = scale
        super.init()
        background.cornerRadius = 24
        field.accessibilityLabel = tr("Search")
        addSubview(background)
        for view in [glass, rest, field, scroller] as [View] { background.addSubview(view) }
        field.onChange = { [unowned self] in onText($0); updateRest() }
        field.onSelect = { [unowned self] in updateRest() }
        field.onKey = { [unowned self] in take($0) }
        list.onOpen = { [unowned self] in onOpen($0, $1) }
        list.onChoose = { [unowned self] in updateRest(); onChoose(list.chosenHit) }
    }
    var body: Rect { Rect(Self.margin, Self.margin, size.width - 2 * Self.margin, height.value.rounded()) }
    func start(with text: String) { field.text = text }

    func show(_ hits: [SearchHit], for text: String) {
        list.show(hits)
        scroller.scroll(to: Point(0, 0), animated: false)
        height.target = hits.isEmpty ? Self.fieldHeight : min(full, Self.fieldHeight + list.naturalSize(forWidth: 600).height)
        if Theme.reducesMotion { height = Spring(height.target, response: 0.22, damping: 1); resized() }
        updateRest()
        onChoose(list.chosenHit)
        setNeedsLayout()
        setNeedsDisplay()
    }
    /// The rest of the name that Return would open, after what is typed.
    private func updateRest() {
        let typed = field.text, hit = list.chosenHit
        let isAtEnd = field.selectedRange.lowerBound == typed.utf16.count
        rest.text = typed.isEmpty || !isAtEnd || hit == nil || hit!.isAnswer ? "" : Self.completion(of: typed, hit!.title).map { String($0) } ?? "  —  \(hit!.title)"
        rest.start = field.caretRect.x + field.caretRect.width
        rest.setNeedsDisplay()
    }
    static func completion(of typed: String, _ name: String) -> Substring? {
        guard let range = name.range(of: typed, options: [.caseInsensitive, .diacriticInsensitive, .anchored]) else { return nil }
        return name[range.upperBound...]
    }

    private func take(_ event: KeyEvent) -> Bool {
        switch event.key {
        case .down where event.modifiers.isEmpty, .character("n") where event.modifiers == .control: choose(by: 1)
        case .up where event.modifiers.isEmpty, .character("p") where event.modifiers == .control: choose(by: -1)
        case .down where event.modifiers == .command: list.chooseSection(by: 1)
        case .up where event.modifiers == .command: list.chooseSection(by: -1)
        case .pageDown: choose(by: 8)
        case .pageUp: choose(by: -8)
        case .returnKey:
            guard !event.isRepeat, let hit = list.chosenHit else { return true }
            onOpen(hit, event.modifiers.contains(.command))
        case .character("r") where event.modifiers == .command:
            if let hit = list.chosenHit, hit.reveal != nil { onOpen(hit, true) }
        case .escape:
            if field.text.isEmpty { onClose() } else { field.text = ""; onText(""); updateRest() }
        case .character(".") where event.modifiers == .command, .character("w") where event.modifiers == .command: onClose()
        case .tab: complete()
        case .right where event.modifiers.isEmpty && field.selectedRange == field.text.utf16.count..<field.text.utf16.count && !rest.text.isEmpty: complete()
        default: return false
        }
        return true
    }
    private func choose(by step: Int) { list.choose(by: step) }
    private func complete() {
        guard let hit = list.chosenHit, !hit.isAnswer, hit.title != field.text else { return }
        field.text = hit.title
        field.select(hit.title.utf16.count..<hit.title.utf16.count)
        onText(hit.title)
        updateRest()
    }

    override func animate(by dt: Double) -> Bool {
        guard !height.isSettled else { return false }
        height.advance(by: dt)
        resized()
        return !height.isSettled
    }
    private func resized() { onBody(body); setNeedsLayout(); setNeedsDisplay() }
    override func layout() {
        background.frame = body
        let w = background.bounds.width, h = Self.fieldHeight, rtl = Theme.isRightToLeft
        glass.frame = Rect(rtl ? w - 54 : 14, 0, 40, h)
        field.frame = Rect(rtl ? 18 : 56, 8, w - 74, h - 16)
        rest.frame = field.frame
        scroller.isHidden = list.hits.isEmpty
        scroller.frame = Rect(0, h, w, max(0, background.bounds.height - h))
    }
    override func draw(_ canvas: Canvas) { canvas.shadow(body.offsetBy(0, 12), radius: 24, blur: 36, Color(0, 0, 0, 0.36)) }

    private final class Glass: View {
        override func draw(_ canvas: Canvas) { canvas.draw(.search, in: bounds, size: 27, weight: 2, theme.secondaryText) }
    }
    private final class Rest: View {
        var text = "", start = 0.0
        private var cache = CachedText()
        override func draw(_ canvas: Canvas) {
            // Beside text that runs the other way it would stand in the wrong place.
            guard !text.isEmpty, !Theme.isRightToLeft else { return }
            cache.draw(text, in: Rect(start, 0, bounds.width - start, bounds.height), font: Font(size: 23), color: theme.placeholder, on: canvas)
        }
    }
}

/// What was found, in sections.
final class SearchList: View {
    private(set) var hits: [SearchHit] = [], chosen = 0
    var scale = 2.0
    var onOpen: (SearchHit, _ reveals: Bool) -> Void = { _, _ in }, onChoose: () -> Void = {}
    private var rows: [Row] = [], headings: [(title: Label, y: Double)] = [], places: [Rect] = [], height = 0.0
    /// The mouse counts once it moves; the list may appear under it.
    private var rest: Point?
    var chosenHit: SearchHit? { hits.indices.contains(chosen) ? hits[chosen] : nil }

    func show(_ new: [SearchHit]) {
        hits = new
        chosen = 0
        rest = nil
        for heading in headings { heading.title.removeFromSuperview() }
        (headings, places) = ([], [])
        var y = 6.0, section: SearchHit.Section?
        for hit in hits {
            if hit.section != section, hit.section != .top {
                let label = Label(hit.section.title, font: Font(size: 11.5, weight: 600), isSecondary: true)
                label.isHeading = true
                addSubview(label)
                headings.append((label, y + 8))
                y += 28
            }
            section = hit.section
            let h = hit.section == .top ? 58.0 : 36.0
            places.append(Rect(0, y, 0, h))
            y += h
        }
        height = y + 8
        while rows.count < hits.count { let row = Row(self); rows.append(row); addSubview(row) }
        while rows.count > hits.count { rows.removeLast().removeFromSuperview() }
        for (i, hit) in hits.enumerated() { rows[i].show(hit, i) }
        setNeedsLayout()
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 600, height) }
    override func layout() {
        for (row, place) in zip(rows, places) { row.frame = Rect(8, place.y, bounds.width - 16, place.height) }
        for (title, y) in headings { title.frame = Rect(20, y, bounds.width - 40, 16) }
    }

    func choose(by step: Int) {
        guard !hits.isEmpty else { return }
        choose(min(max(0, chosen + step), hits.count - 1))
    }
    func chooseSection(by step: Int) {
        guard let now = chosenHit?.section else { return }
        let starts = hits.indices.filter { $0 == 0 || hits[$0].section != hits[$0 - 1].section }
        guard let i = starts.lastIndex(where: { hits[$0].section == now }) else { return }
        choose(starts[min(max(0, i + step), starts.count - 1)])
    }
    fileprivate func choose(_ i: Int, scrolls: Bool = true) {
        guard i != chosen, hits.indices.contains(i) else { return }
        let old = chosen
        chosen = i
        for i in [old, i] where rows.indices.contains(i) { rows[i].setNeedsDisplay() }
        // With the heading above the first one of a section.
        if scrolls { scrollToVisible(Rect(0, i == 0 ? 0 : places[i].y - (hits[i].section != hits[i - 1].section ? 30 : 4), 10, places[i].height + (i == 0 ? 6 : 34))) }
        onChoose()
    }
    fileprivate func pointed(at i: Int, _ p: Point) {
        guard let start = rest else { rest = p; return }
        guard abs(start.x - p.x) + abs(start.y - p.y) > 2 else { return }
        rest = Point(-1000, -1000)
        choose(i, scrolls: false)
    }

    private final class Row: View {
        private unowned let list: SearchList
        private var hit: SearchHit?, index = 0, image: Image?
        private var title = CachedText(), detail = CachedText()
        init(_ list: SearchList) { self.list = list; super.init() }

        func show(_ new: SearchHit, _ i: Int) {
            let isOther = new.id != hit?.id || new.title != hit?.title
            (hit, index) = (new, i)
            if isOther { image = nil }
            if case .subject(let subject) = new.picture {
                let pixels = Int(((new.section == .top ? 42 : 26) * list.scale).rounded())
                let found = Icons.shared.image(subject, pixels: pixels) { [weak self] ready in
                    guard let self, case .subject(subject)? = hit?.picture else { return }
                    image = ready
                    setNeedsDisplay()
                }
                image = found ?? image
            }
            accessibilityNeedsUpdate()
            setNeedsDisplay()
        }
        private func accessibilityNeedsUpdate() { setNeedsLayout() }

        override func draw(_ canvas: Canvas) {
            guard let hit else { return }
            let isChosen = index == list.chosen, isTop = hit.section == .top, rtl = Theme.isRightToLeft
            if isChosen { canvas.fill(bounds, radius: isTop ? 14 : 10, theme.accent) }
            let color = isChosen ? theme.onAccent : theme.text, quiet = isChosen ? theme.onAccent.opacity(0.78) : theme.secondaryText
            let side = isTop ? 42.0 : 26.0, left = isTop ? 10.0 : 9.0
            let icon = Rect(rtl ? bounds.width - left - side : left, (bounds.height - side) / 2, side, side)
            switch hit.picture {
            case .subject: if let image { canvas.draw(image, in: icon) }
            case .symbol(let symbol, let isQuiet):
                canvas.translated(icon.x, icon.y) {
                    canvas.scaled(side / 100, around: Point(0, 0)) {
                        Artwork.tile(canvas, from: Color(hex: isQuiet ? 0x9AA3B2 : 0x6EA8FF), to: Color(hex: isQuiet ? 0x667085 : 0x2F66DB))
                        canvas.draw(symbol, in: Artwork.body, size: 58, weight: 4.6, Color(1, 1, 1))
                    }
                }
            }
            let start = left + side + (isTop ? 12 : 10), width = bounds.width - start - 14
            func place(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Rect { Rect(rtl ? bounds.width - x - w : x, y, w, h) }
            if isTop {
                let hasDetail = !hit.detail.isEmpty
                title.draw(hit.title, in: place(start, hasDetail ? 8 : 0, width, hasDetail ? 24 : bounds.height), font: Font(size: 17, weight: 600), color: color, on: canvas)
                if hasDetail { detail.draw(hit.detail, in: place(start, 31, width, 18), font: Font(size: 12.5), color: quiet, on: canvas) }
            } else {
                let natural = TextLayout(hit.title, font: Font(size: 14), color: color).width.rounded(.up) + 1
                let first = hit.detail.isEmpty || hit.section == .apps ? width : min(natural, width * 0.68)
                title.draw(hit.title, in: place(start, 0, first, bounds.height), font: Font(size: 14), color: color, on: canvas)
                let second = width - first - 12
                if first < width, second > 40 { detail.draw(hit.detail, in: place(start + first + 12, 0, second, bounds.height), font: Font(size: 12), color: quiet, alignment: .trailing, on: canvas) }
            }
        }

        override var acceptsMouse: Bool { true }
        override func mouseMoved(_ event: MouseEvent) { list.pointed(at: index, Point(event.location.x, event.location.y + frame.y)) }
        override func mouseDown(_ event: MouseEvent) { list.choose(index, scrolls: false) }
        override func mouseUp(_ event: MouseEvent) {
            if bounds.contains(event.location), let hit { list.onOpen(hit, event.modifiers.contains(.command)) }
        }
        override var accessibility: Accessibility? {
            guard let hit else { return nil }
            var out = Accessibility(.listItem, label: hit.title)
            out.description = hit.detail.isEmpty ? nil : hit.detail
            out.isSelected = index == list.chosen
            out.actions = [.press]
            return out
        }
        override func accessibilityPress() { if let hit { list.onOpen(hit, false) } }
    }
    override var accessibility: Accessibility? { Accessibility(.list, label: tr("Results")) }
}

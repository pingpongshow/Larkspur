import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurMail
import LarkspurPages
import LarkspurSystem

/// What was said in a conversation, one message below the other.
final class Reader: View {
    private let pile = Pile(), scroller: ScrollView, empty = Label("", font: Font(size: 17, weight: 500), isSecondary: true)
    var cards: [LetterCard] { pile.cards }
    private(set) var subject = ""
    init() {
        scroller = ScrollView(pile)
        super.init()
        scroller.background = { $0.fieldBackground }
        empty.alignment = .center
        addSubview(scroller); addSubview(empty)
        pile.changed = { [unowned self] in pile.setNeedsLayout(); scroller.setNeedsLayout() }
    }
    var message = "" { didSet { empty.text = message; empty.isHidden = message.isEmpty; scroller.isHidden = !message.isEmpty } }
    override func draw(_ canvas: Canvas) { canvas.fill(bounds, theme.fieldBackground) }
    override func layout() { scroller.frame = bounds; empty.frame = Rect(20, bounds.height / 2 - 14, bounds.width - 40, 28) }
    /// Shows these, and leaves alone what is there already.
    func show(_ letters: [Letter], subject: String) {
        let old = Dictionary(uniqueKeysWithValues: pile.cards.map { ($0.letter.id, $0) }), isSame = pile.cards.contains { c in letters.contains { $0.id == c.letter.id } }
        // Read ones are folded if there are several, the last one never.
        let cards = letters.enumerated().map { i, l -> LetterCard in
            if let c = old[l.id] { c.letter = l; return c }
            let c = LetterCard(l, isOpen: i == letters.count - 1 || !l.isRead || l.flags.contains(.flagged), isAlone: letters.count == 1)
            c.onChange = { [unowned self] in pile.changed() }
            return c
        }
        cards.forEach { $0.isAlone = letters.count == 1 }
        self.subject = subject
        pile.show(cards, subject.isEmpty ? tr("No Subject") : subject)
        if !isSame { scroller.scroll(to: Point(0, 0), animated: false); wantsStart = letters.count > 1 }
    }
    private var wantsStart = false
    /// Goes to the first one that is new.
    func start() {
        guard wantsStart, let c = pile.cards.first(where: { !$0.letter.isRead }) ?? pile.cards.last else { return }
        wantsStart = false
        scroller.layout(); pile.layout()
        if c !== pile.cards.first { scroller.scroll(to: Point(0, max(0, c.frame.y - 10)), animated: false) }
    }
    /// The messages that are open, on paper; nil while none of them has come.
    func printPages() -> PrintPages? {
        let open = pile.cards.filter { $0.isOpen && $0.hasBody }
        guard !open.isEmpty else { return nil }
        let pages = PrintPages(title: subject.isEmpty ? tr("No Subject") : subject)
        for (i, card) in open.enumerated() {
            if i > 0 { pages.space(18) }
            card.addForPrinting(to: pages)
        }
        return pages
    }
    func bodyCame(_ id: Int) { pile.cards.first { $0.letter.id == id }?.load() }
    func reloadPages() { pile.cards.forEach { $0.reload() } }
    func focusText() { if let v = pile.cards.last(where: \.isOpen)?.page { window?.focus(v) } }
    func scrollPage(_ by: Double) -> Bool { let was = scroller.offset.y; scroller.scroll(to: Point(0, was + by * (bounds.height - 60))); return scroller.document.frame.height > bounds.height && (by > 0 ? was < scroller.document.frame.height - bounds.height - 2 : was > 0) }
}

private final class Pile: View {
    private(set) var cards: [LetterCard] = []
    private let title = Label("", font: Font(size: 20, weight: 650))
    var changed: () -> Void = {}
    init() { super.init(); title.maxLines = 3; title.isHeading = true; addSubview(title) }
    func show(_ new: [LetterCard], _ subject: String) {
        for c in cards where !new.contains(where: { $0 === c }) { c.end(); c.removeFromSuperview() }
        for c in new where !cards.contains(where: { $0 === c }) { addSubview(c) }
        cards = new
        title.text = subject
        changed()
    }
    private func top(_ w: Double) -> Double { title.naturalSize(forWidth: w - 48).height + 26 }
    override func naturalSize(forWidth width: Double? = nil) -> Size {
        let w = width ?? 500
        return Size(w, cards.reduce(top(w)) { $0 + $1.height(w - inset * 2) + gap } + 16)
    }
    private var inset: Double { cards.count > 1 ? 14 : 0 }
    private var gap: Double { cards.count > 1 ? 10 : 0 }
    override func layout() {
        let w = bounds.width
        title.frame = Rect(24, 16, w - 48, top(w) - 26)
        var y = top(w)
        for c in cards { let h = c.height(w - inset * 2); c.frame = Rect(inset, y, w - inset * 2, h); y += h + gap }
    }
}

/// One message.
final class LetterCard: View {
    var letter: Letter { didSet { if letter != oldValue { if letter.flags != oldValue.flags { setNeedsLayout(); setNeedsDisplay() } } } }
    private(set) var message: Message?, page: PageView?
    private(set) var isOpen: Bool
    var isAlone: Bool { didSet { if isAlone != oldValue { setNeedsDisplay() } } }
    var onChange: () -> Void = {}
    private let name: Label, date: Label, people: Label, words: Label, waiting = Label("", isSecondary: true)
    private var more: MoreButton!, banner: Banner?, chips: [FileChip] = [], saveAll: Button?, quote: Button?, leave: Button?
    private var isDetailed = false, showsQuote = false, loads = false, width = 0.0, built: Page?
    private var pictures: [String: PagePicture] = [:], asked = Set<String>(), missing = Set<String>()
    private var timer: EventLoop.Timer?, isEnded = false

    init(_ l: Letter, isOpen: Bool, isAlone: Bool) {
        (letter, self.isOpen, self.isAlone) = (l, isOpen, isAlone)
        name = Label(People.name(l.from), font: Font(size: 13.5, weight: 600))
        date = Label(When.short(l.date), font: Font(size: 12), isSecondary: true)
        people = Label("", font: Font(size: 12), isSecondary: true)
        words = Label(l.preview, font: Font(size: 12.5), isSecondary: true)
        super.init()
        more = MoreButton(tr("Options for this message")) { [unowned self] in MailWindow.menu([letter], inReader: true) }
        date.alignment = .trailing
        (name.maxLines, words.maxLines) = (1, 1)
        for v in [name, date, people, words, waiting, more] as [View] { addSubview(v) }
        waiting.alignment = .center
        if isOpen { load() }
    }
    func end() { isEnded = true; timer?.cancel() }
    override var accessibility: Accessibility? { Accessibility(.group, label: tr("Message from \(People.name(letter.from)), \(When.long(letter.date))")) }

    // MARK: What is in it

    func load() {
        guard isOpen, message == nil || letter.body < 2 else { return }
        if let new = Post.shared.store.letter(letter.id) { letter = new }
        if letter.body == 2, let m = Post.shared.message(of: letter) {
            message = m
            waiting.text = ""
            loads = Post.shared.settings.loadsPictures || Post.shared.settings.trusted.contains(letter.from.email.lowercased())
            build()
        } else {
            waiting.text = tr("Getting the message…")
            let id = letter.id
            if let a = Post.shared.account(of: letter), let e = Post.shared.engines[a.id] {
                e.want(id)
                if case .problem(let p) = e.status { waiting.text = tr("This message is not on this computer yet. \(p.message)") }
            } else { waiting.text = tr("This message is not on this computer.") }
            onChange()
        }
    }
    /// Everything but the page itself.
    private func build() {
        guard let m = message else { return }
        chips.forEach { $0.removeFromSuperview() }; saveAll?.removeFromSuperview(); saveAll = nil
        chips = m.files.map { p in
            FileChip(p.fileName, p.type, p.data.count, menu: { [unowned self] in
                Menu([MenuItem(tr("Open")) { [unowned self] in Files.open(p, window) }, MenuItem(tr("Save to Downloads")) { [unowned self] in Files.save([p], to: Files.downloads, window) }, MenuItem(tr("Save As…")) { [unowned self] in Files.saveAs(p, window) }])
            }) { [unowned self] in Files.open(p, window) }
        }
        chips.forEach(addSubview)
        if m.files.count > 1 { let b = Button(tr("Save All…")) { [unowned self] in Files.saveAll(m.files, window) }; saveAll = b; addSubview(b) }
        if leave == nil, let w = Optional(m.unsubscribe), w.web != nil || w.mail != nil {
            let b = Button(tr("Unsubscribe…")) { [unowned self] in MailWindow.current?.leave(letter, m) }
            leave = b
            addSubview(b)
        }
        reload()
    }
    func reload() {
        guard message != nil else { return }
        (built, width) = (nil, 0)
        words.isHidden = isOpen
        onChange()
    }
    var hasBody: Bool { message != nil }
    /// Who wrote it to whom and when, then what it says, with all that it quotes.
    func addForPrinting(to pages: PrintPages) {
        guard let m = message else { return }
        let names = { (list: [Address]) in list.map(\.text).joined(separator: ", ") }
        pages.field(tr("From:"), m.from.text)
        if !m.to.isEmpty { pages.field(tr("To:"), names(m.to)) }
        if !m.cc.isEmpty { pages.field(tr("Cc:"), names(m.cc)) }
        pages.field(tr("Date:"), When.long(letter.date))
        pages.field(tr("Subject:"), m.subject.isEmpty ? tr("No Subject") : m.subject)
        pages.space(4)
        pages.line()
        pages.space(6)
        // What the window has shown already: the card may be gone before the pages are.
        let shown = pictures, text = html, tallest = pages.setup.content.height
        let load = Page.Loader(picture: { shown[$0].map { .picture($0) } ?? .missing })
        pages.view { width in
            var o = Page.Options()
            (o.width, o.size, o.family, o.color, o.link, o.margin, o.smallest, o.tallest) = (width, 11, "Inter", Color(0, 0, 0), Color(hex: 0x0A60D8), 0, 7, tallest)
            let page = Page(HTMLParser.parse(text), options: o, loader: load)
            let view = PageView()
            view.show(page, scale: page.width > width + 1 ? max(0.35, width / page.width) : 1)
            return view
        }
    }
    private var html: String {
        guard let m = message else { return "" }
        if m.bodies.isEmpty { return m.files.isEmpty ? "<p><i>This message is empty.</i></p>" : "" }
        let all = m.bodies.map { $0.type == "text/html" ? $0.text : PlainText.page($0.text) }
        return all.count == 1 ? all[0] : all.map { "<div>\($0)</div>" }.joined(separator: "<hr>")
    }
    private func lay(_ w: Double) {
        guard let m = message, isOpen, w > 40, w != width || built == nil else { return }
        width = w
        let text = html
        var root = HTMLParser.parse(text)
        var hidden = false
        // In a conversation what was said before stands above already.
        if !isAlone, !showsQuote {
            hidden = Self.fold(root)
            // One that is nothing else would make no sense without it.
            if hidden, root.text.allSatisfy(\.isWhitespace) { (root, hidden) = (HTMLParser.parse(text), false) }
        }
        if hidden, quote == nil { let b = Button(tr("Show Quoted Text")) { [unowned self] in showsQuote = true; quote?.removeFromSuperview(); quote = nil; reload() }; quote = b; addSubview(b) }
        var o = Page.Options()
        (o.width, o.size, o.family, o.color, o.link, o.margin, o.smallest) = (w, 14, "Inter", theme.text, theme.accent, 0, 9)
        o.isDark = Theme.appearance == .dark
        var p = Page(root, options: o, loader: loader(m))
        // A page with colours of its own is made for white paper.
        if o.isDark, p.usesOwnColors { (o.color, o.link, o.isDark) = (Color(0, 0, 0), Color(hex: 0x0A60D8), false); p = Page(root, options: o, loader: loader(m)) }
        let v = page ?? PageView()
        if page == nil {
            page = v
            v.title = tr("Message")
            v.onLink = { [unowned self] in follow($0) }
            addSubview(v)
        }
        built = p
        v.isDark = o.isDark
        v.paper = Theme.appearance == .dark && !o.isDark ? Color(1, 1, 1) : nil
        v.show(p, scale: p.width > w + 1 ? max(0.35, w / p.width) : 1)
        let wantsBanner = p.missesPictures && !loads
        if wantsBanner, banner == nil {
            let email = letter.from.email.lowercased()
            let b = Banner(tr("Pictures from the net are not shown, as they can tell the sender that you read this."), [
                Button(tr("Show")) { [unowned self] in loads = true; reload() },
                Button(tr("Always for This Sender")) { [unowned self] in MailSettings.store.change { if !$0.trusted.contains(email) { $0.trusted.append(email) } }; loads = true; reload() }])
            banner = b
            addSubview(b)
        } else if !wantsBanner, let b = banner { b.removeFromSuperview(); banner = nil }
    }
    /// Takes out what is quoted at the end. Returns whether there was something.
    static func fold(_ root: Element) -> Bool {
        func isQuote(_ e: Element) -> Bool { e.name == "blockquote" && e["type"]?.lowercased() == "cite" || (e["class"] ?? "").split(separator: " ").contains { ["gmail_quote", "gmail_quote_container", "yahoo_quoted", "moz-cite-prefix"].contains($0) } || ["divrplyfwdmsg", "appendonsend"].contains((e["id"] ?? "").lowercased()) }
        return root.prune(isQuote) > 0
    }
    private func loader(_ m: Message) -> Page.Loader {
        Page.Loader(picture: { [unowned self] href in
            if let p = pictures[href] { return .picture(p) }
            if missing.contains(href) { return .missing }
            let low = href.prefix(8).lowercased()
            var data: Data?
            if low.hasPrefix("cid:") { let id = String(href.dropFirst(4)).removingPercentEncoding ?? ""; data = m.inline[id]?.data }
            else if low.hasPrefix("data:") { if let c = href.firstIndex(of: ","), href[..<c].lowercased().hasSuffix(";base64") { data = Coding.base64(Array(href[href.index(after: c)...].utf8)) } }
            else if low.hasPrefix("http") || low.hasPrefix("//") {
                guard loads else { return .blocked }
                fetch(href)
                return .blocked
            }
            guard let data, let size = PictureSize.of(data) else { return .missing }
            return .picture(decode(href, data, size))
        })
    }
    private func decode(_ href: String, _ data: Data, _ size: Size) -> PagePicture {
        let p = PagePicture(size: size)
        pictures[href] = p
        Application.shared.loop.inBackground({ (try? PictureFile.read(data, fitting: 2400, 2400).get())?.frames.first?.image }) { [weak self] i in p.image = i; self?.page?.setNeedsDisplay() }
        return p
    }
    private static let queue: OperationQueue = { let q = OperationQueue(); q.maxConcurrentOperationCount = 6; return q }()
    private func fetch(_ href: String) {
        guard asked.insert(href).inserted, asked.count < 400 else { return }
        Self.queue.addOperation { [weak self] in
            let d = Web.get(href.hasPrefix("//") ? "https:" + href : href.replacingOccurrences(of: " ", with: "%20"), most: 12_000_000, seconds: 20), size = d.flatMap(PictureSize.of)
            Application.shared.loop.post {
                guard let self, !self.isEnded else { return }
                if let d, let size { _ = self.decode(href, d, size) } else { self.missing.insert(href) }
                // Several that come at about the same time are put in together.
                if self.timer == nil { self.timer = Application.shared.loop.schedule(after: 0.25) { [weak self] in guard let self else { return }; (timer, built) = (nil, nil); onChange() } }
            }
        }
    }
    private func follow(_ href: String) {
        let text = page?.linkText ?? ""
        MailWindow.follow(href, text, window)
    }
    override func themeChanged() { super.themeChanged(); if built != nil { reload() } }

    // MARK: Looks

    func toggle() {
        isOpen.toggle()
        if isOpen { load() }
        for v in [page, banner, saveAll, quote, leave] as [View?] + chips { v?.isHidden = !isOpen }
        words.isHidden = isOpen
        onChange()
        setNeedsDisplay()
    }
    private var pad: Double { isAlone ? 24 : 16 }
    private func peopleText() -> String {
        guard isOpen else { return "" }
        guard let m = message else { return letter.to.isEmpty ? "" : tr("To: \(letter.to)") }
        if !isDetailed {
            let all = m.to + m.cc, names = all.prefix(4).map(People.name).joined(separator: ", "), more = all.count - 4
            return all.isEmpty ? letter.from.email : more > 0 ? tr("To: \(names) and \(more) more") : tr("To: \(names)")
        }
        func line(_ t: String, _ a: [Address]) -> String? { a.isEmpty ? nil : t + " " + a.map(\.text).joined(separator: ", ") }
        let date = When.long(letter.date)
        return [line(tr("From:"), [m.from]), line(tr("To:"), m.to), line(tr("Cc:"), m.cc), line(tr("Bcc:"), m.bcc), m.replyTo.isEmpty || m.replyTo.map(\.email) == [m.from.email] ? nil : line(tr("Reply To:"), m.replyTo), tr("Date: \(date)")].compactMap { $0 }.joined(separator: "\n")
    }
    func height(_ w: Double) -> Double {
        guard isOpen else { return 56 }
        lay(w - 2 * pad)
        return place(w, moves: false)
    }
    override func layout() { _ = place(bounds.width, moves: true) }
    /// Puts everything where it belongs, or only says how high it gets.
    private func place(_ w: Double, moves: Bool) -> Double {
        func put(_ v: View?, _ r: Rect) { if moves { v?.frame = r } }
        let left = pad + 48, right = w - pad
        if moves { date.text = isOpen ? When.short(letter.date) + (letter.date.timeIntervalSinceNow < -86400 ? ", " + DateWords.text(letter.date, "jmm") : "") : When.short(letter.date) }
        let dateWidth = min(180, date.naturalSize().width + 2)
        put(name, Rect(left, 10, max(20, right - 34 - dateWidth - 8 - left), 19))
        put(date, Rect(right - 30 - dateWidth, 11, dateWidth, 17))
        put(more, Rect(right - 24, 7, 24, 24))
        guard isOpen else { put(words, Rect(left, 30, right - left, 18)); put(people, Rect(0, 0, 0, 0)); return 56 }
        people.maxLines = isDetailed ? 0 : 1
        if moves { people.text = peopleText() } else if people.text.isEmpty { people.text = peopleText() }
        let line = isDetailed ? people.naturalSize(forWidth: right - left).height : 17
        put(people, Rect(left, 30, right - left, line))
        var y = max(58, 30 + line + 10)
        if let b = banner { let h = b.height(w - 2 * pad); put(b, Rect(pad, y, w - 2 * pad, h)); y += h + 12 }
        guard message != nil else { put(waiting, Rect(pad, y + 20, w - 2 * pad, 20)); return y + 70 }
        if let p = page { let h = p.naturalSize().height; put(p, Rect(pad, y, w - 2 * pad, h)); y += h + 14 }
        if let q = quote { let s = q.naturalSize(); put(q, Rect(pad, y, s.width, 26)); y += 38 }
        if !chips.isEmpty {
            var x = pad
            for c in chips {
                let cw = min(c.naturalSize().width, w - 2 * pad)
                if x > pad, x + cw > right { x = pad; y += 52 }
                put(c, Rect(x, y, cw, 44)); x += cw + 8
            }
            y += 56
        }
        var x = pad
        for b in [saveAll, leave] { if let b { let s = b.naturalSize(); put(b, Rect(x, y, s.width, 26)); x += s.width + 8 } }
        return (x > pad ? y + 38 : y) + 4
    }
    override func draw(_ canvas: Canvas) {
        if !isAlone { canvas.fill(bounds, radius: 10, theme.sidebar); canvas.stroke(bounds.insetBy(0.5), radius: 9.5, width: 1, theme.separator) }
        Face.draw(letter.from, in: Rect(pad, 10, 36, 36), canvas, theme)
        if letter.flags.contains(.flagged) { canvas.draw(.flag, in: Rect(pad + 24, 32, 16, 16), size: 14, Color(hex: 0xFF9500)) }
    }
    override var acceptsMouse: Bool { true }
    override func mouseDown(_ e: MouseEvent) {
        guard e.location.y < 56 else { return }
        if isOpen, people.frame.contains(e.location) { isDetailed.toggle(); people.text = ""; onChange(); setNeedsLayout() } else if !isAlone { toggle() }
    }
    override func menu(for e: MouseEvent) -> Menu? {
        guard let m = message, e.location.y < 56 else { return MailWindow.menu([letter], inReader: true) }
        let all = [m.from] + (isOpen ? m.to + m.cc : [])
        func items(_ a: Address) -> [MenuItem] {
            [MenuItem(tr("Write to \(a.title)")) { ComposeWindow.write(to: [a]) }, MenuItem(tr("Copy Address")) { Clipboard.shared.copy(a.email) }, MenuItem(tr("Find Messages")) { MailWindow.current?.find(a.email) }] + (People.isKnown(a) ? [] : [MenuItem(tr("Add to Contacts")) { Files.addToContacts(a) }])
        }
        return all.count == 1 ? Menu(items(m.from)) : Menu(all.prefix(20).map { MenuItem($0.title, submenu: Menu(items($0))) })
    }
}

enum Face {
    private static var kept: [String: CachedText] = [:]
    static func draw(_ a: Address, in r: Rect, _ canvas: Canvas, _ theme: Theme) {
        let colors: [UInt32] = [0x5B8DEF, 0x35A37B, 0xC9683C, 0x9A63C9, 0xC24D76, 0x3C9DB0, 0x8B7A3A, 0x6C7A93]
        let key = a.email.lowercased(), c = colors[key.unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) & 0xffffff } % colors.count]
        canvas.fill(r, radius: r.width / 2, Color(hex: c))
        let parts = People.name(a).split { !$0.isLetter && !$0.isNumber }, text = (parts.first.map { String($0.prefix(1)) } ?? "") + (parts.count > 1 && !a.name.isEmpty ? String(parts.last!.prefix(1)) : "")
        if kept.count > 300 { kept = [:] }
        kept[key + "\(r.width)", default: CachedText()].draw(text.uppercased(), in: r, font: Font(size: r.width * 0.39, weight: 600), color: Color(1, 1, 1), alignment: .center, on: canvas)
    }
}

/// Says something above a message, with what can be done about it.
final class Banner: View {
    private let text: Label, buttons: [Button]
    init(_ t: String, _ b: [Button]) { text = Label(t, font: Font(size: 12.5), isSecondary: true); buttons = b; super.init(); text.maxLines = 3; addSubview(text); b.forEach(addSubview) }
    private var room: Double { buttons.reduce(0) { $0 + $1.naturalSize().width + 8 } }
    private func isNarrow(_ w: Double) -> Bool { w - room < 260 }
    func height(_ w: Double) -> Double { let h = text.naturalSize(forWidth: isNarrow(w) ? w - 24 : w - room - 28).height; return isNarrow(w) ? h + 54 : max(44, h + 18) }
    override func layout() {
        let w = bounds.width, n = isNarrow(w), h = text.naturalSize(forWidth: n ? w - 24 : w - room - 28).height
        text.frame = Rect(12, n ? 9 : (bounds.height - h) / 2, n ? w - 24 : w - room - 28, h)
        var x = n ? 12 : w - room - 2
        for b in buttons { let s = b.naturalSize(); b.frame = Rect(x, n ? bounds.height - 35 : (bounds.height - 26) / 2, s.width, 26); x += s.width + 8 }
    }
    override func draw(_ canvas: Canvas) { canvas.fill(bounds, radius: 8, theme.text.opacity(0.06)) }
    override var accessibility: Accessibility? { Accessibility(.group, label: text.text) }
}

/// A file that came with a message.
final class FileChip: PressControl {
    private let title: String, note: String, type: String, makeMenu: () -> Menu, onPress: () -> Void
    private var name = CachedText()
    private var size = CachedText()
    /// Pressing it takes it away.
    var isRemovable = false { didSet { setNeedsDisplay() } }
    init(_ title: String, _ type: String, _ bytes: Int, menu: @escaping () -> Menu, _ press: @escaping () -> Void) {
        (self.title, self.type, note, makeMenu, onPress) = (title, type, Files.size(bytes), menu, press)
        super.init()
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(min(280, max(130, TextLayout(title, font: Font(size: 12.5, weight: 550), color: theme.text).width + (isRemovable ? 82 : 62))), 44) }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, radius: 9, theme.text.opacity(isPressed ? 0.14 : 0.06))
        canvas.draw(type.hasPrefix("image/") ? .picture : type == "text/calendar" ? .calendar : type == "text/vcard" ? .person : type == "message/rfc822" ? .mail : .document, in: Rect(8, 8, 28, 28), size: 22, theme.accent)
        name.draw(title, in: Rect(42, 6, bounds.width - (isRemovable ? 72 : 52), 17), font: Font(size: 12.5, weight: 550), color: theme.text, on: canvas)
        size.draw(note, in: Rect(42, 23, bounds.width - 52, 15), font: Font(size: 11.5), color: theme.secondaryText, on: canvas)
        if isRemovable { canvas.draw(.crossCircle, in: Rect(bounds.width - 26, 13, 18, 18), size: 15, theme.secondaryText) }
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? { var a = Accessibility(.button, label: isRemovable ? tr("Remove \(title)") : title); a.value = note; a.actions = [.press]; return a }
    override var ringRadius: Double { 9 }
    override func press() { onPress() }
    override func menu(for e: MouseEvent) -> Menu? { makeMenu() }
}

/// What comes with messages, as files.
enum Files {
    static var downloads: String { UserFolder.downloads.path ?? NSHomeDirectory() + "/Downloads" }
    static func size(_ n: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file) }
    /// Things that do something when they are opened are only saved, so that nobody starts them by mistake.
    static func isDangerous(_ name: String) -> Bool { ["desktop", "sh", "bash", "run", "appimage", "deb", "rpm", "py", "pl", "rb", "js", "jar", "exe", "msi", "bat", "cmd", "com", "scr", "vbs", "ps1", "lnk", "flatpakref", "app", "command", "html", "htm", "xhtml", "svg", "iso", "img"].contains((name as NSString).pathExtension.lowercased()) }
    private static func free(_ folder: String, _ name: String) -> String {
        let base = (name as NSString).deletingPathExtension, end = (name as NSString).pathExtension
        var path = folder + "/" + name, n = 2
        while FileManager.default.fileExists(atPath: path) { path = folder + "/\(base) \(n)" + (end.isEmpty ? "" : "." + end); n += 1 }
        return path
    }
    private static func write(_ d: Data, _ path: String) -> Bool { FileManager.default.createFile(atPath: path, contents: d, attributes: [.posixPermissions: 0o600]) }
    static func open(_ p: Part, _ window: Window?) {
        let name = p.fileName
        if isDangerous(name) {
            Alert(tr("“\(name)” could do harm."), message: tr("Files of this kind can run something, or lead to a false page. Save it, and open it only if you know where it comes from."), style: .warning).button(tr("Save to Downloads")) { save([p], to: Files.downloads, window) }.button(tr("Cancel"), role: .cancel).show(on: window)
            return
        }
        let folder = cache + "/" + UUID().uuidString
        guard (try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])) != nil, write(p.data, folder + "/" + name) else { return fail(window) }
        Launcher.openFiles([folder + "/" + name])
    }
    static var cache: String { (ProcessInfo.processInfo.environment["XDG_CACHE_HOME"].flatMap { $0.hasPrefix("/") ? $0 : nil } ?? NSHomeDirectory() + "/.cache") + "/larkspur/mail" }
    /// What was opened before is not needed for ever.
    static func tidy() {
        let m = FileManager.default
        for n in (try? m.contentsOfDirectory(atPath: cache)) ?? [] { if let d = (try? m.attributesOfItem(atPath: cache + "/" + n))?[.modificationDate] as? Date, d.timeIntervalSinceNow < -3 * 86400 { try? m.removeItem(atPath: cache + "/" + n) } }
    }
    private static func fail(_ w: Window?) { Alert(tr("The file could not be written."), message: tr("Perhaps the disk is full, or the folder is locked."), style: .warning).show(on: w) }
    static func save(_ parts: [Part], to folder: String, _ window: Window?) {
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let paths = parts.map { p -> String? in let path = free(folder, p.fileName); return write(p.data, path) ? path : nil }.compactMap { $0 }
        if paths.count < parts.count { return fail(window) }
        FilesApp.show(paths)
    }
    static func saveAll(_ parts: [Part], _ window: Window?) { FileDialog.openFolder(tr("Save Attachments"), on: window) { save(parts, to: $0, window) } }
    static func saveAs(_ p: Part, _ window: Window?) { FileDialog.save(tr("Save Attachment"), name: p.fileName, on: window) { if let path = $0?.files.first, (try? SafeFile.write(p.data, to: path)) == nil { fail(window) } } }
    static func addToContacts(_ a: Address) {
        func esc(_ s: String) -> String { s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: ";", with: "\\;").replacingOccurrences(of: ",", with: "\\,") }
        let parts = a.name.split(separator: " "), last = parts.count > 1 ? String(parts.last!) : "", first = parts.count > 1 ? parts.dropLast().joined(separator: " ") : a.name
        let path = cache + "/" + UUID().uuidString + ".vcf"
        try? FileManager.default.createDirectory(atPath: cache, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard write(Data("BEGIN:VCARD\r\nVERSION:3.0\r\nFN:\(esc(a.title))\r\nN:\(esc(last));\(esc(first));;;\r\nEMAIL:\(esc(a.email))\r\nEND:VCARD\r\n".utf8), path) else { return }
        Launcher.openFiles([path])
    }
}

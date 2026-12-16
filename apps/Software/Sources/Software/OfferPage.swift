import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem
import SoftwareWork

/// Everything about one app.
final class OfferPage: View {
    let offer: Offer
    private let body: Body, scroller: ScrollView
    private var observation: Observation?
    init(_ offer: Offer, remove: @escaping () -> Void) {
        self.offer = offer
        body = Body(offer, remove)
        scroller = ScrollView(body)
        scroller.background = { $0.fieldBackground }
        super.init()
        addSubview(scroller)
        observation = Store.shared.observe { [unowned self] in body.head.refresh() }
        Store.shared.facts(offer) { [weak self] download, size, rights in self?.body.show(download, size, rights) }
    }
    override func layout() { scroller.frame = bounds }

    /// Under each other, in a column that is comfortable to read.
    private final class Body: View {
        let head: Head
        private let offer: Offer, shots: Shots?, text: Label, facts: Facts, rights: RightsList, titles: [Label]
        init(_ offer: Offer, _ remove: @escaping () -> Void) {
            self.offer = offer
            head = Head(offer, remove)
            shots = offer.pictures.isEmpty ? nil : Shots(offer)
            text = Label(offer.text, font: Font(size: 13.5), maxLines: 400)
            facts = Facts(offer)
            rights = RightsList()
            titles = [tr("What It Can Reach"), tr("Information")].map { let l = Label($0, font: Font(size: 15, weight: 700)); l.isHeading = true; return l }
            super.init()
            for view in [head, shots, text, titles[0], rights, titles[1], facts] as [View?] { if let view { addSubview(view) } }
        }
        func show(_ download: Int64, _ size: Int64, _ all: [Right]) {
            rights.show(all)
            facts.show(download, size)
            setNeedsLayout()
            superview?.setNeedsLayout()
            superview?.superview?.setNeedsLayout()
            window?.accessibilityNeedsUpdate()
        }
        private func place(_ width: Double, sets: Bool) -> Double {
            let w = min(width - 56, 820), x = ((width - w) / 2).rounded()
            var y = 24.0
            func put(_ view: View, _ h: Double, _ gap: Double) { if sets { view.frame = Rect(x, y, w, h) }; y += h + gap }
            put(head, 104, 24)
            if let shots { put(shots, (w * 0.56).rounded() + 30, 24) }
            put(text, offer.text.isEmpty ? 0 : text.naturalSize(forWidth: w).height, 28)
            put(titles[0], 22, 8)
            put(rights, rights.naturalSize(forWidth: w).height, 24)
            put(titles[1], 22, 8)
            put(facts, facts.naturalSize(forWidth: w).height, 28)
            return y
        }
        override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 700, place(width ?? 700, sets: false)) }
        override func layout() { _ = place(bounds.width, sets: true) }
    }
}

private final class Head: View {
    private let offer: Offer, title: Label, maker: Label, summary: Label, buttons = [Button("") {}, Button("") {}, Button(tr("Remove…")) {}], bar = ProgressBar(), state = Label("", font: Font(size: 11.5), isSecondary: true)
    private let icon: IconView, remove: () -> Void
    init(_ offer: Offer, _ remove: @escaping () -> Void) {
        (self.offer, self.remove) = (offer, remove)
        icon = IconView(offer.id)
        title = Label(offer.name, font: Font(size: 24, weight: 700))
        title.isHeading = true
        maker = Label(offer.maker.isEmpty ? offer.id : offer.maker, font: Font(size: 12.5), isSecondary: true)
        summary = Label(offer.summary, font: Font(size: 13.5), maxLines: 2)
        super.init()
        for view in [icon, title, maker, summary, bar, state] + buttons as [View] { addSubview(view) }
        buttons[2].action = { [unowned self] in self.remove() }
        refresh()
    }
    func refresh() {
        let store = Store.shared, here = store.installed[offer.id], job = store.job(offer.id)
        (bar.isHidden, state.isHidden) = (job == nil, job == nil)
        buttons.forEach { $0.isHidden = false }
        if let job {
            let word = switch job.kind { case .install: tr("Installing"); case .remove: tr("Removing"); case .update: tr("Updating") }
            state.text = job.isStopping ? tr("Stopping…") : !job.isRunning ? tr("Waiting…") : job.progress.map { progress in let percent = tr("\(Int(progress * 100))%"); return tr("\(word), \(percent)") } ?? tr("\(word)…")
            bar.value = job.isStopping ? nil : job.isRunning ? job.progress : 0
            bar.accessibilityLabel = word
            (buttons[0].title, buttons[0].style, buttons[0].isEnabled) = (tr("Stop"), .standard, !job.isStopping)
            buttons[0].action = { [offer] in Store.shared.stop(offer.id) }
            (buttons[1].isHidden, buttons[2].isHidden) = (true, true)
        } else if here != nil {
            (buttons[0].title, buttons[0].style, buttons[0].isEnabled) = (tr("Open"), .prominent, true)
            buttons[0].action = { [offer] in openApp(offer.id, offer.name) }
            let hasUpdate = store.updates.contains(offer.id)
            (buttons[1].title, buttons[1].isHidden) = (tr("Update"), !hasUpdate)
            buttons[1].action = { [offer] in Store.shared.update([offer.id]) }
        } else {
            (buttons[0].title, buttons[0].style, buttons[0].isEnabled) = (tr("Install"), .prominent, store.hasList)
            buttons[0].action = { [offer] in Store.shared.install(offer) }
            (buttons[1].isHidden, buttons[2].isHidden) = (true, true)
        }
        setNeedsLayout()
        window?.accessibilityNeedsUpdate()
    }
    override func layout() {
        let w = bounds.width, rtl = Theme.isRightToLeft
        func put(_ view: View, _ x: Double, _ y: Double, _ width: Double, _ height: Double) { view.frame = Rect(rtl ? w - x - width : x, y, width, height) }
        put(icon, 0, 0, 96, 96)
        var x = w
        let shown = buttons.filter { !$0.isHidden }
        for b in shown { let s = b.naturalSize(); x -= max(74, s.width); put(b, x, 2, max(74, s.width), s.height); x -= 8 }
        let left = max(80, (bar.isHidden ? x : min(x, w - 220)) - 116 - 12)
        put(title, 116, 0, left, 30)
        put(maker, 116, 31, left, 18)
        put(summary, 116, 54, bar.isHidden ? w - 116 : left, 40)
        put(bar, w - 200, 42, 200, 6)
        put(state, w - 200, 54, 200, 16)
    }
}

/// Starts it, and says so if that fails.
func openApp(_ id: String, _ name: String) {
    guard let entry = DesktopEntry.find(id) else { return Store.shared.onProblem(tr("“\(name)” can’t be opened."), tr("It brings nothing that can be started from here.")) }
    Launcher.open(entry, started: { if case .failure(let f) = $0 { Store.shared.onProblem(tr("“\(name)” can’t be opened."), f.message) } })
}

final class IconView: View {
    private let id: String
    init(_ id: String) { self.id = id; super.init(); isAccessibilityHidden = true }
    override func draw(_ canvas: Canvas) { Self.draw(id, in: bounds, canvas, theme) { [weak self] in self?.setNeedsDisplay() } }
    static func draw(_ id: String, in r: Rect, _ canvas: Canvas, _ theme: Theme, ready: @escaping () -> Void) {
        if let image = Icons.shared.of(id, then: ready) { canvas.draw(image, in: r) } else {
            canvas.fill(r.insetBy(r.width * 0.06), radius: r.width * 0.2, theme.text.opacity(0.07))
        }
    }
}

/// One picture of it at a time.
private final class Shots: View {
    private let offer: Offer, back = ToolbarButton(.chevronLeft, tr("Previous Picture")) {}, next = ToolbarButton(.chevronRight, tr("Next Picture")) {}
    private var i = 0, pictures: [Int: Image] = [:], asked: Set<Int> = [], failed: Set<Int> = [], caption = CachedText(), words = CachedText()
    init(_ offer: Offer) {
        self.offer = offer
        super.init()
        for b in [back, next] { addSubview(b); b.isHidden = offer.pictures.count < 2 }
        back.action = { [unowned self] in go(-1) }
        next.action = { [unowned self] in go(1) }
        fetch(0)
        refresh()
    }
    private func go(_ by: Int) { i = min(max(i + by, 0), offer.pictures.count - 1); fetch(i); refresh() }
    private func refresh() {
        (back.isEnabled, next.isEnabled) = (i > 0, i < offer.pictures.count - 1)
        setNeedsDisplay()
        window?.accessibilityNeedsUpdate()
    }
    private func fetch(_ n: Int) {
        guard asked.insert(n).inserted else { return }
        let address = offer.pictures[n].address
        Application.shared.loop.inBackground({ () -> Image? in
            guard let data = WebFile.load(address, instead: "LARKSPUR_SOFTWARE_WEB") else { return nil }
            let path = NSTemporaryDirectory() + "/larkspur-picture-\(UUID().uuidString)"
            defer { try? FileManager.default.removeItem(atPath: path) }
            guard (try? data.write(to: URL(fileURLWithPath: path))) != nil else { return nil }
            return PictureFile.image(path, fitting: 2600, 2000)
        }) { [weak self] image in
            guard let self else { return }
            if let image { pictures[n] = image } else { failed.insert(n) }
            setNeedsDisplay()
            // The next one is there when it is wanted.
            if n == i, n + 1 < offer.pictures.count { fetch(n + 1) }
        }
    }
    override func layout() {
        let y = bounds.height - 29, rtl = Theme.isRightToLeft
        back.frame = Rect(rtl ? bounds.width - 32 : 0, y, 32, 28)
        next.frame = Rect(rtl ? 0 : bounds.width - 32, y, 32, 28)
    }
    override func draw(_ canvas: Canvas) {
        let room = Rect(0, 0, bounds.width, bounds.height - 34)
        canvas.fill(room, radius: 10, theme.text.opacity(0.045))
        if let p = pictures[i] {
            let f = min((room.width - 16) / Double(p.width), (room.height - 16) / Double(p.height), 1.4), w = Double(p.width) * f, h = Double(p.height) * f
            canvas.draw(p, in: Rect(((room.width - w) / 2).rounded(), ((room.height - h) / 2).rounded(), w.rounded(), h.rounded()), radius: 5)
        } else {
            words.draw(failed.contains(i) ? tr("This picture can’t be loaded.") : tr("Loading…"), in: Rect(0, room.height / 2 - 9, room.width, 18), font: Font(size: 12.5), color: theme.secondaryText, alignment: .center, on: canvas)
        }
        let n = offer.pictures.count, text = [n > 1 ? tr("\(i + 1) of \(n)") : "", offer.pictures[i].caption].filter { !$0.isEmpty }.joined(separator: " · ")
        caption.draw(text, in: Rect(40, bounds.height - 24, bounds.width - 80, 18), font: Font(size: 12), color: theme.secondaryText, alignment: .center, on: canvas)
    }
    override var accessibility: Accessibility? { Accessibility(.group, label: tr("Picture \(i + 1) of \(offer.pictures.count)") + (offer.pictures[i].caption.isEmpty ? "" : ": " + offer.pictures[i].caption)) }
}

private final class RightsList: View {
    private var all: [Right] = [], labels: [Label] = [], isKnown = false
    override init(frame: Rect = Rect(0, 0, 0, 0)) { super.init(frame: frame); make([Label(tr("Asking Flathub…"), font: Font(size: 13), isSecondary: true)]) }
    private func make(_ new: [Label]) { labels.forEach { $0.removeFromSuperview() }; labels = new; new.forEach(addSubview); setNeedsLayout(); setNeedsDisplay() }
    func show(_ rights: [Right]) {
        (all, isKnown) = (rights, true)
        make(rights.map { Label($0.text, font: Font(size: 13), maxLines: 2) })
    }
    private static let row = 30.0
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 400, Double(max(1, labels.count)) * Self.row) }
    override func layout() { for (i, l) in labels.enumerated() { let x = isKnown ? 34.0 : 0; l.frame = Rect(Theme.isRightToLeft ? 0 : x, Double(i) * Self.row + 6, bounds.width - x, 20) } }
    override func draw(_ canvas: Canvas) {
        for (i, r) in all.enumerated() {
            let symbol: Symbol = switch r.kind { case .network: .globe; case .sound: .speaker; case .devices: .game; case .files: .folder; case .outside: .warning; case .nothing: .lock }
            canvas.draw(symbol, in: Rect(Theme.isRightToLeft ? bounds.width - 24 : 0, Double(i) * Self.row + 3, 24, 24), size: 17, r.isWide ? Color(hex: 0xD9822B) : theme.secondaryText)
        }
    }
}

private final class Facts: View {
    private let offer: Offer
    private var rows: [(String, Label)] = [], names: [Label] = [], site: Button?
    init(_ offer: Offer) { self.offer = offer; super.init(); show(0, 0) }
    func show(_ download: Int64, _ size: Int64) {
        (names + rows.map(\.1)).forEach { $0.removeFromSuperview() }
        var all: [(String, String)] = []
        if !offer.version.isEmpty { all.append((tr("Version"), offer.version + (offer.date > 0 ? ", " + DateFormatter.localizedString(from: Date(timeIntervalSince1970: offer.date), dateStyle: .medium, timeStyle: .none) : ""))) }
        if size > 0 { all.append((tr("Size"), tr("\(sizeText(size)), \(sizeText(download)) to load. Parts that it shares with other apps may come on top."))) }
        all.append((tr("License"), offer.license.isEmpty ? tr("Not told") : offer.isOpen ? tr("Open source: \(offer.license)") : tr("Not open source")))
        all.append((tr("From"), tr("Flathub, as \(offer.id)")))
        rows = all.map { ($0.0, Label($0.1, font: Font(size: 13), maxLines: 2)) }
        names = all.map { Label($0.0, font: Font(size: 13), isSecondary: true) }
        (names + rows.map(\.1)).forEach(addSubview)
        if site == nil, !offer.site.isEmpty {
            site = Button(tr("Website")) { [offer] in _ = Launcher.run(["xdg-open", offer.site]) }
            addSubview(site!)
        }
        setNeedsLayout()
    }
    private func place(_ w: Double, sets: Bool) -> Double {
        var y = 0.0
        for (i, row) in rows.enumerated() {
            let h = max(20, row.1.naturalSize(forWidth: w - 110).height)
            if sets { let rtl = Theme.isRightToLeft; names[i].frame = Rect(rtl ? w - 100 : 0, y, 100, 20); row.1.frame = Rect(rtl ? 0 : 110, y, w - 110, h) }
            y += h + 8
        }
        if let site { let s = site.naturalSize(); if sets { site.frame = Rect(Theme.isRightToLeft ? w - 110 - s.width : 110, y + 4, s.width, s.height) }; y += s.height + 4 }
        return y
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 400, place(width ?? 400, sets: false)) }
    override func layout() { _ = place(bounds.width, sets: true) }
}

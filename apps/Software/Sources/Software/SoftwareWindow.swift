import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem
import SoftwareWork

extension Symbol {
    static let star = Symbol(path: "M10 3 L12.1 7.6 L17 8.2 L13.4 11.6 L14.4 16.6 L10 14.1 L5.6 16.6 L6.6 11.6 L3 8.2 L7.9 7.6 Z")
    static let arrowDown = Symbol(path: "M10 3.5 V12.5 M6 9 L10 13 L14 9 M4 16.5 H16")
    static let round = Symbol(path: "M16.2 8 A6.5 6.5 0 1 0 16.5 10.5 M16.6 4 V8.2 H12.4")
    static let brush = Symbol(path: "M16.5 3.5 L9 11 M9 11 C6.5 10.6 5.6 12.4 5.4 14 C5.2 15.4 4.2 16 3.5 16.2 C6.5 17.4 10.4 16.4 10.6 13 Z")
    static let note = Symbol(path: "M7.5 14.5 V5 L15.5 3.5 V13 M7.5 14.5 A2.2 1.8 0 1 1 3.1 14.5 A2.2 1.8 0 1 1 7.5 14.5 M15.5 13 A2.2 1.8 0 1 1 11.1 13 A2.2 1.8 0 1 1 15.5 13")
    static let hat = Symbol(path: "M10 5 L18 8.5 L10 12 L2 8.5 Z M5.5 10.3 V14 C7.8 16 12.2 16 14.5 14 V10.3 M18 8.5 V13")
    static let flask = Symbol(path: "M8 3.5 V8 L4 15 C3.5 16 4.2 16.8 5 16.8 H15 C15.8 16.8 16.5 16 16 15 L12 8 V3.5 M6.8 3.5 H13.2 M6 12 H14")
    static let code = Symbol(path: "M7 6 L3 10 L7 14 M13 6 L17 10 L13 14")
    static let wrench = Symbol(path: "M16.5 6.2 A4 4 0 0 1 11 10.6 L6.2 15.8 A1.5 1.5 0 0 1 4 13.6 L9.2 8.8 A4 4 0 0 1 13.6 3.4 L11.6 5.6 L12.2 7.8 L14.4 8.4 Z")
}

enum Place: Hashable {
    case picks, all, shelf(Shelf), installed, updates
    var title: String { switch self { case .picks: tr("Discover"); case .all: tr("All Apps"); case .shelf(let s): s.title; case .installed: tr("Installed"); case .updates: tr("Updates") } }
}

/// An app as a small card, with Get, Open or Update beside it as on the Mac.
final class OfferTile: GridTile {
    private var offer: Offer
    private let find: (Int) -> Offer?, get: GetButton
    private var name = CachedText(), summary: (String, Double, Color, TextLayout)?
    init(_ offer: Offer, _ find: @escaping (Int) -> Offer?) {
        (self.offer, self.find) = (offer, find)
        get = GetButton(offer)
        super.init()
        addSubview(get)
    }
    override func refresh() {
        if let new = find(index) { offer = new }
        get.offer = offer
        setNeedsDisplay()
    }
    private var status: String {
        let s = Store.shared
        if let job = s.job(offer.id) { return job.progress.map { tr("\(Int($0 * 100))%") } ?? tr("Waiting") }
        return s.updates.contains(offer.id) ? tr("Update") : s.installed[offer.id] != nil ? tr("Installed") : ""
    }
    override var label: String { offer.name }
    override var note: String { [offer.summary, status].filter { !$0.isEmpty }.joined(separator: ", ") }
    override func layout() {
        let size = get.naturalSize()
        get.frame = Rect(Theme.isRightToLeft ? 12 : bounds.width - 12 - size.width, ((bounds.height - size.height) / 2).rounded(), size.width, size.height)
    }
    override func draw(_ canvas: Canvas) {
        let rtl = Theme.isRightToLeft, w = bounds.width
        canvas.fill(bounds, radius: 12, isSelected ? theme.accent.opacity(0.16) : theme.text.opacity(0.035))
        if isSelected || hasRing { canvas.stroke(bounds.insetBy(1), radius: 11, width: 2, theme.accent.opacity(isSelected ? 1 : 0.6)) }
        func at(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> Rect { Rect(rtl ? w - x - width : x, y, width, height) }
        IconView.draw(offer.id, in: at(12, 14, 56, 56), canvas, theme) { [weak self] in self?.setNeedsDisplay() }
        let room = get.naturalSize().width + 22
        name.draw(offer.name, in: at(80, 13, w - 80 - room, 18), font: Font(size: 13.5, weight: 650), color: theme.text, on: canvas)
        let wide = w - 80 - room, color = theme.secondaryText
        if summary?.0 != offer.summary || summary?.1 != wide || summary?.2 != color { summary = (offer.summary, wide, color, TextLayout(offer.summary, font: Font(size: 12), color: color, maxLines: 2, maxWidth: wide)) }
        canvas.draw(summary!.3, at: Point(rtl ? room : 80, 34))
    }
}

/// The capsule of the Mac: Get, Open or Update, and a ring that fills while it is being done.
final class GetButton: PressControl {
    var offer: Offer {
        didSet {
            if case .get = state { isEnabled = Store.shared.hasList } else { isEnabled = true }
            setNeedsDisplay()
            superview?.setNeedsLayout()
        }
    }
    private var text = CachedText()
    init(_ offer: Offer) {
        self.offer = offer
        super.init()
        if case .get = state { isEnabled = Store.shared.hasList }
    }
    private enum State { case get, open, update, working(Double?) }
    private var state: State {
        let store = Store.shared
        if let job = store.job(offer.id) { return .working(job.isRunning ? job.progress : nil) }
        return store.updates.contains(offer.id) ? .update : store.installed[offer.id] != nil ? .open : .get
    }
    private var word: String {
        switch state {
        case .get: tr("Get")
        case .open: tr("Open")
        case .update: tr("Update")
        case .working: tr("Stop")
        }
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size {
        if case .working = state { return Size(26, 26) }
        return Size(max(58, TextLayout(word, font: Font(size: 12, weight: 700), color: theme.text).width + 26), 24)
    }
    override func press() {
        let store = Store.shared
        switch state {
        case .get: store.install(offer)
        case .open: openApp(offer.id, offer.name)
        case .update: store.update([offer.id])
        case .working: store.stop(offer.id)
        }
        setNeedsDisplay()
    }
    override func draw(_ canvas: Canvas) {
        if case .working(let progress) = state {
            let c = Point(bounds.width / 2, bounds.height / 2), radius = bounds.width / 2 - 3, color = theme.accent
            func point(_ part: Double) -> String { let a = (part * 360 - 90) * .pi / 180; return "\(c.x + radius * cos(a)) \(c.y + radius * sin(a))" }
            canvas.stroke(Shape("M \(point(0)) A \(radius) \(radius) 0 1 1 \(point(0.5)) A \(radius) \(radius) 0 1 1 \(point(0))"), width: 2.2, theme.text.opacity(0.12))
            if let progress, progress > 0 {
                let part = min(0.999, progress)
                canvas.stroke(Shape("M \(point(0)) A \(radius) \(radius) 0 \(part > 0.5 ? 1 : 0) 1 \(point(part))"), width: 2.2, color)
            }
            canvas.fill(Rect(bounds.width / 2 - 3.5, bounds.height / 2 - 3.5, 7, 7), radius: 1.2, color)
            drawFocusRing(canvas)
            return
        }
        canvas.fill(bounds, radius: bounds.height / 2, pressed(theme.text.opacity(Theme.appearance == .dark ? 0.16 : 0.08)))
        text.draw(word, in: bounds, font: Font(size: 12, weight: 700), color: isEnabled ? theme.accent : theme.secondaryText, alignment: .center, on: canvas)
        drawFocusRing(canvas)
    }
    override var ringRadius: Double { bounds.height / 2 }
    override var accessibility: Accessibility? {
        var out = Accessibility(.button, label: word)
        out.description = offer.name
        out.isEnabled = isEnabled
        out.actions = [.press]
        if case .working(let progress) = state, let progress { out.value = tr("\(Int(progress * 100))%") }
        return out
    }
}

final class SoftwareWindow {
    private(set) static var current: SoftwareWindow?
    static func show(token: String? = nil) {
        if current == nil { current = SoftwareWindow() }
        current!.window.activate(token: token)
    }
    let window: Window
    private(set) var place = Place.picks, page: OfferPage?
    private var offers: [Offer] = [], observation: Observation?, searched = ""
    private let side = SourceList<Place>(), search = SearchField(tr("Search Apps")), grid = GridView(tileWidth: 270), holder: Holder
    private let back = ToolbarButton(.chevronLeft, tr("Back")) {}, again = ToolbarButton(.round, tr("Look for Updates")) {}, all = Button(tr("Update All")) {}, toolbar: Toolbar
    private var store: Store { .shared }

    private init() {
        holder = Holder(grid)
        toolbar = Toolbar(leading: [back], trailing: [all, again], search: search)
        window = Window(title: tr("Software"), size: Size(1060, 700), minimumSize: Size(680, 440), toolbar: toolbar, isFullHeight: true)
        let split = SplitView(side: SidebarBackground(side), main: BelowToolbar(holder), length: 196, limits: 160...280)
        split.minimumMain = 460
        window.content.addSubview(Filling(split))
        side.accessibilityLabel = tr("Places")
        side.onSelect = { [unowned self] in show($0) }
        grid.accessibilityLabel = tr("Apps")
        (grid.gap, grid.margin) = (12, 22)
        grid.tileHeight = { _ in 84 }
        grid.opensAtOnce = true
        grid.allowsMultipleSelection = false
        grid.makeTile = { [unowned self] i in OfferTile(offers[i]) { [unowned self] in offers.indices.contains($0) ? offers[$0] : nil } }
        grid.onOpen = { [unowned self] in if offers.indices.contains($0) { open(offers[$0]) } }
        search.onChange = { [unowned self] text in
            guard text != searched else { return }
            searched = text
            page = nil
            refresh(isNew: true)
        }
        search.onClear = { [unowned self] in refresh(isNew: true) }
        search.onEnter = { [unowned self] in grid.focus() }
        search.onLeave = { [unowned self] in grid.focus() }
        back.action = { [unowned self] in close() }
        again.action = { [unowned self] in store.look() }
        all.action = { [unowned self] in store.update(Array(store.updates)) }
        store.onProblem = { [weak self] title, message in
            let alert = Alert(title, message: message, style: .warning)
            if let window = self?.window { alert.show(on: window) } else { alert.show() }
        }
        observation = store.observe { [unowned self] in refresh() }
        window.onClose = { Self.current = nil }
        refresh(isNew: true)
        grid.focus()
    }

    func refresh(isNew: Bool = false) {
        let n = store.updates.count
        side.groups = [("", [.init(.picks, tr("Discover"), .star), .init(.all, tr("All Apps"), .grid)]),
                       (tr("Groups"), Shelf.allCases.map { s in
                           let symbol: Symbol = switch s { case .work: .document; case .create: .brush; case .sound: .note; case .internet: .globe; case .games: .game; case .learn: .hat; case .science: .flask; case .develop: .code; case .tools: .wrench }
                           return .init(.shelf(s), s.title, symbol)
                       }),
                       (tr("On This Computer"), [.init(.installed, tr("Installed"), .computer), .init(.updates, tr("Updates"), .arrowDown, note: n == 0 ? "" : "\(n)")])]
        side.selected = searched.isEmpty ? place : nil
        var sections: [GridView.Section] = [], new: [Offer] = []
        if !searched.trimmingCharacters(in: .whitespaces).isEmpty {
            new = Find.offers(searched, in: store.offers)
            sections = [.init(count: new.count)]
        } else {
            switch place {
            case .picks: for s in Picks.sections(store.byID) { new += s.offers; sections.append(.init(s.title, count: s.offers.count)) }
            case .all: new = store.offers
            case .shelf(let s): new = store.offers.filter(s.holds)
            case .installed: new = here(Array(store.installed.keys))
            case .updates: new = here(Array(store.updates))
            }
            if sections.isEmpty { sections = [.init(count: new.count)] }
        }
        grid.emptyMessage = empty
        if isNew || new.map(\.id) != offers.map(\.id) { offers = new; grid.show(sections); if isNew { grid.scrollToStart() } } else { offers = new; grid.refresh() }
        holder.page = page
        back.isEnabled = page != nil
        again.isEnabled = !store.isLooking
        all.isEnabled = !store.updates.isEmpty && store.updates.contains { store.job($0) == nil }
        toolbar.omitted = place == .updates && page == nil && searched.isEmpty ? [] : place == .installed && page == nil ? [all] : [all, again]
        window.title = page?.offer.name ?? (searched.isEmpty ? place.title : tr("Search"))
        MainMenu.refresh()
        window.accessibilityNeedsUpdate()
    }
    private var empty: String {
        if !searched.isEmpty { return tr("No app was found for “\(searched)”.") }
        switch place {
        case .installed: return store.hasList ? tr("Apps that you install from here are shown here.") : ""
        case .updates: return store.isLooking ? tr("Looking for updates…") : !store.trouble.isEmpty ? store.trouble : tr("All apps are up to date.")
        default: return store.isLoading || store.isLooking ? tr("Loading the catalog of Flathub…") : store.trouble.isEmpty ? tr("The catalogue is empty.") : store.trouble
        }
    }
    /// Those that are here, also when the catalogue knows nothing of them any more.
    private func here(_ ids: [String]) -> [Offer] {
        ids.compactMap { id in
            if let known = store.byID[id] { return known }
            guard let app = store.installed[id] else { return nil }
            var o = Offer()
            (o.id, o.ref, o.name, o.version, o.summary) = (id, app.ref, app.name, app.version, tr("No longer offered by Flathub"))
            return o
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    func show(_ p: Place) {
        (place, page, searched) = (p, nil, "")
        search.text = ""
        refresh(isNew: true)
    }
    func open(_ offer: Offer) { page = OfferPage(offer) { [unowned self] in remove(offer) }; refresh() }
    func open(id: String) { if let offer = store.byID[id] { open(offer) } }
    func close() { guard page != nil else { return }; page = nil; refresh(); grid.focus() }
    func find() { search.edit() }
    func lookAgain() { show(.updates); store.look() }

    func remove(_ offer: Offer) {
        let data = NSHomeDirectory() + "/.var/app/" + offer.id, hasData = FileManager.default.fileExists(atPath: data)
        let alert = Alert(tr("Remove “\(offer.name)”?"), message: hasData ? tr("Its settings and what it keeps for itself can stay for another time, or go to the Trash.") : tr("It can be installed again at any time."), style: .warning)
        let box = Checkbox(tr("Move its data to the Trash"), state: .off)
        if hasData { alert.extra = box }
        alert.button(tr("Remove"), role: .destructive) {
            Store.shared.remove(offer.id)
            if hasData, box.state == .on { _ = Trash.move(data) }
        }.button(tr("Cancel"), role: .cancel).show(on: window)
    }
}

/// The list, or a page in front of it.
private final class Holder: View {
    private let grid: View
    var page: View? {
        didSet {
            guard page !== oldValue else { return }
            oldValue?.removeFromSuperview()
            if let page { addSubview(page) }
            grid.isHidden = page != nil
            setNeedsLayout()
            setNeedsDisplay()
        }
    }
    init(_ grid: View) { self.grid = grid; super.init(); addSubview(grid) }
    override func layout() { grid.frame = bounds; page?.frame = bounds }
    override func draw(_ canvas: Canvas) { canvas.fill(bounds, theme.fieldBackground) }
}

enum SettingsWindow {
    private static var window: Window?
    static func show() {
        if let window { return window.activate() }
        let box = Checkbox(tr("Keep apps up to date"), state: SoftwareSettings.store.settings.keepsCurrent ? .on : .off)
        box.onChange = { isOn in SoftwareSettings.store.change { $0.keepsCurrent = isOn } }
        let note = Label(tr("Once a day, and not over a connection that costs money."), font: Font(size: 12), isSecondary: true, maxLines: 2)
        let new = Window(title: tr("Software Settings"), size: Size(400, 108), minimumSize: Size(400, 108), kind: .settings)
        new.content.addSubview(Filling(Stack(.vertical, spacing: 6, insets: Insets(top: 22, left: 24, bottom: 22, right: 24), alignment: .leading, [box, note])))
        new.onClose = { window = nil }
        window = new
        new.activate()
    }
}

enum MainMenu {
    private static let file = MenuItem.file([]), view = MenuItem.view([])
    static func refresh() {
        let w = SoftwareWindow.current, offer = w?.page?.offer, s = Store.shared, isHere = offer.map { s.installed[$0.id] != nil && s.job($0.id) == nil } ?? false
        file.submenu!.items = [MenuItem(tr("Open App"), shortcut: Shortcut("o"), isEnabled: isHere) { if let offer { openApp(offer.id, offer.name) } },
                               MenuItem(tr("Install"), isEnabled: offer.map { s.installed[$0.id] == nil && s.job($0.id) == nil } ?? false) { if let offer { Store.shared.install(offer) } },
                               MenuItem(tr("Remove…"), isEnabled: isHere) { if let offer { w?.remove(offer) } }, .separator,
                               MenuItem(tr("Look for Updates"), shortcut: Shortcut("r"), isEnabled: !s.isLooking) { SoftwareWindow.show(); SoftwareWindow.current?.lookAgain() },
                               MenuItem(tr("Update All"), isEnabled: !s.updates.isEmpty) { Store.shared.update(Array(Store.shared.updates)) }]
        view.submenu!.items = [MenuItem(tr("Back"), shortcut: Shortcut("["), isEnabled: w?.page != nil) { w?.close() }, .separator,
                               MenuItem(tr("Discover"), shortcut: Shortcut("1")) { SoftwareWindow.show(); SoftwareWindow.current?.show(.picks) }, MenuItem(tr("All Apps"), shortcut: Shortcut("2")) { SoftwareWindow.show(); SoftwareWindow.current?.show(.all) },
                               MenuItem(tr("Installed"), shortcut: Shortcut("3")) { SoftwareWindow.show(); SoftwareWindow.current?.show(.installed) }, MenuItem(tr("Updates"), shortcut: Shortcut("4")) { SoftwareWindow.show(); SoftwareWindow.current?.show(.updates) }]
    }
    static func make() -> Menu {
        refresh()
        return Menu([file, .edit([MenuItem(tr("Find App"), shortcut: Shortcut("f")) { SoftwareWindow.show(); SoftwareWindow.current?.find() }]), view, .window([MenuItem(tr("Software"), shortcut: Shortcut("0")) { SoftwareWindow.show() }])])
    }
}

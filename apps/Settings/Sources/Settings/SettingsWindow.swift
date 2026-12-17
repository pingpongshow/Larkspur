import Foundation
@_spi(Shell) import LarkspurKit
@_spi(Shell) import LarkspurSystem

/// The one window of the app: all pages at the side, and the chosen one.
final class SettingsWindow {
    private(set) static var current: SettingsWindow?
    private static var last = SettingsApp.Page.allCases.first { $0.exists } ?? .appearance

    static func open(_ page: SettingsApp.Page?, token: String? = nil) {
        if let current {
            if let page { current.go(to: page) }
            return current.window.activate(token: token)
        }
        displays.connect()
        DiskEncryption.shared.read()
        current = SettingsWindow(page ?? last)
    }

    let window: Window
    private let sidebar = PageList(), field = SearchField(tr("Search")), holder = PageHolder()
    private let backButton = ToolbarButton(.back, tr("Back")) {}, forwardButton = ToolbarButton(.forward, tr("Forward")) {}
    private(set) var shown: SettingsApp.Page
    private var page: Page?
    private var back: [SettingsApp.Page] = [], forward: [SettingsApp.Page] = []

    private init(_ first: SettingsApp.Page) {
        shown = first
        window = Window(title: first.title, size: Size(820, 600), minimumSize: Size(640, 360), toolbar: Toolbar(leading: [backButton, forwardButton]), isFullHeight: true)
        let side = SidebarBackground(SidebarContent(field, ScrollView(sidebar)))
        window.content.addSubview(Whole(SplitView(side: side, main: holder, length: 220, limits: 190...300, canCollapse: false)))
        backButton.action = { [unowned self] in goBack() }
        forwardButton.action = { [unowned self] in goForward() }
        sidebar.onChoose = { [unowned self] in go(to: $0) }
        field.onChange = { [unowned self] in sidebar.filter($0) }
        field.onClear = { [unowned self] in field.text = ""; sidebar.filter("") }
        field.onEnter = { [unowned self] in if let first = sidebar.visible.first { go(to: first) } }
        field.onLeave = { [unowned self] in window.focus(sidebar) }
        window.onClose = { [unowned self] in Self.last = shown; page = nil; Self.current = nil }
        follow()
        show()
        window.focus(sidebar)
        // The list has its size only after the first layout.
        Application.shared.loop.schedule(after: 0.05) { [weak self] in self?.sidebar.showChosen() }
    }

    /// Whatever changes, the page shows it.
    private func follow() {
        let refresh = { SettingsWindow.refresh() }
        AppearanceSettings.store.onChange = refresh
        NightLightSettings.store.onChange = refresh
        WallpaperSettings.store.onChange = refresh
        DockSettings.store.onChange = refresh
        DesktopSettings.store.onChange = refresh
        KeyboardSettings.store.onChange = refresh
        PointerSettings.store.onChange = refresh
        DisplaySettings.store.onChange = refresh
        StatusSettings.store.onChange = refresh
        NotificationSettings.store.onChange = refresh
        SoundSettings.store.onChange = refresh
        RegionSettings.store.onChange = refresh
        SearchSettings.store.onChange = refresh
        displays.onChange = refresh
        DiskEncryption.shared.onChange = refresh
        Theme.onChange = refresh
    }
    private static func refresh() { current?.page?.refresh() }

    func go(to new: SettingsApp.Page) {
        guard new != shown else { return }
        back.append(shown)
        forward = []
        shown = new
        show()
    }
    var canGoBack: Bool { !back.isEmpty }
    var canGoForward: Bool { !forward.isEmpty }
    func goBack() {
        guard let last = back.popLast() else { return }
        forward.append(shown)
        shown = last
        show()
    }
    func goForward() {
        guard let next = forward.popLast() else { return }
        back.append(shown)
        shown = next
        show()
    }
    func search() { field.edit() }
    func scrollToTop() { holder.scroller?.scroll(to: Point(0, 0), animated: false) }

    private func show() {
        window.title = shown.title
        (backButton.isEnabled, forwardButton.isEnabled) = (canGoBack, canGoForward)
        sidebar.chosen = shown
        let new = shown.make()
        new.owner = self
        page = new
        new.build()
        new.refresh()
        holder.show(new)
    }
}

/// Fills the window.
private final class Whole: View {
    private let inner: View
    init(_ inner: View) { self.inner = inner; super.init(); addSubview(inner) }
    override func layout() {
        if let superview { frame = superview.bounds }
        inner.frame = bounds
    }
}

/// The page, which scrolls below the title bar.
private final class PageHolder: View {
    private(set) var scroller: ScrollView?
    func show(_ page: Page) {
        scroller?.removeFromSuperview()
        let new = ScrollView(page)
        scroller = new
        addSubview(new)
        setNeedsLayout()
        window?.accessibilityNeedsUpdate()
    }
    override func layout() {
        let top = window?.titleBarHeight ?? 0
        scroller?.frame = Rect(0, top, bounds.width, max(0, bounds.height - top))
    }
}

private final class SidebarContent: View {
    private let field: SearchField, list: ScrollView
    init(_ field: SearchField, _ list: ScrollView) {
        (self.field, self.list) = (field, list)
        super.init()
        list.background = { $0.sidebar }
        addSubview(field)
        addSubview(list)
    }
    override func layout() {
        field.frame = Rect(12, 2, bounds.width - 24, 28)
        list.frame = Rect(0, 38, bounds.width, max(0, bounds.height - 38))
    }
}

/// All pages, in groups.
final class PageList: Control {
    var onChoose: (SettingsApp.Page) -> Void = { _ in }
    var chosen: SettingsApp.Page = .appearance { didSet { if chosen != oldValue { rows.forEach { $0.setNeedsDisplay() }; show(chosen); window?.accessibilityNeedsUpdate() } } }
    private var rows: [PageRow] = []
    private let none = Label(tr("No Results"), font: Font(size: 13), isSecondary: true, alignment: .center)
    /// In the order of the Mac.
    private static let groups: [[SettingsApp.Page]] = [
        [.wifi, .bluetooth, .network, .battery], [.general, .accessibility, .appearance, .menuBar, .search, .dock, .displays, .wallpaper],
        [.notifications, .sound], [.lock, .privacy, .users, .accounts], [.keyboard, .mouse, .trackpad, .printers],
    ]
    /// The pages that General holds: they are found by searching, but listed only there.
    static let inGeneral: [SettingsApp.Page] = [.about, .update, .storage, .login, .language, .dateTime]
    private var query = ""

    init() {
        super.init()
        addSubview(none)
        update()
        // A Bluetooth stick or another screen may come while the window is open.
        observations = [Users.shared.observe { [unowned self] in update() }, Network.shared.observe { [unowned self] in update() }, Bluetooth.shared.observe { [unowned self] in update() }, Battery.shared.observe { [unowned self] in update() }]
    }
    private var observations: [Observation] = []

    var visible: [SettingsApp.Page] { rows.map(\.page) }
    func filter(_ text: String) { query = text.trimmingCharacters(in: .whitespaces); update() }
    private func update() {
        let new = (Self.groups.joined() + (query.isEmpty ? [] : Self.inGeneral)).filter { $0.exists && (query.isEmpty || $0.matches(query)) }
        if new != visible {
            rows.forEach { $0.removeFromSuperview() }
            rows = new.map { PageRow($0, self) }
            rows.forEach(addSubview)
            setNeedsLayout()
            window?.accessibilityNeedsUpdate()
        }
        none.isHidden = !rows.isEmpty
    }

    private func place(_ body: (PageRow, Rect) -> Void, _ width: Double) -> Double {
        var y = 4.0, group: Int?
        for row in rows {
            let mine = Self.groups.firstIndex { $0.contains(row.page) } ?? Self.groups.firstIndex { $0.contains(.general) }
            if let group, group != mine, query.isEmpty { y += 14 }
            group = mine
            body(row, Rect(0, y, width, 30))
            y += 30
        }
        return max(y, 60) + 10
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 200, place({ _, _ in }, width ?? 200)) }
    override func layout() {
        _ = place({ $0.frame = $1 }, bounds.width)
        none.frame = Rect(0, 24, bounds.width, 20)
    }
    func showChosen() { show(chosen) }
    private func show(_ page: SettingsApp.Page) { if let row = rows.first(where: { $0.page == page }) ?? rows.first(where: { $0.page == .general }) { row.scrollToVisible(row.bounds.insetBy(0, -8)) } }
    /// A page under General lights General, unless it is listed itself while searching.
    func lights(_ page: SettingsApp.Page) -> Bool { chosen == page || page == .general && Self.inGeneral.contains(chosen) && !visible.contains(chosen) }

    // It looks in use by the colour of its row.
    override func draw(_ canvas: Canvas) {}
    override func focusChanged() { super.focusChanged(); rows.forEach { $0.setNeedsDisplay() } }
    override func windowActivityChanged() { super.windowActivityChanged(); rows.forEach { $0.setNeedsDisplay() } }
    override func keyDown(_ event: KeyEvent) -> Bool {
        guard event.modifiers.isEmpty, event.key == .up || event.key == .down else { return false }
        let pages = visible, now = pages.firstIndex(of: chosen) ?? pages.firstIndex(of: .general).flatMap { Self.inGeneral.contains(chosen) ? $0 : nil } ?? (event.key == .down ? -1 : pages.count)
        let next = now + (event.key == .down ? 1 : -1)
        if pages.indices.contains(next) { onChoose(pages[next]) }
        return true
    }
    override var accessibility: Accessibility? { Accessibility(.list, label: tr("Settings")) }
}

private final class PageRow: View {
    let page: SettingsApp.Page
    private unowned let list: PageList
    private var cache = CachedText()
    init(_ page: SettingsApp.Page, _ list: PageList) { (self.page, self.list) = (page, list); super.init() }
    override var acceptsMouse: Bool { true }
    override func mouseDown(_ event: MouseEvent) { window?.focus(list); list.onChoose(page) }
    override func draw(_ canvas: Canvas) {
        let rtl = Theme.isRightToLeft, isChosen = list.lights(page), isStrong = isChosen && list.isFocused && window?.isActive == true
        if isChosen { canvas.fill(Rect(8, 1, bounds.width - 16, bounds.height - 2), radius: 6, isStrong ? theme.accent : theme.text.opacity(0.10)) }
        let icon = Rect(rtl ? bounds.width - 36 : 16, (bounds.height - 20) / 2, 20, 20)
        PageIcon.draw(page, in: icon, on: canvas)
        cache.draw(page.title, in: Rect(rtl ? 12 : 44, 0, bounds.width - 56, bounds.height), font: Font(size: 13), color: isStrong ? theme.onAccent : theme.text, on: canvas)
    }
    override var accessibility: Accessibility? {
        var out = Accessibility(.listItem, label: page.title)
        out.isSelected = list.lights(page)
        out.actions = [.press]
        return out
    }
    override func accessibilityPress() { list.onChoose(page) }
}

/// A white drawing on a small coloured tile.
enum PageIcon {
    static func draw(_ page: SettingsApp.Page, in r: Rect, on canvas: Canvas) {
        canvas.fill(r, radius: r.width * 0.26, page.color)
        canvas.draw(page.symbol, in: r, size: r.width * 0.8, weight: 1.6, Color(1, 1, 1))
    }
}

extension SettingsApp.Page {
    var color: Color {
        switch self {
        case .login, .dateTime, .language, .wifi, .bluetooth, .network, .accessibility, .displays, .privacy, .accounts, .update: Color(hex: 0x2F7BEA)
        case .appearance, .dock, .lock: Color(hex: 0x4E5260)
        case .wallpaper: Color(hex: 0x2AA5B8)
        case .users, .printers, .search, .menuBar, .keyboard, .mouse, .trackpad, .about, .general, .storage: Color(hex: 0x868B96)
        case .notifications: Color(hex: 0xE0483E)
        case .sound: Color(hex: 0xDB3F73)
        case .battery: Color(hex: 0x3BA55D)
        }
    }
    /// Pages for what this computer does not have stay away.
    var exists: Bool {
        switch self {
        case .wifi: Network.shared.hasWiFi
        case .bluetooth: Bluetooth.shared.exists
        case .network: Network.shared.exists
        case .users: Users.shared.exists
        case .printers: Printers.shared.exists
        case .update: UpdatePage.exists
        case .battery: Battery.shared.exists || !PowerModes.shared.all.isEmpty
        default: true
        }
    }
    /// Every word typed starts a word of its title or of what else it goes by.
    func matches(_ query: String) -> Bool {
        func simple(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        let words = ([title] + keywords).flatMap { simple($0).split { !$0.isLetter && !$0.isNumber } }
        return simple(query).split { !$0.isLetter && !$0.isNumber }.allSatisfy { typed in words.contains { $0.hasPrefix(typed) } }
    }
    func make() -> Page {
        switch self {
        case .wifi: WiFiPage()
        case .bluetooth: BluetoothPage()
        case .network: NetworkPage()
        case .appearance: AppearancePage()
        case .wallpaper: WallpaperPage()
        case .dock: DockPage()
        case .displays: DisplaysPage()
        case .menuBar: MenuBarPage()
        case .accessibility: AccessibilityPage()
        case .notifications: NotificationsPage()
        case .sound: SoundPage()
        case .keyboard: KeyboardPage()
        case .mouse: MousePage()
        case .trackpad: TrackpadPage()
        case .lock: LockPage()
        case .privacy: PrivacyPage()
        case .users: UsersPage()
        case .accounts: AccountsPage()
        case .printers: PrintersPage()
        case .dateTime: DateTimePage()
        case .language: LanguagePage()
        case .search: SearchPage()
        case .battery: BatteryPage()
        case .login: LoginItemsPage()
        case .update: UpdatePage()
        case .about: AboutPage()
        case .general: GeneralPage()
        case .storage: StoragePage()
        }
    }
}

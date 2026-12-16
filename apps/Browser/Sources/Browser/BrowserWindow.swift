import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem
import LarkspurWeb

/// A window with pages in tabs.
final class BrowserWindow {
    private(set) static var all: [BrowserWindow] = []
    static var front: BrowserWindow? { all.first { $0.window.isMain } ?? (all.count == 1 ? all[0] : nil) }
    static let shared = WebSession(folder: BrowserFiles.folder + "/pages", cache: BrowserFiles.cache + "/pages")

    let window: Window, session: WebSession
    /// The site this program is, as an app of its own.
    let webApp = WebApps.current
    /// How extensions know it.
    let number = Extensions.number()
    let extensionsBar = ExtensionsBar()
    private(set) var tabs: [Tab] = [], current = 0
    var tab: Tab { tabs[current] }
    /// The group whose tabs are shown, and the tabs of none meanwhile.
    private(set) var group: String?
    private var ungrouped: (tabs: [TabGroups.Saved], current: Int) = ([], 0)

    private let address = AddressField(), bar = TabBar(), find = FindBar(), holder = Holder(), view = WebPageView(), problem = ProblemView(), target = TargetLabel()
    private let start = StartPage(), overview = Overview(), sidebar = Sidebar(), suggestions = SuggestionList(), split: SplitView, words = SearchWords(), favorites = FavoritesBar()
    private let back: ToolbarButton, forward: ToolbarButton, downloads = DownloadsButton(), overviewButton: ToolbarButton, toolbar: Toolbar
    private var isClosed = false
    private var fullscreenTab: Tab?, swipe: Swipe!, finding: EventLoop.Timer?
    private var downloadsList: (list: DownloadsList, popover: Popover)?

    @discardableResult
    static func open(_ address: String? = nil, isPrivate: Bool = false, token: String? = nil) -> BrowserWindow {
        let w = BrowserWindow(isPrivate)
        all.append(w)
        w.add(address: address ?? WebApps.current?.address ?? (isPrivate || BrowserSettings.now.home.isEmpty ? nil : BrowserSettings.now.home))
        w.window.activate(token: token)
        return w
    }

    private init(_ isPrivate: Bool) {
        session = isPrivate ? WebSession(folder: nil) : Self.shared
        (back, forward, overviewButton) = (ToolbarButton(.chevronLeft, tr("Back")) {}, ToolbarButton(.chevronRight, tr("Forward")) {}, ToolbarButton(.grid, tr("Tab Overview")) {})
        let side = ToolbarButton(.sidebar, tr("Sidebar")) {}, new = ToolbarButton(.plus, tr("New Tab")) {}, share = ToolbarButton(.share, tr("Share")) {}
        // In groups on plates of their own, as in today's Safari. A web app has only what it needs, and its title.
        let reload = ToolbarButton(.redo, tr("Reload Page")) {}
        if let app = WebApps.current {
            toolbar = Toolbar(leading: [ToolbarCapsule([back, forward])], trailing: [downloads, ToolbarCapsule([reload, share])])
            window = Window(title: app.name, size: Size(1100, 740), minimumSize: Size(400, 300), toolbar: toolbar)
        } else {
            toolbar = Toolbar(leading: [ToolbarCapsule([side]), ToolbarCapsule([back, forward])] + (isPrivate ? [PrivateSign()] : []), trailing: [extensionsBar, downloads, ToolbarCapsule([share, new, overviewButton])], center: address)
            window = Window(title: isPrivate ? tr("Private Browsing") : tr("Browser"), size: Size(1180, 760), minimumSize: Size(480, 300), toolbar: toolbar)
        }
        let now = BrowserSettings.now
        split = SplitView(side: SidebarBackground(sidebar), main: holder, length: now.sidebarWidth, limits: 236...400)
        split.minimumMain = 300
        (holder.owner, holder.clipsToBounds) = (self, true)
        (start.owner, overview.owner, sidebar.owner) = (self, self, self)
        sidebar.tabList.owner = self
        for v in [view, start, problem, favorites, bar, find, target, overview, suggestions] as [View] { holder.addSubview(v) }
        for v in [start, problem, bar, find, target, overview, suggestions] as [View] { v.isHidden = true }
        favorites.owner = self
        favorites.isHidden = !now.showsFavoritesBar
        window.content.addSubview(Filling(split))
        window.keepsToolbar = true
        split.setCollapsed(!now.showsSidebar || isPrivate || webApp != nil, animated: false)
        if webApp != nil { split.isBare = true }
        extensionsBar.owner = self
        if !isPrivate {
            extensionsBar.refresh()
            Extensions.shared.onChange[ObjectIdentifier(self)] = { [unowned self] in extensionsChanged() }
        }
        toolbarExtensionsChanged()
        swipe = Swipe(self)
        view.onMagnify = { [unowned self] in if tab.reader == nil { zoom($0) } else { tab.shown.zoom *= $0 } }
        view.onSideways = { [unowned self] in swipe.scroll($0) }

        side.action = { [unowned self] in toggleSidebar() }
        reload.action = { [unowned self] in tab.reload(all: Application.shared.modifiers.contains(.shift)) }
        split.onChange = { [unowned self] in
            guard self.webApp == nil else { return }
            BrowserSettings.store.change { $0.sidebarWidth = self.split.length; if !isPrivate { $0.showsSidebar = !self.split.isCollapsed } }
            sidebar.refresh()
        }
        back.action = { [unowned self] in move(-1) }
        forward.action = { [unowned self] in move(1) }
        back.otherMenu = { [unowned self] in history(after: false) }
        forward.otherMenu = { [unowned self] in history(after: true) }
        new.action = { [unowned self] in showOverview(false); add() }
        overviewButton.action = { [unowned self] in showOverview(overview.isHidden) }
        share.action = { [unowned self, unowned share] in shareMenu().open(below: share) }
        downloads.button.action = { [unowned self] in showDownloads() }

        address.state.isPrivate = isPrivate
        address.onGo = { [unowned self] text, modifiers in
            if let chosen = suggestions.chosen.map({ suggestions.all[$0] }) { return choose(chosen, modifiers) }
            go(text, modifiers)
        }
        address.onChange = { [unowned self] in written($0) }
        address.onMove = { [unowned self] in suggestions.move($0).map { $0.kind == .search ? $0.value : Address.long($0.value) } }
        suggestions.onChoose = { [unowned self] in choose($0, Application.shared.modifiers) }
        address.onReload = { [unowned self] in tab.reload(all: $0) }
        address.onStop = { [unowned self] in tab.page.stop() }
        address.onLeave = { [unowned self] in
            guard !isClosed else { return }
            words.stop()
            suggestions.show([])
            if !tab.isEmpty { window.focus(view) }
        }
        address.pageMenu = { [unowned self] in pageMenu() }
        address.onRead = { [unowned self] in tab.read() }
        address.onDark = { [unowned self] in toggleDark() }
        address.popUpMenu = { [unowned self] in popUpMenu() }
        address.siteInfo = { [unowned self] _ in
            Alert(tr("“\(Address.short(tab.address))” is not protected"), message: tr("What you enter here, such as passwords, could be read by others on the way."), style: .warning).button(tr("OK")).show(on: window)
        }
        bar.onSelect = { [unowned self] in select($0) }
        bar.onSound = { [unowned self] in tabs[$0].page.isMuted.toggle(); updateTabs() }
        bar.onClose = { [unowned self] in close(tabs[$0]) }
        bar.onNew = { [unowned self] in add() }
        bar.onMove = { [unowned self] from, to in tabs.insert(tabs.remove(at: from), at: to); current = bar.selected; keep() }
        bar.menu = { [unowned self] in menu(for: tabs[$0]) }
        find.onChange = { [unowned self] text in
            finding?.cancel()
            if text.isEmpty { tab.shown.find(nil); return find.show(nil) }
            // A first letter alone is on a page a thousand times.
            finding = Application.shared.loop.schedule(after: 0.2) { [weak self] in if let self, !isClosed, !find.isHidden { tab.shown.find(text) } }
        }
        find.onNext = { [unowned self] in tab.shown.findNext(backwards: $0) }
        find.onDone = { [unowned self] in endFinding() }
        session.onDownload = { Downloads.shared.add($0) }
        Downloads.shared.onChange[ObjectIdentifier(self)] = { [unowned self] in downloadsChanged($0) }
        window.onClose = { [unowned self] in
            if !isPrivate { Self.closed.append(.window(tabs.filter { !$0.isEmpty }.map(\.saved), current)) }
            keep()
            // What still comes from the field or a page finds nothing to do, but it finds the window.
            isClosed = true
            finding?.cancel()
            words.stop()
            session.onDownload = { Downloads.shared.add($0) }
            view.page = nil
            Extensions.shared.windowClosed(self)
            tabs = []
            let kept: BrowserWindow = self
            Application.shared.loop.schedule(after: 2) { withExtendedLifetime(kept) {} }
            Downloads.shared.onChange[ObjectIdentifier(self)] = nil
            Extensions.shared.onChange[ObjectIdentifier(self)] = nil
            Self.all.removeAll { $0 === self }
            Self.store()
        }
    }
    /// Bookmarks, history or groups are not the same any more.
    static func shelfChanged() {
        guard !isWaiting else { return }
        isWaiting = true
        Application.shared.loop.post { isWaiting = false; for w in all { w.sidebar.refresh(); w.favorites.refresh(); if !w.start.isHidden { w.start.refresh() } } }
    }
    private static var isWaiting = false

    // MARK: Tabs

    func add(address: String? = nil, selected: Bool = true, after: Tab? = nil) {
        let tab = Tab(self)
        if let address { tab.go(address) }
        insert(tab, selected: selected, after: after)
    }
    func insert(_ tab: Tab, selected: Bool, after: Tab? = nil) {
        // A site that is an app has no tabs: what would be one is a window of its own.
        if webApp != nil, !tabs.isEmpty {
            let w = BrowserWindow(session.isPrivate)
            Self.all.append(w)
            tab.owner = w
            w.insert(tab, selected: true)
            return w.window.activate(token: nil)
        }
        let wanted = after.flatMap { a in tabs.firstIndex { $0 === a } }.map { $0 + 1 } ?? tabs.count
        // Pinned tabs come first; others go after them.
        let pins = tabs.prefix { $0.isPinned }.count
        let place = tab.isPinned ? min(wanted, pins) : max(wanted, pins)
        tabs.insert(tab, at: place)
        if !selected, place <= current, tabs.count > 1 { current += 1 }
        Extensions.shared.tabCreated(tab)
        if selected || tabs.count == 1 { select(place) } else { updateTabs() }
        keep()
    }
    func select(_ i: Int) {
        guard tabs.indices.contains(i) else { return }
        if address.isEditing { address.leave(keepsFocus: true) }
        if view.page != nil, tabs.indices.contains(current), tabs[current].shown === view.page, i != current { tab.takePicture(); endFinding(focus: false) }
        let changes = i != current || tabs.count == 1
        current = i
        tab.seen = Date().timeIntervalSince1970
        tab.wake()
        view.page = tab.shown
        if changes { Extensions.shared.tabActivated(tab); extensionsBar.refresh() }
        updateTabs()
        update()
        if !overview.isHidden { overview.refresh() } else if tab.isEmpty { address.edit() } else { window.focus(view) }
    }
    func step(_ by: Int) { if tabs.count > 1 { select((current + by + tabs.count) % tabs.count) } }
    func close(_ tab: Tab) {
        guard let i = tabs.firstIndex(where: { $0 === tab }) else { return }
        if fullscreenTab === tab { fullscreen(false, tab) }
        if tabs.count == 1 {
            // A group goes on without its last tab, with an empty one.
            guard group != nil else { return window.close() }
            tabs.append(Tab(self))
        }
        if !session.isPrivate, !tab.isEmpty { Self.closed.append(.tab(tab.saved, i)); if Self.closed.count > 40 { Self.closed.removeFirst() } }
        let wasShown = tab === self.tab
        if wasShown { view.page = nil }
        Extensions.shared.tabClosed(tab, windowCloses: false)
        tabs.remove(at: i)
        if i < current || current == tabs.count { current -= 1 }
        if wasShown { select(current) } else { updateTabs(); overview.refresh() }
        keep()
    }
    /// To another place among the tabs; -1 for the end.
    func move(_ tab: Tab, to index: Int) {
        guard let from = tabs.firstIndex(where: { $0 === tab }) else { return }
        let shown = self.tab
        tabs.remove(at: from)
        tabs.insert(tab, at: index < 0 ? tabs.count : min(index, tabs.count))
        current = tabs.firstIndex { $0 === shown } ?? current
        updateTabs()
        keep()
    }
    /// Whether the tabs are in the sidebar now, which is open.
    var hasTabsInSidebar: Bool { BrowserSettings.now.tabsInSidebar && !split.isCollapsed && fullscreenTab == nil && webApp == nil }
    func updateTabs() {
        let wasHidden = (bar.isHidden, favorites.isHidden)
        bar.isHidden = tabs.count < 2 && !tabs.contains(where: \.isPinned) || fullscreenTab != nil || !overview.isHidden || hasTabsInSidebar
        favorites.isHidden = !BrowserSettings.now.showsFavoritesBar || fullscreenTab != nil || webApp != nil
        bar.show(tabs.map { tab in
            let page = tab.page, sound: TabBar.Sound = page.isMuted ? .muted : page.makesSound ? .playing : .none
            return TabBar.Tab(ObjectIdentifier(tab), (page.usesCamera || page.usesMicrophone ? "● " : "") + tab.title, icon: tab.icon, isPinned: tab.isPinned, sound: sound)
        }, selected: current)
        window.onCloseTab = tabs.count > 1 ? { [unowned self] in close(tab) } : nil
        if wasHidden != (bar.isHidden, favorites.isHidden) { holder.setNeedsLayout() }
        sidebar.tabsChanged()
        updateTint()
    }
    /// The page's own color behind the tabs, as Safari has.
    private func updateTint() {
        guard tabs.indices.contains(current) else { return }
        let color = BrowserSettings.now.colorsTabBar && !tab.isEmpty && tab.reader == nil && tab.problem == nil ? tab.page.color : nil
        bar.tint = color.flatMap { $0.a > 0.5 ? Color($0.r, $0.g, $0.b) : nil }
        favorites.tint = bar.isHidden || hasTabsInSidebar ? nil : bar.tint
    }
    func pin(_ tab: Tab, _ yes: Bool) {
        guard tab.isPinned != yes, let from = tabs.firstIndex(where: { $0 === tab }) else { return }
        let shown = self.tab
        tabs.remove(at: from)
        tab.isPinned = yes
        let pins = tabs.prefix { $0.isPinned }.count
        tabs.insert(tab, at: pins)
        current = tabs.firstIndex { $0 === shown } ?? current
        updateTabs()
        keep()
    }
    func menu(for tab: Tab) -> Menu {
        let groups = TabGroups.shared.all.filter { $0.id != group }
        return Menu([
            MenuItem(tr("New Tab")) { [unowned self] in add() }, .separator,
            MenuItem(tab.isPinned ? tr("Unpin Tab") : tr("Pin Tab"), isEnabled: !tab.isEmpty || tab.isPinned) { [unowned self, unowned tab] in pin(tab, !tab.isPinned) },
            MenuItem(tr("Reload")) { [unowned tab] in tab.reload() },
            MenuItem(tr("Duplicate Tab")) { [unowned self, unowned tab] in insert(Tab(self, tab.saved), selected: true, after: tab) },
            MenuItem(tab.page.isMuted ? tr("Turn Sound On") : tr("Turn Sound Off")) { [unowned self, unowned tab] in tab.page.isMuted.toggle(); updateTabs() },
        ] + (session.isPrivate || groups.isEmpty ? [] : [MenuItem(tr("Move to Group"), submenu: Menu(groups.map { g in MenuItem(g.name) { [unowned self, unowned tab] in
            TabGroups.shared.keep(g.id, (TabGroups.shared.group(g.id)?.tabs ?? []) + [tab.saved], g.current)
            close(tab)
        } }))]) + [
            .separator,
            MenuItem(tr("Close Tab")) { [unowned self, unowned tab] in close(tab) },
            MenuItem(tr("Close Other Tabs"), isEnabled: tabs.count > 1) { [unowned self, unowned tab] in for t in tabs where t !== tab { close(t) } },
        ])
    }
    // MARK: How sites look

    private func updateDark() {
        var state = address.state
        let isDark = Theme.appearance == .dark && !tab.isEmpty && AllSites.of(tab.address).dark == true
        (state.canDarken, state.isDarkened) = (tab.isLight && !isDark && tab.reader == nil, isDark)
        address.state = state
    }
    func toggleDark() {
        guard !tab.isEmpty, Theme.appearance == .dark else { return }
        AllSites.change(tab.address) { $0.dark = $0.dark == true ? nil : true }
    }
    /// What was chosen for sites changed: every page gets it anew.
    static func sitesChanged() {
        for w in all { for t in w.tabs { SiteLooks.apply(to: t.page) }; w.update() }
    }

    func showOverview(_ yes: Bool) {
        guard yes == overview.isHidden else { return }
        if yes { tab.takePicture(); overview.appear() } else { overview.isHidden = true; window.focus(tab.isEmpty ? nil : view) }
        overviewButton.isOn = yes
        updateTabs()
        holder.setNeedsLayout()
    }
    func pictureChanged() { if !isClosed { overview.refresh() } }

    // MARK: Groups, and what is kept for the next time

    func show(group new: String?) {
        guard new != group, new == nil || TabGroups.shared.group(new!) != nil else { return }
        keep()
        if group == nil { ungrouped = (tabs.map(\.saved), current) }
        group = new
        let next = new.flatMap { TabGroups.shared.group($0) }.map { ($0.tabs, $0.current) } ?? ungrouped
        view.page = nil
        tabs = next.0.isEmpty ? [Tab(self)] : next.0.map { Tab(self, $0) }
        current = min(max(0, next.1), tabs.count - 1)
        select(current)
    }
    /// Not at each step, as a page may go through many.
    func keep() {
        guard !session.isPrivate else { return }
        Self.keeper?.cancel()
        Self.keeper = Application.shared.loop.schedule(after: 1) { for w in Self.all { w.keepGroup() }; Self.store() }
    }
    private func keepGroup() { if let group, !tabs.isEmpty { TabGroups.shared.keep(group, tabs.filter { !$0.isEmpty }.map(\.saved), current) } }
    private static var keeper: EventLoop.Timer?
    private enum Closed { case tab(TabGroups.Saved, Int), window([TabGroups.Saved], Int) }
    private static var closed: [Closed] = []
    static var canReopen: Bool { !closed.isEmpty }
    /// What was closed, the last first, for the History menu.
    static var recentlyClosed: [(title: String, index: Int)] {
        closed.enumerated().reversed().prefix(15).map { i, one in
            switch one {
            case .tab(let saved, _): ((saved.title.isEmpty ? Address.short(saved.address) : saved.title), i)
            case .window(let saved, _): (tr("Window with \(saved.count) Tabs", one: "Window with 1 Tab", count: saved.count), i)
            }
        }
    }
    /// Where a closed tab was, to show its site's icon.
    static func closedAddress(_ index: Int) -> String? {
        guard closed.indices.contains(index), case .tab(let saved, _) = closed[index] else { return nil }
        return saved.address
    }
    static func reopen(_ index: Int) {
        guard closed.indices.contains(index) else { return }
        closed.append(closed.remove(at: index))
        reopen()
    }
    static func forgetClosed() { closed = [] }
    static func reopen() {
        switch closed.popLast() {
        case .tab(let saved, let place):
            let w = all.first { !$0.session.isPrivate && $0.window.isMain } ?? all.first { !$0.session.isPrivate } ?? open()
            w.tabs.insert(Tab(w, saved), at: min(place, w.tabs.count))
            w.current += place <= w.current ? 1 : 0
            w.select(min(place, w.tabs.count - 1))
        case .window(let saved, let current): if !saved.isEmpty { open(saved, current) }
        case nil: break
        }
    }
    @discardableResult private static func open(_ saved: [TabGroups.Saved], _ current: Int, token: String? = nil) -> BrowserWindow {
        let w = BrowserWindow(false)
        all.append(w)
        w.tabs = saved.map { Tab(w, $0) }
        w.select(min(max(0, current), w.tabs.count - 1))
        w.window.activate(token: token)
        return w
    }
    private struct Kept: Codable { var tabs: [TabGroups.Saved], current: Int }
    private static let path = BrowserFiles.folder + "/windows.json"
    private static var isEnding = false
    static func store() {
        guard !isEnding else { return }
        // The last window that is closed stays in mind.
        let now = all.filter { !$0.session.isPrivate && !$0.tabs.isEmpty }.map { w in Kept(tabs: w.group == nil ? w.tabs.filter { !$0.isEmpty }.map(\.saved) : w.ungrouped.tabs, current: w.group == nil ? w.current : w.ungrouped.current) }.filter { !$0.tabs.isEmpty }
        if let data = try? JSONEncoder().encode(now) { try? SafeFile.write(data, to: path) }
    }
    /// Tabs nobody looked at for the days chosen in the settings. Pinned ones and those in front stay.
    static func closeOld() {
        let days = BrowserSettings.now.closesTabs
        guard days > 0 else { return }
        let limit = Date().timeIntervalSince1970 - Double(days) * 86400
        for w in all where !w.session.isPrivate {
            for t in w.tabs where !t.isPinned && t !== w.tab && t.seen < limit { w.close(t) }
        }
    }
    static func end() { for w in all { w.keepGroup() }; store(); isEnding = true }
    /// Those of the last time. False if there are none.
    static func restore(token: String? = nil) -> Bool {
        guard let data = FileManager.default.contents(atPath: path), let old = try? JSONDecoder().decode([Kept].self, from: data), !old.isEmpty else { return false }
        for k in old { open(k.tabs, k.current, token: token) }
        return true
    }

    // MARK: What is shown

    func changed(_ tab: Tab) {
        guard !isClosed else { return }
        updateTabs()
        if tabs.indices.contains(current), tab === self.tab { update() }
    }
    /// The page, or its text alone.
    func shownChanged(_ tab: Tab) {
        guard tabs.indices.contains(current), tab === self.tab, view.page !== tab.shown else { return }
        view.page = tab.shown
        update()
        window.focus(view)
    }
    fileprivate func update() {
        guard !isClosed, tabs.indices.contains(current) else { return }
        let page = tab.page
        window.title = webApp.map { tab.isEmpty ? $0.name : tab.title } ?? tab.title
        (back.isEnabled, forward.isEnabled) = (tab.canMove(-1), tab.canMove(1))
        var state = address.state
        (state.address, state.isLoading, state.progress, state.isBad) = (tab.isEmpty ? "" : tab.address, page.isLoading, page.progress, tab.problem?.isUnsafe == true || page.protection == .bad)
        (state.canRead, state.isReading) = (tab.canRead && tab.problem == nil, tab.reader != nil)
        state.popUps = tab.blockedPopUps.count
        address.state = state
        if let p = tab.problem { problem.show(p) } else { problem.forget() }
        updateTint()
        updateDark()
        let wasEmpty = !start.isHidden
        problem.isHidden = tab.problem == nil
        start.isHidden = !tab.isEmpty
        view.isHidden = !problem.isHidden || !start.isHidden
        if !start.isHidden, !wasEmpty { start.appear(); holder.setNeedsLayout() }
    }
    func forgetTarget() { target.show(nil) }
    func targetChanged(_ tab: Tab) { if tabs.indices.contains(current), tab === self.tab { target.show(tab.shown.target); holder.setNeedsLayout() } }
    func move(_ by: Int) { if tab.reader != nil, by < 0 { tab.leaveReader() } else { tab.move(by) } }
    func fullscreen(_ yes: Bool, _ tab: Tab) {
        guard yes != (fullscreenTab != nil) else { return }
        fullscreenTab = yes ? tab : nil
        (view.isFullscreen, window.keepsToolbar) = (yes, !yes)
        if window.isFullscreen != yes { window.toggleFullscreen() }
        split.isBare = yes || webApp != nil
        updateTabs()
        holder.setNeedsLayout()
    }
    private func history(after: Bool) -> Menu {
        let page = tab.page
        return Menu(page.list(after: after).prefix(20).enumerated().map { i, visit in
            MenuItem(visit.title.isEmpty ? Address.short(visit.address) : visit.title) { [unowned page] in page.move(after ? i + 1 : -i - 1) }
        })
    }
    var showsSidebar: Bool { !split.isCollapsed }
    func toggleSidebar() { guard webApp == nil else { return }; opensSidebarForTabs = false; split.setCollapsed(!split.isCollapsed); sidebar.refresh(); updateTabs() }
    /// Tabs in the sidebar, or in a bar above the page.
    /// The sidebar was opened to show the tabs, and closes again without them.
    private var opensSidebarForTabs = false
    func setTabsInSidebar(_ yes: Bool) {
        BrowserSettings.store.change { $0.tabsInSidebar = yes }
        if yes, split.isCollapsed { split.setCollapsed(false); opensSidebarForTabs = true }
        else if !yes, opensSidebarForTabs, !split.isCollapsed { split.setCollapsed(true) }
        if !yes { opensSidebarForTabs = false }
        for w in Self.all { w.settingsChanged() }
    }
    /// Something in the settings changed, here or in another window.
    func settingsChanged() {
        sidebar.refresh()
        favorites.refresh()
        if !start.isHidden { start.refresh() }
        updateTabs()
        updateTint()
        holder.setNeedsLayout()
    }
    func showSidebar(_ part: Sidebar.Part) {
        if !split.isCollapsed, sidebar.part == part { return toggleSidebar() }
        split.setCollapsed(false)
        sidebar.show(part)
    }

    // MARK: The address

    func editAddress() { showOverview(false); address.edit() }
    private func go(_ text: String, _ modifiers: Modifiers) {
        if modifiers.contains(.command) { add(address: text, selected: !modifiers.contains(.shift), after: tab) } else { tab.go(text) }
        if !tab.isEmpty { window.focus(view) }
    }
    private func choose(_ s: Suggestion, _ modifiers: Modifiers) {
        let text = s.kind == .search ? Address.fill(Address.engine(BrowserSettings.now.engine).search, s.value) : s.value
        address.leave()
        go(text, modifiers)
    }
    private func written(_ text: String) {
        let plain = text.trimmingCharacters(in: .whitespaces)
        guard !plain.isEmpty else { words.stop(); return suggestions.show([]) }
        let local = Suggestion.local(plain, history: session.isPrivate ? [] : History.shared.matches(plain, limit: 12), bookmarks: Bookmarks.shared.matches(plain, limit: 4)), engine = Address.engine(BrowserSettings.now.engine).name
        address.complete(Suggestion.completion(text, local))
        suggestions.show(Suggestion.order(plain, local: local, engine: engine, searches: []))
        holder.setNeedsLayout()
        guard !session.isPrivate else { return }
        words.ask(plain) { [weak self] found in
            guard let self, address.isEditing, !found.isEmpty else { return }
            suggestions.show(Suggestion.order(plain, local: local, engine: engine, searches: found))
            holder.setNeedsLayout()
        }
    }

    // MARK: Menus

    private func pageMenu() -> Menu {
        let page = tab.page, here = tab.address, site = AllSites.of(here), look = BrowserSettings.now.reader
        func change(_ edit: @escaping (inout Reader.Look) -> Void) -> () -> Void { { [unowned self] in BrowserSettings.store.change { edit(&$0.reader) }; tab.showArticle() } }
        if tab.reader != nil {
            return Menu([
                MenuItem(tr("Hide Reader"), symbol: .document) { [unowned self] in tab.leaveReader() }, .separator,
                MenuItem(tr("Larger Text"), symbol: .zoomIn, action: change { $0.size = min(40, $0.size + 2) }), MenuItem(tr("Smaller Text"), symbol: .zoomOut, action: change { $0.size = max(11, $0.size - 2) }), .separator,
            MenuItem(tr("Automatic"), state: look.theme == "auto" ? .on : .off, action: change { $0.theme = "auto" }),
            ] + Reader.themes.map { t in MenuItem(t.title, state: look.theme == t.name ? .on : .off, action: change { $0.theme = t.name }) } + [.separator, MenuItem(tr("Font"), submenu: Menu(Reader.fonts.map { f in MenuItem(f, state: look.font == f ? .on : .off, action: change { $0.font = f }) })), .separator,
                MenuItem(tr("Always Use Reader on This Site"), state: site.reader == true ? .on : .off) { AllSites.change(here) { $0.reader = $0.reader == true ? nil : true } }])
        }
        return Menu([
            MenuItem(tr("Show Reader"), symbol: .document, isEnabled: tab.canRead) { [unowned self] in tab.read() }, .separator,
            MenuItem(tr("Larger (\(Int((page.zoom * 100).rounded())) %)"), symbol: .zoomIn) { [unowned self] in zoom(1.15) }, MenuItem(tr("Smaller"), symbol: .zoomOut) { [unowned self] in zoom(1 / 1.15) },
            MenuItem(tr("Actual Size"), symbol: .actualSize, isEnabled: abs(page.zoom - 1) > 0.001) { [unowned self] in zoom(nil) }, .separator,
            MenuItem(tr("Find on Page…"), symbol: .search) { [unowned self] in startFinding() }, .separator,
            MenuItem(tr("Hide Distracting Items…"), symbol: .eyeClosed, isEnabled: !tab.isEmpty) { [unowned self] in tab.pickToHide() },
            MenuItem(tr("Show Hidden Items"), symbol: .eye, isEnabled: !(site.hidden ?? []).isEmpty) { [unowned self] in AllSites.change(here) { $0.hidden = nil }; tab.reload() },
            MenuItem(tr("Use Dark Mode on This Site"), symbol: .moon, isEnabled: Theme.appearance == .dark, state: site.dark == true ? .on : .off) { [unowned self] in toggleDark() }, .separator,
            MenuItem(tr("Block Followers on This Site"), symbol: .lock, isEnabled: BrowserSettings.now.blocks, state: BrowserSettings.now.blocks && site.blocks != false ? .on : .off) { [unowned self] in AllSites.change(here) { $0.blocks = $0.blocks == false ? nil : false }; tab.blocksChanged() },
            MenuItem(tr("Pop-up Windows"), symbol: PopUps.symbol, submenu: popUpChoices()),
            MenuItem(tr("Ask Again for Permissions"), symbol: .question, isEnabled: !site.allowed.isEmpty) { AllSites.change(here) { $0.allowed = [:] } },
        ] + (page.usesCamera || page.usesMicrophone ? [MenuItem(tr("Stop Camera and Microphone"), symbol: .camera) { page.stopCapture() }] : []))
    }
    /// What may happen on this site to windows it opens by itself.
    private func popUpChoices() -> Menu {
        let here = tab.address, now = PopUps.choice(for: here)
        return Menu(PopUps.all.map { choice in
            MenuItem(PopUps.name(choice), state: now == choice ? .on : .off) { [unowned self] in popUpsChosen(choice, here) }
        })
    }
    private func popUpsChosen(_ choice: String, _ here: String) {
        PopUps.choose(choice, for: here)
        // What was kept back is what the user now lets through.
        if choice == PopUps.allow, tab.address == here { tab.openBlocked() } else { update() }
    }
    /// The pop-up windows that were kept back, from the button in the address field.
    private func popUpMenu() -> Menu {
        let blocked = tab.blockedPopUps, here = tab.address
        let each = blocked.map { a in MenuItem(tr("Show “\(PopUps.shown(a))”"), symbol: PopUps.symbol) { [unowned self] in tab.openBlocked(a) } }
        return Menu(each + (blocked.count > 1 ? [MenuItem(tr("Show All \(blocked.count) Pop-up Windows")) { [unowned self] in tab.openBlocked() }] : []) + [.separator,
            MenuItem(tr("Always Allow Pop-up Windows on This Site")) { [unowned self] in popUpsChosen(PopUps.allow, here) },
            MenuItem(tr("Block Without Notice on This Site")) { [unowned self] in popUpsChosen(PopUps.block, here); tab.forgetBlocked() },
        ])
    }
    private func shareMenu() -> Menu {
        let here = tab.address, title = tab.title, isPage = !tab.isEmpty, has = Bookmarks.shared.has(here), others = Protection.others
        return Menu([
            MenuItem(tr("Copy Link"), symbol: .link, isEnabled: isPage) { Clipboard.shared.copy(here) },
            MenuItem(tr("Send by Mail"), symbol: .store, isEnabled: isPage) { Launcher.openFiles(["mailto:?" + Address.fill("subject=%@", title) + "&" + Address.fill("body=%@", here)]) }, .separator,
            MenuItem(has ? tr("Is in Bookmarks") : tr("Add Bookmark…"), symbol: .bookmark, isEnabled: isPage && !has) { [unowned self] in addBookmark() },
            MenuItem(tr("Add to Reading List"), symbol: .eye, isEnabled: isPage && !Bookmarks.shared.isLater(here)) { [unowned self] in readLater() },
        ] + (isPage && !others.isEmpty ? [.separator, MenuItem(tr("Open In"), symbol: .globe, submenu: Menu(others.map { app in MenuItem(app.name) { Self.open(here, in: app) } }))] : []))
    }
    func zoom(_ by: Double?) {
        let new = by.map { min(5, max(0.3, tab.page.zoom * $0)) } ?? 1
        tab.page.zoom = new
        if !session.isPrivate, !tab.isEmpty { AllSites.change(tab.address) { $0.zoom = abs(new - 1) < 0.001 ? nil : new } }
    }
    func addBookmark() {
        guard !tab.isEmpty else { return }
        let name = TextField(tab.title), here = tab.address, folders = Bookmarks.shared.folders
        let place = PopUpButton([tr("Favorites"), tr("Bookmarks")] + folders.map { String(repeating: "   ", count: $0.level) + $0.mark.title }, selected: Bookmarks.shared.now.favorites.isEmpty ? 0 : 1)
        let alert = Alert(tr("Add Bookmark"))
        alert.extra = Stack(.vertical, spacing: 8, alignment: .fill, [name, place])
        alert.button(tr("Add")) {
            let i = place.selected
            Bookmarks.shared.add(.init(title: name.text.isEmpty ? Address.short(here) : name.text, address: here), to: i == 0 ? .favorites : i == 1 ? .other : .folder(folders[i - 2].mark.id))
        }.button(tr("Cancel"), role: .cancel).show(on: window)
    }
    func readLater() {
        guard !tab.isEmpty else { return }
        let here = tab.address, title = tab.title
        tab.page.run("((document.querySelector('meta[name=description],meta[property=\"og:description\"]') || {}).content || (Array.from(document.querySelectorAll('p')).find(p => p.textContent.trim().length > 80) || {}).textContent || '').trim().slice(0, 300)") {
            Bookmarks.shared.readLater(here, title, $0.flatMap { try? JSONDecoder().decode(String.self, from: Data($0.utf8)) } ?? "")
        }
    }
    /// The page as it is shown, the reader's if it is open, laid out for paper with margins of half an inch.
    func printPage(toPDF: Bool) {
        guard !tab.isEmpty, WebPage.canPrint else { return }
        let page = tab.reader ?? tab.page, title = tab.title.isEmpty ? tr("Web Page") : tab.title
        let flowing: PrintDialog.Flowing = { paper, isLandscape, done in
            let size = isLandscape ? Size(paper.height, paper.width) : Size(paper.width, paper.height)
            page.printPDF(paper: size, margins: Insets(top: 36, left: 36, bottom: 36, right: 36)) { pdf, _ in done(pdf, pdf.map(PrintDialog.pageCount) ?? 1) }
        }
        if toPDF { PrintDialog.saveAsPDF(title, flowing: flowing, on: window) } else { PrintDialog.show(title, flowing: flowing, on: window) }
    }

    func savePage() {
        guard !tab.isEmpty else { return }
        let page = tab.page, name = Downloads.name(tab.title.replacingOccurrences(of: "/", with: "-") + ".mhtml", in: Downloads.folder)
        FileDialog.save(tr("Save Page"), name: name, [.init(tr("Web Pages"), ["mhtml"])], on: window) { [weak self] answer in
            guard let path = answer?.files.first else { return }
            page.save(to: path) { if !$0 { Alert(tr("The page can’t be saved."), style: .warning).show(on: self?.window) } }
        }
    }
    func openMenu(at spot: WebPage.Spot, of tab: Tab, in page: WebPage) {
        var items: [MenuItem] = []
        func add(_ new: [MenuItem]) { if !items.isEmpty { items.append(.separator) }; items += new }
        func copy(_ text: String) { Clipboard.shared.copy(text) }
        if let link = spot.link {
            add([MenuItem(tr("Open Link in New Tab"), symbol: .tabPlus) { [unowned self] in self.add(address: link, selected: false, after: tab) },
                 MenuItem(tr("Open Link in New Window"), symbol: .newWindow) { [unowned self] in Self.open(link, isPrivate: session.isPrivate) },
                 MenuItem(tr("Save Link"), symbol: .download) { [unowned self] in session.download(link) },
                 MenuItem(tr("Add Link to Reading List"), symbol: .eye) { Bookmarks.shared.readLater(link, spot.linkText ?? "", "") },
                 MenuItem(tr("Copy Link"), symbol: .link) { copy(link) }])
        }
        if let image = spot.image {
            add([MenuItem(tr("Open Image in New Tab"), symbol: .picture) { [unowned self] in self.add(address: image, selected: false, after: tab) },
                 MenuItem(tr("Save Image"), symbol: .download) { [unowned self] in session.download(image) }, MenuItem(tr("Copy Image Address"), symbol: .link) { copy(image) }])
        }
        if spot.isEditable {
            add([MenuItem(tr("Cut"), symbol: .scissors, isEnabled: spot.hasSelection) { page.command("Cut") }, MenuItem(tr("Copy"), symbol: .copy, isEnabled: spot.hasSelection) { page.command("Copy") },  // Commands of the page, never shown.
                 MenuItem(tr("Paste"), symbol: .paste) { page.command("Paste") }, MenuItem(tr("Select All"), symbol: .selectAll) { page.command("SelectAll") }])  // Commands of the page, never shown.
        } else if spot.hasSelection {
            add([MenuItem(tr("Copy"), symbol: .copy) { page.command("Copy") }, MenuItem(tr("Search with \(Address.engine(BrowserSettings.now.engine).name)"), symbol: .search) { [unowned self] in  // Commands of the page, never shown.
                page.run("getSelection().toString().trim().slice(0, 300)") { [weak self] in
                    guard let self, let words = $0.flatMap({ try? JSONDecoder().decode(String.self, from: Data($0.utf8)) }), !words.isEmpty else { return }
                    self.add(address: Address.fill(Address.engine(BrowserSettings.now.engine).search, words), after: tab)
                }
            }])
        }
        if items.isEmpty {
            add([MenuItem(tr("Back"), symbol: .chevronLeft, isEnabled: tab.canMove(-1)) { [unowned self] in move(-1) }, MenuItem(tr("Forward"), symbol: .chevronRight, isEnabled: tab.page.canMove(1)) { [unowned self] in move(1) },
                 MenuItem(tr("Reload"), symbol: .redo) { [unowned tab] in tab.reload() }])
            add([MenuItem(tr("Save Page As…"), symbol: .save) { [unowned self] in savePage() }, MenuItem(tr("Show Page Source"), symbol: .terminal) { [unowned self] in showSource() }])
        }
        // What extensions add, with the words that are chosen if one of them wants those.
        let show = { [weak self] (selection: String?) in
            guard let self, !isClosed else { return }
            var all = items
            if !session.isPrivate {
                let more = Extensions.shared.pageMenuItems(spot, selection: selection, tab: tab)
                if !more.isEmpty { all += [.separator] + more }
            }
            Menu(all).open(at: spot.location, in: view)
        }
        if !session.isPrivate, Extensions.shared.hasMenus, spot.hasSelection {
            page.run("getSelection().toString().slice(0, 1000)") { show($0.flatMap { try? JSONDecoder().decode(String.self, from: Data($0.utf8)) }) }
        } else { show(nil) }
    }
    /// The page as its site sent it, read once more from what was kept.
    func showSource() {
        let name = tab.title
        tab.page.run("document.documentElement.outerHTML") { [weak self] answer in
            guard let self, let text = answer.flatMap({ try? JSONDecoder().decode(String.self, from: Data($0.utf8)) }) else { return }
            let new = Tab(self)
            new.page.runsScripts = false
            insert(new, selected: true, after: tab)
            new.page.show(html: "<!doctype html><meta charset=utf-8><meta http-equiv=Content-Security-Policy content=\"default-src 'none'; style-src 'unsafe-inline'\"><title>Source: \(Reader.escape(name))</title><style>:root{color-scheme:light dark}body{font:12.5px/1.5 'JetBrains Mono',monospace;margin:16px;white-space:pre-wrap;overflow-wrap:anywhere}</style>\(Reader.escape(text))", for: "about:source")
        }
    }

    // MARK: Finding

    func startFinding() {
        guard !tab.isEmpty else { return }
        find.isHidden = false
        holder.setNeedsLayout()
        find.edit()
        if !find.text.isEmpty { tab.shown.find(find.text) }
    }
    func findNext(backwards: Bool) { if find.isHidden { startFinding() } else { tab.shown.findNext(backwards: backwards) } }
    func endFinding(focus: Bool = true) {
        guard !find.isHidden else { return }
        find.isHidden = true
        tab.shown.find(nil)
        holder.setNeedsLayout()
        if focus { window.focus(view) }
    }
    func found(_ count: Int, _ tab: Tab) { if tab === self.tab, !find.isHidden { find.show(count) } }

    // MARK: Downloads

    private func downloadsChanged(_ isNew: Bool) {
        toolbarExtensionsChanged()
        downloads.update()
        downloadsList?.list.update()
        downloadsList?.popover.fit()
    }
    /// What has nothing to show is left out of the toolbar.
    func toolbarExtensionsChanged() {
        let omitted: [View] = (Downloads.shared.all.isEmpty ? [downloads] : []) + (extensionsBar.isEmpty ? [extensionsBar] : [])
        if omitted.map(ObjectIdentifier.init) != toolbar.omitted.map(ObjectIdentifier.init) { toolbar.omitted = omitted } else { toolbar.setNeedsLayout() }
    }
    private func showDownloads() {
        if let open = downloadsList { return open.popover.close() }
        let list = DownloadsList(), popover = Popover(list, width: 340, of: downloads, .below)
        downloadsList = (list, popover)
        popover.onClose = { [weak self] in self?.downloadsList = nil }
        popover.start()
    }

    // MARK: Questions

    func ask(_ tab: Tab, _ kind: WebPage.Dialog, _ text: String, _ proposed: String?, _ answer: @escaping (Bool, String?) -> Void) {
        if let i = tabs.firstIndex(where: { $0 === tab }), i != current { select(i) }
        // Whose words these are must be plain, as a page can say anything.
        let who = tr("“\(Address.short(tab.page.address))” says:"), text = String(text.prefix(2000))
        switch kind {
        case .alert: Alert(who, message: text).button(tr("OK")) { answer(true, nil) }.show(on: window)
        case .confirm: Alert(who, message: text).button(tr("OK")) { answer(true, nil) }.button("Cancel", role: .cancel) { answer(false, nil) }.show(on: window)
        case .leave: Alert("Do you want to leave this page?", message: tr("What you entered on it may be lost.")).button(tr("Leave Page")) { answer(true, nil) }.button(tr("Stay"), role: .cancel) { answer(false, nil) }.show(on: window)
        case .prompt:
            let field = TextField(proposed ?? ""), alert = Alert(who, message: text)
            alert.extra = field
            alert.button(tr("OK")) { answer(true, field.text) }.button(tr("Cancel"), role: .cancel) { answer(false, nil) }.show(on: window)
        }
    }
    func ask(_ tab: Tab, _ what: WebPage.Permission, _ answer: @escaping (Bool) -> Void) {
        let site = Address.short(tab.page.address)
        let kind: (key: String, question: String)? = switch what {
        case .place: ("place", tr("Do you want to let “\(site)” know where you are?"))
        case .camera: ("camera", tr("Do you want to let “\(site)” use your camera?"))
        case .microphone: ("microphone", tr("Do you want to let “\(site)” use your microphone?"))
        case .cameraAndMicrophone: ("camera+microphone", tr("Do you want to let “\(site)” use your camera and microphone?"))
        case .notifications: ("notifications", tr("Do you want to let “\(site)” send you notifications?"))
        default: nil
        }
        // The mouse may be taken, as Escape gives it back. A site never gets the screen, and the rest is nothing a page needs.
        guard let kind else { return answer(what == .pointer) }
        let here = tab.page.address
        if let known = AllSites.of(here).allowed[kind.key] { return answer(known) }
        if let i = tabs.firstIndex(where: { $0 === tab }), i != current { select(i) }
        func decide(_ yes: Bool) { if !session.isPrivate { AllSites.change(here) { $0.allowed[kind.key] = yes } }; answer(yes) }
        Alert(kind.question, message: tr("You can change this later in the page menu.")).button(tr("Allow"), role: .permission) { decide(true) }.button(tr("Don’t Allow"), role: .cancel) { decide(false) }.show(on: window)
    }
    func askToOpen(_ address: String, _ scheme: String) {
        guard ["mailto", "tel", "sms", "magnet", "webcal", "xmpp", "irc", "ircs", "matrix", "zoommtg", "msteams", "slack", "spotify", "steam"].contains(scheme) else { return }
        if scheme == "mailto" { return Launcher.openFiles([address]) }
        Alert(tr("Do you want to open this link in another app?"), message: String(address.prefix(200))).button(tr("Open")) { Launcher.openFiles([address]) }.button(tr("Cancel"), role: .cancel).show(on: window)
    }
    /// A player only says that something went wrong. This says what, once for each service.
    func protected(_ tab: Tab) {
        let here = tab.page.address, name = Address.short(here)
        guard tab === self.tab, Protection.isService(here), AllSites.of(here).knowsProtection != true, Self.told.insert(name).inserted else { return }
        if !session.isPrivate { AllSites.change(here) { $0.knowsProtection = true } }
        let other = Protection.others.first(where: Protection.mayPlay), new = Protection.proposed
        let more = other.map { tr("\($0.name) may be able to play them.") } ?? tr("\(new.name) may be able to play them. It is in Software.")
        let alert = Alert(tr("Films and songs on “\(name)” may not play"), message: tr("They are copy-protected, and this browser can’t open that. Trailers and everything unprotected play as usual.") + "\n" + more)
        if let other { alert.button(tr("Open in \(other.name)")) { Self.open(here, in: other) } } else { alert.button(tr("Show in Software")) { Launcher.openFiles(["appstream:\(new.id)"]) } }
        alert.button(tr("Stay Here"), role: .cancel).show(on: window)
    }
    private static var told: Set<String> = []
    private static func open(_ address: String, in app: DesktopEntry) {
        FileApps.open([address], with: app) { title, message in Alert(title, message: message, style: .warning).show(on: front?.window) }
    }
    func askForFiles(_ many: Bool, _ types: [String], _ answer: @escaping ([String]) -> Void) {
        let endings = types.filter { $0.hasPrefix(".") }.map { String($0.dropFirst()).lowercased() }
        FileDialog.open(tr("Choose"), (endings.isEmpty ? [] : [.init(tr("Files for This Page"), endings)]) + [.init(tr("All Files"))], several: many, on: window) { answer($0?.files ?? []) }
    }
    func askWhoYouAre(_ host: String, _ realm: String, _ again: Bool, _ answer: @escaping ((user: String, password: String)?) -> Void) {
        let name = TextField(placeholder: tr("Name")), password = TextField(placeholder: tr("Password"), isSecure: true)
        let alert = Alert(tr("Sign in to “\(host)”"), message: again ? tr("That was not right. Try again.") : "", style: .locked)
        alert.extra = Stack(.vertical, spacing: 8, alignment: .fill, [name, password])
        alert.button(tr("Sign In")) { answer((name.text, password.text)) }.button(tr("Cancel"), role: .cancel) { answer(nil) }.show(on: window)
    }
    func notify(_ tab: Tab, _ number: UInt64, _ title: String, _ text: String) {
        SiteNotification.show(tab.page, number, Address.short(tab.page.address), String(title.prefix(120)), String(text.prefix(400))) { [weak self, weak tab] in
            guard let self, let tab, let i = tabs.firstIndex(where: { $0 === tab }) else { return }
            select(i)
            window.activate()
        }
    }

    // MARK: Passwords

    private var asked = 0
    func passwords(_ tab: Tab, _ m: Passwords.Message) {
        // Nor does a site get any that could not prove who it is, even if it is visited anyway.
        guard tab === self.tab, BrowserSettings.now.keepsPasswords, tab.page.protection != .bad, let place = Passwords.place(tab.page.address) else { return }
        asked += 1
        let mine = asked, page = tab.page
        switch m.what {
        case "field":
            guard let x = m.x, let y = m.y, let w = m.width, let h = m.height, m.isEmpty == true else { return }
            let spot = Rect(x, y, w, h), isNew = m.isNew == true
            Application.shared.loop.inBackground({ Keyring.logins(place) }) { [weak self, weak page] found in
                guard let self, !isClosed, let page, asked == mine, self.tab.page === page, !found.isEmpty || isNew else { return }
                let fill = { (user: String?, password: String, all: Bool) in
                    // The page may have gone on to another site meanwhile.
                    guard Passwords.place(page.address) == place else { return }
                    page.run(Passwords.fill(user, password, all: all))
                }
                var items = found.map { l in MenuItem(l.user.isEmpty ? tr("Password for \(place)") : l.user, symbol: .userCircle) { fill(l.user, l.password, false) } }
                if isNew {
                    let new = Passwords.strong()
                    if !items.isEmpty { items.append(.separator) }
                    items.append(MenuItem(tr("Use Strong Password: \(new)"), symbol: .lock) { fill(nil, new, true) })
                }
                view.open(Menu(items), under: spot)
            }
        case "used":
            guard let password = m.password, !password.isEmpty, !session.isPrivate, AllSites.of(tab.page.address).keepsPassword != false else { return }
            let login = Keyring.Login(host: place, user: m.user ?? "", password: password), here = tab.page.address
            Application.shared.loop.inBackground({ Keyring.logins(place) }) { [weak self] found in
                guard let self, !isClosed, !found.contains(login) else { return }
                let isOther = found.contains { $0.user == login.user }
                Alert(isOther ? tr("Do you want to change the password for “\(place)”?") : tr("Do you want to keep the password for “\(place)”?"), message: login.user.isEmpty ? tr("It is kept in your keyring.") : tr("For \(login.user). It is kept in your keyring."), style: .locked)
                    .button(isOther ? tr("Change") : tr("Keep")) { Application.shared.loop.inBackground({ Keyring.keep(login) }) { [weak self] done in if !done { Alert(tr("The password can’t be kept."), message: tr("The keyring did not take it."), style: .warning).show(on: self?.window) } } }
                    .button(tr("Not Now"), role: .cancel).button(tr("Never for This Site")) { AllSites.change(here) { $0.keepsPassword = false } }.show(on: window)
            }
        default: break
        }
    }

    // MARK: Two fingers sideways

    /// The page follows the fingers, and what was before it comes from below.
    final class Swipe {
        private unowned let owner: BrowserWindow
        private var isAsked = false, isOn = false, along = 0.0, waiting: [Double] = []
        init(_ owner: BrowserWindow) { self.owner = owner }
        /// False if the page shall have the event.
        func scroll(_ event: ScrollEvent) -> Bool {
            switch event.phase {
            case .began:
                (isAsked, isOn, along, waiting) = (false, false, 0, [])
                return false
            case .changed:
                if isOn { along += -event.delta.x; owner.holder.slide = clamp(along); return true }
                if isAsked { waiting.append(-event.delta.x); return false }
                guard abs(event.delta.x) > abs(event.delta.y) * 2, abs(event.delta.x) > 0.5 else { isAsked = abs(event.delta.y) > 1; return false }
                let way = event.delta.x < 0 ? -1 : 1, page = owner.tab.page
                isAsked = true
                guard owner.tab.reader == nil, page.canMove(way) else { return false }
                // Only if nothing under the mouse can be moved that way itself.
                page.run("(() => { for (let e = document.elementFromPoint(\(event.location.x), \(event.location.y)); e; e = e.parentElement) { const s = getComputedStyle(e).overflowX, root = e === document.scrollingElement; if ((root || s === 'auto' || s === 'scroll') && e.scrollWidth > e.clientWidth + 1 && (\(way) < 0 ? e.scrollLeft > 0 : e.scrollLeft + e.clientWidth < e.scrollWidth - 1)) return false; } return true; })()") { [weak self] in
                    guard let self, $0 == "true", isAsked else { return }
                    (isOn, along) = (true, waiting.reduce(0, +))
                    owner.holder.slide = clamp(along)
                }
                return false
            case .ended:
                isAsked = false
                guard isOn else { return false }
                isOn = false
                let far = owner.holder.bounds.width * 0.28
                if along > far { owner.tab.page.move(-1) } else if along < -far { owner.tab.page.move(1) }
                owner.holder.endSlide()
                return true
            default: return false
            }
        }
        private func clamp(_ x: Double) -> Double { let page = owner.tab.page; return page.canMove(-1) && x > 0 || page.canMove(1) && x < 0 ? x : x * 0.15 }
    }

    /// Places the bars, and the page below them.
    final class Holder: View {
        override func themeChanged() {
            super.themeChanged()
            for t in owner.tabs { t.showArticle(); SiteLooks.apply(to: t.page); t.lookAtLight() }
            owner.update()
        }
        unowned var owner: BrowserWindow!
        var slide = 0.0 { didSet { shift = Spring(slide, response: 0.28, damping: 1); setNeedsLayout(); setNeedsDisplay() } }
        private var shift = Spring(0, response: 0.28, damping: 1)
        func endSlide() { shift.target = 0; if Theme.reducesMotion { slide = 0 }; setNeedsDisplay() }
        override func animate(by dt: Double) -> Bool {
            guard !shift.isSettled else { return false }
            shift.advance(by: dt); setNeedsLayout(); setNeedsDisplay()
            return true
        }
        override func layout() {
            var y = 0.0
            if !owner.favorites.isHidden { owner.favorites.frame = Rect(0, 0, bounds.width, FavoritesBar.height); y = FavoritesBar.height }
            if !owner.bar.isHidden { owner.bar.frame = Rect(0, y, bounds.width, TabBar.height); y += TabBar.height }
            if !owner.find.isHidden { owner.find.frame = Rect(0, y, bounds.width, FindBar.height); y += FindBar.height }
            let rest = Rect(0, y, bounds.width, max(0, bounds.height - y))
            for v in [owner.problem, owner.start, owner.overview] as [View] { v.frame = rest }
            owner.view.frame = rest.offsetBy(shift.value.rounded(), 0)
            let size = owner.target.naturalSize()
            owner.target.frame = Rect(6, bounds.height - size.height - 6, min(size.width, bounds.width * 0.7), size.height)
            if !owner.suggestions.isHidden {
                let field = owner.address.convertToWindow(Point(0, 0)), here = convertToWindow(Point(0, 0)), w = min(max(420, owner.address.bounds.width), bounds.width - 16)
                let x = field.x - here.x + (owner.address.bounds.width - w) / 2
                owner.suggestions.frame = Rect(min(max(8, x), max(8, bounds.width - w - 8)).rounded(), 4, w, min(bounds.height - 12, owner.suggestions.naturalSize(forWidth: w).height))
            }
            // The window left the full screen by itself.
            if let tab = owner.fullscreenTab, wasFullscreen, owner.window.isFullscreen == false { tab.page.leaveFullscreen() }
            wasFullscreen = owner.window.isFullscreen
        }
        private var wasFullscreen = false
        override func draw(_ canvas: Canvas) {
            guard shift.value != 0 else { return }
            canvas.fill(bounds, theme.sidebar)
            let isBack = shift.value > 0, part = min(1, abs(shift.value) / (bounds.width * 0.28)), x = isBack ? 34.0 : bounds.width - 34, r = Rect(x - 18, bounds.height / 2 - 18, 36, 36)
            canvas.fill(r, radius: 18, theme.accent.opacity(0.25 + 0.75 * part))
            canvas.draw(isBack ? .chevronLeft : .chevronRight, in: r, size: 18, theme.onAccent)
        }
    }
}

/// Says in the toolbar that nothing is remembered here.
final class PrivateSign: View {
    private var line: TextLayout { TextLayout(control: tr("Private"), font: Font(size: 12, weight: 600), color: theme.windowBackground) }
    override func naturalSize(forWidth width: Double?) -> Size { Size(line.width.rounded(.up) + 34, 22) }
    override var accessibility: Accessibility? { Accessibility(.label, value: tr("Private Window")) }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, radius: 11, theme.text.opacity(window?.isActive == true ? 0.8 : 0.45))
        canvas.draw(.moon, in: Rect(7, 0, 16, bounds.height), size: 13, theme.windowBackground)
        let line = line
        canvas.draw(line, at: Point(25, (bounds.height - line.height) / 2))
    }
    override func windowActivityChanged() { setNeedsDisplay() }
}

/// Where the link under the mouse leads.
final class TargetLabel: View {
    private var text = ""
    func show(_ address: String?) { isHidden = address == nil; text = address ?? text; setNeedsDisplay() }
    private func layout(_ width: Double) -> TextLayout { TextLayout(control: text, font: Font(size: 11.5), color: theme.text, maxWidth: width) }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(layout(1e6).width + 16, 22) }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, radius: 6, theme.titleBar)
        canvas.stroke(bounds.insetBy(0.5), radius: 5.5, theme.separator)
        let line = layout(bounds.width - 16)
        canvas.draw(line, at: Point(8, (bounds.height - line.height) / 2))
    }
}

/// Looks for words on a page.
final class FindBar: View {
    static let height = 40.0
    var onChange: (String) -> Void = { _ in }, onNext: (_ backwards: Bool) -> Void = { _ in }, onDone: () -> Void = {}
    private let field = SearchField(tr("Find on Page")), status = Label("", font: Font(size: 12), isSecondary: true)
    private let up = ToolbarButton(.chevronUp, tr("Find Previous")) {}, down = ToolbarButton(.chevronDown, tr("Find Next")) {}, done = Button(tr("Done")) {}
    private let row: Stack
    override init(frame: Rect = Rect(0, 0, 0, 0)) {
        row = Stack(.horizontal, spacing: 6, insets: Insets(top: 6, left: 10, bottom: 6, right: 10), [Spacer(), status, up, down, field, done])
        super.init(frame: frame)
        addSubview(row)
        field.onChange = { [unowned self] in onChange($0) }
        field.onEnter = { [unowned self] in onNext(Application.shared.modifiers.contains(.shift)) }
        field.onLeave = { [unowned self] in onDone() }
        field.onClear = { [unowned self] in onDone() }
        up.action = { [unowned self] in onNext(true) }
        down.action = { [unowned self] in onNext(false) }
        done.action = { [unowned self] in onDone() }
        show(nil)
    }
    var text: String { field.text }
    func edit() { field.edit() }
    /// Nil while nothing is looked for.
    func show(_ count: Int?) {
        status.text = count.map { $0 < 0 ? tr("Over 1000 matches") : $0 == 0 ? tr("Not found") : tr("\($0) matches", one: "\($0) match", count: $0) } ?? ""
        (up.isEnabled, down.isEnabled) = ((count ?? 0) != 0, (count ?? 0) != 0)
        row.setNeedsLayout()
    }
    override func layout() { row.frame = bounds }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, theme.titleBar)
        canvas.fill(Rect(0, bounds.height - 1, bounds.width, 1), theme.separator)
    }
    override func windowActivityChanged() { setNeedsDisplay() }
}

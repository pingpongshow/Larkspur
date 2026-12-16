import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem
import LarkspurWeb

/// One page of a window with its history.
final class Tab {
    let page: WebPage
    /// How extensions know it.
    let number = Extensions.number()
    unowned var owner: BrowserWindow
    /// Why there is no page, with what can be done about it.
    private(set) var problem: Problem?
    struct Problem { var title, message: String, button: String, action: () -> Void, other: (title: String, action: () -> Void)? = nil, isUnsafe = false, isInstead = false }
    /// What was last seen of it, for the overview.
    var picture: Image?
    /// Small, at the start of the tabs. Links to other sites open beside it.
    var isPinned = false
    /// When it was last looked at.
    var seen = Date().timeIntervalSince1970
    /// A light page, while the system is dark.
    private(set) var isLight = false
    /// The user is choosing what to hide on it.
    private(set) var isPicking = false
    /// Windows the page opened by itself and was kept from, to open when the user wants them.
    private(set) var blockedPopUps: [String] = []
    /// Where it is going, before anything has come.
    private(set) var wanted = ""
    /// Another page opened it, and may write into it without any address.
    private let isByPage: Bool
    private var isTyped = false, canTryPlain = false, kept: TabGroups.Saved?

    /// The text of the page alone, if that is shown.
    private(set) var reader: WebPage?
    private(set) var article: Reader.Article?, canRead = false

    init(_ owner: BrowserWindow, _ page: WebPage? = nil) {
        (self.owner, self.page, isByPage) = (owner, page ?? WebPage(owner.session), page != nil)
        if isByPage { wanted = "about:blank" }
        connect()
    }
    /// One from before. It is loaded when it is first looked at.
    convenience init(_ owner: BrowserWindow, _ saved: TabGroups.Saved) {
        self.init(owner)
        (kept, wanted, isPinned) = (saved, saved.address, saved.isPinned == true)
        if let time = saved.seen { seen = time }
    }
    func wake() {
        guard let saved = kept else { return }
        kept = nil
        if let state = saved.state, page.restore(state) { return }
        if !saved.address.isEmpty { load(saved.address) }
    }
    var saved: TabGroups.Saved {
        var out = kept ?? TabGroups.Saved(address: isEmpty ? "" : address, title: title, state: isEmpty ? nil : page.state)
        (out.isPinned, out.seen) = (isPinned ? true : nil, seen)
        return out
    }
    /// For the tab bar: the site's own picture, or its first letter.
    var icon: TabBar.Icon? {
        guard !isEmpty, BrowserSettings.now.showsTabIcons || isPinned else { return nil }
        let here = address, name = title, known = SiteIcons.of(here) != nil
        return TabBar.Icon(Address.short(here) + (known ? "+" : "")) { canvas, r in SiteIcons.draw(here, name, in: r, on: canvas, Theme.current) }
    }

    /// What somebody asked for, until it shows. Who is asked, or gets a password, is always `page.address`.
    private var isAwaited = false
    var address: String { problem != nil || isAwaited || page.address.isEmpty ? wanted : page.address }
    var title: String {
        if let kept, !kept.title.isEmpty { return kept.title }
        let title = page.title
        if problem == nil, !title.isEmpty { return title }
        let name = Address.short(address)
        return name.isEmpty ? tr("New Tab") : name
    }
    var isEmpty: Bool { !isByPage && (address.isEmpty || address == "about:blank") }
    /// What is on the screen: the page, or its text.
    var shown: WebPage { reader ?? page }

    func go(_ text: String) {
        switch Address.meaning(of: text) {
        case .nothing: return
        case .address(let a): canTryPlain = a.hasPrefix("https://") && !text.contains("://"); isTyped = true; load(a)
        case .search(let words): load(Address.fill(Address.engine(BrowserSettings.now.engine).search, words))
        }
    }
    func load(_ address: String) {
        (wanted, problem, kept, isAwaited) = (address, nil, nil, true)
        leaveReader()
        page.load(address)
        owner.changed(self)
    }
    func reload(all: Bool = false) { if problem != nil || page.address.isEmpty { load(address) } else { page.reload(all: all) } }
    func takePicture() {
        guard !isEmpty, problem == nil else { picture = nil; return }
        shown.snapshot { [weak self] image in if let self, let image { picture = image; owner.pictureChanged() } }
    }

    private func connect() {
        page.onNews = { [unowned self] news in
            switch news {
            case .icon: if let icon = page.icon, !owner.session.isPrivate { SiteIcons.keep(icon, page.address) }
            case .target: return owner.targetChanged(self)
            case .title:
                if !owner.session.isPrivate { History.shared.name(page.address, page.title) }
                Extensions.shared.tabUpdated(self, ["title": page.title])
            default: break
            }
            owner.changed(self)
        }
        page.onLoad = { [unowned self] load in loaded(load) }
        page.onProblem = { [unowned self] p in show(p); return true }
        page.onCrash = { [unowned self] memory in
            stop(Problem(title: tr("This page stopped working"), message: memory ? tr("It needed more memory than there is.") : tr("Other pages are not affected."), button: tr("Reload"), action: { [unowned self] in reload() }))
        }
        page.onVisit = { [unowned self] visit in
            guard !visit.isFile else { return visit.canShow ? .use : .download }
            // A page from the web must not open what is on this computer, nor other programs unasked.
            if let scheme = URLComponents(string: visit.address)?.scheme?.lowercased(), !["http", "https", "about", "blob", "data"].contains(scheme) {
                // Pages of extensions, where they may be seen.
                if scheme == Extension.scheme { return !owner.session.isPrivate && Extensions.shared.mayVisit(visit.address, from: page, byUser: visit.isByUser) ? .use : .ignore }
                if scheme == "file" { return page.address.isEmpty || page.address.hasPrefix("file:") ? .use : .ignore }
                if visit.isByUser { owner.askToOpen(visit.address, scheme) }
                return .ignore
            }
            if visit.isByUser, visit.button == 2 || visit.button == 1 && visit.modifiers.contains(.command) {
                owner.add(address: visit.address, selected: visit.modifiers.contains(.shift), after: self)
                return .ignore
            }
            // A web app is its site; others open in the browser.
            if let app = owner.webApp, visit.isByUser, !visit.isNewWindow, Address.short(visit.address) != app.site, !Address.short(visit.address).hasSuffix("." + app.site) {
                Launcher.openFiles([visit.address])
                return .ignore
            }
            // A pinned tab stays with its site.
            if isPinned, visit.isByUser, !visit.isNewWindow, !page.address.isEmpty, Address.short(visit.address) != Address.short(page.address) {
                owner.add(address: visit.address, selected: true, after: self)
                return .ignore
            }
            return .use
        }
        page.onOpen = { [unowned self] visit, make in
            // What opens by itself is what nobody asked for, unless the site may.
            if !visit.isByUser {
                switch PopUps.choice(for: page.address) {
                case PopUps.allow: break
                case PopUps.block: return nil
                default:
                    // Only what has an address can be opened again; it is told once.
                    let to = visit.address
                    if !to.isEmpty, to != "about:blank", !blockedPopUps.contains(to), blockedPopUps.count < 20 {
                        blockedPopUps.append(to)
                        owner.changed(self)
                    }
                    return nil
                }
            }
            let new = make(page)
            owner.insert(Tab(owner, new), selected: !visit.modifiers.contains(.command), after: self)
            return new
        }
        // Not in the middle of what it is doing.
        page.onClose = { [weak self] in Application.shared.loop.post { [weak self] in if let self { owner.close(self) } } }
        page.onFullscreen = { [unowned self] in owner.fullscreen($0, self) }
        page.onMenu = { [unowned self] in owner.openMenu(at: $0, of: self, in: page) }
        page.onFound = { [unowned self] in owner.found($0, self) }
        page.onDialog = { [unowned self] kind, text, proposed, answer in owner.ask(self, kind, text, proposed, answer) }
        page.onPermission = { [unowned self] what, answer in owner.ask(self, what, answer) }
        page.onFiles = { [unowned self] many, types, answer in owner.askForFiles(many, types, answer) }
        page.onCredentials = { [unowned self] host, realm, again, answer in owner.askWhoYouAre(host, realm, again, answer) }
        page.onNotification = { [unowned self] number, title, text in owner.notify(self, number, title, text) }
        page.onNotificationGone = { [unowned self] number in SiteNotification.takeBack(page, number) }
        page.onMessage = { [unowned self] name, text in
            if name == Protection.message { return owner.protected(self) }
            if name == SiteLooks.message { return picked(text) }
            // A string within JSON, as what comes is one.
            guard name == Passwords.message, let inner = try? JSONDecoder().decode(String.self, from: Data(text.utf8)), let m = try? JSONDecoder().decode(Passwords.Message.self, from: Data(inner.utf8)) else { return }
            owner.passwords(self, m)
        }
        page.add(script: Passwords.watch, message: Passwords.message)
        page.add(ownScript: Protection.answer)
        page.add(script: "", message: SiteLooks.message)
        SiteLooks.apply(to: page)
        page.add(script: Protection.watch, message: Protection.message, atStart: true)
        if BrowserSettings.now.blocks { Privacy.whenReady { [weak self] in self?.chooseRules() } }
        if !owner.session.isPrivate { Extensions.shared.adopt(self) }
    }
    func forgetBlocked() { blockedPopUps = []; owner.changed(self) }
    /// One window that was kept back, or all of them, as tabs beside this one.
    func openBlocked(_ address: String? = nil) {
        let some = address.map { [$0] } ?? blockedPopUps
        blockedPopUps.removeAll { some.contains($0) }
        for a in some { owner.add(address: a, selected: true, after: self) }
        owner.changed(self)
    }
    private func chooseRules() { page.use(BrowserSettings.now.blocks && AllSites.of(address).blocks != false ? Privacy.compiled : nil) }
    func blocksChanged() { chooseRules(); reload() }

    private func loaded(_ load: WebPage.Load) {
        switch load {
        case .starts:
            (problem, isLight, isPicking, blockedPopUps) = (nil, false, false, [])
            leaveReader()
            canRead = false
            chooseRules()
            Extensions.shared.tabNavigated(self)
        case .shows:
            (problem, canTryPlain, isAwaited) = (nil, false, false)
            Extensions.shared.tabShows(self)
            if owner.tab === self { owner.forgetTarget() }
            let zoom = AllSites.of(page.address).zoom ?? 1
            if abs(page.zoom - zoom) > 0.001 { page.zoom = zoom }
            if !owner.session.isPrivate { History.shared.add(page.address, title: page.title, typed: isTyped) }
            isTyped = false
        case .ends:
            isAwaited = false
            Extensions.shared.tabUpdated(self, ["status": "complete"])
            page.run(Reader.test) { [weak self] answer in
                guard let self else { return }
                canRead = answer == "true"
                owner.changed(self)
                if canRead, AllSites.of(page.address).reader == true, reader == nil { read() }
            }
            takePicture()
            owner.keep()
            lookAtLight()
        case .moves: break
        }
        owner.changed(self)
    }

    // MARK: How it looks

    /// Whether the dark look could help.
    func lookAtLight() {
        guard Theme.appearance == .dark, AllSites.of(page.address).dark != true, !isEmpty else { if isLight { isLight = false; owner.changed(self) }; return }
        page.run(SiteLooks.isLight) { [weak self] answer in
            guard let self else { return }
            isLight = answer == "true"
            owner.changed(self)
        }
    }
    func pickToHide() {
        guard !isEmpty, reader == nil else { return }
        isPicking = true
        page.run(SiteLooks.picker(hint: tr("Click what you want to hide."), done: tr("Done")))
    }
    private func picked(_ text: String) {
        // A string within JSON, as what comes is one.
        guard let inner = try? JSONDecoder().decode(String.self, from: Data(text.utf8)), let m = try? JSONDecoder().decode(SiteLooks.Picked.self, from: Data(inner.utf8)) else { return }
        if m.done == true { isPicking = false; return }
        guard isPicking, let selector = m.selector, !selector.isEmpty, selector.count < 400, !page.address.isEmpty else { return }
        AllSites.change(page.address) { site in
            var all = site.hidden ?? []
            if !all.contains(selector), all.count < 200 { all.append(selector) }
            site.hidden = all
        }
    }

    // MARK: Reading

    func read() {
        guard reader == nil else { return leaveReader() }
        page.run(Reader.take) { [weak self] answer in
            guard let self, let answer, let found = try? JSONDecoder().decode(Reader.Article.self, from: Data(answer.utf8)), !found.text.isEmpty else { return }
            let new = WebPage(page.session)
            new.runsScripts = false
            let outer = self
            new.onVisit = { [unowned outer, unowned new] visit in
                // The text itself, and nothing else in here.
                if !visit.isByUser { return new.address.isEmpty || visit.address == new.address || visit.address == outer.page.address ? .use : .ignore }
                if visit.button == 2 || visit.modifiers.contains(.command) { outer.owner.add(address: visit.address, selected: false, after: outer) } else { Application.shared.loop.post { [weak outer] in outer?.load(visit.address) } }
                return .ignore
            }
            new.onMenu = { [unowned outer, unowned new] in outer.owner.openMenu(at: $0, of: outer, in: new) }
            new.onFound = { [unowned outer] in outer.owner.found($0, outer) }
            new.onNews = { [unowned outer] in if $0 == .target { outer.owner.targetChanged(outer) } }
            (article, reader) = (found, new)
            showArticle()
            owner.shownChanged(self)
        }
    }
    func showArticle() { if let reader, let article { reader.show(html: Reader.html(article, BrowserSettings.now.reader, from: page.address, isDark: Theme.appearance == .dark), for: page.address) } }
    func leaveReader() {
        guard reader != nil else { return }
        (reader, article) = (nil, nil)
        owner.shownChanged(self)
    }

    /// The page from before is still there, behind what says that the next one did not come.
    private var isBehind: Bool { problem?.isInstead == true && !page.address.isEmpty && page.address != wanted }
    func canMove(_ by: Int) -> Bool { by == -1 && isBehind || page.canMove(by) }
    func move(_ by: Int) {
        guard by == -1, isBehind else { return page.move(by) }
        (problem, isAwaited) = (nil, false)
        owner.changed(self)
    }
    /// To the page from before, or the start.
    private func leave() {
        if canMove(-1) { return move(-1) }
        (problem, isAwaited, wanted) = (nil, false, "")
        owner.changed(self)
    }
    private func stop(_ new: Problem) { problem = new; leaveReader(); owner.changed(self) }
    private static func reason(_ r: String) -> String {
        switch r {
        case "name": tr("There is no site with this name, or this computer is not connected.")
        case "refused": tr("It does not answer at this address.")
        case "slow": tr("It took too long to answer.")
        case "offline": tr("This computer is not connected.")
        case "expired": tr("Its proof has expired.")
        case "identity": tr("Its proof belongs to another site.")
        case "unknown": tr("Its proof was made by somebody unknown.")
        case "other": tr("Its proof is not valid.")
        default: r
        }
    }
    private func show(_ p: WebPage.Problem) {
        wanted = p.address
        let name = Address.short(p.address)
        if p.isCertificate {
            return stop(Problem(title: tr("This connection is not private"), message: tr("“\(name)” could not prove who it is. Somebody may be pretending to be it, to read what you enter, such as passwords or card numbers.\n\(Self.reason(p.reason))"),
                                button: tr("Go Back"), action: { [unowned self] in leave() }, other: (tr("Visit Anyway"), p.visitAnyway), isUnsafe: true, isInstead: true))
        }
        var other: (String, () -> Void)?
        // Nobody wrote "https://"; the site may only know the old way.
        if canTryPlain, p.reason != "name", p.reason != "offline", p.address.hasPrefix("https://") { other = (tr("Try Without Protection"), { [unowned self] in load("http://" + p.address.dropFirst(8)) }) }
        stop(Problem(title: tr("The page can’t be opened"), message: tr("“\(name)” could not be reached. \(Self.reason(p.reason))"), button: tr("Try Again"), action: { [unowned self] in reload() }, other: other, isInstead: true))
    }
}

/// In the place of a page that did not come.
final class ProblemView: View {
    private var stack: Stack?, shown = ("", "")
    func show(_ new: Tab.Problem) {
        guard shown != (new.title, new.message) || stack == nil else { return }
        shown = (new.title, new.message)
        stack?.removeFromSuperview()
        var buttons: [View] = [Button(new.button, action: new.action)]
        if let other = new.other { buttons.insert(Button(other.title, action: other.action), at: 0) }
        let all = Stack(.vertical, spacing: 12, alignment: .center, [
            Label(new.title, font: Font(size: 22, weight: 600), alignment: .center, maxLines: 0),
            Label(new.message, font: Font(size: 13), isSecondary: true, alignment: .center, maxLines: 0),
            Stack(.horizontal, spacing: 8, buttons),
        ])
        stack = all
        addSubview(all)
        setNeedsLayout(); setNeedsDisplay()
        window?.accessibilityNeedsUpdate()
    }
    func forget() { stack?.removeFromSuperview(); stack = nil }
    override func layout() {
        guard let stack else { return }
        let w = min(460, bounds.width - 40), h = stack.naturalSize(forWidth: w).height
        stack.frame = Rect(((bounds.width - w) / 2).rounded(), max(20, (bounds.height - h) * 0.4).rounded(), w, h)
    }
    override func draw(_ canvas: Canvas) { canvas.fill(bounds, theme.windowBackground) }
}

import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem
import LarkspurWeb

enum SettingsWindow {
    private static var window: Window?, part = 0
    static func show(_ new: Int? = nil) {
        if let new { part = new }
        if window == nil {
            let w = Window(title: tr("Browser Settings"), size: Size(560, 420), minimumSize: Size(560, 300), kind: .settings)
            w.onClose = { window = nil; Extensions.shared.onChange[ObjectIdentifier(SettingsWindow.self)] = nil }
            window = w
        }
        Extensions.shared.onChange[ObjectIdentifier(SettingsWindow.self)] = { if part == 5 { fill() } }
        fill()
        window!.activate()
    }
    private static func set(_ edit: (inout BrowserSettings) -> Void) { BrowserSettings.store.change(edit) }
    private static func toggle(_ title: String, _ note: String, _ key: WritableKeyPath<BrowserSettings, Bool>, _ then: @escaping () -> Void = {}) -> Row {
        let v = Switch(isOn: BrowserSettings.now[keyPath: key]) { on in set { $0[keyPath: key] = on }; then() }
        v.accessibilityLabel = title
        return Row(title, note: note, v)
    }
    private static func choice(_ title: String, _ all: [String], _ now: Int, _ done: @escaping (Int) -> Void) -> Row {
        let v = PopUpButton(all, selected: now, onChange: done)
        v.accessibilityLabel = title
        return Row(title, v)
    }
    static let webKinds = ["x-scheme-handler/http", "x-scheme-handler/https", "text/html", "application/xhtml+xml"]
    static var isDefault: Bool { FileApps.apps(for: webKinds[1]).first?.id == "org.larkspur.Browser" }

    private static func fill() {
        guard let window else { return }
        let tabs = SegmentedControl([tr("General"), tr("Tabs"), tr("Passwords"), tr("Privacy"), tr("Websites"), tr("Extensions")], selected: part)
        tabs.onChange = { part = $0; fill() }
        let shown = switch part { case 1: tabsPane(); case 2: passwords(); case 3: privacy(); case 4: sites(); case 5: extensionsPane(window) { fill() }; default: general() }
        let views: [View] = [tabs] + shown
        let stack = Stack(.vertical, spacing: 12, insets: Insets(20), alignment: .fill, views)
        window.content.subviews.forEach { $0.removeFromSuperview() }
        let height = stack.naturalSize(forWidth: 560).height.rounded(.up)
        window.content.addSubview(Filling(height > 620 ? ScrollView(stack) : stack))
        window.resizeContent(to: Size(560, min(620, height)))
    }

    private static func general() -> [View] {
        let s = BrowserSettings.now, names = Address.engines.map(\.name), home = TextField(s.home, placeholder: tr("Start page"))
        home.onChange = { text in if case .address(let a) = Address.meaning(of: text) { set { $0.home = a } } else if text.isEmpty { set { $0.home = "" } } }
        let standard: View = isDefault ? Label(tr("Is used for links"), isSecondary: true) : Button(tr("Use for Links")) {
            guard let app = DesktopEntry.find("org.larkspur.Browser") else { return }
            for kind in webKinds { try? FileApps.setDefault(app, for: kind) }
            fill()
        }
        return [Card([
            Row(tr("Links of other apps"), standard),
            choice(tr("Opens with"), [tr("Start page"), tr("Tabs of the last time")], s.opens == "tabs" ? 1 : 0) { i in set { $0.opens = i == 1 ? "tabs" : "page" } },
            Row(tr("New windows show"), home),
            Row(tr("Downloads go to"), note: Downloads.folder.hasPrefix(NSHomeDirectory() + "/") ? "~" + Downloads.folder.dropFirst(NSHomeDirectory().count) : Downloads.folder, Button(tr("Choose…")) {
                FileDialog.openFolder(tr("Choose"), on: window) { path in set { $0.downloads = path }; fill() }
            }),
        ]), Heading(tr("Search")), Card([
            choice(tr("Search with"), names, names.firstIndex(of: s.engine) ?? 0) { i in set { $0.engine = names[i] } },
            toggle(tr("Suggestions"), tr("What you write in the address field is sent to the search engine meanwhile. Never in private windows."), \.suggests),
        ])]
    }

    private static func tabsPane() -> [View] {
        let s = BrowserSettings.now
        let days = [0, 1, 7, 30]
        return [Card([
            choice(tr("Tabs are shown"), [tr("Above the page"), tr("In the sidebar")], s.tabsInSidebar ? 1 : 0) { i in BrowserWindow.front?.setTabsInSidebar(i == 1) ?? set { $0.tabsInSidebar = i == 1 } },
            toggle(tr("Color of the page in the tab bar"), tr("Behind the tabs, the color that the page says goes with it."), \.colorsTabBar),
            toggle(tr("Icons of sites in tabs"), "", \.showsTabIcons),
        ]), Card([
            choice(tr("Close tabs"), [tr("By hand"), tr("After a day"), tr("After a week"), tr("After a month")], days.firstIndex(of: s.closesTabs) ?? 0) { i in set { $0.closesTabs = days[i] } },
        ]), Label(tr("Tabs that were not looked at for so long close by themselves. Pinned tabs stay."), font: Font(size: 12), isSecondary: true, maxLines: 0)]
    }

    private static var logins: [Keyring.Login]?
    private static func passwords() -> [View] {
        var views: [View] = [Card([toggle(tr("Offer to keep and fill in passwords"), tr("They are kept in your keyring, encrypted with your password."), \.keepsPasswords)]), Heading(tr("Kept Passwords"))]
        guard let all = logins else {
            Application.shared.loop.inBackground({ Keyring.logins() }) { found in logins = found.sorted { ($0.host, $0.user) < ($1.host, $1.user) }; if part == 2 { fill() } }
            return views + [Label(tr("Reading the keyring…"), isSecondary: true)]
        }
        // Read anew each time this is opened.
        logins = nil
        if all.isEmpty { views.append(Label(tr("Passwords you keep while signing in will be here."), isSecondary: true)) } else {
            views.append(Card(all.map { l in Row(l.host, note: l.user, Button(tr("Copy")) { Clipboard.shared.copy(l.password) }, Button(tr("Delete…")) {
                Alert(tr("Do you want to delete the password for “\(l.host)”?"), message: l.user).button(tr("Delete"), role: .destructive) { Application.shared.loop.inBackground({ Keyring.forget(l) }) { fill() } }.button(tr("Cancel"), role: .cancel).show(on: window)
            }) }))
        }
        return views
    }
    private static func privacy() -> [View] {
        [Card([
            toggle(tr("Block followers"), tr("Keeps those from loading who are on many sites only to see where you go. Cookies of others are always kept apart."), \.blocks) { for w in BrowserWindow.all { w.tabs.forEach { $0.blocksChanged() } } },
            Row(tr("Privacy report"), Button(tr("Show…")) { if let w = BrowserWindow.all.first { PrivacyReport.show(w) } }),
        ]), Card([
            Row(tr("History and data of sites"), note: tr("Also what they keep on this computer, such as that you are signed in."), Button(tr("Clear…")) { PrivacyReport.askToForget(nil) }),
        ])]
    }
    private static func sites() -> [View] {
        let all = AllSites.store.settings.sites.sorted { $0.key < $1.key }
        let popUps = PopUpButton(PopUps.all.map(PopUps.name), selected: PopUps.all.firstIndex(of: BrowserSettings.now.popUps) ?? 0) { i in
            set { $0.popUps = PopUps.all[i] }
            // A site whose choice is now the same for all has none of its own.
            AllSites.store.change { for (site, s) in $0.sites where s.popUps == PopUps.all[i] { $0.sites[site]?.popUps = nil; if $0.sites[site]?.isPlain == true { $0.sites[site] = nil } } }
            fill()
        }
        popUps.accessibilityLabel = tr("Pop-up windows")
        let common = Card([Row(tr("Pop-up windows"), note: tr("Windows a site opens by itself, on sites without a choice of their own."), popUps)])
        guard !all.isEmpty else { return [common, Label(tr("What you choose for a site, such as its size or whether it may use the camera, will be here."), isSecondary: true, maxLines: 0)] }
        return [common, Heading(tr("Sites")), Card(all.map { site, s in
            var words: [String] = []
            if let z = s.zoom { words.append("\(Int((z * 100).rounded())) %") }
            if s.reader == true { words.append(tr("Reader")) }
            if s.blocks == false { words.append(tr("Followers allowed")) }
            if s.keepsPassword == false { words.append(tr("Passwords never kept")) }
            if s.dark == true { words.append(tr("Dark")) }
            if let h = s.hidden, !h.isEmpty { words.append(tr("\(h.count) items hidden", one: "1 item hidden", count: h.count)) }
            if let p = s.popUps { words.append(p == PopUps.allow ? tr("Pop-ups allowed") : p == PopUps.block ? tr("Pop-ups blocked") : tr("Pop-ups blocked with notice")) }
            words += s.allowed.sorted { $0.key < $1.key }.map { Self.permission($0.key, isAllowed: $0.value) }
            return Row(site, note: words.joined(separator: ", "), Button(tr("Forget")) { AllSites.store.change { $0.sites[site] = nil }; fill() })
        })]
    }
    /// What a site may do, as it says in the list of sites.
    private static func permission(_ key: String, isAllowed: Bool) -> String {
        switch (key, isAllowed) {
        case ("place", true): tr("Place allowed")
        case ("place", false): tr("Place not allowed")
        case ("camera", true): tr("Camera allowed")
        case ("camera", false): tr("Camera not allowed")
        case ("microphone", true): tr("Microphone allowed")
        case ("microphone", false): tr("Microphone not allowed")
        case ("camera+microphone", true): tr("Camera and microphone allowed")
        case ("camera+microphone", false): tr("Camera and microphone not allowed")
        case ("notifications", true): tr("Notifications allowed")
        case ("notifications", false): tr("Notifications not allowed")
        default: key
        }
    }
}

/// What sites tell, as notifications of the system.
enum SiteNotification {
    private struct Shown { weak var page: WebPage?; var number: UInt64; var pressed: () -> Void }
    private static let notices = ("org.freedesktop.Notifications", "/org/freedesktop/Notifications")
    private static var shown: [Int: Shown] = [:]
    private static var subscriptions: [Bus.Subscription] = []
    static func show(_ page: WebPage, _ number: UInt64, _ site: String, _ title: String, _ text: String, _ pressed: @escaping () -> Void) {
        let (name, path) = notices
        if subscriptions.isEmpty {
            subscriptions = [
                Bus.session.subscribe(name, path, name, "ActionInvoked") { m in
                    guard let id = m.arguments.first?.int, let one = shown[id] else { return }
                    one.pressed()
                    one.page?.notificationPressed(one.number)
                },
                Bus.session.subscribe(name, path, name, "NotificationClosed") { m in
                    guard let id = m.arguments.first?.int, let one = shown.removeValue(forKey: id) else { return }
                    one.page?.notificationClosed(one.number)
                },
            ]
        }
        // It is shown as it is and not taken for markup, and always with the site it is from.
        func safe(_ text: String) -> String { text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;") }
        Bus.session.call(name, path, name, "Notify", [.string(tr("Browser")), .uint32(0), .string("org.larkspur.Browser"), .string(safe(title)), .string(safe(site + "\n" + text)), .array("s", [.string("default"), .string(tr("Open"))]),
                                                      .array("{sv}", [.entry(.string("desktop-entry"), .variant(.string("org.larkspur.Browser")))]), .int32(-1)]) { r in
            if case .success(let v) = r, let id = v.first?.int { shown[id] = Shown(page: page, number: number, pressed: pressed) }
        }
    }
    /// The page itself takes one back.
    static func takeBack(_ page: WebPage, _ number: UInt64) {
        guard let id = shown.first(where: { $0.value.page === page && $0.value.number == number })?.key else { return }
        shown[id] = nil
        Bus.session.call(notices.0, notices.1, notices.0, "CloseNotification", [.uint32(UInt32(id))]) { _ in }
    }
}

import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem
import LarkspurWeb

/// The button of one extension in the toolbar, with its badge.
final class ExtensionButton {
    static let badgeRed = Color(0.85, 0.19, 0.15)
    let id: String
    let button: ToolbarButton
    init(_ id: String, _ owner: BrowserWindow) {
        self.id = id
        button = ToolbarButton(.puzzle, "") {}
        button.action = { [unowned owner, id] in owner.useExtension(id) }
        button.otherMenu = { [unowned owner, id] in owner.extensionMenu(id) }
        button.picture = { [unowned owner, id] canvas, bounds, color in
            guard let r = Extensions.shared.running[id] else { return }
            let tab = owner.tabs.indices.contains(owner.current) ? owner.tab.number : nil
            let isOn = !r.disabled.contains(-1) && !(tab.map(r.disabled.contains) ?? false)
            let icon = Rect(bounds.x + bounds.width / 2 - 9, bounds.y + bounds.height / 2 - 9, 18, 18)
            if let image = r.value(r.icons, tab) ?? r.icon { canvas.draw(image, in: icon, opacity: isOn ? 1 : 0.4) } else { canvas.draw(.puzzle, in: bounds, size: 17, color.opacity(isOn ? 1 : 0.4)) }
            guard let text = r.value(r.badge, tab), !text.isEmpty else { return }
            let layout = TextLayout(control: String(text.prefix(4)), font: Font(size: 9, weight: 700), color: r.value(r.badgeTextColor, tab) ?? Color(1, 1, 1))
            let width = max(14, layout.width + 6), badge = Rect(min(bounds.x + bounds.width - width - 1, icon.x + icon.width - width + 6), icon.y + icon.height - 9, width, 12)
            canvas.fill(badge.insetBy(-1, -1), radius: 7, Theme.current.windowBackground)
            canvas.fill(badge, radius: 6, r.value(r.badgeColor, tab) ?? Self.badgeRed)
            canvas.draw(layout, at: Point(badge.x + (badge.width - layout.width) / 2, badge.y))
        }
        update()
    }
    func update() {
        guard let r = Extensions.shared.running[id] else { return }
        button.label = r.titles[-1] ?? r.ext.action?.title ?? r.ext.name
        button.setNeedsDisplay()
    }
}

/// The buttons of the extensions that have one, in the toolbar.
final class ExtensionsBar: View {
    weak var owner: BrowserWindow?
    private(set) var buttons: [ExtensionButton] = []
    var isEmpty: Bool { buttons.isEmpty }
    func refresh() {
        guard let owner else { return }
        let ids = Extensions.shared.installed.filter { Extensions.shared.running[$0.id] != nil && $0.action != nil }.map(\.id)
        if ids != buttons.map(\.id) {
            buttons.forEach { $0.button.removeFromSuperview() }
            buttons = ids.map { ExtensionButton($0, owner) }
            buttons.forEach { addSubview($0.button) }
            setNeedsLayout()
        }
        buttons.forEach { $0.update() }
    }
    func button(of id: String) -> ToolbarButton? { buttons.first { $0.id == id }?.button }
    override func naturalSize(forWidth width: Double?) -> Size { Size(Double(buttons.count) * 32 + Double(max(0, buttons.count - 1)) * 2, 28) }
    override func layout() { for (i, b) in buttons.enumerated() { b.button.frame = Rect(Double(i) * 34, 0, 32, 28) } }
}

/// The popup of an extension's button: a page of the extension, as large as it asks to be.
final class ExtensionPopup {
    let page: WebPage
    unowned let owner: BrowserWindow
    private let holder = Holder(), view = WebPageView()
    private var popover: Popover?
    private weak var running: RunningExtension?

    init(_ r: RunningExtension, address: String, owner: BrowserWindow, below button: View) {
        (running, self.owner) = (r, owner)
        page = Extensions.shared.makePage(r, context: "popup")
        holder.size = Size(25, 25)
        holder.addSubview(view)
        view.page = page
        page.onClose = { [weak self] in Application.shared.loop.post { self?.close() } }
        let popover = Popover(holder, of: button, .below)
        self.popover = popover
        popover.onClose = { [weak self] in self?.ended() }
        r.popups.append(self)
        page.load(address)
        popover.start(in: view)
    }
    func wants(_ size: Size) {
        holder.size = Size(min(max(size.width, 25), 800), min(max(size.height, 25), 600))
        popover?.fit()
    }
    func close() { popover?.close() }
    private func ended() {
        popover = nil
        view.page = nil
        Extensions.shared.pageLeft(page)
        running?.popups.removeAll { $0 === self }
    }
    private final class Holder: View {
        var size = Size(25, 25) { didSet { setNeedsLayout() } }
        override func naturalSize(forWidth width: Double?) -> Size { size }
        override func layout() { subviews.first?.frame = bounds }
    }
}

/// A picture, as large as it is given.
final class PictureView: View {
    let image: Image?
    init(_ image: Image?, size: Double) { self.image = image; self.side = size; super.init() }
    private let side: Double
    override func naturalSize(forWidth width: Double?) -> Size { Size(side, side) }
    override func draw(_ canvas: Canvas) {
        if let image { canvas.draw(image, in: bounds, radius: 4) } else { canvas.draw(.puzzle, in: bounds, size: side * 0.8, theme.secondaryText) }
    }
}

/// Asking before an extension is added, and adding it.
enum ExtensionInstaller {
    static let endings = ["crx", "xpi", "zip"]
    static func choose(on window: Window?) {
        FileDialog.open(tr("Add Extension"), [FileDialog.Kind(tr("Extensions"), endings), FileDialog.Kind(tr("Folders of extensions"), [])], several: false, on: window) { answer in
            if let path = answer?.files.first { install(path, on: window) }
        }
    }
    static func chooseFolder(on window: Window?) {
        FileDialog.openFolder(tr("Add Unpacked Extension"), on: window) { install($0, on: window) }
    }
    static func install(_ path: String, on window: Window?) {
        let into = BrowserFiles.cache + "/extension-unpacking"
        var isFolder: ObjCBool = false
        FileManager.default.fileExists(atPath: path, isDirectory: &isFolder)
        Application.shared.loop.inBackground({ () -> Result<(Extension, String, String), Error> in
            do {
                let (staging, root) = try ExtensionPackage.unpack(path, into: into)
                do { return .success((try Extension(folder: root), staging, root)) } catch { try? FileManager.default.removeItem(atPath: staging); throw error }
            } catch { return .failure(error) }
        }) { result in
            switch result {
            case .failure(let error): Alert("The extension can’t be added.", message: reason(error), style: .warning).button(tr("OK")).show(on: window)
            case .success(let (ext, staging, root)): ask(ext, staging: staging, root: root, isUnpacked: isFolder.boolValue, on: window)
            }
        }
    }
    static func reason(_ error: Error) -> String {
        switch error {
        case Extension.Problem.noManifest: return tr("It has no manifest.json.")
        case Extension.Problem.unreadable(let why), Extension.Problem.unsupported(let why), ExtensionPackage.Problem.unreadable(let why): return why
        default: return error.localizedDescription
        }
    }
    private static func ask(_ ext: Extension, staging: String, root: String, isUnpacked: Bool, on window: Window?) {
        let old = Extensions.shared.find(ext.id)
        var lines = ext.abilities.map { "• " + $0 }
        if lines.isEmpty { lines = [tr("It asks for nothing that needs your permission.")] }
        if !ext.missing.isEmpty { lines.append("\n" + tr("Some of what it uses is not available here, so parts of it may not work: \(ext.missing.joined(separator: ", ")).")) }
        let title = old == nil ? tr("Add “\(ext.name)”?") : tr("Replace “\(old!.name)” \(old!.versionName) with \(ext.versionName)?")
        Alert(title, message: (old == nil ? tr("It can:") : tr("The new version can:")) + "\n" + lines.joined(separator: "\n"))
            .button(old == nil ? tr("Add Extension") : tr("Replace")) {
                do { try Extensions.shared.install(ext, from: staging, root: root, isUnpacked: isUnpacked) } catch {
                    try? FileManager.default.removeItem(atPath: staging)
                    Alert(tr("The extension can’t be added."), message: reason(error), style: .warning).button(tr("OK")).show(on: window)
                }
            }
            .button(tr("Cancel"), role: .cancel) { try? FileManager.default.removeItem(atPath: staging) }
            .show(on: window)
    }
    static func askToRemove(_ id: String, on window: Window?) {
        guard let ext = Extensions.shared.find(id) else { return }
        Alert(tr("Do you want to remove “\(ext.name)”?"), message: tr("What it keeps on this computer is removed with it."))
            .button(tr("Remove"), role: .destructive) { Extensions.shared.uninstall(id) }
            .button(tr("Cancel"), role: .cancel)
            .show(on: window)
    }
}

extension SettingsWindow {
    static func extensionsPane(_ window: Window, refill: @escaping () -> Void) -> [View] {
        let x = Extensions.shared
        let add = Button(tr("Add Extension…")) { ExtensionInstaller.choose(on: window) }
        let unpacked = Button(tr("Add Unpacked…")) { ExtensionInstaller.chooseFolder(on: window) }
        var views: [View] = [Stack(.horizontal, spacing: 8, alignment: .center, [Label(tr("Extensions made for Chrome or Firefox can be added from their files: .crx, .xpi or .zip, or a folder."), isSecondary: true, maxLines: 0), Spacer(), unpacked, add])]
        guard !x.installed.isEmpty else { return views + [Label(tr("Extensions you add will be here."), isSecondary: true)] }
        views.append(Card(x.installed.map { ext in
            let state = x.state(ext.id)
            let on = Switch(isOn: state.isEnabled) { x.setEnabled(ext.id, $0) }
            on.accessibilityLabel = tr("Use \(ext.name)")
            var controls: [View] = []
            if ext.options != nil { controls.append(Button(tr("Options")) { x.openOptions(ext.id) }) }
            controls.append(Button(tr("Remove…")) { ExtensionInstaller.askToRemove(ext.id, on: window) })
            controls.append(on)
            var note = ext.summary
            let abilities = ext.abilities
            if !abilities.isEmpty { note += (note.isEmpty ? "" : "\n") + abilities.joined(separator: ". ") + "." }
            if !ext.missing.isEmpty { note += "\n" + tr("Not available here: \(ext.missing.joined(separator: ", ")).") }
            let icon = PictureView(ext.iconFile(64).flatMap { Image(path: $0, fitting: 64, 64) }, size: 28)
            return Row(state.isUnpacked ? tr("\(ext.name)  \(ext.versionName) (unpacked)") : "\(ext.name)  \(ext.versionName)", note: note, icon: icon, controls)
        }))
        return views
    }
}

extension BrowserWindow {
    /// Its button was pressed: its popup, or it is told, and it may now read and change this tab.
    func useExtension(_ id: String) {
        guard let r = Extensions.shared.running[id], !tabs.isEmpty else { return }
        let tab = self.tab
        guard !r.disabled.contains(-1), !r.disabled.contains(tab.number) else { return }
        if r.ext.permissions.contains("activeTab") { r.activeTabs.insert(tab.number) }
        if !openPopup(of: id) {
            Extensions.shared.dispatch(r, toPages: Extensions.event("action.onClicked", [JSONText.of(Extensions.shared.tabInfo(tab, for: r)), JSONText.of(["button": 0, "modifiers": [] as [String]])]))
        }
    }
    @discardableResult func openPopup(of id: String) -> Bool {
        guard let r = Extensions.shared.running[id], !tabs.isEmpty else { return false }
        let page = r.value(r.popupPages, tab.number) ?? r.ext.action?.popup.map { r.ext.url + $0.trimmingCharacters(in: CharacterSet(charactersIn: "/")) }
        guard let page, !page.isEmpty, let button = extensionsBar.button(of: id) else { return false }
        if let open = r.popups.first(where: { $0.owner === self }) { open.close(); return true }
        _ = ExtensionPopup(r, address: page, owner: self, below: button)
        return true
    }
    func extensionMenu(_ id: String) -> Menu? {
        guard let r = Extensions.shared.running[id] else { return nil }
        var items: [MenuItem] = [MenuItem(r.ext.name, isEnabled: false) {}]
        let own = Extensions.shared.menuItems(r, contexts: ["action", "browser_action", "page_action", "all"], info: [:], tab: tabs.isEmpty ? nil : tab)
        if !own.isEmpty { items += [.separator] + own }
        items.append(.separator)
        if r.ext.options != nil { items.append(MenuItem(tr("Options")) { Extensions.shared.openOptions(id) }) }
        items.append(MenuItem(tr("Manage Extensions…")) { SettingsWindow.show(5) })
        items.append(MenuItem(tr("Remove “\(r.ext.name)”…")) { [weak self] in ExtensionInstaller.askToRemove(id, on: self?.window) })
        return Menu(items)
    }
    func extensionsChanged() {
        extensionsBar.refresh()
        toolbarExtensionsChanged()
    }
}

extension Extensions {
    /// The items of an extension's menus that are for these contexts, as Chrome shows them.
    func menuItems(_ r: RunningExtension, contexts: Set<String>, info: [String: Any], tab: Tab?, parent: String? = nil) -> [MenuItem] {
        let address = tab?.page.address ?? ""
        return r.menus.filter { m in
            (m["parentId"].map { "\($0)" }) == parent && m["visible"] as? Bool != false
                && !Set(m["contexts"] as? [String] ?? ["page"]).isDisjoint(with: contexts)
                && (m["documentUrlPatterns"] as? [String]).map { $0.contains { MatchPattern($0)?.matches(address) == true } } != false
                && (m["targetUrlPatterns"] as? [String]).map { p in [info["linkUrl"], info["srcUrl"]].compactMap { $0 as? String }.contains { u in p.contains { MatchPattern($0)?.matches(u) == true } } } != false
        }.map { m -> MenuItem in
            let id = "\(m["id"] ?? "")"
            if m["type"] as? String == "separator" { return .separator }
            var title = m["title"] as? String ?? r.ext.name
            if let selection = info["selectionText"] as? String { title = title.replacingOccurrences(of: "%s", with: selection.count > 40 ? selection.prefix(40) + "…" : selection) }
            let children = menuItems(r, contexts: contexts, info: info, tab: tab, parent: id)
            if !children.isEmpty { return MenuItem(title, submenu: Menu(children)) }
            let checked = m["checked"] as? Bool ?? false, type = m["type"] as? String ?? "normal"
            return MenuItem(title, isEnabled: m["enabled"] as? Bool != false, state: (type == "checkbox" || type == "radio") && checked ? .on : .off) { [weak self, weak r, weak tab] in
                guard let self, let r, let i = r.menus.firstIndex(where: { "\($0["id"] ?? "")" == id }) else { return }
                var click = info
                click["menuItemId"] = m["id"] ?? id
                if let p = m["parentId"] { click["parentMenuItemId"] = p }
                if type == "checkbox" { r.menus[i]["checked"] = !checked; click["wasChecked"] = checked; click["checked"] = !checked }
                if type == "radio" {
                    for j in r.menus.indices where r.menus[j]["type"] as? String == "radio" && "\(r.menus[j]["parentId"] ?? "")" == "\(m["parentId"] ?? "")" { r.menus[j]["checked"] = false }
                    r.menus[i]["checked"] = true
                    click["wasChecked"] = checked
                    click["checked"] = true
                }
                if let tab, r.ext.permissions.contains("activeTab") { r.activeTabs.insert(tab.number) }
                self.dispatch(r, toPages: Self.event("menus.onClicked", [JSONText.of(click), tab.map { JSONText.of(self.tabInfo($0, for: r)) } ?? "null"]))
            }
        }
    }
    /// For the menu of a page: each extension's items, in a submenu of its name when there are several.
    func pageMenuItems(_ spot: WebPage.Spot, selection: String?, tab: Tab) -> [MenuItem] {
        var contexts: Set<String> = ["all"], info: [String: Any] = ["pageUrl": tab.page.address, "frameId": 0, "editable": spot.isEditable]
        if let link = spot.link { contexts.insert("link"); info["linkUrl"] = link; if let t = spot.linkText { info["linkText"] = t } }
        if let image = spot.image { contexts.insert("image"); info["srcUrl"] = image; info["mediaType"] = "image" }
        if let media = spot.media { contexts.insert("video"); contexts.insert("audio"); info["srcUrl"] = media; info["mediaType"] = "video" }
        if let selection, !selection.isEmpty { contexts.insert("selection"); info["selectionText"] = selection }
        if spot.isEditable { contexts.insert("editable") }
        if contexts == ["all"] || (contexts.count == 2 && contexts.contains("editable")) { contexts.insert("page") }
        var all: [MenuItem] = []
        for ext in installed { guard let r = running[ext.id] else { continue }
            let items = menuItems(r, contexts: contexts, info: info, tab: tab)
            if items.count == 1 { all += items } else if items.count > 1 { all.append(MenuItem(ext.name, submenu: Menu(items))) }
        }
        return all
    }
    var hasMenus: Bool { running.values.contains { !$0.menus.isEmpty } }
}

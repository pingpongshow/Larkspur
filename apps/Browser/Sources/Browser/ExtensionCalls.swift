import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem
import LarkspurWeb

/// What extensions ask the browser for, through `chrome` and `browser`.
extension Extensions {
    private static let noReceiver = "Could not establish connection. Receiving end does not exist."
    /// What content scripts may use, as in Chrome.
    private static let forContent = ["runtime.sendMessage", "runtime.connect", "port.post", "port.close", "storage.", "i18n."]

    func handle(_ api: String, _ args: [Any], from s: Sender, _ answer: @escaping (String?, String?) -> Void) {
        let r = s.running, ext = r.ext
        func arg(_ i: Int) -> Any? { i < args.count && !(args[i] is NSNull) ? args[i] : nil }
        func dict(_ i: Int) -> [String: Any] { arg(i) as? [String: Any] ?? [:] }
        func ok(_ value: Any? = nil) { answer(JSONText.of(value), nil) }
        func raw(_ json: String) { answer(json, nil) }
        func fail(_ why: String) { answer(nil, why) }
        func needs(_ permissions: String...) -> Bool {
            guard permissions.contains(where: ext.permissions.contains) else { fail("The extension has not asked for the “\(permissions[0])” permission."); return false }
            return true
        }
        func tabArg(_ i: Int) -> Tab? {
            if let n = arg(i) as? Int { return tab(n) }
            return s.tab ?? window(of: s)?.tab
        }
        guard !s.isContent || Self.forContent.contains(where: { api.hasPrefix($0) }) else { return fail("“\(api)” is not available in content scripts.") }

        switch api {
        // MARK: runtime
        case "runtime.sendMessage":
            let value = "{\"kind\":\"message\",\"message\":\(JSONText.of(arg(0))),\"sender\":\(JSONText.of(senderInfo(s)))}"
            ask(pages(of: r).filter { s.isContent || $0 !== s.page }.map { ($0, nil) }, value, answer)
        case "tabs.sendMessage":
            guard let t = arg(0) as? Int, let tab = tab(t) else { return fail(Self.noReceiver) }
            let value = "{\"kind\":\"message\",\"message\":\(JSONText.of(arg(1))),\"sender\":\(JSONText.of(senderInfo(s)))}"
            ask([(tab.page, r.world)], value, answer)
        case "runtime.connect", "tabs.connect":
            guard let id = arg(0) as? String else { return fail("Not understood") }
            let targets: [(WebPage, String?)]
            if api == "tabs.connect" {
                guard let t = arg(2) as? Int, let tab = tab(t) else { return ok(0) }
                targets = [(tab.page, r.world)]
            } else { targets = pages(of: r).filter { s.isContent || $0 !== s.page }.map { ($0, nil) } }
            connect(r, s, id, arg(1) as? String ?? "", targets, answer)
        case "port.post":
            guard let id = arg(0) as? String, let port = ports[id], port.ext === r else { return fail("Attempting to use a disconnected port object") }
            let value = "{\"kind\":\"port.message\",\"portId\":\(JSONText.of(id)),\"message\":\(JSONText.of(arg(1)))}"
            if port.openerPage === s.page, port.openerWorld == s.world {
                if port.isOpening { port.waiting.append(value) } else { for rec in port.receivers { dispatch(value, to: rec.page, world: rec.world) } }
            } else if let opener = port.openerPage { dispatch(value, to: opener, world: port.openerWorld) }
            ok()
        case "port.close":
            guard let id = arg(0) as? String, let port = ports[id], port.ext === r else { return ok() }
            let value = "{\"kind\":\"port.close\",\"portId\":\(JSONText.of(id))}"
            if port.openerPage === s.page, port.openerWorld == s.world {
                for rec in port.receivers { dispatch(value, to: rec.page, world: rec.world) }
                ports[id] = nil
            } else {
                port.receivers.removeAll { $0.page === s.page && $0.world == s.world }
                if port.receivers.isEmpty {
                    if let opener = port.openerPage { dispatch(value, to: opener, world: port.openerWorld) }
                    ports[id] = nil
                }
            }
            ok()
        case "runtime.platform":
            #if arch(x86_64)
            let arch = "x86-64"
            #else
            let arch = "arm64"
            #endif
            ok(["os": "linux", "arch": arch, "nacl_arch": arch])
        case "runtime.browser": ok(["name": "Larkspur Browser", "vendor": "Larkspur", "version": Application.shared.version, "buildID": ""])
        case "runtime.options":
            guard openOptions(ext.id) else { return fail("The extension has no options page.") }
            ok()
        case "runtime.reload":
            ok()
            Application.shared.loop.post { [weak self] in
                guard let self, let ext = self.find(ext.id) else { return }
                self.stop(ext.id)
                self.setEnabled(ext.id, false)
                self.setEnabled(ext.id, true)
            }
        case "runtime.contexts": ok([] as [Any])
        case "i18n.languages": ok(Array(NSOrderedSet(array: [Extension.language, Extension.language.split(separator: "-").first.map(String.init) ?? "en"])) )

        // MARK: storage
        case "storage.get", "storage.set", "storage.remove", "storage.clear", "storage.bytes", "storage.keys":
            guard needs("storage", "unlimitedStorage") else { return }
            let name = arg(0) as? String ?? ""
            if name == "managed" { return api == "storage.get" ? ok([String: String]()) : api == "storage.bytes" ? ok(0) : api == "storage.keys" ? ok([] as [String]) : fail("Managed storage can’t be changed.") }
            guard let area = r.storage(name) else { return fail("There is no storage area “\(name)”.") }
            if name == "session", s.isContent { return fail("Access to storage.session is not allowed from content scripts.") }
            switch api {
            case "storage.get":
                if let keys = arg(1) as? [String] { ok(area.values.filter { keys.contains($0.key) }) } else { ok(area.values) }
            case "storage.bytes": ok((arg(1) as? [String]).map(area.bytes(of:)) ?? area.bytes)
            case "storage.keys": ok(area.values.keys.sorted())
            default:
                let changes: String?
                switch api {
                case "storage.set": changes = area.change(set: (arg(1) as? [[Any]] ?? []).compactMap { p in p.count == 2 ? (p[0] as? String).flatMap { k in (p[1] as? String).map { (k, $0) } } : nil })
                case "storage.remove": changes = area.change(remove: arg(1) as? [String] ?? [])
                default: changes = area.change(clear: true)
                }
                guard let changes else { return fail(name == "sync" ? "QUOTA_BYTES_PER_ITEM quota exceeded" : "QUOTA_BYTES quota exceeded") }
                ok()
                if changes != "{}" { dispatch(r, toAll: Self.event("storage.onChanged", [changes, JSONText.of(name)])) }
            }

        // MARK: tabs and windows
        case "tabs.query": ok(query(dict(0), from: s).map { tabInfo($0, for: r) })
        case "tabs.get":
            guard let n = arg(0) as? Int, let t = tab(n) else { return fail("No tab with id: \(arg(0).map { "\($0)" } ?? "none").") }
            ok(tabInfo(t, for: r))
        case "tabs.current": if s.world == nil, let t = s.tab { ok(tabInfo(t, for: r)) } else { ok() }
        case "tabs.create":
            let p = dict(0), w = (p["windowId"] as? Int).flatMap(window(number:)) ?? window(of: s) ?? BrowserWindow.inFront
            let address = (p["url"] as? String).map { resolve($0, ext) }
            if let address, !mayOpen(address) { return fail("This address can’t be opened.") }
            let new = openTab(address, in: w, active: p["active"] as? Bool ?? true, after: (p["openerTabId"] as? Int).flatMap(tab) ?? (p["index"] == nil ? nil : w.tabs.last))
            ok(tabInfo(new, for: r))
        case "tabs.update":
            guard let t = tabArg(0) else { return fail("No tab.") }
            let p = dict(1)
            if let url = p["url"] as? String {
                let address = resolve(url, ext)
                guard mayOpen(address) else { return fail("This address can’t be opened.") }
                if address.hasPrefix(Extension.scheme + "://") { allowedVisits[ObjectIdentifier(t.page)] = address }
                t.load(address)
            }
            if p["active"] as? Bool == true || p["highlighted"] as? Bool == true, let i = t.owner.tabs.firstIndex(where: { $0 === t }) { t.owner.select(i) }
            ok(tabInfo(t, for: r))
        case "tabs.remove":
            let numbers = (arg(0) as? [Int]) ?? (arg(0) as? Int).map { [$0] } ?? []
            for n in numbers { if let t = tab(n) { t.owner.close(t) } }
            ok()
        case "tabs.reload":
            guard let t = tabArg(0) else { return fail("No tab.") }
            t.reload(all: (arg(1) as? [String: Any])?["bypassCache"] as? Bool ?? false)
            ok()
        case "tabs.duplicate":
            guard let n = arg(0) as? Int, let t = tab(n) else { return fail("No tab.") }
            ok(tabInfo(openTab(t.address, in: t.owner, active: true, after: t), for: r))
        case "tabs.highlight":
            let p = dict(0), w = (p["windowId"] as? Int).flatMap(window(number:)) ?? window(of: s)
            guard let w, let i = (p["tabs"] as? [Int])?.first ?? p["tabs"] as? Int, w.tabs.indices.contains(i) else { return fail("No tab at this index.") }
            w.select(i)
            ok(windowInfo(w, for: r, populate: false))
        case "tabs.move":
            let numbers = (arg(0) as? [Int]) ?? (arg(0) as? Int).map { [$0] } ?? []
            var index = dict(1)["index"] as? Int ?? -1
            var moved: [[String: Any]] = []
            for n in numbers { if let t = tab(n) { t.owner.move(t, to: index); moved.append(tabInfo(t, for: r)); if index >= 0 { index += 1 } } }
            arg(0) is [Int] ? ok(moved) : ok(moved.first)
        case "tabs.back", "tabs.forward":
            guard let t = tabArg(0) else { return fail("No tab.") }
            t.move(api == "tabs.back" ? -1 : 1)
            ok()
        case "tabs.zoom": ok(tabArg(0)?.page.zoom ?? 1)
        case "tabs.setZoom":
            guard let t = tabArg(0), let f = arg(1) as? Double else { return fail("No tab.") }
            t.page.zoom = f <= 0 ? 1 : min(max(f, 0.3), 5)
            ok()
        case "tabs.capture":
            guard let w = window(of: s), ext.reaches(w.tab.page.address) || r.activeTabs.contains(w.tab.number) else { return fail("Either the '<all_urls>' or 'activeTab' permission is required.") }
            w.tab.page.snapshot { image in
                let path = NSTemporaryDirectory() + "/larkspur-capture-\(UUID().uuidString).png"
                defer { try? FileManager.default.removeItem(atPath: path) }
                guard let image, image.save(to: path), let data = FileManager.default.contents(atPath: path) else { return fail("The page can’t be captured.") }
                ok("data:image/png;base64," + data.base64EncodedString())
            }
        case "windows.get":
            guard let n = arg(0) as? Int, let w = window(number: n == -2 ? (window(of: s)?.number ?? 0) : n) else { return fail("No window with id: \(arg(0).map { "\($0)" } ?? "none").") }
            ok(windowInfo(w, for: r, populate: dict(1)["populate"] as? Bool ?? false))
        case "windows.getAll": ok(BrowserWindow.all.filter { !$0.session.isPrivate }.map { windowInfo($0, for: r, populate: dict(0)["populate"] as? Bool ?? false) })
        case "windows.current":
            guard let w = window(of: s) else { return fail("No window.") }
            ok(windowInfo(w, for: r, populate: dict(0)["populate"] as? Bool ?? false))
        case "windows.create":
            let p = dict(0)
            if p["incognito"] as? Bool == true { return fail("Extensions are not used in private windows.") }
            let urls = ((p["url"] as? [String]) ?? (p["url"] as? String).map { [$0] } ?? []).map { resolve($0, ext) }.filter(mayOpen)
            let w = BrowserWindow.open()
            for (i, url) in urls.enumerated() {
                if i == 0 { allowedVisits[ObjectIdentifier(w.tab.page)] = url; w.tab.load(url) } else { _ = openTab(url, in: w, active: false, after: w.tabs.last) }
            }
            ok(windowInfo(w, for: r, populate: true))
        case "windows.update":
            guard let n = arg(0) as? Int, let w = window(number: n) else { return fail("No window.") }
            if dict(1)["focused"] as? Bool == true { w.window.activate() }
            ok(windowInfo(w, for: r, populate: false))
        case "windows.remove":
            guard let n = arg(0) as? Int, let w = window(number: n) else { return fail("No window.") }
            w.window.close()
            ok()

        // MARK: scripting
        case "scripting.executeScript", "scripting.insertCSS", "scripting.removeCSS":
            if ext.version == 3, !needs("scripting") { return }
            let d = dict(0), target = d["target"] as? [String: Any] ?? [:]
            guard let t = (target["tabId"] as? Int).flatMap(tab) ?? (target["tabId"] == nil ? window(of: s)?.tab : nil) else { return fail("No tab with this id.") }
            guard mayScript(r, t) else { return fail("Cannot access contents of the page. Extension manifest must request permission to access the respective host.") }
            var files: [String] = []
            for path in d["files"] as? [String] ?? [] {
                guard let file = ext.file(path), let text = try? String(contentsOfFile: file, encoding: .utf8) else { return fail("Could not load file: '\(path)'.") }
                files.append(text)
            }
            if api == "scripting.executeScript" {
                let world = (d["world"] as? String)?.uppercased() == "MAIN" ? nil : r.world
                run(r, in: t.page, world: world, function: d["func"] as? String, arguments: d["args"] as? [Any] ?? [], code: files + [d["code"] as? String].compactMap { $0 }) { json, error in
                    if let error { return fail(error) }
                    raw("[{\"frameId\":0,\"documentId\":\"\",\"result\":\(json ?? "null")}]")
                }
            } else {
                let css = (files + [d["css"] as? String].compactMap { $0 }).joined(separator: "\n"), all = target["allFrames"] as? Bool ?? false
                var list = r.inserted[t.number] ?? []
                if api == "scripting.insertCSS" { list.append((css, all)) } else if let i = list.firstIndex(where: { $0.css == css }) { list.remove(at: i) }
                r.inserted[t.number] = list
                t.page.remove(group: "css-" + ext.id)
                for one in list { t.page.add(style: one.css, group: "css-" + ext.id, world: nil, allow: nil, allFrames: one.allFrames) }
                ok()
            }
        case "scripting.register", "scripting.unregister", "scripting.registered", "scripting.updateRegistered":
            guard needs("scripting") else { return }
            var all = JSONText.parse(state(ext.id).registered) as? [[String: Any]] ?? []
            switch api {
            case "scripting.registered":
                let ids = dict(0)["ids"] as? [String]
                return ok(all.filter { ids == nil || ids!.contains($0["id"] as? String ?? "") })
            case "scripting.register":
                for one in arg(0) as? [[String: Any]] ?? [] {
                    guard let id = one["id"] as? String, !id.isEmpty, !id.hasPrefix("_") else { return fail("A script needs an id.") }
                    guard !all.contains(where: { $0["id"] as? String == id }) else { return fail("Duplicate script ID '\(id)'.") }
                    guard (one["matches"] as? [String] ?? []).allSatisfy({ MatchPattern($0) != nil }) else { return fail("Script with ID '\(id)' has an invalid match pattern.") }
                    all.append(one)
                }
            case "scripting.updateRegistered":
                for one in arg(0) as? [[String: Any]] ?? [] {
                    guard let id = one["id"] as? String, let i = all.firstIndex(where: { $0["id"] as? String == id }) else { return fail("Script with ID '\(one["id"] ?? "")' does not exist.") }
                    all[i].merge(one) { $1 }
                }
            default:
                let ids = dict(0)["ids"] as? [String]
                all.removeAll { ids == nil || ids!.contains($0["id"] as? String ?? "") }
            }
            changeState(ext.id) { $0.registered = JSONText.of(all) }
            reattachContent(r)
            ok()

        // MARK: its button
        case "action.setBadgeText", "action.setBadgeColor", "action.setBadgeTextColor", "action.setTitle", "action.setPopup", "action.setIcon":
            let d = dict(0), key = d["tabId"] as? Int ?? -1
            switch api {
            case "action.setBadgeText": r.badge[key] = d["text"] as? String
            case "action.setTitle": r.titles[key] = d["title"] as? String
            case "action.setPopup": r.popupPages[key] = (d["popup"] as? String).map { $0.isEmpty ? "" : resolve($0, ext) }
            case "action.setIcon":
                if let image = icon(d, ext) { r.icons[key] = image } else if d["path"] == nil && d["imageData"] == nil { r.icons[key] = nil } else { return fail("The icon can’t be read.") }
            default:
                let color = Self.color(d["color"])
                if d["color"] != nil, color == nil { return fail("The color is not known.") }
                if api == "action.setBadgeColor" { r.badgeColor[key] = color } else { r.badgeTextColor[key] = color }
            }
            ok()
            changed()
        case "action.getBadgeText": ok(r.value(r.badge, dict(0)["tabId"] as? Int) ?? "")
        case "action.getBadgeColor", "action.getBadgeTextColor":
            let c = r.value(api == "action.getBadgeColor" ? r.badgeColor : r.badgeTextColor, dict(0)["tabId"] as? Int) ?? (api == "action.getBadgeColor" ? ExtensionButton.badgeRed : Color(1, 1, 1))
            ok([c.r, c.g, c.b, c.a].map { Int(($0 * 255).rounded()) })
        case "action.getTitle": ok(r.value(r.titles, dict(0)["tabId"] as? Int) ?? ext.action?.title ?? ext.name)
        case "action.getPopup": ok(r.value(r.popupPages, dict(0)["tabId"] as? Int) ?? ext.action?.popup.map { ext.url + $0 } ?? "")
        case "action.enable":
            let key = arg(0) as? Int ?? -1
            if arg(1) as? Bool == true { r.disabled.remove(key) } else { r.disabled.insert(key) }
            ok()
            changed()
        case "action.isEnabled": ok(!r.disabled.contains(-1) && !(arg(0) as? Int).map(r.disabled.contains)!)
        case "action.openPopup":
            guard let w = window(of: s) else { return fail("No window.") }
            guard w.openPopup(of: ext.id) else { return fail("The extension has no popup.") }
            ok()
        case "popup.size":
            if let popup = r.popups.first(where: { $0.page === s.page }), let w = arg(0) as? Double ?? (arg(0) as? Int).map(Double.init), let h = arg(1) as? Double ?? (arg(1) as? Int).map(Double.init) { popup.wants(Size(w, h)) }
            ok()

        // MARK: alarms
        case "alarms.create":
            guard needs("alarms") else { return }
            let name = arg(0) as? String ?? "", info = dict(1), now = Date().timeIntervalSince1970
            // Not more often than each half minute, as in Chrome, except while an extension is being made.
            let least = state(ext.id).isUnpacked ? 1.0 : 30.0
            let period = (info["periodInMinutes"] as? Double).map { max($0 * 60, least) }
            var delay = (info["when"] as? Double).map { $0 / 1000 - now } ?? (info["delayInMinutes"] as? Double).map { $0 * 60 } ?? period ?? 0
            delay = max(delay, (info["when"] != nil) ? 0 : least)
            r.alarms[name]?.timer.cancel()
            var alarm: [String: Any] = ["name": name, "scheduledTime": (now + delay) * 1000]
            if let period { alarm["periodInMinutes"] = period / 60 }
            let timer = Application.shared.loop.schedule(after: delay, every: period) { [weak self, weak r] in
                guard let self, let r, var a = r.alarms[name]?.info else { return }
                self.dispatch(r, toPages: Self.event("alarms.onAlarm", [JSONText.of(a)]))
                if let period { a["scheduledTime"] = (Date().timeIntervalSince1970 + period) * 1000; r.alarms[name]?.info = a } else { r.alarms[name] = nil }
            }
            r.alarms[name] = (alarm, timer)
            ok()
        case "alarms.get": ok(r.alarms[arg(0) as? String ?? ""]?.info)
        case "alarms.getAll": ok(r.alarms.values.map(\.info))
        case "alarms.clear":
            let name = arg(0) as? String ?? "", found = r.alarms.removeValue(forKey: name)
            found?.timer.cancel()
            ok(found != nil)
        case "alarms.clearAll":
            for a in r.alarms.values { a.timer.cancel() }
            ok(!r.alarms.isEmpty)
            r.alarms = [:]

        // MARK: notifications
        case "notifications.create", "notifications.update":
            guard needs("notifications") else { return }
            var id = arg(0) as? String ?? ""
            if id.isEmpty { id = UUID().uuidString }
            if api == "notifications.update", r.notices[id] == nil { return ok(false) }
            let o = dict(1)
            guard api == "notifications.update" || (o["title"] is String && o["message"] is String) else { return fail("Some of the required properties are missing: type, iconUrl, title and message.") }
            ExtensionNotices.show(r, id, o) { [weak r] number in r?.notices[id] = number }
            ok(api == "notifications.create" ? id as Any : true)
        case "notifications.clear":
            guard needs("notifications") else { return }
            guard let n = r.notices.removeValue(forKey: arg(0) as? String ?? "") else { return ok(false) }
            ExtensionNotices.close(n)
            ok(true)
        case "notifications.getAll": ok(Dictionary(uniqueKeysWithValues: r.notices.keys.map { ($0, true) }))

        // MARK: menus
        case "menus.create", "menus.update", "menus.remove", "menus.removeAll":
            guard needs("contextMenus", "menus") else { return }
            switch api {
            case "menus.create":
                let p = dict(0)
                let id = p["id"].map { "\($0)" } ?? ""
                guard !r.menus.contains(where: { "\($0["id"] ?? "")" == id }) else { return fail("Cannot create item with duplicate id \(id)") }
                r.menus.append(p)
            case "menus.update":
                let id = arg(0).map { "\($0)" } ?? ""
                guard let i = r.menus.firstIndex(where: { "\($0["id"] ?? "")" == id }) else { return fail("Cannot find menu item with id \(id)") }
                r.menus[i].merge(dict(1)) { $1 }
            case "menus.remove":
                let id = arg(0).map { "\($0)" } ?? ""
                var gone: Set<String> = [id]
                // With what is in it.
                while true {
                    let more = r.menus.filter { $0["parentId"].map { gone.contains("\($0)") } == true }.map { "\($0["id"] ?? "")" }
                    if Set(more).isSubset(of: gone) { break }
                    gone.formUnion(more)
                }
                r.menus.removeAll { gone.contains("\($0["id"] ?? "")") }
            default: r.menus = []
            }
            ok()

        // MARK: permissions
        case "permissions.contains", "permissions.request":
            let d = dict(0)
            let all = (d["permissions"] as? [String] ?? []).allSatisfy(ext.permissions.contains)
                && (d["origins"] as? [String] ?? []).allSatisfy { o in ext.hosts.contains(o) || MatchPattern(o).map { p in ext.reaches(p.sample) } == true }
            ok(all)
        case "permissions.getAll": ok(["permissions": ext.permissions.sorted(), "origins": ext.hosts])
        case "permissions.remove": ok(false)

        // MARK: rules
        case "rules.updateDynamic", "rules.updateSession":
            guard ext.mayBlock else { return fail("The extension has not asked for the “declarativeNetRequest” permission.") }
            let d = dict(0), isSession = api == "rules.updateSession"
            var list = isSession ? r.sessionRules : (JSONText.parse(state(ext.id).dynamicRules) as? [[String: Any]] ?? [])
            let removing = Set(d["removeRuleIds"] as? [Int] ?? [])
            list.removeAll { removing.contains($0["id"] as? Int ?? -1) }
            for rule in d["addRules"] as? [[String: Any]] ?? [] {
                guard let id = rule["id"] as? Int, id >= 1, rule["action"] is [String: Any] else { return fail("Rule with id \(rule["id"] ?? "none") is invalid.") }
                guard !list.contains(where: { $0["id"] as? Int == id }) else { return fail("Rule with id \(id) does not have a unique ID.") }
                list.append(rule)
            }
            if isSession { r.sessionRules = list } else { changeState(ext.id) { $0.dynamicRules = JSONText.of(list) } }
            compileRules(r)
            ok()
        case "rules.dynamic", "rules.session":
            let list = api == "rules.session" ? r.sessionRules : (JSONText.parse(state(ext.id).dynamicRules) as? [[String: Any]] ?? [])
            let ids = dict(0)["ruleIds"] as? [Int]
            ok(list.filter { ids == nil || ids!.contains($0["id"] as? Int ?? -1) })
        case "rules.updateEnabled":
            let d = dict(0), known = Set(ext.rules.map(\.id))
            let on = d["enableRulesetIds"] as? [String] ?? [], off = d["disableRulesetIds"] as? [String] ?? []
            if let bad = (on + off).first(where: { !known.contains($0) }) { return fail("Invalid ruleset id: \(bad).") }
            var now = Set(state(ext.id).rulesets ?? ext.rules.filter(\.isEnabled).map(\.id))
            now.subtract(off)
            now.formUnion(on)
            changeState(ext.id) { $0.rulesets = ext.rules.map(\.id).filter(now.contains) }
            compileRules(r)
            ok()
        case "rules.enabled": ok(state(ext.id).rulesets ?? ext.rules.filter(\.isEnabled).map(\.id))
        case "rules.regexSupported":
            let regex = dict(0)["regex"] as? String ?? ""
            ok(ExtensionRules.isSupported(regex) ? ["isSupported": true] : ["isSupported": false, "reason": "syntaxError"])
        case "rules.actionOptions": ok()

        default: fail("“\(api)” is not available in this browser.")
        }
    }

    // MARK: Helpers

    /// Asks several for an answer, and takes the first.
    private func ask(_ targets: [(WebPage, String?)], _ value: String, _ answer: @escaping (String?, String?) -> Void) {
        guard !targets.isEmpty else { return answer(nil, Self.noReceiver) }
        var left = targets.count, isDone = false, heard = false
        for (page, world) in targets {
            dispatch(value, to: page, world: world) { json in
                guard !isDone else { return }
                left -= 1
                if let o = JSONText.parse(json) as? [String: Any] {
                    heard = true
                    if let error = o["error"] as? String { isDone = true; return answer(nil, error) }
                    if o.keys.contains("value") { isDone = true; return answer(JSONText.of(o), nil) }
                }
                if left == 0 { isDone = true; heard ? answer(nil, nil) : answer(nil, Self.noReceiver) }
            }
        }
    }
    private func connect(_ r: RunningExtension, _ s: Sender, _ id: String, _ name: String, _ targets: [(WebPage, String?)], _ answer: @escaping (String?, String?) -> Void) {
        guard !targets.isEmpty else { return answer("0", nil) }
        let port = Port(r, s.page, s.world)
        ports[id] = port
        let value = "{\"kind\":\"connect\",\"event\":\"runtime.onConnect\",\"portId\":\(JSONText.of(id)),\"name\":\(JSONText.of(name)),\"sender\":\(JSONText.of(senderInfo(s)))}"
        var left = targets.count
        for (page, world) in targets {
            dispatch(value, to: page, world: world) { [weak self] json in
                if json == "true" { port.receivers.append((page, world)) }
                left -= 1
                guard left == 0 else { return }
                port.isOpening = false
                if port.receivers.isEmpty { self?.ports[id] = nil }
                for waiting in port.waiting { for rec in port.receivers { self?.dispatch(waiting, to: rec.page, world: rec.world) } }
                port.waiting = []
                answer(String(port.receivers.count), nil)
            }
        }
    }
    func senderInfo(_ s: Sender) -> [String: Any] {
        var o: [String: Any] = ["id": s.running.ext.id, "url": s.url, "frameId": s.isTop ? 0 : 1, "documentLifecycle": "active"]
        if let origin = URLComponents(string: s.url).flatMap({ c in c.scheme.map { "\($0)://\(c.host ?? "")\(c.port.map { ":\($0)" } ?? "")" } }) { o["origin"] = origin }
        if let tab = s.tab { o["tab"] = tabInfo(tab, for: s.running) }
        return o
    }
    func window(of s: Sender) -> BrowserWindow? {
        s.tab?.owner ?? s.running.popups.first { $0.page === s.page }?.owner ?? BrowserWindow.front.flatMap { $0.session.isPrivate ? nil : $0 } ?? BrowserWindow.all.first { !$0.session.isPrivate }
    }
    func window(number: Int) -> BrowserWindow? { BrowserWindow.all.first { $0.number == number && !$0.session.isPrivate } }
    /// Whether it may know where a tab is.
    func mayKnow(_ r: RunningExtension, _ tab: Tab) -> Bool {
        r.ext.permissions.contains("tabs") || r.ext.reaches(tab.address) || r.activeTabs.contains(tab.number) || tab.address.hasPrefix(r.ext.url)
    }
    /// Whether it may run scripts in a tab: in sites it may reach, or where it was used.
    func mayScript(_ r: RunningExtension, _ tab: Tab) -> Bool {
        let address = tab.page.address
        guard let scheme = URLComponents(string: address)?.scheme?.lowercased(), ["http", "https", "file"].contains(scheme) || address.hasPrefix(r.ext.url) else { return false }
        return r.ext.reaches(address) || r.activeTabs.contains(tab.number) || address.hasPrefix(r.ext.url)
    }
    func tabInfo(_ tab: Tab, for r: RunningExtension) -> [String: Any] {
        let w = tab.owner, isActive = w.tabs.indices.contains(w.current) && w.tab === tab
        var o: [String: Any] = ["id": tab.number, "index": w.tabs.firstIndex { $0 === tab } ?? 0, "windowId": w.number, "active": isActive, "highlighted": isActive, "selected": isActive,
                                "pinned": false, "incognito": false, "status": tab.page.isLoading ? "loading" : "complete", "discarded": false, "autoDiscardable": true, "frozen": false,
                                "groupId": -1, "audible": false, "mutedInfo": ["muted": false], "lastAccessed": Date().timeIntervalSince1970 * 1000,
                                "width": Int(w.window.content.bounds.width), "height": Int(w.window.content.bounds.height)]
        if mayKnow(r, tab) {
            o["url"] = tab.address
            o["title"] = tab.title
        }
        return o
    }
    func windowInfo(_ w: BrowserWindow, for r: RunningExtension, populate: Bool) -> [String: Any] {
        var o: [String: Any] = ["id": w.number, "focused": w.window.isMain, "incognito": false, "type": "normal", "state": "normal", "alwaysOnTop": false,
                                "top": 0, "left": 0, "width": Int(w.window.content.bounds.width), "height": Int(w.window.content.bounds.height)]
        if populate { o["tabs"] = w.tabs.map { tabInfo($0, for: r) } }
        return o
    }
    private func query(_ q: [String: Any], from s: Sender) -> [Tab] {
        let mine = window(of: s)
        var list = allTabs
        func isActive(_ t: Tab) -> Bool { t.owner.tabs.indices.contains(t.owner.current) && t.owner.tab === t }
        if let a = q["active"] as? Bool { list = list.filter { isActive($0) == a } }
        if let a = q["highlighted"] as? Bool { list = list.filter { isActive($0) == a } }
        if let c = q["currentWindow"] as? Bool { list = list.filter { ($0.owner === mine) == c } }
        if let c = q["lastFocusedWindow"] as? Bool { list = list.filter { ($0.owner === mine) == c } }
        if let n = q["windowId"] as? Int { list = list.filter { n == -2 ? $0.owner === mine : $0.owner.number == n } }
        if let i = q["index"] as? Int { list = list.filter { t in t.owner.tabs.firstIndex { $0 === t } == i } }
        if let status = q["status"] as? String { list = list.filter { ($0.page.isLoading ? "loading" : "complete") == status } }
        for key in ["pinned", "audible", "muted", "discarded"] where q[key] as? Bool == true { list = [] }
        if let title = q["title"] as? String { list = list.filter { mayKnow(s.running, $0) && Glob.matches(title, $0.title) } }
        if let urls = (q["url"] as? [String]) ?? (q["url"] as? String).map({ [$0] }) {
            let patterns = urls.compactMap(MatchPattern.init)
            list = list.filter { t in mayKnow(s.running, t) && patterns.contains { $0.matches(t.address) } }
        }
        return list
    }
    private func resolve(_ url: String, _ ext: Extension) -> String {
        if url.contains(":") { return url }
        return URL(string: url, relativeTo: URL(string: ext.url))?.absoluteString ?? ext.url + url
    }
    private func mayOpen(_ address: String) -> Bool {
        guard let scheme = URLComponents(string: address)?.scheme?.lowercased() else { return false }
        return ["http", "https", "about", "data", Extension.scheme].contains(scheme)
    }
    /// A new tab with an address that may be an extension's.
    func openTab(_ address: String?, in w: BrowserWindow, active: Bool, after: Tab?) -> Tab {
        let new = Tab(w)
        w.insert(new, selected: active, after: after ?? w.tabs.last)
        if let address {
            if address.hasPrefix(Extension.scheme + "://") { allowedVisits[ObjectIdentifier(new.page)] = address }
            new.load(address)
        }
        return new
    }
    @discardableResult func openOptions(_ id: String) -> Bool {
        guard let r = running[id], let page = r.ext.options else { return false }
        let address = r.ext.url + page.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if let t = allTabs.first(where: { $0.page.address == address }), let i = t.owner.tabs.firstIndex(where: { $0 === t }) {
            t.owner.select(i)
            t.owner.window.activate()
        } else { _ = openTab(address, in: BrowserWindow.inFront, active: true, after: nil) }
        return true
    }
    /// Runs a function, or files, in a tab; with the extension's API first in its own world.
    func run(_ r: RunningExtension, in page: WebPage, world: String?, function: String?, arguments: [Any], code: [String], _ done: @escaping (String?, String?) -> Void) {
        let go = { [weak self] in
            if let function {
                page.call("return await (\(function))(...value);", argument: JSONText.of(arguments), world: world) { done($0, nil) }
            } else {
                self?.evaluate(code, in: page, world: world, last: nil, done)
            }
        }
        if world == r.world { page.evaluate(script(r, context: "content"), world: world) { _, _ in go() } } else { go() }
    }
    private func evaluate(_ code: [String], in page: WebPage, world: String?, last: String?, _ done: @escaping (String?, String?) -> Void) {
        guard let first = code.first else { return done(last, nil) }
        page.evaluate(first, world: world) { [weak self] json, error in
            if let error { return done(nil, error) }
            self?.evaluate(Array(code.dropFirst()), in: page, world: world, last: json, done)
        }
    }
    /// From a file of it, or from pixels of red, green, blue and alpha.
    private func icon(_ d: [String: Any], _ ext: Extension) -> Image? {
        if let path = d["path"] as? String { return ext.file(path).flatMap { Image(path: $0, fitting: 64, 64) } }
        if let paths = d["path"] as? [String: Any] {
            var icons: [Int: String] = [:]
            for (k, v) in paths { if let n = Int(k), let p = v as? String { icons[n] = p } }
            return ext.iconFile(64, of: icons).flatMap { Image(path: $0, fitting: 64, 64) }
        }
        guard let all = d["imageData"] as? [String: Any] else { return nil }
        let best = all.compactMap { k, v -> (Int, [String: Any])? in (Int(k)).flatMap { n in (v as? [String: Any]).map { (n, $0) } } }.sorted { $0.0 < $1.0 }.last?.1
        guard let one = best, let w = one["width"] as? Int, let h = one["height"] as? Int, w > 0, h > 0, w <= 512, h <= 512,
              let data = (one["data"] as? String).flatMap({ Data(base64Encoded: $0) }), data.count >= w * h * 4 else { return nil }
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        data.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
            for i in 0..<(w * h) {
                let a = Int(src[i * 4 + 3])
                pixels[i * 4] = UInt8(Int(src[i * 4 + 2]) * a / 255)
                pixels[i * 4 + 1] = UInt8(Int(src[i * 4 + 1]) * a / 255)
                pixels[i * 4 + 2] = UInt8(Int(src[i * 4]) * a / 255)
                pixels[i * 4 + 3] = UInt8(a)
            }
        }
        return pixels.withUnsafeBytes { Image(pixels: $0, width: w, height: h) }
    }
    /// A color of CSS, or red, green, blue and alpha from 0 to 255.
    static func color(_ value: Any?) -> Color? {
        if let list = value as? [Any], list.count >= 3 {
            let n = list.prefix(4).compactMap { ($0 as? Double) ?? ($0 as? Int).map(Double.init) }
            guard n.count >= 3 else { return nil }
            return Color(n[0] / 255, n[1] / 255, n[2] / 255, n.count > 3 ? n[3] / 255 : 1)
        }
        guard var text = (value as? String)?.lowercased().trimmingCharacters(in: .whitespaces) else { return nil }
        let names = ["red": "#ff0000", "green": "#008000", "blue": "#0000ff", "black": "#000000", "white": "#ffffff", "gray": "#808080", "grey": "#808080",
                     "orange": "#ffa500", "yellow": "#ffff00", "purple": "#800080", "transparent": "#00000000"]
        text = names[text] ?? text
        guard text.hasPrefix("#") else { return nil }
        var hex = String(text.dropFirst())
        if hex.count == 3 || hex.count == 4 { hex = hex.map { "\($0)\($0)" }.joined() }
        guard hex.count == 6 || hex.count == 8, let v = UInt64(hex, radix: 16) else { return nil }
        let full = hex.count == 6 ? v << 8 | 0xFF : v
        return Color(Double(full >> 24 & 0xFF) / 255, Double(full >> 16 & 0xFF) / 255, Double(full >> 8 & 0xFF) / 255, Double(full & 0xFF) / 255)
    }
}

extension MatchPattern {
    /// An address it matches, for telling whether another pattern covers it.
    var sample: String { "\(schemes.first ?? "https")://\(host.replacingOccurrences(of: "*.", with: "x.").replacingOccurrences(of: "*", with: "x"))\(path.replacingOccurrences(of: "*", with: "x"))" }
}

/// Notifications of extensions, as those of the system.
enum ExtensionNotices {
    private static let (name, path) = ("org.freedesktop.Notifications", "/org/freedesktop/Notifications")
    private static var shown: [UInt32: (ext: String, id: String)] = [:]
    private static var subscriptions: [Bus.Subscription] = []

    static func show(_ r: RunningExtension, _ id: String, _ o: [String: Any], _ done: @escaping (UInt32) -> Void) {
        if subscriptions.isEmpty {
            subscriptions = [
                Bus.session.subscribe(name, path, name, "ActionInvoked") { m in
                    guard let n = m.arguments.first?.int, let one = shown[UInt32(n)], let r = Extensions.shared.running[one.ext] else { return }
                    let action = m.arguments.dropFirst().first?.string ?? ""
                    if action.hasPrefix("button-"), let i = Int(action.dropFirst(7)) {
                        Extensions.shared.dispatch(r, toPages: Extensions.event("notifications.onButtonClicked", [JSONText.of(one.id), String(i)]))
                    } else { Extensions.shared.dispatch(r, toPages: Extensions.event("notifications.onClicked", [JSONText.of(one.id)])) }
                },
                Bus.session.subscribe(name, path, name, "NotificationClosed") { m in
                    guard let n = m.arguments.first?.int, let one = shown.removeValue(forKey: UInt32(n)), let r = Extensions.shared.running[one.ext] else { return }
                    r.notices[one.id] = nil
                    let byUser = m.arguments.dropFirst().first?.int == 2
                    Extensions.shared.dispatch(r, toPages: Extensions.event("notifications.onClosed", [JSONText.of(one.id), byUser ? "true" : "false"]))
                },
            ]
        }
        func safe(_ text: String) -> String { text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;") }
        var actions: [BusValue] = [.string("default"), .string(tr("Open"))]
        for (i, b) in (o["buttons"] as? [[String: Any]] ?? []).prefix(2).enumerated() { actions += [.string("button-\(i)"), .string(b["title"] as? String ?? "")] }
        var hints: [BusValue] = [.entry(.string("desktop-entry"), .variant(.string("org.larkspur.Browser")))]
        if let icon = (o["iconUrl"] as? String).flatMap({ $0.contains(":") ? nil : r.ext.file($0) }) { hints.append(.entry(.string("image-path"), .variant(.string(icon)))) }
        if o["requireInteraction"] as? Bool == true { hints.append(.entry(.string("resident"), .variant(.bool(true)))) }
        if o["silent"] as? Bool == true { hints.append(.entry(.string("suppress-sound"), .variant(.bool(true)))) }
        let text = [o["message"] as? String, o["contextMessage"] as? String].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
        Bus.session.call(name, path, name, "Notify", [.string(r.ext.name), .uint32(r.notices[id] ?? 0), .string("org.larkspur.Browser"), .string(safe(o["title"] as? String ?? "")),
                                                      .string(safe(text)), .array("s", actions), .array("{sv}", hints), .int32(o["requireInteraction"] as? Bool == true ? 0 : -1)]) { result in
            guard case .success(let v) = result, let n = v.first?.int else { return }
            shown[UInt32(n)] = (r.ext.id, id)
            done(UInt32(n))
        }
    }
    static func close(_ number: UInt32) {
        shown[number] = nil
        Bus.session.call(name, path, name, "CloseNotification", [.uint32(number)]) { _ in }
    }
}

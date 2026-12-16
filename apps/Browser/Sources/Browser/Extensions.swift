import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem
import LarkspurWeb

/// JSON as text, from what JSONSerialization knows, and back.
enum JSONText {
    static func of(_ value: Any?) -> String {
        guard let value, !(value is NSNull) else { return "null" }
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .withoutEscapingSlashes]) else { return "null" }
        return String(decoding: data, as: UTF8.self)
    }
    static func parse(_ text: String?) -> Any? { text.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8), options: [.fragmentsAllowed]) } }
}

/// What an extension keeps: each value as JSON, by its key.
final class ExtensionStorage {
    private(set) var values: [String: String] = [:]
    private let path: String?, quota: Int?, perItem: Int?
    private var saving: EventLoop.Timer?

    init(path: String?, quota: Int?, perItem: Int? = nil) {
        (self.path, self.quota, self.perItem) = (path, quota, perItem)
        if let path, let data = FileManager.default.contents(atPath: path), let found = try? JSONDecoder().decode([String: String].self, from: data) { values = found }
    }
    var bytes: Int { values.reduce(0) { $0 + $1.key.utf8.count + $1.value.utf8.count } }
    func bytes(of keys: [String]) -> Int { keys.reduce(0) { sum, key in sum + (values[key].map { key.utf8.count + $0.utf8.count } ?? 0) } }

    /// The changes, as JSON for storage.onChanged; nil if it does not fit.
    func change(set: [(String, String)] = [], remove: [String] = [], clear: Bool = false) -> String? {
        var new = clear ? [:] : values
        for key in remove { new[key] = nil }
        for (key, value) in set {
            if let perItem, key.utf8.count + value.utf8.count > perItem { return nil }
            new[key] = value
        }
        if let quota, new.reduce(0, { $0 + $1.key.utf8.count + $1.value.utf8.count }) > quota { return nil }
        var parts: [String] = []
        for key in Set(values.keys).union(new.keys).sorted() where values[key] != new[key] {
            var one: [String] = []
            if let old = values[key] { one.append("\"oldValue\":" + old) }
            if let value = new[key] { one.append("\"newValue\":" + value) }
            parts.append(JSONText.of(key) + ":{" + one.joined(separator: ",") + "}")
        }
        values = new
        if !parts.isEmpty { save() }
        return "{" + parts.joined(separator: ",") + "}"
    }
    private func save() {
        guard let path, saving == nil else { return }
        saving = Application.shared.loop.schedule(after: 0.3) { [weak self] in self?.saving = nil; self?.write() }
    }
    func write() {
        guard let path, let data = try? JSONEncoder().encode(values) else { return }
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? data.write(to: URL(fileURLWithPath: path), options: .atomic)
    }
    func forget() { saving?.cancel(); saving = nil; if let path { try? FileManager.default.removeItem(atPath: path) } }
}

/// One extension at work: its background page, its button, what it keeps and what it blocks.
final class RunningExtension {
    let ext: Extension
    /// Proves that a message comes from the extension's own pages.
    let token = UUID().uuidString
    var background: WebPage?
    var popups: [ExtensionPopup] = []
    var local: ExtensionStorage, sync: ExtensionStorage, session = ExtensionStorage(path: nil, quota: 10 << 20)
    var rules: WebRules?, sessionRules: [[String: Any]] = []
    var alarms: [String: (info: [String: Any], timer: EventLoop.Timer)] = [:]
    /// What its button shows: for all tabs (key -1), or for one.
    var badge: [Int: String] = [:], badgeColor: [Int: Color] = [:], badgeTextColor: [Int: Color] = [:]
    var titles: [Int: String] = [:], popupPages: [Int: String] = [:], icons: [Int: Image] = [:], disabled: Set<Int> = []
    var menus: [[String: Any]] = []
    /// The tabs it may read and change, as it was used there.
    var activeTabs: Set<Int> = []
    /// What scripting.insertCSS put into tabs.
    var inserted: [Int: [(css: String, allFrames: Bool)]] = [:]
    var notices: [String: UInt32] = [:]
    var icon: Image?

    init(_ ext: Extension) {
        self.ext = ext
        let unlimited = ext.permissions.contains("unlimitedStorage")
        local = ExtensionStorage(path: Extensions.dataFolder + "/\(ext.id)/local.json", quota: unlimited ? nil : 10 << 20)
        sync = ExtensionStorage(path: Extensions.dataFolder + "/\(ext.id)/sync.json", quota: 100 << 10, perItem: 8 << 10)
        icon = ext.iconFile(64, of: ext.action?.icons).flatMap { Image(path: $0, fitting: 64, 64) }
    }
    func storage(_ name: String) -> ExtensionStorage? { ["local": local, "sync": sync, "session": session][name] }
    func value<T>(_ all: [Int: T], _ tab: Int?) -> T? { tab.flatMap { all[$0] } ?? all[-1] }
    var world: String { "ext-" + ext.id }
    var handler: String { "ext_" + ext.id }
}

/// The extensions that are installed, and those that are at work.
final class Extensions {
    static let shared = Extensions()
    static var folder: String { BrowserFiles.folder + "/extensions" }
    static var dataFolder: String { BrowserFiles.folder + "/extension-data" }
    private static var stateFile: String { folder + "/state.json" }

    struct State: Codable, Equatable {
        var isEnabled = true
        var installed = Date()
        var version = ""
        /// Unpacked from a folder, as while it is being made.
        var isUnpacked = false
        /// The rule sets that are on, if not those of the manifest.
        var rulesets: [String]?
        var dynamicRules = "[]"
        /// What scripting.registerContentScripts added, as JSON.
        var registered = "[]"
    }
    private(set) var installed: [Extension] = []
    private(set) var states: [String: State] = [:]
    private(set) var running: [String: RunningExtension] = [:]
    /// Called when the list or a button changes.
    var onChange: [ObjectIdentifier: () -> Void] = [:]
    /// Extension pages a tab may go to, though a site is shown in it meanwhile.
    var allowedVisits: [ObjectIdentifier: String] = [:]
    private var isStarted = false
    private static var numbers = 0
    static func number() -> Int { numbers += 1; return numbers }

    /// Reads what is installed and starts what is on. Before the first page is made.
    func start() {
        guard !isStarted else { return }
        isStarted = true
        WebScheme.register(Extension.scheme) { [unowned self] in serve($0) }
        if let data = FileManager.default.contents(atPath: Self.stateFile), let found = try? JSONDecoder().decode([String: State].self, from: data) { states = found }
        for name in (try? FileManager.default.contentsOfDirectory(atPath: Self.folder)) ?? [] where states[name] != nil {
            if let ext = try? Extension(folder: Self.folder + "/" + name, id: name) { installed.append(ext) }
        }
        installed.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        for ext in installed where states[ext.id]?.isEnabled == true { run(ext, reason: nil) }
        Application.shared.atEnd { [unowned self] in for r in running.values { r.local.write(); r.sync.write() } }
    }
    func state(_ id: String) -> State { states[id] ?? State() }
    func changeState(_ id: String, _ edit: (inout State) -> Void) {
        var s = state(id)
        edit(&s)
        states[id] = s
        try? FileManager.default.createDirectory(atPath: Self.folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if let data = try? JSONEncoder().encode(states) { try? data.write(to: URL(fileURLWithPath: Self.stateFile), options: .atomic) }
    }
    func changed() { for f in onChange.values { f() } }
    func find(_ id: String) -> Extension? { installed.first { $0.id == id } }

    // MARK: Installing

    /// Puts an unpacked extension in its place, replacing one of the same id, and starts it.
    func install(_ ext: Extension, from staging: String, root: String, isUnpacked: Bool) throws {
        let fm = FileManager.default, place = Self.folder + "/" + ext.id
        let wasThere = find(ext.id) != nil
        try fm.createDirectory(atPath: Self.folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if wasThere { stop(ext.id) }
        let old = Self.folder + "/.old-" + ext.id
        try? fm.removeItem(atPath: old)
        if fm.fileExists(atPath: place) { try fm.moveItem(atPath: place, toPath: old) }
        do { try fm.moveItem(atPath: root, toPath: place) } catch {
            if fm.fileExists(atPath: old) { try? fm.moveItem(atPath: old, toPath: place) }
            throw error
        }
        try? fm.removeItem(atPath: old)
        if staging != root { try? fm.removeItem(atPath: staging) }
        let placed = try Extension(folder: place, id: ext.id)
        installed.removeAll { $0.id == ext.id }
        installed.append(placed)
        installed.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        let previous = states[ext.id]?.version
        changeState(ext.id) { s in
            s.isEnabled = true
            s.isUnpacked = isUnpacked
            if !wasThere { s.installed = Date() }
            s.version = placed.versionName
        }
        run(placed, reason: previous == nil ? "install" : "update", previous: previous)
        changed()
    }
    func uninstall(_ id: String) {
        stop(id)
        installed.removeAll { $0.id == id }
        states[id] = nil
        if let data = try? JSONEncoder().encode(states) { try? data.write(to: URL(fileURLWithPath: Self.stateFile), options: .atomic) }
        try? FileManager.default.removeItem(atPath: Self.folder + "/" + id)
        try? FileManager.default.removeItem(atPath: Self.dataFolder + "/" + id)
        changed()
    }
    func setEnabled(_ id: String, _ on: Bool) {
        guard let ext = find(id), state(id).isEnabled != on else { return }
        changeState(id) { $0.isEnabled = on }
        if on { run(ext, reason: nil) } else { stop(id) }
        changed()
    }

    // MARK: Running

    private func run(_ ext: Extension, reason: String?, previous: String? = nil) {
        guard running[ext.id] == nil else { return }
        let r = RunningExtension(ext)
        running[ext.id] = r
        compileRules(r)
        for tab in allTabs { attach(r, to: tab.page) }
        if let background = ext.background {
            let page = makePage(r, context: "background")
            r.background = page
            page.onLoad = { [weak self, weak r] load in
                guard load == .ends, let self, let r else { return }
                if let reason {
                    var info = ["reason": reason]
                    if reason == "update", let previous { info["previousVersion"] = previous }
                    self.dispatch(r, toPages: Self.event("runtime.onInstalled", [JSONText.of(info)]))
                }
                else if !self.hasStarted.contains(r.ext.id) { self.dispatch(r, toPages: Self.event("runtime.onStartup", [])) }
                self.hasStarted.insert(r.ext.id)
            }
            page.load(background.page.map { ext.url + $0.trimmingCharacters(in: CharacterSet(charactersIn: "/")) } ?? ext.url + "_larkspur/background.html")
        }
    }
    private var hasStarted: Set<String> = []
    func stop(_ id: String) {
        guard let r = running.removeValue(forKey: id) else { return }
        for a in r.alarms.values { a.timer.cancel() }
        for p in r.popups { p.close() }
        r.background?.onLoad = { _ in }
        r.background = nil
        for tab in allTabs { detach(r, from: tab.page) }
        for (key, port) in ports where port.ext === r { ports[key] = nil }
        r.local.write()
        r.sync.write()
        for n in r.notices.values { ExtensionNotices.close(n) }
        changed()
    }
    /// The pages of all normal windows, as private ones have no extensions.
    var allTabs: [Tab] { BrowserWindow.all.filter { !$0.session.isPrivate }.flatMap(\.tabs) }
    func tab(_ number: Int) -> Tab? { allTabs.first { $0.number == number } }
    func tab(of page: WebPage) -> Tab? { allTabs.first { $0.page === page } }

    /// A page for the extension alone: its background, or its popup.
    func makePage(_ r: RunningExtension, context: String) -> WebPage {
        let page = WebPage(BrowserWindow.shared)
        page.add(script: script(r, context: context), group: "page-" + r.ext.id, world: nil, allow: [r.ext.url + "*"], allFrames: true, atStart: true)
        page.listen("extpage", world: nil)
        page.onAsk = { [weak self, weak page] name, json, answer in
            guard let self, let page else { return answer(nil, "The page is gone") }
            self.asked(page, nil, name, json, answer)
        }
        // What it opens goes into a tab, as it has no window of its own; only when asked.
        page.onOpen = { visit, _ in
            guard visit.isByUser else { return nil }
            Application.shared.loop.post { BrowserWindow.inFront.add(address: visit.address) }
            return nil
        }
        page.onVisit = { [weak page, weak r] visit in
            guard let r else { return .ignore }
            if visit.isNewWindow { return .ignore }
            // Links of a popup go to a tab, and the popup closes.
            if context == "popup", !visit.address.hasPrefix(r.ext.url), visit.isByUser {
                Application.shared.loop.post { BrowserWindow.inFront.add(address: visit.address); page.flatMap { p in r.popups.first { $0.page === p } }?.close() }
                return .ignore
            }
            return visit.canShow ? .use : .ignore
        }
        return page
    }
    /// The API for one of its worlds.
    func script(_ r: RunningExtension, context: String) -> String {
        let config: [String: Any] = [
            "id": r.ext.id, "context": context, "handler": context == "content" ? r.handler : "extpage", "token": r.token,
            "language": Extension.language, "isWorker": r.ext.background?.isWorker == true,
            "manifest": JSONText.parse(String(decoding: Extension.withoutComments(Data(r.ext.manifest.utf8)), as: UTF8.self)) ?? [:],
            "messages": r.ext.messages.mapValues { m -> [String: Any] in
                var one: [String: Any] = ["message": m.message]
                if let p = m.placeholders { one["placeholders"] = p.mapValues { ["content": $0.content ?? ""] } }
                return one
            },
        ]
        return ExtensionAPI.script(JSONText.of(config))
    }

    /// What every extension that is on puts into a tab's page.
    func adopt(_ tab: Tab) {
        let page = tab.page
        page.listen("extpage", world: nil)
        page.onAsk = { [weak self, weak tab] name, json, answer in
            guard let self, let tab else { return answer(nil, "The tab is gone") }
            self.asked(tab.page, tab, name, json, answer)
        }
        for r in running.values { attach(r, to: page) }
    }
    func attach(_ r: RunningExtension, to page: WebPage) {
        let ext = r.ext, id = ext.id
        // Its own pages, when a tab shows one.
        page.add(script: script(r, context: "tab"), group: "page-" + id, world: nil, allow: [ext.url + "*"], allFrames: true, atStart: true)
        page.listen(r.handler, world: r.world)
        var patterns = ext.hosts + ext.scripts.flatMap(\.matches)
        if let registered = JSONText.parse(state(id).registered) as? [[String: Any]] { patterns += registered.flatMap { ($0["matches"] as? [String]) ?? [] } }
        let allow = Array(Set(patterns.compactMap(MatchPattern.init).flatMap(\.forWebKit))).sorted()
        if !allow.isEmpty {
            page.add(script: script(r, context: "content"), group: "content-" + id, world: r.world, allow: allow, allFrames: true, atStart: true)
        }
        for s in ext.scripts + registeredScripts(r) { add(s, of: r, to: page) }
        if let rules = r.rules { page.add(rules: rules) }
    }
    func detach(_ r: RunningExtension, from page: WebPage) {
        for group in ["page-", "content-", "main-", "css-"] { page.remove(group: group + r.ext.id) }
        page.remove(rulesNamed: "ext-" + r.ext.id)
    }
    /// Puts content scripts in again, as they changed.
    func reattachContent(_ r: RunningExtension) {
        for tab in allTabs {
            for group in ["content-", "main-"] { tab.page.remove(group: group + r.ext.id) }
            attach(r, to: tab.page)
        }
    }
    private func add(_ s: Extension.Script, of r: RunningExtension, to page: WebPage) {
        let allow = s.matches.compactMap(MatchPattern.init).flatMap(\.forWebKit), block = s.excludes.compactMap(MatchPattern.init).flatMap(\.forWebKit)
        let group = (s.isMain ? "main-" : "content-") + r.ext.id, world = s.isMain ? nil : r.world
        for path in s.css {
            guard let file = r.ext.file(path), let css = try? String(contentsOfFile: file, encoding: .utf8) else { continue }
            page.add(style: css, group: group, world: nil, allow: allow, block: block, allFrames: s.allFrames)
        }
        for path in s.js {
            guard let file = r.ext.file(path), var code = try? String(contentsOfFile: file, encoding: .utf8) else { continue }
            // Globs can't be told to WebKit, so the script asks itself.
            if !s.includeGlobs.isEmpty || !s.excludeGlobs.isEmpty {
                code = "if ((() => { const g = (glob, s) => new RegExp('^' + glob.replace(/[.+^${}()|[\\]\\\\]/g, '\\\\$&').replace(/\\*/g, '.*').replace(/\\?/g, '.') + '$').test(s); const u = location.href; const inc = \(JSONText.of(s.includeGlobs)), exc = \(JSONText.of(s.excludeGlobs)); return (!inc.length || inc.some(x => g(x, u))) && !exc.some(x => g(x, u)); })()) {\n" + code + "\n}"
            }
            page.add(script: code + "\n//# sourceURL=" + r.ext.url + path, group: group, world: world, allow: allow, block: block, allFrames: s.allFrames, atStart: s.atStart)
        }
    }
    func registeredScripts(_ r: RunningExtension) -> [Extension.Script] {
        (JSONText.parse(state(r.ext.id).registered) as? [[String: Any]] ?? []).map { s in
            func list(_ key: String) -> [String] { s[key] as? [String] ?? [] }
            return Extension.Script(matches: list("matches").filter { MatchPattern($0) != nil }, excludes: list("excludeMatches").filter { MatchPattern($0) != nil }, includeGlobs: [], excludeGlobs: [],
                                    js: list("js"), css: list("css"), atStart: s["runAt"] as? String == "document_start", allFrames: s["allFrames"] as? Bool ?? false, isMain: s["world"] as? String == "MAIN")
        }
    }

    // MARK: Rules

    func compileRules(_ r: RunningExtension) {
        guard r.ext.mayBlock else { return }
        let enabled = state(r.ext.id).rulesets ?? r.ext.rules.filter(\.isEnabled).map(\.id)
        var all: [[String: Any]] = []
        for set in r.ext.rules where enabled.contains(set.id) {
            if let file = r.ext.file(set.path), let data = FileManager.default.contents(atPath: file), let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] { all += list }
        }
        all += JSONText.parse(state(r.ext.id).dynamicRules) as? [[String: Any]] ?? []
        all += r.sessionRules
        let converted = ExtensionRules.convert(all, base: r.ext.url)
        let name = "ext-" + r.ext.id
        guard converted.count > 0 else {
            r.rules = nil
            for tab in allTabs { tab.page.remove(rulesNamed: name) }
            return
        }
        WebRules.compile(converted.json, name: name, folder: BrowserFiles.cache + "/rules") { [weak self, weak r] compiled in
            guard let self, let r, self.running[r.ext.id] === r else { return }
            if compiled == nil { FileHandle.standardError.write(Data("Browser: the rules of \(r.ext.name) could not be compiled\n".utf8)) }
            r.rules = compiled
            for tab in self.allTabs {
                tab.page.remove(rulesNamed: name)
                if let compiled { tab.page.add(rules: compiled) }
            }
        }
    }

    // MARK: Its files

    private func serve(_ request: WebScheme.Request) {
        guard let c = URLComponents(string: request.address), let id = c.host, let r = running[id] else { return request.fail("There is no such extension.") }
        let ext = r.ext, path = c.percentEncodedPath
        // Who asks: the extension itself, or a site that may use some of its files.
        if let page = request.page, !page.address.hasPrefix(ext.url), r.background !== page, !r.popups.contains(where: { $0.page === page }) {
            let key = ObjectIdentifier(page)
            let visit = allowedVisits[key].flatMap { URLComponents(string: $0) }
            let isVisit = visit?.host == id && visit?.percentEncodedPath == path
            if !isVisit, !ext.isAccessible(path, from: page.address) { return request.fail("This file of the extension is not for this page.") }
        }
        if path == "/_larkspur/background.html", let b = ext.background {
            let tags = b.scripts.map { "<script src=\"/\($0.trimmingCharacters(in: CharacterSet(charactersIn: "/")).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "")\"\(b.isModule ? " type=\"module\"" : "")></script>" }
            let html = "<!DOCTYPE html><html><head><meta charset=\"utf-8\"><title>\(ext.name.replacingOccurrences(of: "<", with: "&lt;"))</title></head><body>\n\(tags.joined(separator: "\n"))\n</body></html>"
            return request.finish(Data(html.utf8), type: "text/html", policy: policy(ext, worker: b.isWorker))
        }
        guard let file = ext.file(path), let data = FileManager.default.contents(atPath: file) else { return request.fail("The extension has no such file.") }
        let type = Self.type(of: file)
        request.finish(data, type: type, policy: type == "text/html" ? policy(ext, worker: false) : nil, shared: true)
    }
    private func policy(_ ext: Extension, worker: Bool) -> String {
        var p = ext.policy ?? (ext.version == 3 ? "script-src 'self' 'wasm-unsafe-eval'; object-src 'self';" : "script-src 'self' blob: filesystem:; object-src 'self';")
        // A worker may load its scripts as workers do, which here means running their text.
        if worker, ext.background?.scripts.contains(where: { ext.file($0).flatMap { try? String(contentsOfFile: $0, encoding: .utf8) }?.contains("importScripts") == true }) == true,
           let range = p.range(of: "script-src") { p.insert(contentsOf: " 'unsafe-eval'", at: p[range.upperBound...].firstIndex(of: ";") ?? p.endIndex) }
        return p
    }
    static func type(of file: String) -> String {
        let types = ["html": "text/html", "htm": "text/html", "js": "text/javascript", "mjs": "text/javascript", "css": "text/css", "json": "application/json",
                     "png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif", "svg": "image/svg+xml", "webp": "image/webp", "ico": "image/x-icon",
                     "woff": "font/woff", "woff2": "font/woff2", "ttf": "font/ttf", "otf": "font/otf", "wasm": "application/wasm", "txt": "text/plain", "map": "application/json",
                     "mp3": "audio/mpeg", "ogg": "audio/ogg", "wav": "audio/wav", "mp4": "video/mp4", "webm": "video/webm", "xml": "application/xml"]
        return types[(file as NSString).pathExtension.lowercased()] ?? "application/octet-stream"
    }
    /// Whether a tab may go to this address of an extension.
    func mayVisit(_ address: String, from page: WebPage, byUser: Bool) -> Bool {
        guard let c = URLComponents(string: address), let id = c.host, let r = running[id] else { return false }
        let from = page.address
        guard byUser || from.isEmpty || from == "about:blank" || from.hasPrefix(Extension.scheme + "://") || r.ext.isAccessible(c.percentEncodedPath, from: from) else { return false }
        allowedVisits[ObjectIdentifier(page)] = address
        return true
    }

    // MARK: Messages

    /// Who sent something: one of the extension's pages, or its scripts in a tab.
    struct Sender {
        let running: RunningExtension, page: WebPage, world: String?, tab: Tab?, url: String, isTop: Bool
        var kind: String { running.background === page ? "background" : running.popups.contains { $0.page === page } ? "popup" : world == nil ? "tab" : "content" }
        var isContent: Bool { world != nil }
    }
    private func asked(_ page: WebPage, _ tab: Tab?, _ name: String, _ json: String, _ answer: @escaping (String?, String?) -> Void) {
        guard let m = JSONText.parse(json) as? [String: Any], let api = m["api"] as? String, let token = m["token"] as? String else { return answer(nil, "Not understood") }
        let r: RunningExtension, world: String?
        if name == "extpage" {
            // Only the extension's own pages, which alone know its token.
            guard let id = URLComponents(string: page.address)?.host, page.address.hasPrefix(Extension.scheme + "://"), let found = running[id], found.token == token else { return answer(nil, "Not allowed") }
            (r, world) = (found, nil)
        } else if name.hasPrefix("ext_"), let found = running[String(name.dropFirst(4))], found.token == token {
            (r, world) = (found, found.world)
        } else { return answer(nil, "Not allowed") }
        let sender = Sender(running: r, page: page, world: world, tab: tab, url: m["url"] as? String ?? page.address, isTop: m["top"] as? Bool ?? true)
        handle(api, m["args"] as? [Any] ?? [], from: sender, answer)
    }

    /// An event, as `dispatch` takes it: the arguments already as JSON.
    static func event(_ name: String, _ args: [String]) -> String { "{\"kind\":\"event\",\"name\":\(JSONText.of(name)),\"args\":[\(args.joined(separator: ","))]}" }
    /// Into one world of a page; `done` gets what it answered, as JSON.
    func dispatch(_ value: String, to page: WebPage, world: String?, _ done: ((String?) -> Void)? = nil) {
        page.call("const e = globalThis.__larkspurExt; return e ? await e.dispatch(value) : null", argument: value, world: world) { done?($0) }
    }
    /// The extension's own pages: its background, popups and the tabs that show one of its pages.
    func pages(of r: RunningExtension) -> [WebPage] {
        [r.background].compactMap { $0 } + r.popups.map(\.page) + allTabs.map(\.page).filter { $0.address.hasPrefix(r.ext.url) }
    }
    func dispatch(_ r: RunningExtension, toPages value: String) { for p in pages(of: r) { dispatch(value, to: p, world: nil) } }
    /// Its pages, and its scripts in the tabs it may reach.
    func dispatch(_ r: RunningExtension, toAll value: String) {
        dispatch(r, toPages: value)
        for tab in allTabs where r.ext.injects(tab.page.address) || r.ext.reaches(tab.page.address) { dispatch(value, to: tab.page, world: r.world) }
    }

    // MARK: Ports

    final class Port {
        let ext: RunningExtension
        weak var openerPage: WebPage?
        let openerWorld: String?
        var receivers: [(page: WebPage, world: String?)] = []
        /// Until the other side has heard of it, what is written waits.
        var isOpening = true, waiting: [String] = []
        init(_ ext: RunningExtension, _ page: WebPage, _ world: String?) { (self.ext, openerPage, openerWorld) = (ext, page, world) }
    }
    var ports: [String: Port] = [:]
    /// A page goes away or elsewhere: what it had open closes.
    func pageLeft(_ page: WebPage) {
        for (key, port) in ports {
            if port.openerPage === page || port.openerPage == nil {
                for rec in port.receivers where rec.page !== page { dispatch("{\"kind\":\"port.close\",\"portId\":\(JSONText.of(key))}", to: rec.page, world: rec.world) }
                ports[key] = nil
            } else if port.receivers.contains(where: { $0.page === page }) {
                port.receivers.removeAll { $0.page === page }
                if port.receivers.isEmpty, let opener = port.openerPage {
                    dispatch("{\"kind\":\"port.close\",\"portId\":\(JSONText.of(key))}", to: opener, world: port.openerWorld)
                    ports[key] = nil
                }
            }
        }
    }
}

extension BrowserWindow {
    /// Where what an extension opens goes.
    static var inFront: BrowserWindow { front.flatMap { $0.session.isPrivate ? nil : $0 } ?? all.first { !$0.session.isPrivate } ?? open() }
}

/// What extensions hear of tabs and windows.
extension Extensions {
    private var listening: [RunningExtension] { Array(running.values).filter { $0.background != nil || !$0.popups.isEmpty } }
    func tabCreated(_ tab: Tab) {
        guard !tab.owner.session.isPrivate else { return }
        for r in listening { dispatch(r, toPages: Self.event("tabs.onCreated", [JSONText.of(tabInfo(tab, for: r))])) }
    }
    func tabActivated(_ tab: Tab) {
        guard !tab.owner.session.isPrivate else { return }
        for r in listening { dispatch(r, toPages: Self.event("tabs.onActivated", [JSONText.of(["tabId": tab.number, "windowId": tab.owner.number])])) }
    }
    func tabClosed(_ tab: Tab, windowCloses: Bool) {
        pageLeft(tab.page)
        allowedVisits[ObjectIdentifier(tab.page)] = nil
        for r in running.values { r.activeTabs.remove(tab.number); r.inserted[tab.number] = nil; for d in [r.badge.keys, r.titles.keys].joined() where d == tab.number { r.badge[d] = nil; r.titles[d] = nil } }
        guard !tab.owner.session.isPrivate else { return }
        for r in listening { dispatch(r, toPages: Self.event("tabs.onRemoved", [String(tab.number), JSONText.of(["windowId": tab.owner.number, "isWindowClosing": windowCloses])])) }
    }
    func windowClosed(_ w: BrowserWindow) {
        guard !w.session.isPrivate else { return }
        for t in w.tabs { tabClosed(t, windowCloses: true) }
        for r in listening { dispatch(r, toPages: Self.event("windows.onRemoved", [String(w.number)])) }
    }
    /// It goes elsewhere: what was allowed for the page it showed ends.
    /// What it went to is there: it asks for no more as the page it was.
    func tabShows(_ tab: Tab) { allowedVisits[ObjectIdentifier(tab.page)] = nil }
    func tabNavigated(_ tab: Tab) {
        pageLeft(tab.page)
        for r in running.values {
            r.activeTabs.remove(tab.number)
            if r.inserted.removeValue(forKey: tab.number) != nil { tab.page.remove(group: "css-" + r.ext.id) }
        }
        tabUpdated(tab, ["status": "loading"])
    }
    func tabUpdated(_ tab: Tab, _ change: [String: Any]) {
        guard !tab.owner.session.isPrivate else { return }
        for r in listening {
            var c = change
            if mayKnow(r, tab) { if change["status"] as? String == "loading" { c["url"] = tab.address } } else { c["url"] = nil; c["title"] = nil }
            guard !c.isEmpty else { continue }
            dispatch(r, toPages: Self.event("tabs.onUpdated", [String(tab.number), JSONText.of(c), JSONText.of(tabInfo(tab, for: r))]))
        }
    }
}

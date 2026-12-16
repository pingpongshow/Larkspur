import Foundation
import Glibc
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// The dialog in which other apps ask for files: a window of Files with a name
/// or a filter, and two buttons. Apps ask over the desktop portal, which Linux
/// apps of all kinds use.
final class Chooser {
    struct Request {
        enum Purpose: Equatable {
            case open, folder
            /// With the name to begin with.
            case save(String)
            /// Files with these names go into the folder that is chosen.
            case saveInto([String])
        }
        struct Filter: Equatable {
            var name: String, patterns: [String] = [], kinds: [String] = []
            func takes(_ file: String) -> Bool {
                if patterns.contains(where: { $0 == "*" || fnmatch($0, (file as NSString).lastPathComponent, 1 << 4) == 0 }) { return true }
                guard !kinds.isEmpty else { return false }
                let kind = FileApps.kind(of: file)
                return kinds.contains { wanted in
                    if wanted == kind || wanted == "application/octet-stream" || wanted == "*/*" { return true }
                    return wanted.hasSuffix("/*") ? kind.hasPrefix(wanted.dropLast()) : wanted == "text/plain" && kind.hasPrefix("text/")
                }
            }
        }
        struct Choice: Equatable {
            /// Without options it is something to tick.
            var id: String, title: String, options: [[String]], selected: String
        }
        var purpose = Purpose.open, isSeveral = false
        var title = "", accept = ""
        /// The window it is for, in the words of Wayland.
        var parent: String?
        var app = "", folder: String?, file: String?
        var filters: [Filter] = [], filter: Int?
        var choices: [Choice] = []

        var current: Filter? { filter.flatMap { filters.indices.contains($0) ? filters[$0] : nil } }
        func takes(_ file: FileEntry) -> Bool {
            if file.isFolder { return true }
            if file.isBroken { return false }
            switch purpose {
            case .folder, .saveInto: return false
            case .open, .save: return current?.takes(file.path) ?? true
            }
        }
        /// The name as it is kept, with the ending of the only kind there is.
        func fullName(_ typed: String) -> String {
            let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, (name as NSString).pathExtension.isEmpty, let patterns = current?.patterns, patterns.count == 1, patterns[0].hasPrefix("*.") else { return name }
            let ending = patterns[0].dropFirst(2)
            return ending.isEmpty || ending.contains(where: { "*?[".contains($0) }) ? name : "\(name).\(ending)"
        }
    }

    private(set) var request: Request
    private(set) var top: View?, bottom: View!
    private weak var browser: Browser?
    private var done: ((_ files: [String]?, Request) -> Void)?
    private let name = TextField(), accepting: Button
    /// Where each app was last.
    private static var lastFolders: [String: String] = [:]

    @discardableResult
    static func show(_ request: Request, _ done: @escaping (_ files: [String]?, Request) -> Void) -> Chooser {
        let new = Chooser(request, done)
        let folder = [request.file.map { ($0 as NSString).deletingLastPathComponent }, request.folder, lastFolders[request.app], UserFolder.documents.path, Place.home]
            .lazy.compactMap { $0 }.first { FileEntry($0)?.isFolder == true } ?? "/"
        new.browser = Browser.open(.folder(folder), selecting: request.file.map { [$0] } ?? [], for: new)
        return new
    }
    private init(_ request: Request, _ done: @escaping ([String]?, Request) -> Void) {
        (self.request, self.done) = (request, done)
        accepting = Button(request.accept, style: .prominent) {}
    }

    /// Makes what is around the files.
    func begin(in browser: Browser) {
        self.browser = browser
        accepting.isDefault = true
        accepting.action = { [unowned self] in accept() }
        let cancel = Button(tr("Cancel")) { [unowned browser] in browser.window.close() }
        cancel.isCancel = true
        let first: [View] = request.purpose == .open ? [] : [Button(tr("New Folder")) { [unowned browser] in browser.newFolder() }]
        var row: [View] = []
        if request.filters.count > 1 {
            let kinds = PopUpButton(request.filters.map(\.name), selected: request.filter ?? 0) { [unowned self] i in
                request.filter = i
                self.browser?.choiceChanged()
            }
            kinds.accessibilityLabel = tr("Kinds of files")
            row.append(kinds)
        }
        for (i, choice) in request.choices.enumerated() {
            if choice.options.isEmpty {
                row.append(Checkbox(choice.title, state: choice.selected == "true" ? .on : .off) { [unowned self] in request.choices[i].selected = $0 ? "true" : "false" })
            } else {
                let options = PopUpButton(choice.options.map { $0[1] }, selected: choice.options.firstIndex { $0[0] == choice.selected } ?? 0) { [unowned self] in request.choices[i].selected = choice.options[$0][0] }
                options.accessibilityLabel = choice.title
                row += [Label(choice.title + ":"), options]
            }
        }
        let insets = Insets(top: 11, left: 14, bottom: 11, right: 14), wide = (first + row + [cancel, accepting]).reduce(28) { $0 + $1.naturalSize().width + 10 }
        if wide <= Self.narrowest { bottom = Bar(Stack(.horizontal, spacing: 10, insets: insets, first + row + [Spacer(), cancel, accepting]), lineOnTop: true) } else {
            // Apps may offer much to choose. The buttons must fit in any case.
            bottom = Bar(Stack(.vertical, spacing: 10, insets: insets, [Stack(.horizontal, spacing: 10, row + [Spacer()]), Stack(.horizontal, spacing: 10, first + [Spacer(), cancel, accepting])]), lineOnTop: true)
        }
        guard case .save(let start) = request.purpose else { return }
        name.text = request.file.map { ($0 as NSString).lastPathComponent } ?? start
        name.accessibilityLabel = tr("Name")
        name.onChange = { [unowned self] _ in update() }
        top = Bar(Stack(.horizontal, spacing: 10, insets: Insets(top: 10, left: 14, bottom: 10, right: 14), [Label(tr("Save As:")), name]).stretching(name), lineOnTop: false)
    }
    /// The name comes first when saving, without its ending.
    func takesFocus() -> Bool {
        guard top != nil, let browser else { return false }
        browser.window.focus(name)
        let ending = (name.text as NSString).pathExtension
        name.select(0..<(name.text.utf16.count - (ending.isEmpty ? 0 : ending.utf16.count + 1)))
        return true
    }

    private var lastSelection: String?
    /// Other files are selected, or another folder is shown.
    func update() {
        guard let browser else { return }
        let files = browser.selection
        switch request.purpose {
        case .open: accepting.isEnabled = !files.isEmpty
        case .folder: accepting.isEnabled = !files.isEmpty || browser.folder != nil
        case .saveInto: accepting.isEnabled = target != nil
        case .save:
            // A file that is there lends its name.
            let file = files.count == 1 && !files[0].isFolder ? files[0] : nil
            if file?.path != lastSelection { lastSelection = file?.path; if let file, browser.window.focusedView !== name { name.text = file.name } }
            accepting.isEnabled = !request.fullName(name.text).isEmpty && target != nil
        }
    }
    /// The folder to save into.
    private var target: String? {
        guard let browser else { return nil }
        if case .saveInto = request.purpose, browser.selection.count == 1, browser.selection[0].isFolder { return access(browser.selection[0].path, W_OK) == 0 ? browser.selection[0].path : nil }
        return browser.canChangeFolder ? browser.folder : nil
    }

    func accept() {
        guard let browser, done != nil else { return }
        let files = browser.selection
        switch request.purpose {
        case .open:
            guard !files.isEmpty else { return Sound.alert() }
            // Folders are on the way to files.
            if files.count == 1, files[0].isFolder { return browser.go(to: .folder(files[0].path)) }
            finish(files.filter { !$0.isFolder }.map(\.path))
        case .folder:
            if !files.isEmpty { finish(files.map(\.path)) } else if let folder = browser.folder { finish([folder]) }
        case .save:
            // While the files have the keyboard, Return opens the folder there.
            if files.count == 1, files[0].isFolder, browser.activeView?.isFocused == true { return browser.go(to: .folder(files[0].path)) }
            let typed = request.fullName(name.text)
            guard let target, !typed.isEmpty else { return Sound.alert() }
            let path = Self.path(typed, in: target), last = (path as NSString).lastPathComponent
            if FileEntry(path)?.isFolder == true { name.text = ""; return browser.go(to: .folder(path)) }
            guard FileEntry((path as NSString).deletingLastPathComponent)?.isFolder == true else {
                Alert(tr("The folder for “\(last)” can’t be found."), style: .warning).show(on: browser.window)
                return
            }
            guard last.utf8.count <= 255 else {
                Alert(tr("The name is too long."), message: tr("Choose a shorter one."), style: .warning).show(on: browser.window)
                return
            }
            confirm([path]) { [weak self] in self?.finish([path]) }
        case .saveInto(let names):
            guard let target else { return Sound.alert() }
            let paths = names.map { target + "/" + $0 }
            confirm(paths) { [weak self] in self?.finish(paths) }
        }
    }
    /// A name, or a whole path for those who like to type.
    static func path(_ typed: String, in folder: String) -> String {
        typed.hasPrefix("/") || typed.hasPrefix("~") ? (typed as NSString).standardizingPath : folder + "/" + typed.replacingOccurrences(of: "/", with: "∕")
    }
    private func confirm(_ paths: [String], _ then: @escaping () -> Void) {
        let there = paths.filter { FileEntry($0) != nil }
        guard let first = there.first else { return then() }
        let title = there.count == 1 ? tr("“\((first as NSString).lastPathComponent)” already exists. Do you want to replace it?") : tr("\(there.count) of these files already exist. Do you want to replace them?")
        let place = Place.folder((first as NSString).deletingLastPathComponent).title
        Alert(title, message: tr("A file with the same name is in “\(place)”. Replacing it overwrites what it contains now."), style: .warning)
            .button(tr("Cancel"), role: .cancel).button(tr("Replace"), role: .destructive, action: then).show(on: browser?.window)
    }

    private func finish(_ files: [String]) {
        guard !files.isEmpty, let done else { return Sound.alert() }
        self.done = nil
        if let folder = browser?.folder { Self.lastFolders[request.app] = folder }
        browser?.window.close()
        done(files, request)
    }
    func closed() {
        done?(nil, request)
        done = nil
    }
    /// The app no longer wants an answer.
    func withdraw() { done = nil; browser?.window.close() }

    static let narrowest = 560.0
    private final class Bar: View {
        private let stack: Stack, lineOnTop: Bool
        init(_ stack: Stack, lineOnTop: Bool) { (self.stack, self.lineOnTop) = (stack, lineOnTop); super.init(); addSubview(stack) }
        override func naturalSize(forWidth width: Double? = nil) -> Size { stack.naturalSize(forWidth: width) }
        override func layout() { stack.frame = bounds }
        override func draw(_ canvas: Canvas) {
            canvas.fill(bounds, theme.windowBackground)
            canvas.fill(Rect(0, lineOnTop ? 0 : bounds.height - 1, bounds.width, 1), theme.separator)
        }
    }
}

// MARK: - The portal

extension Chooser {
    static let portal = "org.freedesktop.impl.portal.desktop.larkspur.files", portalPath = "/org/freedesktop/portal/desktop"
    private static let interface = "org.freedesktop.impl.portal.FileChooser"
    private static var waiting: [String: Chooser] = [:]

    static func serve() {
        Bus.session.offer(portalPath) { call, reply in
            if call.interface == "org.freedesktop.DBus.Properties" {
                guard call.member == "Get" || call.member == "GetAll", call.arguments.first?.string == interface else { return false }
                reply.answer(call.member == "Get" ? [.variant(.uint32(4))] : [.array("{sv}", [.entry(.string("version"), .variant(.uint32(4)))])])
                return true
            }
            guard call.interface == interface, let request = Request(call), let handle = call.arguments[0].string else { return false }
            waiting[handle] = show(request) { files, request in
                waiting[handle] = nil
                Bus.session.withdraw(handle)
                reply.answer(answer(files, request))
            }
            Bus.session.offer(handle) { call, reply in
                guard call.interface == "org.freedesktop.impl.portal.Request", call.member == "Close" else { return false }
                reply.answer()
                waiting.removeValue(forKey: handle)?.withdraw()
                Bus.session.withdraw(handle)
                return true
            }
            return true
        }
        Bus.session.claim(portal)
    }
    private static func answer(_ files: [String]?, _ request: Request) -> [BusValue] {
        guard let files else { return [.uint32(1), .array("{sv}", [])] }
        var out: [BusValue] = [.entry(.string("uris"), .variant(.array("s", files.map { .string(URL(fileURLWithPath: $0).absoluteString) }))), .entry(.string("writable"), .variant(.bool(true)))]
        if let filter = request.current {
            let patterns: [BusValue] = filter.patterns.map { .structure([.uint32(0), .string($0)]) } + filter.kinds.map { .structure([.uint32(1), .string($0)]) }
            out.append(.entry(.string("current_filter"), .variant(.structure([.string(filter.name), .array("(us)", patterns)]))))
        }
        if !request.choices.isEmpty { out.append(.entry(.string("choices"), .variant(.array("(ss)", request.choices.map { .structure([.string($0.id), .string($0.selected)]) })))) }
        return [.uint32(0), .array("{sv}", out)]
    }
}

extension Chooser.Request {
    /// As the portal passes it on.
    init?(_ call: BusMessage) {
        guard call.arguments.count == 5 else { return nil }
        let options = call.arguments[4].dictionary
        func path(_ value: BusValue?) -> String? {
            guard let data = value?.data ?? value.map({ Data($0.items.compactMap { if case .byte(let b) = $0 { b } else { nil } }) }), !data.isEmpty else { return nil }
            return String(decoding: data.prefix { $0 != 0 }, as: UTF8.self)
        }
        app = call.arguments[1].string ?? ""
        parent = call.arguments[2].string.flatMap { $0.hasPrefix("wayland:") ? String($0.dropFirst(8)) : nil }
        title = call.arguments[3].string ?? ""
        isSeveral = options["multiple"]?.bool ?? false
        switch call.member {
        case "OpenFile": purpose = options["directory"]?.bool == true ? .folder : .open
        case "SaveFile": (purpose, isSeveral) = (.save(options["current_name"]?.string ?? ""), false)
        case "SaveFiles": (purpose, isSeveral) = (.saveInto(options["files"]?.items.compactMap { path($0) }.map { ($0 as NSString).lastPathComponent } ?? []), false)
        default: return nil
        }
        // A key to press is marked with a line there, which Larkspur doesn’t do.
        accept = (options["accept_label"]?.string ?? "").replacingOccurrences(of: "__", with: "\u{1}").replacingOccurrences(of: "_", with: "").replacingOccurrences(of: "\u{1}", with: "_")
        if accept.isEmpty { accept = switch purpose { case .open: tr("Open"); case .folder: tr("Choose"); case .save, .saveInto: tr("Save") } }
        if title.isEmpty { title = accept }
        (folder, file) = (path(options["current_folder"]), path(options["current_file"]))
        func filter(_ value: BusValue) -> Filter? {
            let parts = value.items
            guard parts.count == 2, let name = parts[0].string else { return nil }
            var out = Filter(name: name)
            for rule in parts[1].items where rule.items.count == 2 {
                guard let text = rule.items[1].string else { continue }
                if rule.items[0].int == 0 { out.patterns.append(text) } else { out.kinds.append(text) }
            }
            return out
        }
        filters = options["filters"]?.items.compactMap(filter) ?? []
        if let now = options["current_filter"].flatMap(filter) {
            if !filters.contains(now) { filters.insert(now, at: 0) }
            self.filter = filters.firstIndex(of: now)
        } else if !filters.isEmpty { self.filter = 0 }
        choices = options["choices"]?.items.compactMap { value in
            let parts = value.items
            guard parts.count == 4, let id = parts[0].string, let title = parts[1].string else { return nil }
            return Choice(id: id, title: title, options: parts[2].items.map { $0.items.compactMap(\.string) }.filter { $0.count == 2 }, selected: parts[3].string ?? "")
        } ?? []
    }
}

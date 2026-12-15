import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Everything about one file, with what can be changed.
final class InfoWindow {
    private static var all: [String: InfoWindow] = [:]
    private var path: String
    private let window: Window, identity: (dev_t, ino_t)
    private var watch: FolderWatch?, file: FileEntry, size: (bytes: Int64, count: Int)?

    static func show(_ paths: [String]) {
        // More would cover the whole screen.
        for path in paths.prefix(12) {
            if let open = all[path] { open.window.activate() } else if let file = FileEntry(path) { all[path] = InfoWindow(file) }
        }
    }
    private init(_ file: FileEntry) {
        (self.file, path, identity) = (file, file.path, Self.identity(of: file.path))
        window = Window(title: tr("\(Place.folder(file.path).title) Info"), size: Size(300, 560), minimumSize: Size(280, 300))
        window.onClose = { [unowned self] in Self.all[path] = nil }
        measure()
        build()
        watch = FolderWatch((path as NSString).deletingLastPathComponent) { [weak self] in
            guard let self else { return }
            if FileEntry(path) == nil { follow() }
            guard let new = FileEntry(path) else { return window.close() }
            if new != self.file { self.file = new; measure(); build() }
        }
    }
    private static func identity(of path: String) -> (dev_t, ino_t) {
        var info = stat()
        return lstat(path, &info) == 0 ? (info.st_dev, info.st_ino) : (0, 0)
    }
    /// It may only have another name now.
    private func follow() {
        let folder = (path as NSString).deletingLastPathComponent
        guard let name = (try? FileManager.default.contentsOfDirectory(atPath: folder))?.first(where: { Self.identity(of: folder + "/" + $0) == identity }) else { return }
        Self.all[path] = nil
        path = folder + "/" + name
        Self.all[path] = self
        window.title = tr("\(Place.folder(path).title) Info")
    }
    private func measure() {
        guard !file.hasSize, !file.isInstalled else { size = (file.size, 0); return }
        let path = path
        Application.shared.loop.inBackground({ FolderSize.of([path]) }) { [weak self] in self?.size = $0; self?.build() }
    }

    private var content: View?
    private var seal: AppSeal?, isCheckingSeal = false
    private func checkSeal(_ app: AppBundle) {
        guard !isCheckingSeal else { return }
        isCheckingSeal = true
        Application.shared.loop.inBackground({ AppSeal.check(app.path, id: app.id) }) { [weak self] in self?.seal = $0; self?.build() }
    }
    private func build() {
        // While someone types, what they type stays.
        if window.focusedView is TextField, content != nil { return }
        let title = Label(Place.folder(path).title, font: Font(size: 14, weight: 700), maxLines: 2)
        let sizeText = size.map { FileSize.text($0.bytes) } ?? "--"
        let icon = BigIcon(file)
        let head = Stack(.horizontal, spacing: 12, [Sized(icon, Size(48, 48)), Stack(.vertical, spacing: 2, [title, Label(tr("Modified: \(Names.date(file.modified))"), font: Font(size: 11), isSecondary: true)])])
        var views: [View] = [head.stretching(head.subviews[1]), Rule(), TagRow(file) { [weak self] in self?.setTags($0) }, Rule(), heading(tr("General"))]
        func fact(_ name: String, _ value: String) { views.append(Fact(name, value)) }
        fact(tr("Kind"), file.kind)
        let app = file.isApp ? AppBundle(path) : nil
        if let app, !app.version.isEmpty { fact(tr("Version"), app.version) }
        if !file.isInstalled { fact(tr("Size"), size.map { size in
            let (bytes, n) = (size.bytes.formatted(), size.count)
            let exact = size.bytes >= 1000 ? tr("\(sizeText) (\(bytes) bytes)") : sizeText
            return file.isFolder ? tr("\(exact), \(n.formatted()) items", one: "\(exact), \(n.formatted()) item", count: n) : exact
        } ?? tr("Calculating…")) }
        fact(tr("Where"), file.folder)
        if let app, !app.copyright.isEmpty { fact(tr("Copyright"), app.copyright) }
        if let app, !file.isInstalled {
            switch seal {
            case .signed(let developer)?: fact(tr("Signed by"), developer)
            case .unsigned?: fact(tr("Signed by"), tr("Nobody"))
            case .broken?: fact(tr("Signed by"), tr("Not valid: changed after signing, or by someone unknown"))
            case nil: fact("Signed by", tr("Checking…")); checkSeal(app)
            }
        }
        if file.isLink { fact(tr("Original"), (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) ?? "?") }
        if file.created > 0 { fact(tr("Created"), Names.date(file.created)) }
        fact(tr("Modified"), Names.date(file.modified))
        var space = statvfs()
        if path == "/" || Disks.shared.name(of: path) != nil, statvfs(path, &space) == 0 {
            fact(tr("Capacity"), FileSize.text(Int64(clamping: UInt64(space.f_blocks) * UInt64(space.f_frsize))))
            fact(tr("Available"), FileSize.text(Int64(clamping: UInt64(space.f_bavail) * UInt64(space.f_frsize))))
        }
        if path != "/", !file.isInstalled {
            views += [Rule(), heading(tr("Name & Extension"))]
            let name = TextField(file.name)
            name.accessibilityLabel = tr("Name")
            name.onSubmit = { [weak self] new in
                guard let self, new != file.name, !new.isEmpty else { return true }
                Operations.shared.rename(file, to: new, on: window)
                return true
            }
            views.append(name)
        }
        if file.hasSize, !file.isBroken { views += openWith() }
        if !file.isInstalled { views += permissions() }

        let stack = Stack(.vertical, spacing: 7, insets: Insets(top: 14, left: 16, bottom: 16, right: 16), alignment: .fill, views)
        let scroller = (content as? Filling)?.inner as? ScrollView, offset = scroller?.offset
        content?.removeFromSuperview()
        let new = ScrollView(stack), all = Filling(new)
        content = all
        window.content.addSubview(all)
        if let offset { all.layout(); new.layout(); new.scroll(to: offset, animated: false) }
    }
    private func heading(_ text: String) -> View { let label = Label(text, font: Font(size: 12, weight: 600)); label.isHeading = true; return label }
    private func setTags(_ tags: [String]) { Operations.shared.setTags([(path, tags)], on: window) }

    private func openWith() -> [View] {
        let kind = FileApps.kind(of: path), apps = FileApps.apps(for: kind)
        guard !apps.isEmpty else { return [Rule(), heading(tr("Open With")), Label(tr("No app for this kind of document is installed."), font: Font(size: 11), isSecondary: true, maxLines: 2)] }
        let choice = PopUpButton(apps.map(\.name)) { [weak self] chosen in
            guard let self else { return }
            // Linux keeps this for a kind of document, not for a single one.
            do { try FileApps.setDefault(apps[chosen], for: kind) }
            catch { Alert(tr("The app can’t be changed."), message: error.localizedDescription, style: .warning).show(on: window) }
        }
        choice.accessibilityLabel = tr("Open with")
        return [Rule(), heading(tr("Open With")), choice, Label(tr("Used for all documents of the kind “\(file.kind)”."), font: Font(size: 11), isSecondary: true, maxLines: 2)]
    }

    private func permissions() -> [View] {
        var info = stat()
        guard stat(path, &info) == 0 else { return [] }
        let isMine = info.st_uid == getuid()
        let owner = getpwuid(info.st_uid).map { String(cString: $0.pointee.pw_name) } ?? "\(info.st_uid)"
        let group = getgrgid(info.st_gid).map { String(cString: $0.pointee.gr_name) } ?? "\(info.st_gid)"
        var views: [View] = [Rule(), heading(tr("Sharing & Permissions"))]
        for (name, shift) in [(isMine ? "\(owner) (Me)" : owner, mode_t(6)), (group, 3), ("everyone", 0)] {
            let bits = info.st_mode >> shift & 7, choices = [tr("Read & Write"), tr("Read only"), tr("Write only"), tr("No Access")]
            let now = bits & 6 == 6 ? 0 : bits & 4 != 0 ? 1 : bits & 2 != 0 ? 2 : 3
            let popup = PopUpButton(choices, selected: now) { [weak self] in self?.setRights([6, 4, 2, 0][$0], shift) }
            popup.isEnabled = isMine
            popup.accessibilityLabel = name
            let label = Label(name, font: Font(size: 12))
            views.append(Stack(.horizontal, spacing: 8, [label, Sized(popup, Size(130, 26))]).stretching(label))
        }
        if file.hasSize, isMine {
            let run = Checkbox(tr("Can be run as a program"), state: info.st_mode & 0o111 != 0 ? .on : .off) { [path] isOn in
                var info = stat()
                guard stat(path, &info) == 0 else { return }
                // For those who may read it.
                chmod(path, isOn ? info.st_mode & 0o7777 | (info.st_mode & 0o444) >> 2 : info.st_mode & 0o7777 & ~0o111)
            }
            views.append(run)
        }
        return views
    }
    private func setRights(_ bits: mode_t, _ shift: mode_t) {
        var info = stat()
        guard stat(path, &info) == 0 else { return }
        // A folder that may be read may also be entered.
        let enter: mode_t = file.isFolder ? (bits & 4 != 0 ? 1 : 0) : info.st_mode >> shift & 1
        if chmod(path, info.st_mode & 0o7777 & ~(7 << shift) | (bits | enter) << shift) != 0 {
            Alert(tr("The permissions can’t be changed."), message: String(cString: strerror(errno)) + ".", style: .warning).show(on: window)
            build()
        }
    }

    /// The usual tags as dots that can be switched, and others by name.
    private final class TagRow: View {
        init(_ file: FileEntry, _ change: @escaping ([String]) -> Void) {
            super.init()
            let others = file.tags.filter { !FileTags.usual.contains($0) }
            for tag in FileTags.usual { addSubview(Dot(tag, file.tags.contains(tag)) { change(file.tags.contains(tag) ? file.tags.filter { $0 != tag } : file.tags + [tag]) }) }
            let field = TextField(others.joined(separator: ", "), placeholder: tr("Add other tags…"))
            field.accessibilityLabel = tr("Other Tags")
            field.onSubmit = { text in
                change(file.tags.filter(FileTags.usual.contains) + text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
                return true
            }
            addSubview(field)
        }
        override func naturalSize(forWidth width: Double?) -> Size { Size(width ?? 200, 60) }
        override func layout() {
            for (i, dot) in subviews.dropLast().enumerated() { dot.frame = Rect(Theme.isRightToLeft ? bounds.width - Double(i + 1) * 28 : Double(i) * 28, 0, 24, 24) }
            subviews.last?.frame = Rect(0, 32, bounds.width, 28)
        }
    }
    private final class Dot: PressControl {
        private let tag: String, isOn: Bool, action: () -> Void
        init(_ tag: String, _ isOn: Bool, _ action: @escaping () -> Void) { (self.tag, self.isOn, self.action) = (tag, isOn, action); super.init() }
        override func press() { action() }
        override var ringRadius: Double { 12 }
        override var accessibility: Accessibility? {
            var element = Accessibility(.checkBox, label: tag)
            (element.toggle, element.actions) = (isOn ? .on : .off, [.press])
            return element
        }
        override func draw(_ canvas: Canvas) {
            let r = bounds.insetBy(4)
            canvas.fill(r, radius: r.width / 2, pressed(TagColor.of(tag)!))
            if isOn { canvas.draw(.check, in: r, size: 14, weight: 2.4, Color(1, 1, 1)) }
            drawFocusRing(canvas)
        }
    }
}

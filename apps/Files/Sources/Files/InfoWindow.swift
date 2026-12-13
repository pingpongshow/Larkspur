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
        window = Window(title: "\(Place.folder(file.path).title) Info", size: Size(300, 560), minimumSize: Size(280, 300))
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
        window.title = "\(Place.folder(path).title) Info"
    }
    private func measure() {
        guard file.isFolder else { size = (file.size, 0); return }
        let path = path
        Application.shared.loop.inBackground({ FolderSize.of([path]) }) { [weak self] in self?.size = $0; self?.build() }
    }

    private var content: View?
    private func build() {
        // While someone types, what they type stays.
        if window.focusedView is TextField, content != nil { return }
        let title = Label(Place.folder(path).title, font: Font(size: 14, weight: 700), maxLines: 2)
        let sizeText = size.map { FileSize.text($0.bytes) } ?? "--"
        let icon = BigIcon(file)
        let head = Stack(.horizontal, spacing: 12, [Sized(icon, Size(48, 48)), Stack(.vertical, spacing: 2, [title, Label("Modified: \(Names.date(file.modified))", font: Font(size: 11), isSecondary: true)])])
        var views: [View] = [head.stretching(head.subviews[1]), Rule(), TagRow(file) { [weak self] in self?.setTags($0) }, Rule(), heading("General")]
        func fact(_ name: String, _ value: String) { views.append(FactRow(name, value)) }
        fact("Kind", file.kind)
        fact("Size", size.map { size in "\(sizeText)" + (size.bytes >= 1000 ? " (\(size.bytes.formatted()) bytes)" : "") + (file.isFolder ? size.count == 1 ? ", 1 item" : ", \(size.count.formatted()) items" : "") } ?? "Calculating…")
        fact("Where", (path as NSString).deletingLastPathComponent)
        if file.isLink { fact("Original", (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) ?? "?") }
        if file.created > 0 { fact("Created", Names.date(file.created)) }
        fact("Modified", Names.date(file.modified))
        var space = statvfs()
        if path == "/" || Disks.shared.name(of: path) != nil, statvfs(path, &space) == 0 {
            fact("Capacity", FileSize.text(Int64(clamping: UInt64(space.f_blocks) * UInt64(space.f_frsize))))
            fact("Available", FileSize.text(Int64(clamping: UInt64(space.f_bavail) * UInt64(space.f_frsize))))
        }
        if path != "/" {
            views += [Rule(), heading("Name & Extension")]
            let name = TextField(file.name)
            name.accessibilityLabel = "Name"
            name.onSubmit = { [weak self] new in
                guard let self, new != file.name, !new.isEmpty else { return true }
                Operations.shared.rename(file, to: new, on: window)
                return true
            }
            views.append(name)
        }
        if !file.isFolder, !file.isBroken { views += openWith() }
        views += permissions()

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
        guard !apps.isEmpty else { return [Rule(), heading("Open With"), Label("No app for this kind of document is installed.", font: Font(size: 11), isSecondary: true, maxLines: 2)] }
        let choice = PopUpButton(apps.map(\.name)) { [weak self] chosen in
            guard let self else { return }
            // Linux keeps this for a kind of document, not for a single one.
            do { try FileApps.setDefault(apps[chosen], for: kind) }
            catch { Alert("The app can’t be changed.", message: error.localizedDescription, style: .warning).show(on: window) }
        }
        choice.accessibilityLabel = "Open with"
        return [Rule(), heading("Open With"), choice, Label("Used for all documents of the kind “\(file.kind)”.", font: Font(size: 11), isSecondary: true, maxLines: 2)]
    }

    private func permissions() -> [View] {
        var info = stat()
        guard stat(path, &info) == 0 else { return [] }
        let isMine = info.st_uid == getuid()
        let owner = getpwuid(info.st_uid).map { String(cString: $0.pointee.pw_name) } ?? "\(info.st_uid)"
        let group = getgrgid(info.st_gid).map { String(cString: $0.pointee.gr_name) } ?? "\(info.st_gid)"
        var views: [View] = [Rule(), heading("Sharing & Permissions")]
        for (name, shift) in [(isMine ? "\(owner) (Me)" : owner, mode_t(6)), (group, 3), ("everyone", 0)] {
            let bits = info.st_mode >> shift & 7, choices = ["Read & Write", "Read only", "Write only", "No Access"]
            let now = bits & 6 == 6 ? 0 : bits & 4 != 0 ? 1 : bits & 2 != 0 ? 2 : 3
            let popup = PopUpButton(choices, selected: now) { [weak self] in self?.setRights([6, 4, 2, 0][$0], shift) }
            popup.isEnabled = isMine
            popup.accessibilityLabel = name
            let label = Label(name, font: Font(size: 12))
            views.append(Stack(.horizontal, spacing: 8, [label, Sized(popup, Size(130, 26))]).stretching(label))
        }
        if !file.isFolder, isMine {
            let run = Checkbox("Can be run as a program", state: info.st_mode & 0o111 != 0 ? .on : .off) { [path] isOn in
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
            Alert("The permissions can’t be changed.", message: String(cString: strerror(errno)) + ".", style: .warning).show(on: window)
            build()
        }
    }

    private final class Rule: View {
        override func naturalSize(forWidth width: Double?) -> Size { Size(width ?? 100, 7) }
        override func draw(_ canvas: Canvas) { canvas.fill(Rect(0, 3, bounds.width, 1), theme.separator) }
    }
    private final class FactRow: View {
        private let name: Label, value: Label
        init(_ name: String, _ value: String) {
            self.name = Label(name + ":", font: Font(size: 11), isSecondary: true, alignment: .trailing)
            self.value = Label(value, font: Font(size: 11), maxLines: 3)
            super.init()
            addSubview(self.name)
            addSubview(self.value)
        }
        private let left = 62.0
        override func naturalSize(forWidth width: Double?) -> Size { Size(width ?? 200, value.naturalSize(forWidth: (width ?? 200) - left - 6).height) }
        override func layout() {
            let rtl = Theme.isRightToLeft, right = bounds.width - left - 6
            name.frame = Rect(rtl ? right + 6 : 0, 0, left, 15)
            value.frame = Rect(rtl ? 0 : left + 6, 0, right, bounds.height)
        }
    }
    /// The usual tags as dots that can be switched, and others by name.
    private final class TagRow: View {
        init(_ file: FileEntry, _ change: @escaping ([String]) -> Void) {
            super.init()
            let others = file.tags.filter { !FileTags.usual.contains($0) }
            for tag in FileTags.usual { addSubview(Dot(tag, file.tags.contains(tag)) { change(file.tags.contains(tag) ? file.tags.filter { $0 != tag } : file.tags + [tag]) }) }
            let field = TextField(others.joined(separator: ", "), placeholder: "Add other tags…")
            field.accessibilityLabel = "Other Tags"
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

/// Gives a view in a stack a size of its own.
final class Sized: View {
    private let inside: View, wanted: Size
    init(_ inside: View, _ size: Size) { (self.inside, wanted) = (inside, size); super.init(); addSubview(inside) }
    override func naturalSize(forWidth width: Double?) -> Size { wanted }
    override func layout() { inside.frame = bounds }
}

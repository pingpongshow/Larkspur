import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem
import LarkspurWeb

/// Files that come from sites, into the folder for them.
final class Downloads {
    static let shared = Downloads()
    final class Item {
        let download: WebDownload, started = Date()
        init(_ d: WebDownload) { download = d }
    }
    private(set) var all: [Item] = []
    /// Something about them changed; true while something new began.
    var onChange: [ObjectIdentifier: (Bool) -> Void] = [:]
    static var folder: String {
        let chosen = BrowserSettings.now.downloads
        return chosen.isEmpty || !FileManager.default.fileExists(atPath: chosen) ? UserFolder.downloads.path ?? NSHomeDirectory() : chosen
    }

    /// A name for a file in a folder. It comes from a site, so it must not lead anywhere else.
    static func name(_ wanted: String, in folder: String) -> String {
        var name = wanted.replacingOccurrences(of: "\\", with: "/").split(separator: "/").last.map(String.init) ?? ""
        name = String(name.unicodeScalars.filter { !($0.properties.generalCategory == .control || $0.properties.generalCategory == .format) }.map(Character.init)).trimmingCharacters(in: .whitespaces)
        // It would be hidden, and some of those are read when a terminal opens.
        while name.hasPrefix(".") { name.removeFirst() }
        if name.isEmpty { name = tr("Download") }
        while name.utf8.count > 200 { let end = (name as NSString).pathExtension, start = (name as NSString).deletingPathExtension; name = end.isEmpty || end.utf8.count > 20 ? String(name.dropLast()) : String(start.dropLast()) + "." + end }
        var parts = ((name as NSString).deletingPathExtension, (name as NSString).pathExtension)
        if parts.1 == "gz", (parts.0 as NSString).pathExtension == "tar" { parts = ((parts.0 as NSString).deletingPathExtension, "tar.gz") }
        var i = 2, now = name
        while (try? FileManager.default.attributesOfItem(atPath: folder + "/" + now)) != nil || FileManager.default.fileExists(atPath: folder + "/" + now) { now = "\(parts.0) \(i)" + (parts.1.isEmpty ? "" : "." + parts.1); i += 1 }
        return now
    }
    private var offered: Set<String> = []
    func add(_ d: WebDownload) {
        let folder = Self.folder
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        all.insert(Item(d), at: 0)
        d.onChange = { [weak self, weak d] in
            self?.tell(false)
            if let d, d.isOver, d.problem == nil, Application.shared.activeWindow == nil { Sound.complete.play() }
            // An extension that was downloaded is offered to be added, as it is of no use elsewhere.
            if let d, d.isOver, d.problem == nil, let path = d.path, ExtensionInstaller.endings.dropLast().contains((path as NSString).pathExtension.lowercased()), self?.offered.insert(path).inserted == true {
                ExtensionInstaller.install(path, on: BrowserWindow.front?.window)
            }
        }
        d.save(to: folder + "/" + Self.name(d.name, in: folder))
        tell(true)
    }
    private func tell(_ isNew: Bool) { for f in onChange.values { f(isNew) } }
    func clear() { all.removeAll { $0.download.isOver }; tell(false) }
    func remove(_ item: Item) { all.removeAll { $0 === item }; tell(false) }
    var running: [Item] { all.filter { !$0.download.isOver } }
    /// Of all that come now.
    var progress: Double? { let r = running; return r.isEmpty ? nil : r.map(\.download.progress).reduce(0, +) / Double(r.count) }
}

/// Shows how far they are, in the toolbar.
final class DownloadsButton: View {
    let button = ToolbarButton(.download, tr("Downloads")) {}
    private var value = 0.0, isRunning = false
    override init(frame: Rect = Rect(0, 0, 0, 0)) {
        super.init(frame: frame)
        addSubview(button)
    }
    func update() {
        let p = Downloads.shared.progress
        (value, isRunning) = (p ?? 0, p != nil)
        setNeedsDisplay()
    }
    override func naturalSize(forWidth width: Double?) -> Size { button.naturalSize() }
    override func layout() { button.frame = bounds }
    override func draw(_ canvas: Canvas) {
        guard isRunning else { return }
        let r = Rect(6, bounds.height - 3, bounds.width - 12, 3)
        canvas.fill(r, radius: 1.5, theme.text.opacity(0.15))
        canvas.fill(Rect(r.x, r.y, max(3, r.width * value), 3), radius: 1.5, theme.accent)
    }
}

/// The list of them, below the button.
final class DownloadsList: View {
    private let stack = Stack(.vertical, spacing: 2, alignment: .fill)
    private var count = -1
    override init(frame: Rect = Rect(0, 0, 0, 0)) {
        super.init(frame: frame)
        addSubview(stack)
        update()
    }
    func update() {
        let all = Array(Downloads.shared.all.prefix(8))
        guard all.count != count else { return stack.subviews.forEach { ($0 as? Line)?.update() } }
        count = all.count
        stack.subviews.forEach { $0.removeFromSuperview() }
        if all.isEmpty { stack.addSubview(Label(tr("No downloads yet"), font: Font(size: 13), isSecondary: true, alignment: .center)) }
        for item in all { stack.addSubview(Line(item)) }
        if all.contains(where: { $0.download.isOver }) { stack.addSubview(Stack(.horizontal, insets: Insets(top: 6, left: 0, bottom: 0, right: 0), [Button(tr("Open Folder")) { FilesApp.open([Downloads.folder]) }, Spacer(), Button(tr("Clear")) { Downloads.shared.clear() }])) }
        stack.setNeedsLayout(); setNeedsLayout()
    }
    override func naturalSize(forWidth width: Double?) -> Size { let w = width ?? 340; return Size(w, stack.naturalSize(forWidth: w - 24).height + 20) }
    override func layout() { stack.frame = Rect(12, 10, bounds.width - 24, bounds.height - 20) }

    private final class Line: View {
        private let item: Downloads.Item, name: Label, state = Label("", font: Font(size: 11), isSecondary: true), bar = Bar(), button: ToolbarButton
        init(_ item: Downloads.Item) {
            self.item = item
            name = Label((item.download.path as NSString?)?.lastPathComponent ?? item.download.name, font: Font(size: 13))
            button = ToolbarButton(.cross, tr("Stop")) {}
            super.init()
            for v in [name, state, bar, button] as [View] { addSubview(v) }
            button.action = { [unowned self] in
                let d = self.item.download
                if !d.isOver { d.cancel() } else if d.problem == nil, let path = d.path { FilesApp.show([path]) } else { Downloads.shared.remove(self.item) }
            }
            update()
        }
        func update() {
            let d = item.download, bytes = ByteCountFormatter()
            bytes.countStyle = .file
            state.text = d.problem ?? (d.isOver ? bytes.string(fromByteCount: Int64(d.size)) : d.size > 0 ? tr("\(Int(d.progress * 100)) % of \(bytes.string(fromByteCount: Int64(d.size)))") : tr("Starting…"))
            (bar.isHidden, bar.value) = (d.isOver, d.progress)
            (button.symbol, button.label) = !d.isOver ? (.cross, tr("Stop")) : d.problem == nil ? (.search, tr("Show in Files")) : (.cross, tr("Remove"))
            setNeedsLayout()
        }
        override func naturalSize(forWidth width: Double?) -> Size { Size(width ?? 320, 46) }
        override func layout() {
            let w = bounds.width - 44
            name.frame = Rect(4, 4, w, 18)
            bar.frame = Rect(4, 24, w, 4)
            state.frame = Rect(4, bar.isHidden ? 23 : 29, w, 15)
            button.frame = Rect(bounds.width - 36, 8, 32, 30)
        }
        override var acceptsMouse: Bool { true }
        override func mouseDown(_ event: MouseEvent) {}
        override func mouseUp(_ event: MouseEvent) {
            guard event.clickCount == 2, item.download.isOver, item.download.problem == nil, let path = item.download.path else { return }
            Launcher.openFiles([path])
        }
    }
    private final class Bar: View {
        var value = 0.0 { didSet { if value != oldValue { setNeedsDisplay() } } }
        override var accessibility: Accessibility? { var a = Accessibility(.progress, label: tr("Progress")); a.number = .init(value, 0...1); return a }
        override func draw(_ canvas: Canvas) {
            canvas.fill(bounds, radius: 2, theme.track)
            canvas.fill(Rect(0, 0, max(4, bounds.width * value), bounds.height), radius: 2, theme.accent)
        }
    }
}

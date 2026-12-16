import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Shows what is in a file without opening an app. It follows the selection.
final class QuickPreview {
    private static var current: QuickPreview?
    private weak var pane: FilesPane?
    private let window: Window
    private var file: FileEntry?, content: View?

    static func toggle(for pane: FilesPane) {
        if close(for: pane) { return }
        guard let file = pane.selection.first else { return }
        attempt += 1
        let this = attempt, isSingle = pane.selection.count == 1
        var isOpen = false
        func open(_ size: Size) {
            guard !isOpen, this == attempt, !pane.selection.isEmpty else { return }
            isOpen = true
            current?.window.close()
            current = QuickPreview(pane, size)
        }
        // The window gets the shape of the picture, if that can be told at once.
        guard isSingle, !file.isFolder, Thumbnail.canDraw(file.ending) else { return open(usual) }
        Application.shared.loop.schedule(after: 0.35) { open(usual) }
        let scale = pane.activeView?.base?.scale ?? 1, room = room(at: scale)
        Application.shared.loop.inBackground({ () -> Size? in
            if file.ending == "pdf" { let first = Thumbnail.pages(file.path); return Size(first.width, first.height) }
            return Thumbnail.make(file.path, pixels: Int(max(room.width, room.height) * scale)).map { Size(Double($0.width) / scale, Double($0.height) / scale) }
        }) { shape in
            guard let shape, shape.width > 0, shape.height > 0 else { return open(usual) }
            // A page may grow, a picture is never shown larger than it is.
            let fit = min(file.ending == "pdf" ? 2 : 1, room.width / shape.width, room.height / shape.height)
            open(Size(max(300, (shape.width * fit).rounded()) , max(220, (shape.height * fit).rounded())))
        }
    }
    private static var attempt = 0
    private static let usual = Size(720, 540)
    private static func room(at scale: Double) -> Size {
        let screen = Application.shared.screens.map(\.pixels).filter { $0.width > 0 }.min { $0.height < $1.height } ?? Size(1280, 800)
        return Size(screen.width / scale * 0.7, screen.height / scale * 0.7)
    }
    @discardableResult
    static func close(for pane: FilesPane) -> Bool {
        guard let current, current.pane === pane else { return false }
        current.window.close()
        return true
    }
    static func update(_ pane: FilesPane) { if let current, current.pane === pane { current.show() } }

    private init(_ pane: FilesPane, _ size: Size) {
        self.pane = pane
        // It leaves the keyboard to the files, so that the arrows go on working.
        window = Window(title: "", size: size, minimumSize: Size(300, 220), kind: .panel)
        window.onClose = { if QuickPreview.current === self { QuickPreview.current = nil } }
        show()
    }

    private func show() {
        guard let files = pane?.selection, let first = files.first else { return }
        guard first != file || files.count > 1 else { return }
        file = first
        window.title = files.count > 1 ? tr("\(files.count) Items") : first.title
        content?.removeFromSuperview()
        let view = files.count > 1 ? Facts(files) : Self.view(for: first), all = Filling(view)
        content = all
        window.content.addSubview(all)
    }

    /// The file itself, as large as its place: the picture, the pages, the text,
    /// or else its icon.
    static func picture(for file: FileEntry) -> View {
        let view = view(for: file)
        return view is Facts ? BigIcon(file) : view
    }

    private static func view(for file: FileEntry) -> View {
        let ending = file.ending
        if ending == "pdf", Thumbnail.canDraw(ending) { return Pages(file) }
        if !file.isFolder, Thumbnail.canDraw(ending) { return Picture(file) }
        let kind = FileApps.kind(of: file.path)
        if file.hasSize, kind.hasPrefix("text/") || ["json", "xml", "javascript", "x-shellscript", "toml", "yaml", "x-desktop"].contains(where: { kind.hasSuffix($0) }) { return text(file, isProse: kind == "text/plain" || kind == "text/markdown") }
        return Facts([file])
    }

    private static func text(_ file: FileEntry, isProse: Bool) -> View {
        let most = 1 << 20
        let (view, text) = TextView.scrolling()
        text.allowsEditing = false
        text.font = isProse ? Font(size: 13) : Font(size: 12, family: "monospace")
        text.textInset = Size(18, 14)
        text.accessibilityLabel = file.name
        Application.shared.loop.inBackground({ () -> String in
            guard let handle = FileHandle(forReadingAtPath: file.path) else { return tr("This file can’t be read.") }
            defer { try? handle.close() }
            let data = ((try? handle.read(upToCount: most)) ?? nil) ?? Data()
            return String(decoding: data, as: UTF8.self) + (file.size > most ? "\n…" : "")
        }) { text.text = $0 }
        return view
    }

    private final class Picture: View {
        private let file: FileEntry
        private var image: Image?, pixels = 0, hasFailed = false
        private let spinner = Spinner()
        init(_ file: FileEntry) { self.file = file; super.init(); addSubview(spinner) }
        override func layout() {
            spinner.frame = Rect(bounds.width / 2 - 9, bounds.height / 2 - 9, 18, 18)
            let wanted = Int(max(bounds.width, bounds.height) * (window?.scale ?? 1)).clamped(to: 64...Thumbnail.largest)
            // Larger only, as the window may be changing its size all the time.
            guard bounds.width > 0, wanted > pixels + 32 else { return }
            pixels = wanted + 256
            let path = file.path, size = min(Thumbnail.largest, pixels)
            Application.shared.loop.inBackground({ Thumbnail.make(path, pixels: size) }) { [weak self] new in
                guard let self else { return }
                if let new { image = new } else if image == nil { hasFailed = true }
                spinner.isHidden = true
                setNeedsDisplay()
            }
        }
        override var accessibility: Accessibility? { Accessibility(.image, label: file.name) }
        override func draw(_ canvas: Canvas) {
            if hasFailed {
                let text = TextLayout(tr("This file can’t be shown."), font: Font(size: 13), color: theme.secondaryText)
                return canvas.draw(text, at: Point((bounds.width - text.width) / 2, bounds.height / 2 - 8))
            }
            guard let image else { return }
            let fit = min(1 / (window?.scale ?? 1), bounds.width / Double(image.width), bounds.height / Double(image.height))
            let (w, h) = (Double(image.width) * fit, Double(image.height) * fit)
            canvas.draw(image, in: Rect((bounds.width - w) / 2, (bounds.height - h) / 2, w, h))
        }
    }

    /// A document page by page. Only the pages in view are drawn.
    private final class Pages: View {
        private let scroller: ScrollView
        init(_ file: FileEntry) {
            let sheet = Sheet(file)
            scroller = ScrollView(sheet)
            super.init()
            addSubview(scroller)
            Application.shared.loop.inBackground({ Thumbnail.pages(file.path) }) { [weak scroller] in sheet.count = $0.count; sheet.shape = $0.height / $0.width; scroller?.setNeedsLayout(); sheet.setNeedsLayout() }
        }
        override func layout() { scroller.frame = bounds }

        private final class Sheet: View {
            private let file: FileEntry
            var count = 1, shape = 1.414
            private var pages: [Int: Page] = [:]
            init(_ file: FileEntry) { self.file = file; super.init() }
            private func page(_ i: Int, _ width: Double) -> Rect { let w = min(width - 40, 900); return Rect((width - w) / 2, 16 + Double(i) * (w * shape + 16), w, w * shape) }
            override func naturalSize(forWidth width: Double?) -> Size { let width = width ?? 600; let last = page(max(0, count - 1), width); return Size(width, last.y + last.height + 16) }
            override func layout() { update() }
            override func visibleAreaChanged() { update() }
            private func update() {
                guard let visible = (superview?.superview as? ScrollView)?.visibleRect else { return }
                for i in 0..<count {
                    let r = page(i, bounds.width), isSeen = r.intersects(visible.insetBy(0, -400))
                    if isSeen {
                        let view = pages[i] ?? { let new = Page(file, i + 1); pages[i] = new; addSubview(new); return new }()
                        view.frame = r
                    } else if let old = pages.removeValue(forKey: i) { old.removeFromSuperview() }
                }
            }
        }
        private final class Page: View {
            private let file: FileEntry, number: Int
            private var image: Image?, isAsked = false
            init(_ file: FileEntry, _ number: Int) { self.file = file; self.number = number; super.init() }
            override func layout() {
                guard !isAsked, bounds.height > 0 else { return }
                isAsked = true
                let path = file.path, number = number, pixels = min(Thumbnail.largest, Int(max(bounds.width, bounds.height) * (window?.scale ?? 1)))
                Application.shared.loop.inBackground({ Thumbnail.make(path, pixels: pixels, page: number) }) { [weak self] in self?.image = $0; self?.setNeedsDisplay() }
            }
            override var accessibility: Accessibility? { Accessibility(.image, label: tr("Page \(number)")) }
            override var drawingOutset: Double { 8 }
            override func draw(_ canvas: Canvas) {
                canvas.shadow(bounds.offsetBy(0, 1), radius: 0, blur: 6, Color(0, 0, 0, 0.3))
                canvas.fill(bounds, Color(1, 1, 1))
                if let image { canvas.draw(image, in: bounds) }
            }
        }
    }

    /// For what has nothing to look at: what there is to know about it.
    private final class Facts: View {
        private let files: [FileEntry]
        private let name: Label, text: Label
        private let icon: BigIcon
        init(_ files: [FileEntry]) {
            self.files = files
            let first = files[0]
            icon = BigIcon(first)
            name = Label(files.count == 1 ? first.name : tr("\(files.count) Items"), font: Font(size: 20, weight: 700), maxLines: 3)
            text = Label("", font: Font(size: 13), isSecondary: true, maxLines: 0)
            super.init()
            for view in [icon, name, text] as [View] { addSubview(view) }
            tell(files.contains { !$0.hasSize } ? nil : files.reduce(0) { $0 + $1.size })
            guard files.contains(where: { !$0.hasSize }) else { return }
            let paths = files.map(\.path)
            Application.shared.loop.inBackground({ FolderSize.of(paths) }) { [weak self] in self?.tell($0.bytes, $0.count) }
        }
        private func tell(_ bytes: Int64?, _ count: Int? = nil) {
            var lines: [String] = []
            if files.count == 1 { lines.append(files[0].kind) }
            lines.append(bytes.map { bytes in
                let size = FileSize.text(bytes)
                return count.map { n in tr("\(size), \(n.formatted()) items", one: "\(size), \(n.formatted()) item", count: n) } ?? size
            } ?? tr("Calculating size…"))
            if files.count == 1 { lines.append(tr("Last modified \(Names.date(files[0].modified))")) }
            text.text = lines.joined(separator: "\n")
            setNeedsLayout()
        }
        override func layout() {
            let side = min(200, bounds.width * 0.36, bounds.height - 40), x = 28.0, right = x + side + 24, width = max(60, bounds.width - right - 24)
            icon.frame = Rect(x, (bounds.height - side) / 2, side, side)
            let heights = (name.naturalSize(forWidth: width).height, text.naturalSize(forWidth: width).height), top = (bounds.height - heights.0 - heights.1 - 8) / 2
            name.frame = Rect(right, top, width, heights.0)
            text.frame = Rect(right, top + heights.0 + 8, width, heights.1)
        }
    }
}

/// The picture of a file, as large as its place.
final class BigIcon: View {
    private let file: FileEntry
    private var image: Image?
    init(_ file: FileEntry) { self.file = file; super.init() }
    override func naturalSize(forWidth width: Double?) -> Size { Size(width ?? 64, 64) }
    override func draw(_ canvas: Canvas) {
        let side = min(bounds.width, bounds.height)
        guard side > 0 else { return }
        let found = Icons.shared.image(file.subject, pixels: Int((side * (window?.scale ?? 1)).rounded())) { [weak self] in self?.image = $0; self?.setNeedsDisplay() }
        if let image = image ?? found { canvas.draw(image, in: Rect((bounds.width - side) / 2, (bounds.height - side) / 2, side, side)) }
    }
}

enum FolderSize {
    /// All that is in folders, and how many files and folders that are. Not for
    /// the main thread.
    static func of(_ paths: [String]) -> (bytes: Int64, count: Int) {
        var bytes: Int64 = 0, count = 0, seen: Set<UInt64> = []
        func visit(_ path: String, _ depth: Int) {
            var info = stat()
            guard lstat(path, &info) == 0 else { return }
            if depth > 0 { count += 1 }
            if info.st_mode & S_IFMT == S_IFREG {
                // A file with several names takes its room once.
                if info.st_nlink < 2 || seen.insert(UInt64(info.st_ino)).inserted { bytes += Int64(info.st_size) }
            } else if info.st_mode & S_IFMT == S_IFDIR, depth < 64, let folder = opendir(path) {
                var names: [String] = []
                while let entry = readdir(folder) {
                    let name = withUnsafePointer(to: &entry.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: 256) { String(cString: $0) } }
                    if name != ".", name != ".." { names.append(name) }
                }
                closedir(folder)
                for name in names { visit((path == "/" ? "" : path) + "/" + name, depth + 1) }
            }
        }
        for path in paths { visit(path, 0) }
        return (bytes, count)
    }
}

extension Comparable {
    func clamped(to r: ClosedRange<Self>) -> Self { min(max(self, r.lowerBound), r.upperBound) }
}

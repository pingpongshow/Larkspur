import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// The folders around the one that shows, or around the file that is selected.
final class PathBar: View {
    static let height = 26.0
    weak var owner: Browser?
    private var parts: [Part] = [], shown: [String] = []

    func show(folder: String?, place: Place, selection: [FileEntry]) {
        var paths: [String] = []
        // In a list of files from everywhere, this tells where one is.
        if let path = selection.count == 1 ? selection[0].path : folder {
            var now = path
            while now != "/", !now.isEmpty { paths.insert(now, at: 0); now = AppsFolder.folder(of: now) }
            paths.insert("/", at: 0)
            // The way to a disk or the user's own folder is of no interest.
            let starts = [Place.home] + Disks.shared.all.compactMap(\.mount)
            if let i = paths.lastIndex(where: { starts.contains($0) }) { paths.removeFirst(i) }
        }
        guard paths != shown else { return }
        shown = paths
        for part in parts { part.removeFromSuperview() }
        parts = paths.enumerated().map { Part(self, $1, isFirst: $0 == 0) }
        for part in parts { addSubview(part) }
        setNeedsLayout()
        setNeedsDisplay()
    }
    override func layout() {
        let room = bounds.width - 20
        var widths = parts.map(\.fullWidth)
        // The ones in the middle give way first, down to their icons.
        for i in Array(parts.indices.dropFirst().dropLast()) + [0] + (parts.count > 1 ? [parts.count - 1] : []) {
            let over = widths.reduce(0, +) - room
            if over <= 0 { break }
            widths[i] = max(parts[i].smallWidth, widths[i] - over)
        }
        var x = 10.0
        for (part, width) in zip(parts, widths) {
            part.frame = Rect(Theme.isRightToLeft ? bounds.width - x - width : x, 0, width, bounds.height)
            x += width
        }
    }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, theme.windowBackground)
        canvas.fill(Rect(0, 0, bounds.width, 1), theme.separator)
    }
    override var accessibility: Accessibility? { Accessibility(.list, label: tr("Path")) }

    private final class Part: View {
        private unowned let bar: PathBar
        private let path: String, isFirst: Bool, title: String
        private var image: Image?, isHovered = false
        private var isTarget = false { didSet { setNeedsDisplay() } }
        private var name: (width: Double, color: Color, layout: TextLayout)?
        private let textWidth: Double

        init(_ bar: PathBar, _ path: String, isFirst: Bool) {
            (self.bar, self.path, self.isFirst) = (bar, path, isFirst)
            title = Place.folder(path).title
            textWidth = TextLayout(title, font: Font(size: 11), color: Color(0, 0, 0)).width.rounded(.up) + 1
            super.init()
        }
        private var before: Double { isFirst ? 4 : 18 }
        var fullWidth: Double { before + 20 + textWidth + 4 }
        var smallWidth: Double { before + 20 }

        override func draw(_ canvas: Canvas) {
            let rtl = Theme.isRightToLeft, w = bounds.width
            func at(_ x: Double, _ width: Double) -> Rect { Rect(rtl ? w - x - width : x, 0, width, bounds.height) }
            if isTarget { canvas.fill(at(before - 2, w - before).insetBy(0, 3), radius: 5, theme.accent.opacity(0.3)) }
            if !isFirst { canvas.draw(.forward, in: at(3, 12), size: 10, weight: 1.6, theme.secondaryText.opacity(0.6)) }
            let found = Icons.shared.image(.file(path: path, isFolder: FileEntry(path)?.isFolder ?? true, changed: FileEntry(path)?.modified ?? 0), pixels: Int(16 * (window?.scale ?? 1))) { [weak self] in
                self?.image = $0
                self?.setNeedsDisplay()
            }
            if let image = image ?? found { let r = at(before, 16); canvas.draw(image, in: Rect(r.x, (bounds.height - 16) / 2 + 0.5, 16, 16)) }
            let room = w - before - 22, color = isHovered ? theme.text : theme.secondaryText
            guard room > 12 else { return }
            if name?.width != room || name?.color != color { name = (room, color, Names.fitted(title, font: Font(size: 11), color: color, width: room)) }
            canvas.draw(name!.layout, at: Point(rtl ? 2 : before + 20, (bounds.height - name!.layout.height) / 2 + 0.5))
        }
        override var acceptsMouse: Bool { true }
        override func mouseEntered() { isHovered = true; setNeedsDisplay() }
        override func mouseExited() { isHovered = false; setNeedsDisplay() }
        override func mouseUp(_ event: MouseEvent) { if bounds.contains(event.location) { open() } }
        private func open() {
            if FileEntry(path)?.isFolder == true { bar.owner?.go(to: .folder(path)) } else { bar.owner?.show([path]) }
        }
        override func menu(for event: MouseEvent) -> Menu? {
            Menu([MenuItem(tr("Open")) { [self] in open() }, MenuItem(tr("Open in New Window")) { [path] in if FileEntry(path)?.isFolder == true { Browser.open(.folder(path)) } else { Browser.open(.folder(AppsFolder.folder(of: path)), selecting: [path]) } },
                  .separator, MenuItem(tr("Copy “\(title)” as Pathname")) { [path] in Clipboard.shared.copy(path) }, MenuItem(tr("Get Info")) { [path] in InfoWindow.show([path]) }])
        }
        // Files can be put into any of the folders.
        override var dropCanCopyOrMove: Bool { true }
        override func dropMoved(_ drop: Drop) -> Drop.Operation {
            let operation = drop.hasFiles && FileEntry(path)?.isFolder == true ? ItemsView.operation(for: drop, into: path) : .none
            isTarget = operation != .none
            return operation
        }
        override func dropExited() { isTarget = false }
        override func dropped(_ files: [String], _ drop: Drop) { isTarget = false; bar.owner?.drop(files, into: path, drop.operation) }
        override var accessibility: Accessibility? {
            var element = Accessibility(.listItem, label: title)
            element.actions = [.press]
            return element
        }
        override func accessibilityPress() { open() }
    }
}

/// How many files there are, and the room that is left for more.
final class StatusBar: View {
    static let height = 24.0
    weak var owner: Browser?
    private let label = Label("", font: Font(size: 11), isSecondary: true, alignment: .center)
    private let slider: Slider

    init() {
        // Equal steps look equal, whether the icons are small or large.
        slider = Slider(log2(FilesSettings.now.iconSize), in: 5...8) { new in FilesSettings.change { $0.iconSize = (exp2(new) / 2).rounded() * 2 } }
        super.init()
        slider.accessibilityLabel = tr("Icon Size")
        addSubview(label)
        addSubview(slider)
    }
    func show(count: Int, selection: [FileEntry], folder: String?, showsSlider: Bool) {
        slider.isHidden = !showsSlider
        let size = log2(FilesSettings.now.iconSize)
        if abs(slider.value - size) > 0.05 { slider.set(size) }
        let all = count.formatted(), chosen = selection.count.formatted()
        var text = tr("\(all) items", one: "\(all) item", count: count)
        if !selection.isEmpty {
            text = tr("\(chosen) of \(all) selected", one: "\(chosen) of \(all) selected", count: selection.count)
            let files = selection.filter(\.hasSize)
            if !files.isEmpty { text += ", " + FileSize.text(files.reduce(0) { $0 + $1.size }) }
        }
        var space = statvfs()
        if let folder, statvfs(folder, &space) == 0, space.f_blocks > 0 {
            let free = FileSize.text(Int64(clamping: UInt64(space.f_bavail) * UInt64(space.f_frsize)))
            text += ", " + tr("\(free) available", context: "space")
        }
        label.text = text
    }
    override func layout() {
        let room = slider.isHidden ? 12.0 : 110
        label.frame = Rect(room, ((bounds.height - 14) / 2).rounded(), bounds.width - 2 * room, 15)
        slider.frame = Rect(Theme.isRightToLeft ? 12 : bounds.width - 102, 1, 90, 22)
    }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, theme.windowBackground)
        if owner == nil || !FilesSettings.now.showsPathBar { canvas.fill(Rect(0, 0, bounds.width, 1), theme.separator) }
    }
}

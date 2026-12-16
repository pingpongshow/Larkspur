import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// One file large, and all of them in a strip below it to choose from.
final class GalleryView: View {
    let strip = Filmstrip()
    let scroller: ScrollView
    private let stage = Stage()

    override init(frame: Rect = Rect(0, 0, 0, 0)) {
        scroller = ScrollView(strip)
        super.init(frame: frame)
        scroller.fitsWidth = false
        scroller.background = { $0.windowBackground }
        addSubview(stage)
        addSubview(scroller)
    }
    /// The selection changed, or the files did.
    func update() { stage.show(strip.selectedIndexes.first.map { strip.items[$0].file }) }
    override func layout() {
        let strip = Filmstrip.height
        stage.frame = Rect(0, 0, bounds.width, max(0, bounds.height - strip))
        scroller.frame = Rect(0, bounds.height - strip, bounds.width, strip)
    }
    override func draw(_ canvas: Canvas) {
        canvas.fill(Rect(0, 0, bounds.width, bounds.height - Filmstrip.height), theme.fieldBackground)
        canvas.fill(Rect(0, bounds.height - Filmstrip.height, bounds.width, 1 / (window?.scale ?? 1)), theme.separator)
    }

    /// The file that is chosen, with its name and kind below it.
    private final class Stage: View {
        private var path: String?
        private var picture: View?
        private let name = Label("", font: Font(size: 15, weight: 600), maxLines: 2)
        private let detail = Label("", font: Font(size: 12), isSecondary: true)

        override init(frame: Rect = Rect(0, 0, 0, 0)) {
            super.init(frame: frame)
            (name.alignment, detail.alignment) = (.center, .center)
            addSubview(name)
            addSubview(detail)
        }
        func show(_ file: FileEntry?) {
            guard file?.path != path || file == nil && picture != nil else { return }
            path = file?.path
            picture?.removeFromSuperview()
            picture = file.map(QuickPreview.picture(for:))
            if let picture { addSubview(picture) }
            name.text = file?.title ?? ""
            detail.text = file.map { file in file.hasSize ? "\(file.kind) – \(FileSize.text(file.size))" : file.kind } ?? ""
            setNeedsLayout()
        }
        override func layout() {
            let width = max(40, bounds.width - 48), heights = (name.naturalSize(forWidth: width).height, detail.naturalSize(forWidth: width).height)
            let bottom = bounds.height - 16 - heights.1 - 4 - heights.0
            name.frame = Rect(24, bottom, width, heights.0)
            detail.frame = Rect(24, bottom + heights.0 + 4, width, heights.1)
            picture?.frame = Rect(24, 20, width, max(0, bottom - 32))
        }
    }
}

/// The files side by side as small pictures, without names.
final class Filmstrip: ItemsView {
    static let height = 96.0
    private let cell = 72.0
    override var contentInset: Double { 12 }
    override var nameAlignment: TextAlignment { .center }
    override var contentHeight: Double { Self.height }
    override func naturalSize(forWidth width: Double?) -> Size { Size(2 * contentInset + Double(items.count) * cell, Self.height) }
    private var top: Double { ((Self.height - cell) / 2).rounded() }

    override func rect(of index: Int) -> Rect {
        let x = contentInset + Double(index) * cell
        return Rect(Theme.isRightToLeft ? bounds.width - x - cell : x, top, cell, cell)
    }
    override func indexes(in r: Rect) -> Range<Int> {
        var (low, high) = (r.x, r.x + r.width)
        if Theme.isRightToLeft { (low, high) = (bounds.width - high, bounds.width - low) }
        let first = Int(((low - contentInset) / cell).rounded(.down)), last = Int(((high - contentInset) / cell).rounded(.up))
        return max(0, first)..<max(0, max(first, last))
    }
    override func grips(of index: Int) -> [Rect] { [Rect(4, 4, cell - 8, cell - 8)] }
    /// A new name is typed below the picture.
    override func nameRect(of index: Int) -> Rect { let r = rect(of: index); return Rect(r.x - 40, r.y + r.height - 22, r.width + 80, 20) }
    override func draw(_ index: Int, in view: ItemView, on canvas: Canvas) {
        if view.isSelected || view.isTarget {
            canvas.fill(Rect(2, 2, cell - 4, cell - 4), radius: 10, view.isSelected && hasKeyboard || view.isTarget ? theme.accent.opacity(0.32) : theme.text.opacity(0.12))
        }
        view.drawIcon(canvas, in: Rect(10, 10, cell - 20, cell - 20))
        let tags = view.item.file.tags
        if !tags.isEmpty { TagColor.draw(tags, x: cell / 2 - TagColor.width(tags) / 2, middle: cell - 6, around: theme.windowBackground, on: canvas) }
    }
    override func neighbor(of index: Int, _ key: Key) -> Int? {
        let forward = (key == .right) != Theme.isRightToLeft
        switch key {
        case .left, .right: return forward ? (index + 1 < items.count ? index + 1 : nil) : (index > 0 ? index - 1 : nil)
        default: return nil
        }
    }
}

/// Beside the files: the one that is chosen, large, with what is known about it.
final class PreviewPane: View {
    static let width = 272.0
    private var paths: [String] = []
    private var picture: View?
    private let name = Label("", font: Font(size: 15, weight: 700), maxLines: 3)
    private let kind = Label("", font: Font(size: 12), isSecondary: true)
    private let heading = Label(tr("Information"), font: Font(size: 13, weight: 600))
    private var rows: [(Label, Label)] = []
    private var sizeWork = 0

    override init(frame: Rect = Rect(0, 0, 0, 0)) {
        super.init(frame: frame)
        for view in [name, kind, heading] { addSubview(view) }
    }
    /// The files that are chosen, or else the folder they are in.
    func show(_ files: [FileEntry]) {
        let new = files.map(\.path)
        guard new != paths || files.isEmpty && picture != nil else { return }
        paths = new
        picture?.removeFromSuperview()
        picture = nil
        for (a, b) in rows { a.removeFromSuperview(); b.removeFromSuperview() }
        rows = []
        sizeWork += 1
        guard let first = files.first else {
            (name.text, kind.text, heading.isHidden) = ("", "", true)
            return setNeedsLayout()
        }
        let one = files.count == 1
        picture = one ? QuickPreview.picture(for: first) : BigIcon(first)
        addSubview(picture!)
        name.text = one ? first.title : tr("\(files.count) Items")
        heading.isHidden = false
        var facts: [(String, String)] = []
        if one {
            kind.text = first.hasSize ? "\(first.kind) – \(FileSize.text(first.size))" : first.kind
            if first.created > 0 { facts.append((tr("Created"), Names.date(first.created))) }
            facts.append((tr("Modified"), Names.date(first.modified)))
            if !first.tags.isEmpty { facts.append((tr("Tags"), first.tags.joined(separator: ", "))) }
        } else {
            kind.text = ""
        }
        facts.append((tr("Size"), files.allSatisfy(\.hasSize) ? FileSize.text(files.reduce(0) { $0 + $1.size }) : tr("Calculating size…")))
        for (title, value) in facts {
            let pair = (Label(title, font: Font(size: 12), isSecondary: true), Label(value, font: Font(size: 12), maxLines: 2))
            pair.1.alignment = .trailing
            addSubview(pair.0)
            addSubview(pair.1)
            rows.append(pair)
        }
        if !files.allSatisfy(\.hasSize) {
            let work = sizeWork
            Application.shared.loop.inBackground({ FolderSize.of(new) }) { [weak self] found in
                guard let self, work == sizeWork, let size = rows.last?.1 else { return }
                size.text = FileSize.text(found.bytes)
                setNeedsLayout()
            }
        }
        setNeedsLayout()
    }
    override func layout() {
        let x = 20.0, width = max(40, bounds.width - 2 * x)
        var y = 16.0
        let side = min(width, max(80, bounds.height * 0.4))
        picture?.frame = Rect(x, y, width, side)
        y += side + 14
        for label in [name, kind] where !label.text.isEmpty {
            let height = label.naturalSize(forWidth: width).height
            label.frame = Rect(x, y, width, height)
            y += height + 2
        }
        y += 14
        heading.frame = Rect(x, y, width, heading.naturalSize(forWidth: width).height)
        y += heading.frame.height + 8
        for (title, value) in rows {
            let left = min(110, title.naturalSize(forWidth: nil).width), height = max(title.naturalSize(forWidth: left).height, value.naturalSize(forWidth: width - left - 8).height)
            title.frame = Rect(x, y, left, height)
            value.frame = Rect(x + left + 8, y, width - left - 8, height)
            y += height + 6
        }
    }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, theme.windowBackground)
        let line = 1 / (window?.scale ?? 1)
        canvas.fill(Rect(Theme.isRightToLeft ? bounds.width - line : 0, 0, line, bounds.height), theme.separator)
        if paths.isEmpty {
            var cache = CachedText()
            cache.draw(tr("No Selection"), in: Rect(16, bounds.height / 2 - 10, bounds.width - 32, 20), font: Font(size: 13), color: theme.secondaryText, alignment: .center, on: canvas)
        }
    }
}

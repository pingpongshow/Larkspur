import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

enum TagColor {
    static func of(_ tag: String) -> Color? {
        let colors: [UInt32] = [0xFF5B52, 0xF89B2B, 0xF4C93A, 0x4FBF62, 0x3F8DF5, 0xAE63D8, 0x8E8E95]
        return FileTags.usual.firstIndex(of: tag).map { Color(hex: colors[$0]) }
    }
    /// Draws up to three dots that overlap, the first one in front. `x` is where
    /// they begin.
    static func draw(_ tags: [String], x: Double, middle y: Double, around: Color, on canvas: Canvas) {
        for (i, tag) in tags.prefix(3).enumerated().reversed() {
            let r = Rect(x + Double(i) * 5, y - 4.5, 9, 9)
            canvas.fill(r.insetBy(-1), radius: 5.5, around)
            if let color = of(tag) { canvas.fill(r, radius: 4.5, color) }
            else { canvas.stroke(r.insetBy(0.6), radius: 4, width: 1.2, Theme.current.secondaryText) }
        }
    }
    static func width(_ tags: [String]) -> Double { tags.isEmpty ? 0 : 9 + Double(min(3, tags.count) - 1) * 5 + 5 }
}

enum Names {
    /// Cuts what does not fit out of the middle, so that the ending stays.
    static func fitted(_ name: String, font: Font = Font(size: 13), color: Color, width: Double, lines: Int = 1, alignment: TextAlignment = .leading) -> TextLayout {
        func lay(_ text: String) -> TextLayout { TextLayout(control: text, font: font, color: color, alignment: alignment, maxLines: lines, maxWidth: max(1, width)) }
        let whole = lay(name)
        guard whole.isTruncated else { return whole }
        let letters = Array(name)
        var low = 1, high = letters.count - 1, best = whole
        while low <= high {
            let kept = (low + high) / 2, tail = min(kept / 2, max(6, kept / 3))
            let new = lay(String(letters.prefix(kept - tail)) + "…" + String(letters.suffix(tail)))
            if new.isTruncated { high = kept - 1 } else { best = new; low = kept + 1 }
        }
        return best
    }
    static func date(_ seconds: Double) -> String {
        guard seconds != 0 else { return "--" }
        let now = RegionSettings.store.settings
        if dates?.region != now {
            let format = DateFormatter()
            (format.locale, format.dateStyle, format.timeStyle, format.doesRelativeDateFormatting) = (now.locale, .medium, .short, true)
            dates = (now, format)
        }
        return dates!.format.string(from: Date(timeIntervalSince1970: seconds))
    }
    private static var dates: (region: RegionSettings, format: DateFormatter)?
}

extension ItemView {
    /// The name laid out for a width, made anew only if something changed.
    func nameLayout(width: Double, color: Color, lines: Int = 1, alignment: TextAlignment = .leading) -> TextLayout {
        let text = item.file.title
        if let name, name.text == text, name.width == width, name.color == color { return name.layout }
        let layout = Names.fitted(text, color: color, width: width, lines: lines, alignment: alignment)
        name = (text, width, layout, color)
        return layout
    }
    /// The picture with what it says about the file: a link, or cut out.
    func drawIcon(_ canvas: Canvas, in r: Rect) {
        let file = item.file
        let isFaint = file.isHidden || Operations.shared.isCut(file.path)
        if let image = icon(points: max(r.width, r.height)) { canvas.draw(image, in: r, opacity: isFaint ? 0.5 : 1) }
        guard file.isLink else { return }
        let side = max(7, (r.width * 0.3).rounded()), badge = Rect(r.x + r.width * 0.04, r.y + r.height * 0.92 - side, side, side)
        canvas.fill(badge, radius: side * 0.26, Color(1, 1, 1, 0.95))
        canvas.stroke(badge, radius: side * 0.26, width: 0.5, Color(0, 0, 0, 0.25))
        canvas.draw(Symbol(path: "M5 15 C5 9 9 7.5 14.5 7.5 M11 3.8 L15 7.5 L11 11.2"), in: badge, size: side * 0.95, weight: file.isBroken ? 1.6 : 2,
                    Color(hex: file.isBroken ? 0xD0342C : 0x3B3F47))
    }
}

/// Large pictures in rows, with the names below them.
class IconsView: ItemsView {
    /// In points.
    var iconSize = 64.0 { didSet { if iconSize != oldValue { resized() } } }
    private let gap = 4.0, label = 36.0
    final var cell: Size { Size(max(iconSize + 28, 104), iconSize + 10 + label + gap) }
    private var columns = 1, stride = 104.0
    override var contentInset: Double { 10 }
    override var nameAlignment: TextAlignment { .center }

    // What lies on a picture looks different.
    func nameColor(_ file: FileEntry) -> Color { file.isHidden ? theme.secondaryText : theme.text }
    /// Behind a selected icon, and behind its name while the keyboard is elsewhere.
    var iconMark: Color { theme.text.opacity(0.10) }
    var nameMark: Color { theme.text.opacity(0.13) }
    /// Around the dots of tags.
    var dotEdge: Color { theme.fieldBackground }
    /// `isPlain` if nothing is behind the name.
    func drawName(on canvas: Canvas, isPlain: Bool, _ body: () -> Void) { body() }
    func drawIcon(of view: ItemView, in r: Rect, on canvas: Canvas) { view.drawIcon(canvas, in: r) }

    private func arrange(_ width: Double) {
        let room = max(cell.width, width - 2 * contentInset)
        columns = max(1, Int(room / cell.width))
        // With few files they stay together instead of spreading out.
        stride = min(room / Double(columns), cell.width * 1.5)
    }
    private func resized() {
        // What was in the middle stays there.
        scroller?.setNeedsLayout()
        setNeedsLayout()
        setNeedsDisplay()
        redrawAll()
    }
    override func naturalSize(forWidth width: Double?) -> Size { arrange(width ?? bounds.width); return super.naturalSize(forWidth: width) }
    override func layout() { arrange(bounds.width); super.layout() }
    override var contentHeight: Double { 2 * contentInset + Double((items.count + columns - 1) / columns) * cell.height }

    override func rect(of index: Int) -> Rect {
        let column = Double(index % columns), x = contentInset + (column * stride).rounded()
        let width = ((column + 1) * stride).rounded() - (column * stride).rounded()
        return Rect(Theme.isRightToLeft ? bounds.width - x - width : x, contentInset + Double(index / columns) * cell.height, width, cell.height - gap)
    }
    override func indexes(in r: Rect) -> Range<Int> {
        let first = Int(((r.y - contentInset) / cell.height).rounded(.down)), last = Int(((r.y + r.height - contentInset) / cell.height).rounded(.up))
        return max(0, first) * columns..<max(0, max(first, last)) * columns
    }
    private func iconRect(_ width: Double) -> Rect { Rect(((width - iconSize) / 2).rounded(), 4, iconSize, iconSize) }
    private var nameY: Double { iconSize + 9 }
    /// Where the lines of a name are in its cell.
    private func lines(_ index: Int, _ view: ItemView?) -> [Rect] {
        let width = rect(of: index).width, dots = TagColor.width(items[index].file.tags)
        guard let layout = view?.name?.layout else { return [Rect(width / 2 - 36, nameY, 72, 17)] }
        return layout.rects(for: 0..<10_000).map { $0.offsetBy(6 + dots / 2, nameY) }
    }
    override func grips(of index: Int) -> [Rect] {
        [iconRect(rect(of: index).width).insetBy(-4)] + lines(index, view(index)).map { $0.insetBy(-4, 0) }
    }
    override func nameRect(of index: Int) -> Rect {
        let r = rect(of: index), all = lines(index, view(index)).reduce(Rect(0, 0, 0, 0)) { $0.union($1) }
        return all.offsetBy(r.x, r.y).insetBy(-4, -1)
    }

    override func draw(_ index: Int, in view: ItemView, on canvas: Canvas) {
        let file = view.item.file, width = view.bounds.width, icon = iconRect(width)
        let isMarked = view.isSelected || view.isTarget, isStrong = view.isSelected && hasKeyboard || view.isTarget
        if isMarked { canvas.fill(icon.insetBy(-5, -4), radius: 8, iconMark) }
        drawIcon(of: view, in: icon, on: canvas)
        guard !view.isRenamed else { return }
        let dots = TagColor.width(file.tags), color = isStrong ? theme.onAccent : nameColor(file)
        let layout = view.nameLayout(width: width - 12 - dots, color: color, lines: 2, alignment: .center), lines = lines(index, view)
        if isMarked { for line in lines { canvas.fill(line.insetBy(-5, -0.5), radius: 4.5, isStrong ? theme.accent : nameMark) } }
        drawName(on: canvas, isPlain: !isMarked) { canvas.draw(layout, at: Point(6 + dots / 2, nameY)) }
        if let first = lines.first, dots > 0 {
            TagColor.draw(file.tags, x: first.x - dots - (isMarked ? 4 : 0), middle: first.y + first.height / 2, around: dotEdge, on: canvas)
        }
    }

    override func neighbor(of index: Int, _ key: Key) -> Int? {
        let column = index % columns, forward = (key == .right) != Theme.isRightToLeft
        switch key {
        case .up: return index >= columns ? index - columns : nil
        case .down:
            // The last row may be shorter.
            if index + columns < items.count { return index + columns }
            return index / columns < (items.count - 1) / columns ? items.count - 1 : nil
        case .left, .right: return forward ? (column + 1 < columns && index + 1 < items.count ? index + 1 : nil) : column > 0 ? index - 1 : nil
        default: return nil
        }
    }
}

/// Rows with the most important facts. Folders unfold in place.
final class RowsView: ItemsView {
    enum Column: String, CaseIterable, Codable {
        case name, folder, modified, created, size, kind, tags
        var title: String {
            switch self {
            case .name: tr("Name")
            case .modified: tr("Date Modified")
            case .created: tr("Date Created")
            case .size: tr("Size")
            case .kind: tr("Kind")
            case .tags: tr("Tags")
            case .folder: tr("Where")
            }
        }
        var key: FileOrder.Key { FileOrder.Key(rawValue: rawValue)! }
        var width: Double { switch self { case .name: 260; case .modified, .created: 176; case .size: 84; case .kind: 140; case .tags: 120; case .folder: 150 } }
    }
    let columns: [Column], places: ColumnLayout
    var onUnfold: (_ path: String, _ isExpanded: Bool, _ all: Bool) -> Void = { _, _, _ in }
    private let height = 24.0, margin = 10.0, indent = 18.0

    init(_ columns: [Column], widths: [String: Double]) {
        self.columns = columns
        places = ColumnLayout(columns.map {
            TableColumn($0.title, width: widths[$0.rawValue] ?? $0.width, minimumWidth: $0 == .name ? 160 : 50, alignment: $0 == .size ? .trailing : .leading,
                        isFlexible: $0 == .name, canSort: true) { _ in "" }
        })
        super.init()
    }

    override var contentInset: Double { 5 }
    override var canUnfold: Bool { true }
    override func unfold(_ index: Int, _ isExpanded: Bool, all: Bool) { onUnfold(items[index].file.path, isExpanded, all) }
    override func naturalSize(forWidth width: Double?) -> Size { Size(width ?? places.width, contentHeight) }
    override func layout() { super.layout(); setNeedsDisplay() }
    override var contentHeight: Double { Double(items.count) * height + 2 * contentInset }
    override func rect(of index: Int) -> Rect { Rect(0, contentInset + Double(index) * height, bounds.width, height) }
    override func indexes(in r: Rect) -> Range<Int> {
        let first = max(0, Int(((r.y - contentInset) / height).rounded(.down)))
        return first..<max(first, Int(((r.y + r.height - contentInset) / height).rounded(.up)))
    }
    /// A column's text in a row.
    private func cell(_ column: Int) -> Rect {
        let (x, width) = places.place(column), rtl = Theme.isRightToLeft
        let before = column == 0 ? margin + 22 : 10, after = column == columns.count - 1 ? margin + 6 : 6
        return Rect(x + (rtl ? after : before), 0, max(0, width - before - after), height)
    }
    private func nameCell(_ level: Int) -> (icon: Rect, text: Rect) {
        let all = cell(0), shift = Double(level) * indent + 24, rtl = Theme.isRightToLeft
        return (Rect(rtl ? all.x + all.width - shift + 4 : all.x + shift - 24, 3, 18, 18), Rect(rtl ? all.x : all.x + shift, 0, max(0, all.width - shift), height))
    }
    override func triangle(of index: Int) -> Rect {
        let icon = nameCell(items[index].level).icon, r = rect(of: index)
        return Rect(Theme.isRightToLeft ? icon.x + icon.width + 1 : icon.x - 20, r.y, 19, height)
    }
    override func nameRect(of index: Int) -> Rect {
        let text = nameCell(items[index].level).text, r = rect(of: index), file = items[index].file
        let width = min(text.width - TagColor.width(file.tags), (view(index)?.name?.layout.width ?? 100) + 4)
        return Rect(Theme.isRightToLeft ? text.x + text.width - width : text.x, r.y, width, height)
    }
    /// Beside the name a drag selects more rows.
    override func canDrag(_ index: Int, at p: Point) -> Bool {
        let icon = nameCell(items[index].level).icon, r = rect(of: index)
        return nameRect(of: index).union(icon.offsetBy(r.x, r.y)).contains(p)
    }
    override func grips(of index: Int) -> [Rect] { [Rect(margin, 0, bounds.width - 2 * margin, height)] }

    override func draw(_ canvas: Canvas) {
        // The stripes go on below the last file.
        let seen = visible, first = max(0, Int((seen.y - contentInset) / height)), last = Int((seen.y + seen.height) / height) + 1
        for i in first...max(first, last) where i % 2 == 1 { canvas.fill(Rect(margin, contentInset + Double(i) * height, bounds.width - 2 * margin, height), radius: 5, theme.text.opacity(0.035)) }
        super.draw(canvas)
    }
    override func draw(_ index: Int, in view: ItemView, on canvas: Canvas) {
        let item = view.item, file = item.file, isStrong = view.isSelected && hasKeyboard
        let color = isStrong ? theme.onAccent : file.isHidden ? theme.secondaryText : theme.text
        if view.isSelected {
            // Neighbours that are selected too join up.
            let up = index > 0 && selection.contains(items[index - 1].file.path), down = index + 1 < items.count && selection.contains(items[index + 1].file.path)
            canvas.clipped(to: view.bounds) {
                canvas.fill(Rect(margin, up ? -8 : 0, bounds.width - 2 * margin, height + (up ? 8 : 0) + (down ? 8 : 0)), radius: 5, isStrong ? theme.accent : theme.inactiveSelection)
            }
        }
        if view.isTarget { canvas.stroke(Rect(margin, 0, bounds.width - 2 * margin, height).insetBy(1), radius: 5, width: 2, theme.accent) }
        let (icon, text) = nameCell(item.level)
        if file.isFolder, !view.isDragged {
            let r = triangle(of: index), symbol = item.isExpanded ? Symbol.chevronDown : .forward
            canvas.draw(symbol, in: Rect(r.x, 0, r.width, height), size: 12, weight: 2, isStrong ? theme.onAccent : theme.secondaryText)
        }
        view.drawIcon(canvas, in: icon)
        let dots = TagColor.width(file.tags)
        if !view.isRenamed {
            let layout = view.nameLayout(width: text.width - dots, color: color)
            canvas.draw(layout, at: Point(text.x + (Theme.isRightToLeft ? dots : 0), (height - layout.height) / 2))
        }
        TagColor.draw(file.tags, x: Theme.isRightToLeft ? text.x : text.x + text.width - dots + 5, middle: height / 2, around: isStrong ? theme.onAccent : theme.fieldBackground, on: canvas)
        guard !view.isDragged else { return }
        if view.texts.count != columns.count { view.texts = columns.map { _ in CachedText() } }
        for (i, column) in columns.enumerated().dropFirst() {
            view.texts[i].draw(text_(column, view), in: cell(i), font: Font(size: 12), color: isStrong ? theme.onAccent : theme.secondaryText,
                               alignment: column == .size ? .trailing : .leading, on: canvas)
        }
    }
    private func text_(_ column: Column, _ view: ItemView) -> String {
        if let known = view.facts[column] { return known }
        let file = view.item.file
        let text = switch column {
        case .name: file.title
        case .modified: Names.date(file.modified)
        case .created: Names.date(file.created)
        case .size: file.hasSize ? FileSize.text(file.size) : "--"
        case .kind: file.kind
        case .tags: file.tags.joined(separator: ", ")
        case .folder: FileEntry.place(file.folder)
        }
        view.facts[column] = text
        return text
    }
    override func neighbor(of index: Int, _ key: Key) -> Int? { key == .up ? index - 1 : key == .down ? index + 1 : nil }

    /// As wide as the longest text that shows now.
    func fit(_ column: Int) {
        let font = Font(size: 12), texts = indexes(in: visible).clamped(to: 0..<items.count).compactMap { view($0) }.map { text_(columns[column], $0) }
        let widest = texts.map { TextLayout($0, font: font, color: theme.text).width }.max() ?? 0
        places.columns[column].width = max(places.columns[column].minimumWidth, widest.rounded(.up) + (column == columns.count - 1 ? 28 : 18))
    }
}

/// The files of one folder in the column view.
final class ColumnRows: ItemsView {
    private let height = 24.0, margin = 6.0
    override var contentInset: Double { 6 }
    override var contentHeight: Double { Double(items.count) * height + 2 * contentInset }
    override func rect(of index: Int) -> Rect { Rect(margin, contentInset + Double(index) * height, max(0, bounds.width - 2 * margin), height) }
    override func indexes(in r: Rect) -> Range<Int> {
        let first = max(0, Int(((r.y - contentInset) / height).rounded(.down)))
        return first..<max(first, Int(((r.y + r.height - contentInset) / height).rounded(.up)))
    }
    private func text(_ file: FileEntry, _ width: Double) -> Rect {
        let after = file.isFolder ? 18.0 : 6, dots = TagColor.width(file.tags), rtl = Theme.isRightToLeft
        return Rect(rtl ? after + dots : 30, 0, max(0, width - 30 - after - dots), height)
    }
    override func nameRect(of index: Int) -> Rect { let r = rect(of: index); return text(items[index].file, r.width).offsetBy(r.x, r.y) }
    override func draw(_ index: Int, in view: ItemView, on canvas: Canvas) {
        let file = view.item.file, isStrong = view.isSelected && hasKeyboard, rtl = Theme.isRightToLeft, width = view.bounds.width
        if view.isSelected { canvas.fill(view.bounds, radius: 5, isStrong ? theme.accent : theme.inactiveSelection) }
        if view.isTarget { canvas.stroke(view.bounds.insetBy(1), radius: 5, width: 2, theme.accent) }
        view.drawIcon(canvas, in: Rect(rtl ? width - 24 : 6, 3, 18, 18))
        let text = text(file, width), color = isStrong ? theme.onAccent : file.isHidden ? theme.secondaryText : theme.text
        if !view.isRenamed {
            let layout = view.nameLayout(width: text.width, color: color)
            canvas.draw(layout, at: Point(text.x, (height - layout.height) / 2))
        }
        TagColor.draw(file.tags, x: rtl ? text.x - TagColor.width(file.tags) + 2 : text.x + text.width + 3, middle: height / 2,
                      around: isStrong ? theme.onAccent : theme.fieldBackground, on: canvas)
        if file.isFolder, !view.isDragged {
            canvas.draw(.forward, in: Rect(rtl ? 2 : width - 18, 0, 14, height), size: 11, weight: 1.8, isStrong ? theme.onAccent : theme.secondaryText.opacity(0.7))
        }
    }
    override func neighbor(of index: Int, _ key: Key) -> Int? { key == .up ? index - 1 : key == .down ? index + 1 : nil }
}

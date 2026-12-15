import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// The contents of a folder, opened from the Dock.
final class StackPanel {
    private var panel: FloatingPanel!
    private let content: StackContent

    init(_ stack: DockSettings.Stack, _ files: [FolderItem], style: DockSettings.Stack.Style, off rect: Rect, of view: View, edge: ScreenEdge, screen: Size,
         onClose: @escaping () -> Void) {
        let size: Size, shown: View
        if style == .fan {
            // The icon of the stack is where it starts, so make room for it.
            let fan = FanView(files, room: rect.y + 4000)
            (content, shown, size) = (fan, fan, fan.wanted)
        } else {
            let across = 5.0, cell = GridView.cell
            let columns = edge == .bottom ? min(across + 2, max(across, (Double(files.count + 1) / 4).rounded(.up))) : across
            let grid = GridView(files, columns: Int(columns))
            let rows = min(4.4, (Double(files.count + 1) / columns).rounded(.up))
            let scroll = ScrollView(grid)
            scroll.contentInsets = Insets(12)
            (content, shown) = (grid, scroll)
            size = Size(columns * cell.width + 24, rows * cell.height + 24)
        }
        panel = FloatingPanel(shown, size: size, off: rect, of: view, edge: edge, isTransparent: style == .fan, onClose: onClose)
        content.open = { [weak self] file in
            self?.panel.close()
            Launcher.openFiles([file?.path ?? stack.path])
        }
        panel.onKeyDown = { [weak self] event in
            if event.key == .escape { self?.panel.close() } else { self?.content.use(event) }
        }
    }
}

/// The files in it. The last one stands for the folder itself.
class StackContent: View {
    var open: (FolderItem?) -> Void = { _ in }
    fileprivate let files: [FolderItem]
    fileprivate var cells: [StackCell] = []
    private var typed = (text: "", at: 0.0)
    fileprivate var chosen: Int? {
        didSet {
            guard chosen != oldValue else { return }
            if let oldValue { cells[oldValue].isChosen = false }
            if let chosen { cells[chosen].isChosen = true; cells[chosen].scrollToVisible() }
        }
    }

    fileprivate init(_ files: [FolderItem], shown: Int, isFan: Bool) {
        self.files = files
        super.init()
        for i in 0...shown {
            let file = i < shown ? files[i] : nil
            let more = files.count - shown
            let cell = StackCell(file, title: file?.name ?? (more > 0 ? tr("\(more) More in Files") : tr("Open in Files")), isFan: isFan)
            cell.onEnter = { [unowned self] in chosen = i }
            cell.onExit = { [unowned self] in if chosen == i { chosen = nil } }
            cell.onPress = { [unowned self] in open(file) }
            cells.append(cell)
            addSubview(cell)
        }
    }
    override var accessibility: Accessibility? { Accessibility(.list, label: tr("Stack")) }

    /// How far the keys go through the list.
    fileprivate func step(_ key: Key) -> Int { 0 }
    func use(_ event: KeyEvent) {
        let now = EventLoop.now
        switch event.key {
        case .returnKey, .space: if let chosen { cells[chosen].onPress() }
        case .left, .right, .up, .down:
            let by = step(event.key)
            guard by != 0 else { return }
            guard let old = chosen else { chosen = 0; return }
            if cells.indices.contains(old + by) { chosen = old + by }
        default:
            guard !event.characters.isEmpty, event.modifiers.isSubset(of: .shift) else { return }
            typed = (now - typed.at < 1 ? typed.text + event.characters : event.characters, now)
            let text = typed.text
            chosen = files.prefix(cells.count - 1).firstIndex { $0.name.range(of: text, options: [.caseInsensitive, .diacriticInsensitive, .anchored]) != nil } ?? chosen
        }
    }
}

private final class StackCell: View {
    let file: FolderItem?, title: String, isFan: Bool
    var onEnter: () -> Void = {}, onExit: () -> Void = {}, onPress: () -> Void = {}
    var isChosen = false { didSet { setNeedsDisplay() } }
    var turn = 0.0
    private var isPressed = false, image: Image?, asked = 0
    private var layout: TextLayout?, look: (Appearance, Bool, Double)?

    init(_ file: FolderItem?, title: String, isFan: Bool) {
        (self.file, self.title, self.isFan) = (file, title, isFan)
        super.init()
    }
    static let icon = 64.0, fanIcon = 48.0

    override var acceptsMouse: Bool { true }
    override func mouseEntered() { onEnter() }
    override func mouseExited() { onExit() }
    override func mouseDown(_ event: MouseEvent) { isPressed = true; setNeedsDisplay() }
    override func mouseUp(_ event: MouseEvent) {
        isPressed = false
        setNeedsDisplay()
        if bounds.contains(event.location) { onPress() }
    }
    override func accessibilityPress() { onPress() }
    override var accessibility: Accessibility? {
        var out = Accessibility(.button, label: title)
        out.actions = [.press]
        return out
    }

    private func picture() -> Image? {
        let pixels = Int((isFan ? Self.fanIcon : Self.icon) * 2)
        if asked != pixels {
            asked = pixels
            image = Icons.shared.image(file?.subject ?? .folder, pixels: pixels) { [weak self] in
                self?.image = $0
                self?.setNeedsDisplay()
            }
        }
        return image
    }
    private func text(_ width: Double, _ color: Color, _ alignment: TextAlignment, lines: Int) -> TextLayout {
        let now = (Theme.appearance, isChosen, width)
        if let layout, let look, look == now { return layout }
        look = now
        let new = TextLayout(title, font: Font(size: isFan ? 13 : 12, weight: isFan ? 500 : 400), color: color, alignment: alignment, maxLines: lines, maxWidth: width)
        layout = new
        return new
    }
    var labelWidth: Double { TextLayout(title, font: Font(size: 13, weight: 500), color: theme.text, maxWidth: 260).width }

    override func draw(_ canvas: Canvas) {
        let shade = isPressed ? 0.35 : 0
        if isFan {
            let s = Self.fanIcon, icon = Rect(bounds.width - s, (bounds.height - s) / 2, s, s)
            let text = text(260, Color(1, 1, 1), .leading, lines: 1)
            let pill = Rect(icon.x - text.width - 30, (bounds.height - 24) / 2, text.width + 20, 24)
            canvas.shadow(pill, radius: 12, blur: 5, Color(0, 0, 0, 0.25))
            canvas.fill(pill, radius: 12, isChosen ? theme.accent : Color(0.12, 0.12, 0.14, 0.86))
            canvas.draw(text, at: Point(pill.x + 10, pill.y + (24 - text.height) / 2))
            if let image = picture() { canvas.draw(image, in: icon, shade: shade) }
            return
        }
        let s = Self.icon, icon = Rect((bounds.width - s) / 2, 6, s, s)
        if isChosen { canvas.fill(icon.insetBy(-4), radius: 10, theme.text.opacity(0.12)) }
        if let image = picture() { canvas.draw(image, in: icon, shade: shade) }
        let text = text(bounds.width - 14, isChosen ? theme.onAccent : theme.text, .center, lines: 2)
        let at = Point(7, s + 12)
        if isChosen {
            canvas.fill(Rect((bounds.width - text.width) / 2 - 5, at.y - 1, text.width + 10, text.height + 2), radius: 5, theme.accent)
        }
        canvas.draw(text, at: at)
    }
}

private final class GridView: StackContent {
    static let cell = Size(104, 116)
    private let columns: Int
    init(_ files: [FolderItem], columns: Int) {
        self.columns = columns
        super.init(files, shown: files.count, isFan: false)
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size {
        Size(Double(columns) * Self.cell.width, Double((cells.count + columns - 1) / columns) * Self.cell.height)
    }
    override func layout() {
        let width = bounds.width / Double(columns)
        for (i, cell) in cells.enumerated() {
            let column = Theme.isRightToLeft ? columns - 1 - i % columns : i % columns
            cell.frame = Rect(Double(column) * width, Double(i / columns) * Self.cell.height, width, Self.cell.height)
        }
    }
    fileprivate override func step(_ key: Key) -> Int {
        let on = Theme.isRightToLeft ? -1 : 1
        return switch key { case .left: -on; case .right: on; case .up: -columns; case .down: columns; default: 0 }
    }
}

/// The files rise from the Dock in a curve, the first one at the bottom.
private final class FanView: StackContent {
    private static let step = 56.0, bend = 1.15
    private var opening = Spring(0, response: 0.3, damping: 1)
    let wanted: Size
    private var widths: [Double] = []

    init(_ files: [FolderItem], room: Double) {
        let shown = min(files.count, 9)
        let count = Double(shown + 1)
        wanted = Size(260 + 30 + 48 + 2 * Self.offset(count) + 16, count * Self.step + 12)
        super.init(files, shown: shown, isFan: true)
        widths = cells.map(\.labelWidth)
        opening.target = 1
        if Theme.reducesMotion { opening = Spring(1) }
    }
    /// How far to the side the curve is at a height.
    private static func offset(_ i: Double) -> Double { i * i * bend * 0.55 }

    override func layout() { place() }
    private func place() {
        let h = bounds.height, middle = bounds.width / 2, s = 48.0
        for (i, cell) in cells.enumerated() {
            let n = Double(i), part = opening.value
            let y = h - 8 - (n * part + 1) * Self.step + (Self.step - s) / 2
            let x = middle - s / 2 + Self.offset(n) * part
            cell.frame = Rect(x - widths[i] - 30, y - 2, widths[i] + 30 + s, s + 4)
        }
    }
    override func animate(by dt: Double) -> Bool {
        guard !opening.isSettled else { return false }
        opening.advance(by: dt)
        place()
        return true
    }
    override func draw(_ canvas: Canvas) {}
    fileprivate override func step(_ key: Key) -> Int { key == .up ? 1 : key == .down ? -1 : 0 }
}

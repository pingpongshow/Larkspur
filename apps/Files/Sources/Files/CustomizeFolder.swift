import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Customize Folder: a colour for folders, and a symbol or an emoji on them.
/// What is chosen holds at once, for all of them.
final class CustomizeFolder: View {
    private static var open: Popover?
    private let paths: [String]
    private var look: FolderLook
    private let picture = Picture()
    private var colors: [ToolbarButton] = [], signs: [ToolbarButton] = []
    private let kind: SegmentedControl
    private let reset = Button(tr("Reset")) {}
    private var showsEmoji: Bool
    private static let side = 30.0, columns = 10

    /// Opens beside the first folder in a view.
    static func show(_ folders: [FileEntry], in view: ItemsView) {
        let folders = folders.filter { $0.isFolder && access($0.path, W_OK) == 0 }
        guard let first = folders.first else { return Sound.alert() }
        let content = CustomizeFolder(folders.map(\.path), look: FolderLook.read(first.path) ?? FolderLook())
        let anchor = view.index(of: first.path).map { view.rect(of: $0) }
        open?.close()
        open = Popover(content, width: Double(columns) * side + 28, beside: anchor, of: view, .next)
    }

    private init(_ paths: [String], look: FolderLook) {
        (self.paths, self.look, showsEmoji) = (paths, look, look.emoji != nil)
        kind = SegmentedControl([tr("Symbol"), tr("Emoji")], selected: look.emoji != nil ? 1 : 0)
        super.init()
        addSubview(picture)
        colors = [plainColor()] + FolderLook.colors.filter { $0.name != "Blue" }.map { color in
            let button = ToolbarButton(.folder, FolderLook.title(ofColor: color.name)) {}
            button.picture = { canvas, r, _ in canvas.fill(Rect(r.x + r.width / 2 - 8, r.y + r.height / 2 - 8, 16, 16), radius: 8, Color(hex: color.hex)) }
            button.action = { [unowned self] in change { $0.color = color.name } }
            return button
        }
        for button in colors { addSubview(button) }
        kind.accessibilityLabel = tr("Show on the folder")
        kind.onChange = { [unowned self] in showsEmoji = $0 == 1; makeSigns() }
        addSubview(kind)
        reset.action = { [unowned self] in self.look = FolderLook(); save() }
        addSubview(reset)
        makeSigns()
        update()
    }
    /// The folder's own blue.
    private func plainColor() -> ToolbarButton {
        let button = ToolbarButton(.folder, tr("No Color")) {}
        button.picture = { canvas, r, ink in
            let dot = Rect(r.x + r.width / 2 - 8, r.y + r.height / 2 - 8, 16, 16)
            canvas.stroke(dot.insetBy(0.75), radius: 7.25, width: 1.5, ink)
            canvas.line(from: Point(dot.x + 3.5, dot.y + dot.height - 3.5), to: Point(dot.x + dot.width - 3.5, dot.y + 3.5), width: 1.5, ink)
        }
        button.action = { [unowned self] in change { $0.color = nil } }
        return button
    }

    /// Emoji that suit folders. Any other can be typed into the field.
    private static let emoji = ["📁", "📂", "💼", "🏠", "📷", "🎵", "🎬", "🎮", "📚", "✏️", "💡", "⭐️", "💖", "🔥", "🌿", "🌍", "✈️", "🚗", "🍎", "☕️",
                                "🐶", "🐱", "🎨", "🧾", "💰", "🔒", "🔧", "⚙️", "📦", "🗂️"]
    private func makeSigns() {
        for button in signs { button.removeFromSuperview() }
        let none = ToolbarButton(.cross, tr("None")) { [unowned self] in change { ($0.symbol, $0.emoji) = (nil, nil) } }
        if showsEmoji {
            signs = [none] + Self.emoji.map { emoji in
                let button = ToolbarButton(.folder, emoji) { [unowned self] in change { ($0.emoji, $0.symbol) = (emoji, nil) } }
                button.picture = { canvas, r, _ in
                    let text = TextLayout(emoji, font: Font(size: 17), color: Color(0, 0, 0), alignment: .center, maxWidth: r.width)
                    canvas.draw(text, at: Point(r.x, r.y + (r.height - text.height) / 2))
                }
                return button
            }
        } else {
            signs = [none] + FolderLook.symbolOrder.compactMap { name in
                FolderLook.symbols[name].map { symbol in ToolbarButton(symbol, Self.symbolTitle(name)) { [unowned self] in change { ($0.symbol, $0.emoji) = (name, nil) } } }
            }
        }
        for button in signs { addSubview(button) }
        update()
        setNeedsLayout()
    }

    private func change(_ edit: (inout FolderLook) -> Void) {
        edit(&look)
        save()
    }
    private func save() {
        var failed = false
        for path in paths where !FolderLook.write(look, to: path) { failed = true }
        if failed { Sound.alert() }
        update()
    }
    private func update() {
        picture.look = look
        let names = [nil] + FolderLook.colors.map(\.name).filter { $0 != "Blue" }
        for (button, name) in zip(colors, names) { button.isOn = name == look.color }
        let signNames = showsEmoji ? [nil] + Self.emoji : [nil] + FolderLook.symbolOrder
        let mine = showsEmoji ? look.emoji : look.symbol
        for (button, name) in zip(signs, signNames) { button.isOn = name == mine && (name != nil || look.emoji == nil && look.symbol == nil) }
        reset.isEnabled = !look.isPlain
    }

    // The picture, the colours, the switch between symbols and emoji, then the grid.
    private static let colorsTop = 116.0, kindTop = colorsTop + side + 12
    private var gridTop: Double { Self.kindTop + 28 + 12 }
    override func naturalSize(forWidth width: Double?) -> Size {
        let rows = (signs.count + Self.columns - 1) / Self.columns
        return Size(width ?? Double(Self.columns) * Self.side + 28, gridTop + Double(rows) * Self.side + 14 + 28 + 14)
    }
    override func layout() {
        let x = (bounds.width - Double(Self.columns) * Self.side) / 2
        picture.frame = Rect(bounds.width / 2 - 48, 10, 96, 96)
        // The colours in one row, as wide as the grid.
        let step = Double(Self.columns) * Self.side / Double(colors.count)
        for (i, button) in colors.enumerated() { button.frame = Rect(x + Double(i) * step, Self.colorsTop, step, Self.side) }
        kind.frame = Rect(x, Self.kindTop, Double(Self.columns) * Self.side, 28)
        for (i, button) in signs.enumerated() {
            button.frame = Rect(x + Double(i % Self.columns) * Self.side, gridTop + Double(i / Self.columns) * Self.side, Self.side, Self.side)
        }
        let rows = (signs.count + Self.columns - 1) / Self.columns, width = reset.naturalSize(forWidth: nil).width
        reset.frame = Rect(bounds.width - x - width, gridTop + Double(rows) * Self.side + 14, width, 28)
    }

    private static func symbolTitle(_ name: String) -> String {
        switch name {
        case "document": tr("Document", context: "folder sign")
        case "note": tr("Note", context: "folder sign")
        case "picture": tr("Picture", context: "folder sign")
        case "camera": tr("Camera", context: "folder sign")
        case "headphones": tr("Headphones", context: "folder sign")
        case "game": tr("Game", context: "folder sign")
        case "download": tr("Download", context: "folder sign")
        case "archive": tr("Archive", context: "folder sign")
        case "cloud": tr("Cloud", context: "folder sign")
        case "bookmark": tr("Bookmark", context: "folder sign")
        case "flag": tr("Flag", context: "folder sign")
        case "tag": tr("Tag", context: "folder sign")
        case "calendar": tr("Calendar", context: "folder sign")
        case "person": tr("Person", context: "folder sign")
        case "people": tr("People", context: "folder sign")
        case "home": tr("House", context: "folder sign")
        case "desktop": tr("Screen", context: "folder sign")
        case "computer": tr("Computer", context: "folder sign")
        case "phone": tr("Phone", context: "folder sign")
        case "printer": tr("Printer", context: "folder sign")
        case "terminal": tr("Terminal", context: "folder sign")
        case "gear": tr("Gear", context: "folder sign")
        case "puzzle": tr("Puzzle Piece", context: "folder sign")
        case "globe": tr("Globe", context: "folder sign")
        case "bolt": tr("Lightning", context: "folder sign")
        case "lock": tr("Lock", context: "folder sign")
        case "bell": tr("Bell", context: "folder sign")
        case "sun": tr("Sun", context: "folder sign")
        case "moon": tr("Moon", context: "folder sign")
        default: tr("Smile", context: "folder sign")
        }
    }

    /// The folder as it will look.
    private final class Picture: View {
        var look = FolderLook() { didSet { if look != oldValue { image = nil; setNeedsDisplay() } } }
        private var image: Image?
        override var accessibility: Accessibility? { Accessibility(.image, label: tr("Folder")) }
        override func draw(_ canvas: Canvas) {
            let side = min(bounds.width, bounds.height), pixels = Int((side * (window?.scale ?? 1)).rounded())
            let subject: Icons.Subject = look.isPlain ? .folder : .dressedFolder(path: "", look: look)
            let found = Icons.shared.image(subject, pixels: pixels) { [weak self] new in
                guard let self, subject == (look.isPlain ? .folder : .dressedFolder(path: "", look: look)) else { return }
                image = new
                setNeedsDisplay()
            }
            if let image = found ?? image { canvas.draw(image, in: Rect((bounds.width - side) / 2, (bounds.height - side) / 2, side, side)) }
        }
    }
}

import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Where the picture behind all windows is chosen. Photos can be dropped
/// anywhere on it.
final class WallpaperPage: Page {
    private let store = WallpaperSettings.store, gallery = WallpaperGallery()
    private let preview = WallpaperTile(.picture("Larkspur", file: ""), size: Size(232, 145)) {}
    private let name = Label("", font: Font(size: 17, weight: 600)), note = Label("", font: Font(size: 12), isSecondary: true, maxLines: 3)
    private lazy var placement = PopUpButton(WallpaperSettings.Placement.allCases.map(\.title)) { [unowned self] i in
        store.change { $0.placement = WallpaperSettings.Placement.allCases[i] }
    }
    private lazy var pauses = Checkbox(tr("Rest while on battery")) { [unowned self] isOn in store.change { $0.pausesOnBattery = isOn } }
    private lazy var placementRow = Stack(.horizontal, [placement, Spacer()])
    private var isTarget = false { didSet { if isTarget != oldValue { setNeedsDisplay() } } }

    override func build() {
        preview.isEnabled = false
        preview.isAccessibilityHidden = true
        name.isHeading = true
        placement.accessibilityLabel = tr("Placement")
        let words = Stack(.vertical, spacing: 6, alignment: .fill, [name, note, placementRow, pauses]).spacing(14, after: note)
        gallery.onChoose = { [unowned self] subject in
            store.change {
                switch subject {
                case .picture(let name, _): $0.picture = name
                case .color(_, let hex): ($0.picture, $0.color) = ("", hex)
                }
            }
        }
        gallery.onAdd = { [unowned self] in
            FileDialog.open(tr("Add Photos or Videos"), kinds: tr("Pictures and Videos"), endings: WallpaperSettings.endings.sorted()) { [weak self] files in self?.add(files) }
        }
        gallery.onRemove = { [unowned self] file in
            store.change { settings in
                settings.photos.removeAll { $0 == file }
                if settings.picture == file { settings.picture = "Larkspur" }
            }
        }
        add(nil, [Inset(Stack(.horizontal, spacing: 20, [preview, words]).stretching(words), Insets(16))])
        add(gallery)
    }
    private func add(_ files: [String]) { store.change { $0.add(photos: files) } }

    override func refresh() {
        let settings = store.settings, isDark = Theme.appearance == .dark
        let ours = WallpaperSettings.ours(isDark: isDark)
        let added = settings.photos.filter { FileManager.default.fileExists(atPath: $0) }
        gallery.show(ours: ours, added: added, folder: photos.filter { !added.contains($0) })
        let isPhoto = settings.picture.hasPrefix("/")
        let color = WallpaperSettings.colors.first { $0.hex == settings.color } ?? (tr("Color"), settings.color)
        let subject: WallpaperTile.Subject = settings.picture.isEmpty ? .color(color.name, hex: color.hex)
            : .picture(settings.picture, file: isPhoto ? settings.picture : ours.first { $0.name == settings.picture }?.file ?? "")
        gallery.choose(subject)
        preview.placement = isPhoto ? settings.placement : .fill
        preview.backdrop = Color(css: settings.color)
        preview.subject = subject
        name.text = subject.title
        let isFilm = isPhoto ? WallpaperSettings.isFilm(settings.picture) : ours.contains { $0.name == settings.picture && $0.isMoving }
        note.text = isPhoto ? isFilm ? tr("Your video") : tr("Your photo") : settings.picture.isEmpty ? tr("A plain color")
            : isFilm ? tr("Moves, and follows the light and dark appearance") : tr("Follows the light and dark appearance")
        if isFilm, Theme.reducesMotion { note.text = tr("\(note.text). It stands still while motion is reduced.") }
        pauses.isHidden = !isFilm || Theme.reducesMotion || !Battery.shared.exists
        pauses.state = settings.pausesOnBattery ? .on : .off
        placementRow.isHidden = !isPhoto
        placement.selected = WallpaperSettings.Placement.allCases.firstIndex(of: settings.placement) ?? 0
    }

    /// The newest in the folder for pictures.
    private lazy var photos: [String] = {
        guard let folder = UserFolder.pictures.path else { return [] }
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { !$0.hasPrefix(".") && WallpaperSettings.endings.contains(($0 as NSString).pathExtension.lowercased()) }
        return names.compactMap { name -> (String, Int)? in
            var info = stat()
            guard stat("\(folder)/\(name)", &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
            return ("\(folder)/\(name)", info.st_mtim.tv_sec)
        }.sorted { $0.1 > $1.1 }.prefix(60).map(\.0)
    }()

    override func draw(_ canvas: Canvas) { if isTarget { canvas.stroke(bounds.insetBy(3), radius: 12, width: 4, theme.accent) } }
    override func dropMoved(_ drop: Drop) -> Drop.Operation { isTarget = drop.hasFiles; return drop.hasFiles ? .copy : .none }
    override func dropExited() { isTarget = false }
    override func dropped(_ files: [String], _ drop: Drop) { isTarget = false; add(files) }
}

extension Color {
    /// Such as `#2b3a67`.
    init(css: String) { self.init(hex: UInt32(css.dropFirst(), radix: 16) ?? 0x2B3A67) }
}

/// All there is to choose from, in rows.
final class WallpaperGallery: View {
    var onChoose: (WallpaperTile.Subject) -> Void = { _ in }, onAdd: () -> Void = {}, onRemove: (String) -> Void = { _ in }
    private var sections: [(heading: Label, tiles: [WallpaperTile], isSmall: Bool)] = []
    private lazy var addButton = Button(tr("Add…")) { [unowned self] in onAdd() }
    private let hint = Label(tr("Drop photos and videos here, or keep them in Pictures."), font: Font(size: 12), isSecondary: true, maxLines: 2)
    private var shown: [String] = []
    private static let own = tr("Photos and Videos")
    private static let side = 4.0, gap = 16.0, tile = Size(132, 83), swatch = Size(44, 44)

    func show(ours: [(name: String, file: String, isMoving: Bool)], added: [String], folder: [String]) {
        let now = ours.map(\.file) + [""] + added + [""] + folder
        guard now != shown else { return }
        shown = now
        for section in sections { section.heading.removeFromSuperview(); section.tiles.forEach { $0.removeFromSuperview() } }
        addButton.removeFromSuperview()
        hint.removeFromSuperview()
        func tile(_ subject: WallpaperTile.Subject, _ size: Size) -> WallpaperTile { WallpaperTile(subject, size: size) { [unowned self] in onChoose(subject) } }
        let photos = added.map { file in
            let tile = tile(.picture(file, file: file), Self.tile)
            tile.onRemove = { [unowned self] in onRemove(file) }
            return tile
        } + folder.map { tile(.picture($0, file: $0), Self.tile) }
        func our(_ isMoving: Bool) -> [WallpaperTile] {
            ours.filter { $0.isMoving == isMoving }.map { one in
                let tile = tile(.picture(one.name, file: one.file), Self.tile)
                tile.isMoving = isMoving
                return tile
            }
        }
        sections = [("Larkspur", our(false), false), (tr("Moving"), our(true), false),
                    (Self.own, photos, false),
                    (tr("Colors"), WallpaperSettings.colors.map { tile(.color($0.name, hex: $0.hex), Self.swatch) }, true)].filter { !$0.1.isEmpty || $0.0 == Self.own }.map { title, tiles, isSmall in
            let heading = Label(title, font: Font(size: 13, weight: 600))
            heading.isHeading = true
            return (heading, tiles, isSmall)
        }
        for section in sections {
            addSubview(section.heading)
            section.tiles.forEach(addSubview)
            if section.heading.text == Self.own {
                addSubview(addButton)
                if section.tiles.isEmpty { addSubview(hint) }
            }
        }
        setNeedsLayout()
    }

    private var tiles: [WallpaperTile] { sections.flatMap(\.tiles) }
    private(set) weak var chosen: WallpaperTile?
    func choose(_ subject: WallpaperTile.Subject) {
        for tile in tiles { tile.isChosen = tile.subject == subject }
        let new = tiles.first(where: \.isChosen)
        // Tab goes to the one in use; the arrow keys reach the others.
        for tile in tiles { tile.isStop = tile === (new ?? tiles.first) || tile.isFocused }
        chosen = new
    }

    /// Places everything and returns the height.
    private func arrange(_ width: Double, _ place: (View, Rect) -> Void) -> Double {
        var y = 4.0
        let inner = width - 2 * Self.side
        for (heading, tiles, isSmall) in sections {
            let hasButton = heading.text == Self.own, button = addButton.naturalSize()
            let high = heading.naturalSize().height
            place(heading, Rect(Self.side, y + (hasButton ? (button.height - high) / 2 : 0), inner, high))
            if hasButton { place(addButton, Rect(width - Self.side - button.width, y, button.width, button.height)) }
            y += (hasButton ? button.height : high) + 12
            let size = isSmall ? Self.swatch : Self.tile
            let columns = max(1, Int((inner + Self.gap) / (size.width + Self.gap)))
            // Pictures grow to fill the row, colours keep their size.
            let grown = isSmall ? size.width : (inner - Double(columns - 1) * Self.gap) / Double(columns)
            let height = isSmall ? size.height : (grown * size.height / size.width).rounded()
            let whole = height + (isSmall ? 0 : WallpaperTile.caption)
            for (i, tile) in tiles.enumerated() {
                let column = Theme.isRightToLeft ? columns - 1 - i % columns : i % columns
                place(tile, Rect(Self.side + Double(column) * (grown + Self.gap), y + Double(i / columns) * (whole + Self.gap), grown, whole))
            }
            if hasButton, tiles.isEmpty {
                let high = hint.naturalSize(forWidth: inner).height
                place(hint, Rect(Self.side, y - 6, inner, high))
                y += high - 6
            }
            let rows = (tiles.count + columns - 1) / columns
            y += rows == 0 ? 0 : Double(rows) * (whole + Self.gap) - Self.gap
            y += 26
        }
        return y
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 600, arrange(width ?? 600) { _, _ in }) }
    override func layout() { _ = arrange(bounds.width) { $0.frame = $1 } }

    override func keyDown(_ event: KeyEvent) -> Bool {
        guard event.modifiers.isEmpty, let now = tiles.first(where: \.isFocused) else { return false }
        let from = now.frame, (x, y) = (from.x + from.width / 2, from.y + from.height / 2)
        func nearest(_ isThere: (Double, Double) -> Bool) -> WallpaperTile? {
            tiles.filter { $0 !== now }.compactMap { tile -> (WallpaperTile, Double)? in
                let (dx, dy) = (tile.frame.x + tile.frame.width / 2 - x, tile.frame.y + tile.frame.height / 2 - y)
                return isThere(dx, dy) ? (tile, event.key == .left || event.key == .right ? abs(dx) + abs(dy) * 4 : abs(dy) * 4 + abs(dx)) : nil
            }.min { $0.1 < $1.1 }?.0
        }
        let next: WallpaperTile?
        switch event.key {
        case .left: next = nearest { dx, dy in dx < -1 && abs(dy) < 8 }
        case .right: next = nearest { dx, dy in dx > 1 && abs(dy) < 8 }
        case .up: next = nearest { _, dy in dy < -8 }
        case .down: next = nearest { _, dy in dy > 8 }
        default: return false
        }
        guard let next else { return true }
        for tile in tiles { tile.isStop = tile === next }
        window?.focus(next)
        next.scrollToVisible(next.bounds.insetBy(-12))
        return true
    }
}

/// One picture or colour.
final class WallpaperTile: PressControl {
    enum Subject: Hashable {
        case picture(String, file: String), color(String, hex: String)
        var title: String {
            switch self {
            case .picture(let name, _): name.hasPrefix("/") ? URL(fileURLWithPath: name).deletingPathExtension().lastPathComponent : name
            case .color(let name, _): name
            }
        }
    }
    static let caption = 22.0
    var subject: Subject { didSet { if subject != oldValue { (asked, image, isBroken) = (0, nil, false); setNeedsDisplay() } } }
    /// For the large preview, which shows it as on the screen.
    var placement = WallpaperSettings.Placement.fill { didSet { if placement != oldValue { setNeedsDisplay() } } }
    var backdrop = Color(0, 0, 0) { didSet { setNeedsDisplay() } }
    var isChosen = false { didSet { if isChosen != oldValue { setNeedsDisplay() } } }
    var isStop = false
    /// A sign says so.
    lazy var isMoving = { if case .picture(let name, _) = subject { name.hasPrefix("/") && WallpaperSettings.isFilm(name) } else { false } }()
    /// Only for photos that the user added.
    var onRemove: (() -> Void)?
    private let size: Size, action: () -> Void
    private var image: Image?, asked = 0, isBroken = false

    init(_ subject: Subject, size: Size, _ action: @escaping () -> Void) {
        (self.subject, self.size, self.action) = (subject, size, action)
        super.init()
    }
    private var isColor: Bool { if case .color = subject { true } else { false } }
    private var hasCaption: Bool { isEnabled && !isColor }
    private var area: Rect { Rect(0, 0, bounds.width, bounds.height - (hasCaption ? Self.caption : 0)) }

    override func naturalSize(forWidth width: Double? = nil) -> Size { size }
    override var acceptsFocus: Bool { isEnabled && isStop }
    override var ringRect: Rect { area }
    override var ringRadius: Double { 8 }
    override var drawingOutset: Double { 8 }
    override func press() { action() }
    override func menu(for event: MouseEvent) -> Menu? {
        guard let onRemove else { return nil }
        return Menu([MenuItem(tr("Remove from Photos"), action: onRemove)])
    }
    override var accessibility: Accessibility? {
        var out = Accessibility(.radioButton, label: subject.title)
        out.toggle = isChosen ? .on : .off
        if isMoving { out.description = tr("Moves") }
        out.actions = [.press]
        return out
    }

    private func picture() -> Image? {
        guard case .picture(let name, let file) = subject, !file.isEmpty else { return nil }
        let pixels = Int(area.width * (window?.scale ?? 1) * 1.15)
        if asked < pixels {
            asked = pixels
            Application.shared.loop.inBackground({
                // Only ours can be trusted to be harmless.
                name.hasPrefix("/") ? Thumbnail.make(file, pixels: pixels) : Image(path: file, fitting: pixels, pixels)
            }) { [weak self] new in
                guard let self, case .picture(_, file) = subject else { return }
                (image, isBroken) = (new ?? image, new == nil)
                setNeedsDisplay()
            }
        }
        return image
    }

    override func draw(_ canvas: Canvas) {
        let r = area, radius = isEnabled ? 8.0 : 10.0
        if case .color(_, let hex) = subject {
            canvas.fill(r, radius: radius, pressed(Color(css: hex)))
        } else {
            canvas.fill(r, radius: radius, isEnabled ? theme.controlBackground : backdrop)
            if let image = picture() {
                let (w, h) = (Double(image.width), Double(image.height)), (x, y) = (r.width / w, r.height / h)
                let factor = placement == .fill ? max(x, y) : placement == .fit ? min(x, y) : min(x, y) * 0.7
                canvas.clipped(to: r, radius: radius) {
                    canvas.draw(image, in: Rect(r.x + (r.width - w * factor) / 2, r.y + (r.height - h * factor) / 2, w * factor, h * factor), shade: isPressed ? 0.2 : 0)
                }
            } else if isBroken {
                canvas.draw(.warning, in: r, size: 26, theme.secondaryText)
            }
        }
        if isMoving {
            let badge = Rect(Theme.isRightToLeft ? r.x + 6 : r.x + r.width - 26, r.y + r.height - 26, 20, 20)
            canvas.fill(badge, radius: 10, Color(0, 0, 0, 0.45))
            canvas.draw(.play, in: badge.offsetBy(0.5, 0), size: 12, weight: 1.8, Color(1, 1, 1))
        }
        canvas.stroke(r, radius: radius, width: 1, theme.fieldBorder)
        if isChosen { canvas.stroke(r.insetBy(-3.5), radius: radius + 3.5, width: 2.5, theme.accent) }
        if hasCaption {
            let text = TextLayout(subject.title, font: Font(size: 12, weight: isChosen ? 600 : 400), color: theme.text, alignment: .center, maxLines: 1, maxWidth: r.width)
            canvas.draw(text, at: Point(0, r.height + 6))
        }
        if isFocused { drawFocusRing(canvas) }
    }
}

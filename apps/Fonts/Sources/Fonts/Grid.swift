import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// All typefaces, each with two of its letters.
final class FontGrid: View {
    private var tiles: [FontTile] = []
    var onOpen: (Family) -> Void = { _ in }, menuOf: (Family) -> Menu? = { _ in nil }
    private(set) var families: [Family] = []
    /// The letters are those of a language, if one is wanted.
    private var script: Script?
    func show(_ new: [Family], in script: Script? = nil) {
        guard new != families || script != self.script else { return }
        self.script = script
        defer { tiles.forEach { $0.script = script } }
        var old = Dictionary(uniqueKeysWithValues: tiles.map { ($0.family.name, $0) })
        families = new
        tiles = new.map { family in
            if let tile = old.removeValue(forKey: family.name) { tile.family = family; return tile }
            let tile = FontTile(family)
            tile.onOpen = { [unowned self] in onOpen($0) }
            tile.menuOf = { [unowned self] in menuOf($0) }
            tile.onStep = { [unowned self] in step(from: $0, $1) }
            return tile
        }
        subviews.forEach { $0.removeFromSuperview() }
        tiles.forEach(addSubview)
        setNeedsLayout()
        window?.accessibilityNeedsUpdate()
    }
    private static let tile = Size(148, 152), margin = 16.0
    private func columns(_ width: Double) -> Int { max(1, Int((width - 2 * Self.margin) / Self.tile.width)) }
    override func naturalSize(forWidth width: Double? = nil) -> Size {
        let width = width ?? 700, columns = columns(width)
        return Size(width, Double((families.count + columns - 1) / columns) * Self.tile.height + 2 * Self.margin)
    }
    override func layout() {
        let count = columns(bounds.width), wide = (bounds.width - 2 * Self.margin) / Double(count)
        for (i, tile) in tiles.enumerated() {
            let column = Theme.isRightToLeft ? count - 1 - i % count : i % count
            tile.frame = Rect((Self.margin + Double(column) * wide).rounded(), Self.margin + Double(i / count) * Self.tile.height, wide.rounded(.down), Self.tile.height)
        }
    }
    private func step(from tile: FontTile, _ key: Key) {
        guard let i = tiles.firstIndex(where: { $0 === tile }) else { return }
        let count = columns(bounds.width), forward = Theme.isRightToLeft ? -1 : 1
        let to = switch key { case .left: i - forward; case .right: i + forward; case .up: i - count; default: i + count }
        if tiles.indices.contains(to) { focus(tiles[to]) }
    }
    private func focus(_ tile: FontTile) {
        window?.focus(tile)
        (superview?.superview as? ScrollView ?? superview as? ScrollView)?.scrollToVisible(tile.frame)
    }
    func focus(family name: String?) { if let tile = tiles.first(where: { $0.family.name == name }) ?? tiles.first { focus(tile) } }
}

final class FontTile: PressControl {
    var family: Family { didSet { if family != oldValue { (letters, ready) = (nil, nil); setNeedsDisplay() } } }
    var onOpen: (Family) -> Void = { _ in }, menuOf: (Family) -> Menu? = { _ in nil }, onStep: (FontTile, Key) -> Void = { _, _ in }
    var script: Script? { didSet { if script != oldValue { (letters, ready) = (nil, nil); setNeedsDisplay() } } }
    private var letters: (TextLayout, Color)?, texts = [CachedText(), CachedText()]
    private var isHovered = false { didSet { setNeedsDisplay() } }
    init(_ family: Family) { self.family = family; super.init() }
    override func press() { onOpen(family) }
    override func menu(for event: MouseEvent) -> Menu? { menuOf(family) }
    override func mouseEntered() { isHovered = true }
    override func mouseExited() { isHovered = false }
    override func keyDown(_ event: KeyEvent) -> Bool {
        guard event.modifiers.isEmpty else { return super.keyDown(event) }
        switch event.key {
        case .left, .right, .up, .down: onStep(self, event.key)
        case .returnKey: press()
        default: return super.keyDown(event)
        }
        return true
    }
    /// Large files take a moment, which nobody should wait for.
    private func prepare() {
        guard !isPreparing else { return }
        isPreparing = true
        let face = family.main, script = script
        Application.shared.loop.inBackground({ Files.file(face).map { (Files.sample(face, letters: true, in: script), $0) } }) { [weak self] found in
            guard let self, face == family.main, script == self.script else { self?.isPreparing = false; self?.setNeedsDisplay(); return }
            // One that can't be read stays empty.
            ready = found
            if found != nil { isPreparing = false; setNeedsDisplay() }
        }
    }
    private var ready: (String, FontFile)?, isPreparing = false
    private var card: Rect { Rect((bounds.width - 124) / 2, 4, 124, 92) }
    override var ringRect: Rect { card }
    override var ringRadius: Double { 10 }
    private var note: String { family.isOff ? tr("Off", context: "font") : tr("\(family.faces.count) styles", one: "\(family.faces.count) style", count: family.faces.count) }
    override func draw(_ canvas: Canvas) {
        let color = family.isOff ? theme.disabledText : theme.text
        canvas.fill(card, radius: 10, pressed(isHovered ? theme.text.opacity(0.09) : theme.text.opacity(0.05)))
        if let ready { if letters?.1 != color { letters = (TextLayout(ready.0, font: Font(ready.1, size: 46), color: color, alignment: .left), color) } } else { prepare() }
        canvas.clipped(to: card, radius: 10) {
            if let (layout, _) = letters { canvas.draw(layout, at: Point(card.x + (card.width - layout.width) / 2, card.y + (card.height - layout.height) / 2)) }
        }
        texts[0].draw(family.name, in: Rect(6, 101, bounds.width - 12, 17), font: Font(size: 12, weight: 600), color: color, alignment: .center, on: canvas)
        texts[1].draw(note, in: Rect(6, 118, bounds.width - 12, 15), font: Font(size: 11), color: theme.secondaryText, alignment: .center, on: canvas)
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? { var out = Accessibility(.button, label: family.name); (out.description, out.actions) = (note, [.press]); return out }
}

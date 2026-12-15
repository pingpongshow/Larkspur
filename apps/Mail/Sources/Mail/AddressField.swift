import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurMail

/// Those who get a message: a small tile for each, and a place to type the next one.
final class AddressField: View {
    private(set) var all: [Address] = []
    let field = TextField("", isPlain: true)
    /// Somebody came or went, or something was typed.
    var onChange: () -> Void = {}
    /// Where the suggestions are shown.
    weak var suggestions: Suggestions?
    private let title: String
    private var tiles: [AddressTile] = [], chosen: Int?
    static let left = 70.0, line = 28.0

    init(_ title: String) {
        self.title = title
        super.init()
        field.accessibilityLabel = title
        addSubview(field)
        field.onChange = { [unowned self] t in typed(t) }
        field.onSubmit = { [unowned self] _ in finish(); return true }
        field.onLeave = { [unowned self] in finish(); choose(nil) }
        field.onKey = { [unowned self] in key($0) }
    }
    func set(_ new: [Address]) { all = new; field.text = ""; made() }
    /// What is typed becomes a tile too.
    func finish() {
        suggestions?.hide()
        let t = field.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        let some = Address.list(t)
        add(some.isEmpty ? [Address(email: t)] : some)
    }
    private func add(_ some: [Address]) {
        field.text = ""
        suggestions?.hide()
        for a in some where !all.contains(where: { $0.email.lowercased() == a.email.lowercased() }) { all.append(a) }
        made()
    }
    private func made() {
        tiles.forEach { $0.removeFromSuperview() }
        tiles = all.enumerated().map { i, a in AddressTile(a) { [unowned self] in choose(i); window?.focus(field) } menu: { [unowned self] in menu(i) } }
        tiles.forEach(addSubview)
        choose(nil)
        setNeedsLayout()
        onChange()
    }
    private func menu(_ i: Int) -> Menu {
        let a = all[i]
        return Menu([MenuItem(tr("Edit")) { [unowned self] in remove(i); field.text = a.text; window?.focus(field) }, MenuItem(tr("Copy Address")) { Clipboard.shared.copy(a.email) }] + (People.isKnown(a) || !Self.isValid(a) ? [] : [MenuItem(tr("Add to Contacts")) { Files.addToContacts(a) }]) + [.separator, MenuItem(tr("Remove")) { [unowned self] in remove(i) }])
    }
    private func remove(_ i: Int) { all.remove(at: i); made() }
    private func choose(_ i: Int?) { chosen = i; for (n, t) in tiles.enumerated() { t.isChosen = n == i } }
    private func typed(_ t: String) {
        choose(nil)
        onChange()
        // A comma ends an address, unless it is within a name.
        if let last = t.last, ",;".contains(last) {
            let some = Address.list(String(t.dropLast()))
            if !some.isEmpty, some.allSatisfy(Self.isValid) { return add(some) }
        }
        let here = Set(all.map { $0.email.lowercased() })
        suggestions?.show(People.matching(t.trimmingCharacters(in: .whitespaces)).filter { !here.contains($0.email.lowercased()) }, below: field) { [unowned self] in add([$0]) }
    }
    private func key(_ e: KeyEvent) -> Bool {
        if let s = suggestions, s.isShown {
            switch e.key {
            case .down: s.move(1); return true
            case .up: s.move(-1); return true
            case .returnKey, .tab: if s.take() { return e.key == .returnKey }
            case .escape: s.hide(); return true
            default: break
            }
        }
        guard field.text.isEmpty, !all.isEmpty else { return false }
        switch e.key {
        case .deleteBackward, .deleteForward:
            if let c = chosen { remove(c) } else if e.key == .deleteBackward { choose(all.count - 1) } else { return false }
            return true
        case .left: choose(max(0, (chosen ?? all.count) - 1)); return true
        case .right: if let c = chosen { choose(c + 1 < all.count ? c + 1 : nil); return true }; return false
        default: return false
        }
    }
    static func isValid(_ a: Address) -> Bool {
        let p = a.email.split(separator: "@", omittingEmptySubsequences: false)
        return p.count == 2 && !p[0].isEmpty && !p[1].isEmpty && !p[1].hasPrefix(".") && !p[1].hasSuffix(".") && !a.email.contains { $0.isWhitespace || "<>,;\"".contains($0) }
    }

    // MARK: Looks

    private func places(_ w: Double) -> (tiles: [Rect], field: Rect, height: Double) {
        var x = Self.left, y = 4.0, out: [Rect] = []
        for t in tiles {
            let tw = min(t.naturalSize().width, w - Self.left - 12)
            if x > Self.left, x + tw > w - 12 { x = Self.left; y += Self.line }
            out.append(Rect(x, y + 3, tw, 22))
            x += tw + 5
        }
        if w - 12 - x < 120, x > Self.left { x = Self.left; y += Self.line }
        return (out, Rect(x, y, w - 12 - x, Self.line), y + Self.line + 4)
    }
    func height(_ w: Double) -> Double { places(w).height }
    override func layout() {
        let p = places(bounds.width)
        for (t, r) in zip(tiles, p.tiles) { t.frame = r }
        field.frame = p.field
    }
    private var name = CachedText()
    override func draw(_ canvas: Canvas) { name.draw(title + ":", in: Rect(8, 4, Self.left - 14, Self.line), font: Font(size: 13), color: theme.secondaryText, alignment: .trailing, on: canvas) }
    override var acceptsMouse: Bool { true }
    override var cursor: CursorShape { .text }
    override func mouseDown(_ e: MouseEvent) { window?.focus(field) }
}

private final class AddressTile: View {
    let address: Address
    var isChosen = false { didSet { if isChosen != oldValue { setNeedsDisplay(); accessibilityChanged() } } }
    private let onPress: () -> Void, makeMenu: () -> Menu, isValid: Bool
    private var text = CachedText()
    init(_ a: Address, _ press: @escaping () -> Void, menu: @escaping () -> Menu) { (address, onPress, makeMenu, isValid) = (a, press, menu, AddressField.isValid(a)); super.init() }
    private var title: String { address.name.isEmpty ? People.name(address) : address.name }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size((TextLayout(title, font: Font(size: 13), color: theme.text).width + 19).rounded(.up), 22) }
    override func draw(_ canvas: Canvas) {
        let c = isValid ? theme.accent : theme.destructive
        canvas.fill(bounds, radius: 11, isChosen ? c : c.opacity(0.16))
        text.draw(title, in: bounds.insetBy(9, 0), font: Font(size: 13), color: isChosen ? theme.onAccent : isValid ? theme.text : c, on: canvas)
    }
    override var acceptsMouse: Bool { true }
    override func mouseDown(_ e: MouseEvent) { onPress() }
    override func menu(for e: MouseEvent) -> Menu? { onPress(); return makeMenu() }
    override var accessibility: Accessibility? {
        var a = Accessibility(.button, label: title)
        a.value = isValid ? address.email : tr("Not a complete address")
        a.actions = [.press]
        return a
    }
    override func accessibilityPress() { onPress() }
}

/// People that may be meant, below the field one types in.
final class Suggestions: MaterialView {
    private var all: [Address] = [], rows: [SuggestionRow] = [], onTake: (Address) -> Void = { _ in }, at = 0
    var isShown: Bool { !isHidden }
    init() { super.init(.menu); cornerRadius = 10; isHidden = true }
    func hide() { isHidden = true; all = [] }
    func show(_ some: [Address], below v: View, _ take: @escaping (Address) -> Void) {
        guard !some.isEmpty, let home = superview else { return hide() }
        (all, onTake, at) = (some, take, 0)
        rows.forEach { $0.removeFromSuperview() }
        rows = some.enumerated().map { i, a in SuggestionRow(a) { [unowned self] in at = i; _ = self.take() } inside: { [unowned self] in at = i; mark() } }
        rows.forEach(addSubview)
        mark()
        let o = v.convertToWindow(Point(0, 0)), h = home.convertToWindow(Point(0, 0)), w = min(380, home.bounds.width - (o.x - h.x) - 12)
        frame = Rect(o.x - h.x - 8, o.y - h.y + v.bounds.height + 2, max(200, w), Double(some.count) * 38 + 10)
        isHidden = false
        setNeedsLayout()
    }
    override func layout() { for (i, r) in rows.enumerated() { r.frame = Rect(5, 5 + Double(i) * 38, bounds.width - 10, 38) } }
    private func mark() { for (i, r) in rows.enumerated() { r.isChosen = i == at } }
    func move(_ by: Int) { guard !all.isEmpty else { return }; at = (at + by + all.count) % all.count; mark() }
    func take() -> Bool { guard all.indices.contains(at) else { return false }; let a = all[at]; hide(); onTake(a); return true }
}
private final class SuggestionRow: View {
    private let a: Address, press: () -> Void, inside: () -> Void
    private var name = CachedText()
    private var email = CachedText()
    var isChosen = false { didSet { if isChosen != oldValue { setNeedsDisplay() } } }
    init(_ a: Address, _ press: @escaping () -> Void, inside: @escaping () -> Void) { (self.a, self.press, self.inside) = (a, press, inside); super.init() }
    override var acceptsMouse: Bool { true }
    override func mouseEntered() { inside() }
    override func mouseDown(_ e: MouseEvent) { press() }
    override func draw(_ canvas: Canvas) {
        if isChosen { canvas.fill(bounds, radius: 6, theme.accent) }
        Face.draw(a, in: Rect(7, 6, 26, 26), canvas, theme)
        let has = !a.name.isEmpty
        if has { name.draw(a.name, in: Rect(42, 3, bounds.width - 50, 17), font: Font(size: 13), color: isChosen ? theme.onAccent : theme.text, on: canvas) }
        email.draw(a.email, in: has ? Rect(42, 19, bounds.width - 50, 15) : Rect(42, 0, bounds.width - 50, 38), font: Font(size: has ? 11.5 : 13), color: isChosen ? theme.onAccent.opacity(has ? 0.85 : 1) : has ? theme.secondaryText : theme.text, on: canvas)
    }
    override var accessibility: Accessibility? { var x = Accessibility(.button, label: a.text); x.actions = [.press]; return x }
    override func accessibilityPress() { press() }
}

import Foundation
import LarkspurBooks
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Somebody's card, to be read.
enum CardView {
    static func make(_ one: Contact, _ c: ContactsWindow) -> View {
        let p = one.person, name = Label(p.name, font: Font(size: 24, weight: 700), maxLines: 3)
        name.isHeading = true
        var words = [name]
        func add(_ text: String) { if !text.isEmpty, text != p.name { words.append(Label(text, font: Font(size: 13), isSecondary: true, maxLines: 2)) } }
        add(p.nickname.isEmpty ? "" : tr("“\(p.nickname)”"))
        add(p.title)
        add(p.isCompany ? [p.given, p.family].filter { !$0.isEmpty }.joined(separator: " ") : p.company)
        let face = FaceView(one.face)
        let names = Stack(.vertical, spacing: 3, alignment: .leading, words)
        var parts: [View] = [Stack(.horizontal, spacing: 18, [face, names]).stretching(names)]
        var rows: [View] = []
        for way in p.phones { rows.append(InfoRow(way.label, way.value, c)) }
        for way in p.emails { rows.append(InfoRow(way.label, way.value, c, tr("Write an Email")) { open("mailto:" + (way.value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? way.value)) }) }
        for way in p.pages { rows.append(InfoRow(way.label == "other" ? "page" : way.label, way.value, c, tr("Open Page")) { open(way.value.contains("://") ? way.value : "https://" + way.value) }) }
        if !rows.isEmpty { parts.append(Card(rows)) }
        rows = p.addresses.filter { !$0.value.isEmpty }.map { place in
            InfoRow(place.label, place.value.lines.joined(separator: "\n"), c, tr("Show on a Map…")) { c.showMap(place.value) }
        }
        if !rows.isEmpty { parts.append(Card(rows)) }
        if let day = p.birthday { parts.append(Card([InfoRow("birthday", Self.words(day), c)])) }
        if !p.note.isEmpty { parts.append(Card([InfoRow("note", p.note, c)])) }
        let place = [Books.shared[one.book]?.info.name].compactMap { $0 } + People.shared.teams.filter { $0.book == one.book && $0.members.contains(p.uid) }.map(\.name)
        let places = place.map { tr("“\($0)”") }.joined(separator: ", ")
        parts.append(Note(People.shared.isFixed(one.book) ? tr("In \(places), which can’t be changed here") : tr("In \(places)")))
        return Stack(.vertical, spacing: 14, insets: Insets(top: 16, left: 24, bottom: 24, right: 24), alignment: .fill, parts)
    }
    private static func open(_ url: String) { _ = Launcher.run(["xdg-open", url]) }
    static func words(_ day: Person.Day) -> String {
        let calendar = Calendar(identifier: .gregorian)
        guard let date = calendar.date(from: DateComponents(year: day.year ?? 2024, month: day.month, day: day.day, hour: 12)) else { return "" }
        guard let year = day.year else { return DateWords.text(date, "dMMMM") }
        let now = calendar.dateComponents([.year, .month, .day], from: Date()), age = now.year! - year - ((now.month!, now.day!) < (day.month, day.day) ? 1 : 0)
        return (1...130).contains(age) ? tr("\(DateWords.text(date, "dMMMMy"))  (\(age) years old)", one: "\(DateWords.text(date, "dMMMMy"))  (\(age) year old)", count: age) : DateWords.text(date, "dMMMMy")
    }
}

/// "mobile   +1 555 0100": a click opens it or copies it.
final class InfoRow: PressControl {
    private let label: String, value: String, title: String, action: (() -> Void)?
    private unowned let controller: ContactsWindow
    private var text: TextLayout?, width = 0.0, isPointedAt = false, name = CachedText(), hint = CachedText()
    init(_ label: String, _ value: String, _ controller: ContactsWindow, _ title: String = "", _ action: (() -> Void)? = nil) { (self.label, self.value, self.controller, self.title, self.action) = (Labels.text(label), value, controller, title, action); super.init() }
    private static let side = 12.0, column = 92.0
    private func layout(_ w: Double) -> TextLayout {
        if let text, width == w { return text }
        width = w
        text = TextLayout(value, font: Font(size: 13), color: action == nil ? theme.text : theme.accent, maxLines: 0, maxWidth: max(40, w - Self.column - 3 * Self.side - 44))
        return text!
    }
    override func themeChanged() { text = nil }
    override func naturalSize(forWidth width: Double? = nil) -> Size { let w = width ?? 400; return Size(w, max(36, layout(w).height + 20)) }
    override func mouseInside(_ isInside: Bool) { isPointedAt = isInside; setNeedsDisplay() }
    private func copy() { Clipboard.shared.copy(value) }
    private var copied: EventLoop.Timer?
    override func press() {
        if let action { return action() }
        copy()
        copied?.cancel()
        copied = Application.shared.loop.schedule(after: 1.2) { [weak self] in self?.copied = nil; self?.setNeedsDisplay() }
        setNeedsDisplay()
    }
    override func menu(for event: MouseEvent) -> Menu? {
        Menu((action == nil ? [] : [MenuItem(title) { [unowned self] in action?() }]) + [MenuItem(tr("Copy")) { [unowned self] in copy() }])
    }
    override func draw(_ canvas: Canvas) {
        let rtl = Theme.isRightToLeft, w = bounds.width, s = Self.side, t = layout(w)
        if isPressed || isPointedAt { canvas.fill(bounds, theme.text.opacity(isPressed ? 0.08 : 0.035)) }
        name.draw(label, in: Rect(rtl ? w - s - Self.column : s, 10, Self.column, 17), font: Font(size: 12), color: theme.secondaryText, alignment: .trailing, on: canvas)
        canvas.draw(t, at: Point(rtl ? w - 2 * s - Self.column - t.width : 2 * s + Self.column, 10))
        if action == nil, isPointedAt || copied != nil { hint.draw(copied != nil ? tr("Copied") : tr("Copy"), in: Rect(rtl ? s : w - s - 48, 10, 48, 17), font: Font(size: 11), color: theme.secondaryText, alignment: .trailing, on: canvas) }
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? { var out = Accessibility(.button, label: "\(label), \(value.replacingOccurrences(of: "\n", with: ", "))"); out.actions = [.press]; out.description = action == nil ? tr("Copy") : title; return out }
}

/// The usual labels of phones, addresses and the like are kept in English, as cards have them; this says them in the language of the app.
enum Labels {
    static func text(_ label: String) -> String {
        switch label {
        case "mobile": tr("mobile", context: "label")
        case "home": tr("home", context: "label")
        case "work": tr("work", context: "label")
        case "main": tr("main", context: "label")
        case "home fax": tr("home fax", context: "label")
        case "work fax": tr("work fax", context: "label")
        case "pager": tr("pager", context: "label")
        case "school": tr("school", context: "label")
        case "other": tr("other", context: "label")
        case "page": tr("page", context: "label")
        case "birthday": tr("birthday", context: "label")
        case "note": tr("note", context: "label")
        default: label
        }
    }
}

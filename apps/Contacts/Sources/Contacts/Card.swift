import Foundation
import LarkspurBooks
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Somebody's card, to be read.
enum CardView {
    static func make(_ one: Contact, _ c: ContactsWindow) -> View {
        let p = one.person, name = Label(p.name, font: Font(size: 24, weight: 700), maxLines: 3)
        name.isHeading = true
        var words: [View] = [name]
        func add(_ text: String) { if !text.isEmpty, text != p.name { words.append(Label(text, font: Font(size: 13), isSecondary: true, maxLines: 2)) } }
        add(p.nickname.isEmpty ? "" : tr("“\(p.nickname)”"))
        add(p.pronouns)
        add(p.isCompany ? p.title : [p.title, p.company].filter { !$0.isEmpty }.joined(separator: " – "))
        if p.isCompany { add([p.given, p.family].filter { !$0.isEmpty }.joined(separator: " ")) }
        if ContactsSettings.now.me == p.uid { words.append(Badge(tr("My Card"))) }
        let face = FaceView(one.face)
        let names = Stack(.vertical, spacing: 3, alignment: .leading, words)
        var parts: [View] = [Stack(.horizontal, spacing: 18, [face, names]).stretching(names)]
        // As on the Mac: round buttons for what can be done with the card.
        var actions: [View] = []
        if !p.emails.isEmpty { actions.append(ActionButton(.envelope, tr("mail", context: "action")) { mail(p.emails.map(\.value), from: $0) }) }
        if !p.phones.isEmpty, !FileApps.apps(for: "x-scheme-handler/tel").isEmpty { actions.append(ActionButton(.handset, tr("call", context: "action")) { link("tel:", p.phones.map(\.value), from: $0) }) }
        if !p.chats.isEmpty { actions.append(ActionButton(.message, tr("message", context: "action")) { link("", p.chats.map(\.value), from: $0) }) }
        if let place = p.addresses.first(where: { !$0.value.isEmpty }) { actions.append(ActionButton(.mapPin, tr("map", context: "action")) { _ in c.showMap(place.value) }) }
        actions.append(ActionButton(.share, tr("share", context: "action")) { c.share([one], from: $0) })
        parts.append(Stack(.horizontal, spacing: 10, [Spacer()] + actions + [Spacer()]))
        var rows: [View] = []
        for way in p.phones { rows.append(InfoRow(way.label, way.value, c)) }
        for way in p.emails { rows.append(InfoRow(way.label, way.value, c, tr("Write an Email")) { open("mailto:" + (way.value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? way.value)) }) }
        for way in p.pages { rows.append(InfoRow(way.label == "other" ? "page" : way.label, way.value, c, tr("Open Page")) { open(way.value.contains("://") ? way.value : "https://" + way.value) }) }
        if !rows.isEmpty { parts.append(Card(rows)) }
        rows = p.addresses.filter { !$0.value.isEmpty }.map { place in
            InfoRow(place.label, place.value.lines.joined(separator: "\n"), c, tr("Show on a Map…")) { c.showMap(place.value) }
        }
        if !rows.isEmpty { parts.append(Card(rows)) }
        rows = p.related.map { InfoRow($0.label, $0.value, c) }
        rows += p.profiles.map { way in
            let address = way.value.contains("://") ? way.value : nil
            return InfoRow(way.label, way.value, c, address == nil ? "" : tr("Open Page"), address.map { a in { open(a) } })
        }
        rows += p.chats.map { InfoRow($0.label, $0.value, c) }
        if !rows.isEmpty { parts.append(Card(rows)) }
        rows = (p.birthday.map { [InfoRow("birthday", Self.words($0), c)] } ?? []) + p.dates.map { InfoRow($0.label, Self.words($0.day, age: false), c) }
        if !rows.isEmpty { parts.append(Card(rows)) }
        if !p.note.isEmpty { parts.append(Card([InfoRow("note", p.note, c)])) }
        let place = [Books.shared[one.book]?.info.name].compactMap { $0 } + People.shared.teams.filter { $0.book == one.book && $0.members.contains(p.uid) }.map(\.name)
        let places = place.map { tr("“\($0)”") }.joined(separator: ", ")
        parts.append(Note(People.shared.isFixed(one.book) ? tr("In \(places), which can’t be changed here") : tr("In \(places)")))
        return Stack(.vertical, spacing: 14, insets: Insets(top: 16, left: 24, bottom: 24, right: 24), alignment: .fill, parts)
    }
    private static func open(_ url: String) { _ = Launcher.run(["xdg-open", url]) }
    /// One address is used at once; with several, a menu chooses.
    private static func link(_ scheme: String, _ all: [String], from view: View) {
        let go = { (value: String) in open(scheme + (scheme == "tel:" ? value.filter { $0.isNumber || $0 == "+" } : value)) }
        if all.count == 1 { return go(all[0]) }
        Menu(all.map { value in MenuItem(value) { go(value) } }).open(below: view)
    }
    private static func mail(_ all: [String], from view: View) {
        let go = { (value: String) in open("mailto:" + (value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value)) }
        if all.count == 1 { return go(all[0]) }
        Menu(all.map { value in MenuItem(value) { go(value) } }).open(below: view)
    }
    static func words(_ day: Person.Day, age showsAge: Bool = true) -> String {
        let calendar = Calendar(identifier: .gregorian)
        guard let date = calendar.date(from: DateComponents(year: day.year ?? 2024, month: day.month, day: day.day, hour: 12)) else { return "" }
        guard let year = day.year else { return DateWords.text(date, "dMMMM") }
        let now = calendar.dateComponents([.year, .month, .day], from: Date()), age = now.year! - year - ((now.month!, now.day!) < (day.month, day.day) ? 1 : 0)
        guard showsAge else { return DateWords.text(date, "dMMMMy") }
        return (1...130).contains(age) ? tr("\(DateWords.text(date, "dMMMMy"))  (\(age) years old)", one: "\(DateWords.text(date, "dMMMMy"))  (\(age) year old)", count: age) : DateWords.text(date, "dMMMMy")
    }
}

/// A round button with a word below it, such as "mail" below the name.
final class ActionButton: PressControl {
    private let symbol: Symbol, title: String, action: (View) -> Void
    private var text = CachedText()
    init(_ symbol: Symbol, _ title: String, _ action: @escaping (View) -> Void) { (self.symbol, self.title, self.action) = (symbol, title, action); super.init() }
    override func press() { action(self) }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(62, 54) }
    override var ringRect: Rect { Rect((bounds.width - 36) / 2, 0, 36, 36) }
    override var ringRadius: Double { 18 }
    override func draw(_ canvas: Canvas) {
        canvas.fill(ringRect, radius: 18, pressed(theme.text.opacity(Theme.appearance == .dark ? 0.12 : 0.06)))
        canvas.draw(symbol, in: ringRect, size: 17, weight: 1.7, theme.accent)
        text.draw(title, in: Rect(0, 38, bounds.width, 16), font: Font(size: 11), color: theme.accent, alignment: .center, on: canvas)
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? { var out = Accessibility(.button, label: title); out.actions = [.press]; return out }
}
/// A small rounded word, such as "My Card".
final class Badge: View {
    private let title: String
    private var text = CachedText()
    init(_ title: String) { self.title = title; super.init() }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(TextLayout(title, font: Font(size: 11, weight: 600), color: theme.text).width.rounded(.up) + 14, 20) }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, radius: 10, theme.accent.opacity(0.14))
        text.draw(title, in: bounds, font: Font(size: 11, weight: 600), color: theme.accent, alignment: .center, on: canvas)
    }
    override var accessibility: Accessibility? { Accessibility(.label, value: title) }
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
        case "anniversary": tr("anniversary", context: "label")
        case "mother": tr("mother", context: "label")
        case "father": tr("father", context: "label")
        case "parent": tr("parent", context: "label")
        case "brother": tr("brother", context: "label")
        case "sister": tr("sister", context: "label")
        case "child": tr("child", context: "label")
        case "friend": tr("friend", context: "label")
        case "spouse": tr("spouse", context: "label")
        case "partner": tr("partner", context: "label")
        case "assistant": tr("assistant", context: "label")
        case "manager": tr("manager", context: "label")
        case "pronouns": tr("pronouns", context: "label")
        // Services keep their own names.
        case "mastodon": "Mastodon" // the same in every language
        case "bluesky": "Bluesky" // the same in every language
        case "x", "twitter": "X" // the same in every language
        case "linkedin": "LinkedIn" // the same in every language
        case "facebook": "Facebook" // the same in every language
        case "instagram": "Instagram" // the same in every language
        case "github": "GitHub" // the same in every language
        case "xmpp", "jabber": "XMPP" // the same in every language
        case "matrix": "Matrix" // the same in every language
        case "signal": "Signal" // the same in every language
        case "telegram": "Telegram" // the same in every language
        case "skype": "Skype" // the same in every language
        default: label
        }
    }
}

extension Symbol {
    static let envelope = Symbol(path: "M3.5 5.5 H16.5 V14.5 H3.5 Z M3.8 5.8 L10 10.6 L16.2 5.8")
    static let handset = Symbol(path: "M6.2 3.4 L8.2 3.8 L9 7.2 L7.4 8.4 C8.2 10.2 9.8 11.8 11.6 12.6 L12.8 11 L16.2 11.8 L16.6 13.8 C16.6 15.4 15.4 16.6 13.8 16.6 C8.2 16.2 3.8 11.8 3.4 6.2 C3.4 4.6 4.6 3.4 6.2 3.4 Z")
    static let message = Symbol(path: "M10 3.8 C14.2 3.8 17 6.2 17 9.3 C17 12.4 14.2 14.8 10 14.8 C9.2 14.8 8.4 14.7 7.7 14.5 L4.4 16.2 L5.2 13.2 C3.8 12.2 3 10.8 3 9.3 C3 6.2 5.8 3.8 10 3.8 Z")
    static let mapPin = Symbol(path: "M10 17 C10 17 4.8 11.6 4.8 8 A5.2 5.2 0 0 1 15.2 8 C15.2 11.6 10 17 10 17 Z M12 8 A2 2 0 1 1 8 8 A2 2 0 1 1 12 8")
}
